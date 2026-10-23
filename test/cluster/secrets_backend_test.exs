defmodule Ehos.Cluster.SecretsBackendTest do
  # Stage 8, step 2 (#469): OpenBao keeps the values of the secrets people supply (D-99). The
  # governance plane's account may only write them and the operator's only read them; neither may
  # log in as the other, nor with a token for the API server; no other pod reaches OpenBao; an
  # account no pod runs as takes snapshots and reads no value; it comes back unsealed after a
  # restart; and with it stopped, EHOS keeps answering.
  #
  # An account's rights are tried from here, through a port forward, with a token
  # `kubectl create token` makes for it, as OpenBao sees any of its tokens. That the governance
  # plane's server reaches OpenBao with what the chart mounts is tried from inside it, with the
  # release's `eval`; not from the operator's container, which has no room for a second BEAM.
  # What a test prints never holds a token.
  #
  # Not async: two tests restart and stop OpenBao, and each waits for it to be back before it ends.
  use Ehos.ClusterCase, async: false

  @moduletag timeout: :timer.minutes(10)

  @openbao "ehos-openbao"
  @audience "ehos-openbao"
  @marker "SECRETS-BACKEND-TEST"

  setup_all do
    rollout!()
    path = "cluster-test/#{System.unique_integer([:positive])}/app/smtp_password"

    assert [%{"status" => 200, "version" => 1}, %{"status" => 200, "version" => 2}] =
             as!("governance", [write(path, "first"), write(path, "second")])

    on_exit(fn -> as!("governance", [bao("delete", "/ehos/metadata/#{path}")]) end)

    %{path: path}
  end

  test "the governance plane's server reaches OpenBao with what the chart gives it, and only writes",
       %{path: path} do
    assert %{"login" => 200, "write" => 200, "read" => 403} = from_governance!(path)
  end

  test "the governance plane writes a value, and cannot read it or act as the operator", %{
    path: path
  } do
    assert [%{"status" => 200, "version" => version}, read, metadata, as_operator] =
             as!("governance", [
               write(path, "third"),
               bao("get", "/ehos/data/#{path}"),
               bao("get", "/ehos/metadata/#{path}"),
               login("ehos-operator", "$own")
             ])

    # A new version: the server's own test may have written one before.
    assert version > 2
    assert %{"status" => 403, "value" => nil} = read
    assert %{"status" => 403} = metadata
    assert refused?(as_operator)
  end

  test "the operator reads any version, and cannot write or act as the governance plane", %{
    path: path
  } do
    assert [first, second, written, as_governance] =
             as!("operator", [
               bao("get", "/ehos/data/#{path}?version=1"),
               bao("get", "/ehos/data/#{path}?version=2"),
               write(path, "from the operator"),
               login("ehos-governance", "$own")
             ])

    assert %{"status" => 200, "value" => "first"} = first
    assert %{"status" => 200, "value" => "second"} = second
    assert %{"status" => 403} = written
    assert refused?(as_governance)
  end

  # #469: OpenBao keeps 10 versions unless told otherwise where KV version 2 reads it, so a
  # deployment pinned to the first would lose it at the eleventh rotation (FM-25).
  test "a version stays readable after many rotations", %{path: path} do
    rotations = for n <- 1..11, do: write(path, "rotation #{n}")
    assert Enum.all?(as!("governance", rotations), &(&1["status"] == 200))

    assert [%{"status" => 200, "value" => "first"}] =
             as!("operator", [bao("get", "/ehos/data/#{path}?version=1")])
  end

  test "a token for the API server's audience is refused" do
    for component <- ["governance", "operator"] do
      assert [result] = as!(component, [login("ehos-#{component}", "$api")])
      assert refused?(result), "#{component}'s token for the API server was accepted"
    end
  end

  @tag :tmp_dir
  test "no other pod in ehos-system reaches OpenBao", %{tmp_dir: dir} do
    assert probe(namespace(), "#{@openbao}.#{namespace()}.svc.cluster.local", 8200, dir) =~
             "blocked"
  end

  test "the account no pod runs as takes a snapshot, and reads no value with the policy it starts with",
       %{path: path} do
    assert [snapshot, read] =
             as!("openbao-admin", [
               bao("get", "/sys/storage/raft/snapshot"),
               bao("get", "/ehos/data/#{path}")
             ])

    assert %{"status" => 200, "bytes" => bytes} = snapshot
    assert bytes > 0
    assert %{"status" => 403} = read
  end

  test "OpenBao comes back unsealed after its pod is deleted, holding what it held", %{
    path: path
  } do
    old = pods()
    kubectl!(["-n", namespace(), "delete", "pod", "-l", component(), "--wait=true"])

    # The Deployment's own status can still count the old pod as ready: wait for a new one.
    await("OpenBao's new pod was not ready", 180, fn ->
      match?(
        [{_new, "True"}],
        Enum.reject(pods(), fn {name, _ready} -> name in Enum.map(old, &elem(&1, 0)) end)
      )
    end)

    assert {_status, 0} =
             kubectl(["-n", namespace(), "exec", "deployment/#{@openbao}", "--", "bao", "status"])

    assert [%{"status" => 200, "value" => "first"}] =
             as!("operator", [bao("get", "/ehos/data/#{path}?version=1")])
  end

  test "with OpenBao stopped, EHOS keeps answering" do
    scale!(0)
    on_exit(fn -> scale!(1) end)

    await("OpenBao's pod did not stop", 60, fn ->
      kubectl!(["-n", namespace(), "get", "pods", "-l", component(), "-o", "name"])
      |> String.trim()
      |> Kernel.==("")
    end)

    # Its readiness reaches the database, never OpenBao.
    assert kubectl!([
             "-n",
             namespace(),
             "get",
             "deployment/ehos-governance",
             "-o",
             "jsonpath={.status.readyReplicas}"
           ])
           |> last_line()
           |> String.to_integer() > 0

    assert get("/").status == 200
  end

  defp scale!(replicas) do
    kubectl!(["-n", namespace(), "scale", "deployment/#{@openbao}", "--replicas=#{replicas}"])
    if replicas > 0, do: rollout!()
  end

  defp component, do: "app.kubernetes.io/component=openbao"

  defp rollout! do
    kubectl!([
      "-n",
      namespace(),
      "rollout",
      "status",
      "deployment/#{@openbao}",
      "--timeout=3m"
    ])
  end

  # OpenBao's pods, each with its Ready condition's status; none while the API does not answer.
  defp pods do
    kubectl([
      "-n",
      namespace(),
      "get",
      "pods",
      "-l",
      component(),
      "-o",
      ~s|jsonpath={range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\\n"}{end}|
    ])
    |> case do
      {output, 0} -> output
      {_failed, _status} -> ""
    end
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.starts_with?(&1, @openbao))
    |> Enum.map(fn line -> line |> String.split(" ") |> List.to_tuple() end)
  end

  defp write(path, value),
    do: bao("post", "/ehos/data/#{path}", %{"data" => %{"value" => value}})

  defp bao(method, path, body \\ nil),
    do: %{method: method, path: path, body: body, token: :own}

  defp login(role, jwt),
    do: %{
      method: "post",
      path: "/auth/kubernetes/login",
      body: %{"role" => role, "jwt" => jwt},
      token: :none
    }

  defp refused?(%{"status" => status, "authenticated" => authenticated}),
    do: status in 400..499 and not authenticated

  # Logs in as `ehos-<account>`'s role (`ehos-admin` for the admin account) with a token
  # `kubectl create token` makes for the account and OpenBao's audience, then makes each request
  # through a port forward. A login request's `jwt` is `$own`, that token, or `$api`, one for the
  # API server. Returns each request's status, value, version, size and whether it authenticated
  # anyone.
  defp as!(account, requests) do
    jwts = %{"$own" => token!(account, @audience)}

    # One for the API server's audience only when a request shows it.
    jwts =
      if Enum.any?(requests, &(&1.body && &1.body["jwt"] == "$api")),
        do: Map.put(jwts, "$api", token!(account, nil)),
        else: jwts

    role = if account == "openbao-admin", do: "ehos-admin", else: "ehos-#{account}"

    with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
      req =
        Req.new(
          base_url: "https://127.0.0.1:#{port}/v1",
          connect_options: [
            hostname: "#{@openbao}.#{namespace()}.svc",
            transport_opts: [cacertfile: openbao_ca!()]
          ],
          retry: false
        )

      login =
        Req.post!(req, url: "/auth/kubernetes/login", json: %{role: role, jwt: jwts["$own"]})

      assert login.status == 200, "#{account} could not log in as #{role}: #{login.status}"
      token = login.body["auth"]["client_token"]

      for request <- requests, do: send!(req, token, jwts, request)
    end)
  end

  # One request, as `token` unless it is a login; a login's `$own` or `$api` becomes that token.
  defp send!(req, token, jwts, request) do
    headers = if request.token == :own, do: [{"x-vault-token", token}], else: []
    body = request.body && Map.new(request.body, fn {k, v} -> {k, Map.get(jwts, v, v)} end)

    options =
      [method: String.to_existing_atom(request.method), url: request.path, headers: headers]
      |> then(&if(body, do: [{:json, body} | &1], else: &1))

    response = Req.request!(req, options)
    decoded = if is_map(response.body), do: response.body, else: %{}

    %{
      "status" => response.status,
      "value" => get_in(decoded, ["data", "data", "value"]),
      "version" =>
        get_in(decoded, ["data", "version"]) || get_in(decoded, ["data", "metadata", "version"]),
      "bytes" => if(is_binary(response.body), do: byte_size(response.body), else: 0),
      "authenticated" => is_map(decoded["auth"])
    }
  end

  defp token!(account, audience) do
    audience = if audience, do: ["--audience", audience], else: []

    kubectl!(
      ["-n", namespace(), "create", "token", "ehos-#{account}", "--duration", "10m"] ++ audience
    )
    |> last_line()
  end

  # The certificate of OpenBao's CA, never its key, in a file of the test run's own, read from
  # the cluster once per run.
  defp openbao_ca! do
    path = Path.join(Path.dirname(ca_file()), "openbao-ca.crt")
    if :persistent_term.get({__MODULE__, :ca}, false), do: path, else: write_openbao_ca!(path)
  end

  defp write_openbao_ca!(path) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "secret",
      "#{@openbao}-ca",
      "-o",
      "jsonpath={.data.ca\\.crt}"
    ])
    |> last_line()
    |> Base.decode64!()
    |> then(&File.write!(path, &1))

    :persistent_term.put({__MODULE__, :ca}, true)
    path
  end

  # From inside the governance plane's server: logs in with the token and CA the chart mounts, at
  # the address it gives, writes a version and tries to read it.
  defp from_governance!(path) do
    code = """
    {:ok, _} = Application.ensure_all_started(:req)
    env = &System.fetch_env!/1
    path = "/ehos/data/#{path}"

    req =
      Req.new(
        base_url: env.("EHOS_SECRETS_URL") <> "/v1",
        connect_options: [transport_opts: [cacertfile: env.("EHOS_SECRETS_CA_FILE")]],
        retry: false
      )

    jwt = File.read!(env.("EHOS_SECRETS_TOKEN_FILE"))
    login = Req.post!(req, url: "/auth/kubernetes/login", json: %{role: env.("EHOS_SECRETS_ROLE"), jwt: jwt})
    headers = [{"x-vault-token", login.body["auth"]["client_token"]}]
    write = Req.post!(req, url: path, headers: headers, json: %{data: %{value: "from the server"}})
    read = Req.get!(req, url: path, headers: headers)
    result = %{"login" => login.status, "write" => write.status, "read" => read.status}
    IO.puts("#{@marker} " <> Jason.encode!(result))
    """

    output =
      kubectl_stdout!([
        "-n",
        namespace(),
        "exec",
        "deploy/ehos-governance",
        "--container",
        "governance",
        "--",
        "/app/bin/ehos",
        "eval",
        code
      ])

    [line] = for line <- String.split(output, "\n"), String.starts_with?(line, @marker), do: line
    line |> String.replace_prefix("#{@marker} ", "") |> Jason.decode!()
  end
end
