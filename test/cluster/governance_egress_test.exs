defmodule Ehos.Cluster.GovernanceEgressTest do
  # D-125 (#582): the governance plane connects only to what it names, and reaches the internet
  # through a proxy that admits only GitHub's token host. Each connection is tried from inside its
  # own container, as whoever ran code in it would.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-125"
  @moduletag timeout: :timer.minutes(3)

  defp in_governance!(args) do
    kubectl!(
      ["--namespace", namespace(), "exec", "deploy/ehos-governance", "--container", "governance"] ++
        ["--"] ++ args
    )
  end

  # `reached` or `blocked`: a TCP connection tried for three seconds.
  defp connect(host, port) do
    in_governance!([
      "bash",
      "-c",
      "if timeout 3 bash -c '< /dev/tcp/#{host}/#{port}' 2>/dev/null; then echo reached; else echo blocked; fi"
    ])
    |> last_line()
  end

  # A pod's address, never empty: a missing pod would make every refusal pass.
  defp pod_ip(ns, selector) do
    ip =
      kubectl!([
        "-n",
        ns,
        "get",
        "pod",
        "-l",
        selector,
        "-o",
        "jsonpath={.items[0].status.podIP}"
      ])
      |> last_line()

    assert ip =~ ~r/^\d+\.\d+\.\d+\.\d+$/, "no pod in #{ns} for #{selector}"
    ip
  end

  describe "what it names" do
    test "it reaches its database, OpenBao, the log store and the API server" do
      database =
        pod_ip(namespace(), "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary")

      openbao = pod_ip(namespace(), "app.kubernetes.io/component=openbao")
      store = pod_ip(namespace(), "app.kubernetes.io/component=telemetry-store")

      assert connect(database, 5432) == "reached"
      assert connect(openbao, 8200) == "reached"
      assert connect(store, 9428) == "reached"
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

    test "not another namespace's pods: the ingress controller, beside the console" do
      traefik = pod_ip("ehos-ingress", "app.kubernetes.io/name=traefik")
      assert connect(traefik, 8000) == "blocked"
    end
  end

  describe "through the proxy" do
    # Req, as the governance plane fetches GitHub's keys, through the address the chart gives it.
    @fetch """
    Application.ensure_all_started(:req)
    options = Ehos.DeploymentIdentities.GitHubKeys.proxy_options(System.fetch_env!("EHOS_EGRESS_PROXY"))

    for url <- [
          "https://token.actions.githubusercontent.com/.well-known/jwks",
          "https://example.com/",
          "https://140.82.113.21/"
        ] do
      outcome =
        case Req.get(url, [retry: false, redirect: false, receive_timeout: 10_000] ++ options) do
          {:ok, %Req.Response{status: status}} -> "status:" <> Integer.to_string(status)
          {:error, %{reason: {:proxy, {:unexpected_status, status}}}} -> "proxy:" <> Integer.to_string(status)
          {:error, error} -> "error:" <> inspect(error)
        end

      IO.puts(url <> "=" <> outcome)
    end
    """

    # Squid's own refusal, 403, not a failure of DNS or of the proxy, which would also be an error.
    test "GitHub's token host answers, and any other host, or an address as a number, is refused" do
      output = in_governance!(["/app/bin/ehos", "eval", @fetch])

      results =
        for line <- String.split(output, "\n"),
            [url, outcome] <- [String.split(line, "=", parts: 2)],
            into: %{},
            do: {url, outcome}

      assert results["https://token.actions.githubusercontent.com/.well-known/jwks"] ==
               "status:200"

      assert results["https://example.com/"] == "proxy:403"
      assert results["https://140.82.113.21/"] == "proxy:403"
    end
  end
end
