defmodule Ehos.Cluster.GovernanceEgressTest do
  # D-125 (#582): the governance plane connects only to what it names, and reaches the internet
  # through a proxy that admits only GitHub's token host, by the CONNECT line's name and by the TLS
  # client hello's inside the tunnel (D-135, #692). Each connection is tried from inside its own
  # container, as whoever ran code in it would.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-125"
  @moduletag timeout: :timer.minutes(3)

  defp in_governance!(args) do
    kubectl_stdout!(
      ["--namespace", namespace(), "exec", "deploy/ehos-governance", "--container", "governance"] ++
        ["--"] ++ args
    )
  end

  # `reached` or `blocked`: a TCP connection tried for three seconds.
  defp connect(host, port) do
    in_governance!([
      "bash",
      "-c",
      "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}'; then echo reached; else echo blocked; fi"
    ])
    |> last_line()
  end

  describe "what it names" do
    test "it reaches its database, OpenBao, the log store's proxy and the API server" do
      database =
        pod_ip!(namespace(), "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary")

      openbao = pod_ip!(namespace(), "app.kubernetes.io/component=openbao")
      proxy = pod_ip!(namespace(), "app.kubernetes.io/component=telemetry-store-proxy")

      assert connect(database, 5432) == "reached"
      assert connect(openbao, 8200) == "reached"
      assert connect(proxy, 8427) == "reached"
      assert connect("kubernetes.default.svc.cluster.local", 443) == "reached"
    end
  end

  describe "what it does not" do
    test "no public address, on 443 or another port" do
      assert connect("1.1.1.1", 443) == "blocked"
      assert connect("1.1.1.1", 80) == "blocked"
    end

    test "not the cloud's metadata service, nor the node's kubelet" do
      node =
        kubectl!([
          "get",
          "nodes",
          "-o",
          "jsonpath={.items[0].status.addresses[?(@.type==\"InternalIP\")].address}"
        ])
        |> last_line()

      assert connect("169.254.169.254", 80) == "blocked"
      assert connect(node, 10_250) == "blocked"
    end

    # D-232, D-233, D-244: the stores check no password of their own, so their proxy alone reaches
    # them.
    test "not the log stores themselves, nor their proxy's own port" do
      for component <- ["telemetry-store", "telemetry-platform-store", "telemetry-security-store"] do
        store = pod_ip!(namespace(), "app.kubernetes.io/component=#{component}")
        assert connect(store, 9428) == "blocked", "the governance plane reached #{component}"
      end

      proxy = pod_ip!(namespace(), "app.kubernetes.io/component=telemetry-store-proxy")
      assert connect(proxy, 8426) == "blocked"
    end

    test "not another namespace's pods: the ingress controller, beside the console" do
      traefik = pod_ip!("ehos-ingress", "app.kubernetes.io/instance=traefik-ehos-ingress")
      assert connect(traefik, 8000) == "blocked"
    end
  end

  # The proxy's access log of the last few minutes, from every replica.
  defp proxy_log do
    kubectl!([
      "--namespace",
      namespace(),
      "logs",
      "--selector",
      "app.kubernetes.io/component=egress-proxy",
      "--since",
      "5m",
      "--tail",
      "-1"
    ])
  end

  describe "through the proxy" do
    # Req, as the governance plane fetches GitHub's keys, through the address the chart gives it.
    @fetch """
    Application.ensure_all_started(:req)
    options = Ehos.EgressProxy.request_options(Ehos.EgressProxy.configured())

    for url <- [
          "https://token.actions.githubusercontent.com/.well-known/jwks",
          "https://example.com/",
          "https://140.82.113.21/"
        ] do
      outcome =
        case Req.get(url, [retry: false, redirect: false, receive_timeout: 10_000] ++ options) do
          {:ok, %Req.Response{status: status}} -> "status:" <> Integer.to_string(status)
          {:error, error} -> "error:" <> inspect(error)
        end

      IO.puts(url <> "=" <> outcome)
    end
    """

    # D-135: once its port peeks, Squid gives a refused CONNECT its error inside TLS, under the
    # certificate the proxy makes at start, so the client sees a certificate it does not trust, not
    # a 403. That it was Squid's refusal, not a failure of DNS or of the proxy, is in its log.
    test "GitHub's token host answers, and any other host, or an address as a number, is refused" do
      output = in_governance!(["/app/bin/ehos", "eval", @fetch])

      results =
        for line <- String.split(output, "\n"),
            [url, outcome] <- [String.split(line, "=", parts: 2)],
            into: %{},
            do: {url, outcome}

      assert results["https://token.actions.githubusercontent.com/.well-known/jwks"] ==
               "status:200"

      # The client refuses the proxy's own certificate: Squid answered, nothing upstream did.
      assert results["https://example.com/"] =~ "selfsigned_peer"
      assert results["https://140.82.113.21/"] =~ "selfsigned_peer"

      log = proxy_log()
      assert log =~ ~r{TCP_DENIED/200 CONNECT example\.com:443 }
      assert log =~ ~r{TCP_DENIED/200 CONNECT 140\.82\.113\.21:443 }
    end

    # #692: a tunnel opened to the token host carries TLS for that host alone, not for GitHub's API
    # behind the same front end, nor for its default host when the hello names none.
    test "a client hello for another name, or for none, inside the token host's tunnel is terminated" do
      hello = fn name ->
        in_governance!([
          "bash",
          "-c",
          "if timeout 10 openssl s_client -proxy \"$EHOS_EGRESS_PROXY\" " <>
            "-connect token.actions.githubusercontent.com:443 #{name} " <>
            "-verify_return_error < /dev/null > /dev/null 2>&1; then echo reached; else echo refused; fi"
        ])
        |> last_line()
      end

      # Squid's termination, after the CONNECT it admitted, not a failure on the way: two more
      # tunnels to the token host end with nothing opened upstream.
      terminated = fn ->
        ~r{NONE_NONE/200 CONNECT token\.actions\.githubusercontent\.com:443 sni=\S+ tls=terminate }
        |> Regex.scan(proxy_log())
        |> length()
      end

      before = terminated.()

      assert hello.("-servername token.actions.githubusercontent.com") == "reached"
      assert hello.("-servername api.github.com") == "refused"
      assert hello.("-noservername") == "refused"

      assert terminated.() >= before + 2
    end
  end
end
