defmodule Ehos.Cluster.SessionCredentialsTest do
  # D-116's and D-167's confirmation on the local cluster, for what OpenBao does before any session
  # exists in EHOS: the operator connects OpenBao to the shared instance and writes each binding's
  # two roles; a credential issued on them reads, or also writes, its schema; revoking its lease
  # ends its open connection and drops its role, also once it made a large object; a deployment's
  # removal revokes its binding's credentials and removes its roles, and no other binding's; and a
  # connection OpenBao lost is written again from the kept password.
  #
  # CI installs the newest release before this build (D-92), whose OpenBao set itself up without
  # the database engine: the setup does the installation administrator's step of
  # INSTALLING.md, "Give OpenBao what database sessions need", through ehos-openbao-admin. On
  # an installation made by this build each of its requests finds what it writes there already.
  #
  # Credentials are asked for as the governance plane will ask for them, with its account; the
  # passwords reach psql on stdin, never in a command's arguments.
  use Ehos.ClusterCase, async: false

  alias Ehos.Cluster.SecretStoreImpl
  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-116"
  @moduletag timeout: :timer.minutes(12)

  @data "ehos-data"
  @instance "shared"
  @openbao "ehos-openbao"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-sessions-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])
    environment = "cluster-test-sess-#{suffix}"
    ns = "ehos-env-#{environment}"

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    apps =
      for app <- ["sk#{suffix}", "sg#{suffix}"],
          do: %{name: app, schema: "ehos_#{app}_#{String.replace(environment, "-", "_")}"}

    for app <- apps, do: deploy!(app, environment, dir)

    on_exit(fn ->
      for app <- apps do
        kubectl(["-n", namespace(), "delete", "ehosdeployment", deployment(app, environment)])
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      for app <- apps, do: drop_binding_data(app.schema)
      File.rm_rf!(dir)
    end)

    for app <- apps do
      await("#{app.name} was not provisioned", 240, fn ->
        condition(app, environment, "DataReady") == "Provisioned"
      end)
    end

    with_openbao("admin", dir, &administrators_step/1)

    for app <- apps do
      await("OpenBao was not given #{app.name}'s roles", 180, fn ->
        condition(app, environment, "SessionsReady") == "Offered"
      end)
    end

    [keep, gone] =
      for app <- apps,
          do: Map.put(app, :owner, {"#{app.schema}_owner", password!(ns, app.schema)})

    {_output, 0} =
      sql(
        keep.owner,
        "CREATE TABLE #{keep.schema}.entries (id bigserial PRIMARY KEY, amount int); " <>
          "INSERT INTO #{keep.schema}.entries (amount) VALUES (7)"
      )

    %{keep: keep, gone: gone, environment: environment, dir: dir}
  end

  defp deployment(app, environment), do: "#{app.name}-#{environment}"

  defp deploy!(app, environment, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => deployment(app, environment)},
      "spec" => %{
        "application" => app.name,
        "environment" => environment,
        "image" => "ghcr.io/empoweredhouse/#{app.name}@sha256:" <> String.duplicate("a", 64),
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "data" => %{"resource" => @instance, "schema" => app.schema}
      }
    }

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(manifest, dir)
    ])
  end

  defp condition(app, environment, type) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      deployment(app, environment),
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="#{type}")].reason}|
    ])
    |> last_line()
  end

  # The owner's password, from its copy in the environment's namespace.
  defp password!(ns, schema) do
    kubectl!([
      "-n",
      ns,
      "get",
      "secret",
      "ehos-role-" <> String.replace("#{schema}_owner", "_", "-"),
      "-o",
      "jsonpath={.data.password}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  # INSTALLING.md, "Give OpenBao what database sessions need", as the installation
  # administrator runs it: the two mounts, each account's policy from the chart's ConfigMap, and
  # the managing role's password copied from its Secret, which replaces a copy kept already. A mount
  # that is there answers 400.
  defp administrators_step(session) do
    for {path, body} <- [
          {"/sys/mounts/database", %{type: "database"}},
          {"/sys/mounts/ehos-operator", %{type: "kv", options: %{version: "2"}}}
        ] do
      assert {:ok, %Req.Response{status: status}} = Req.post(session, url: path, json: body)
      assert status in [200, 204, 400], "#{path}: #{status}"
    end

    for account <- ["governance", "operator", "admin"] do
      body =
        kubectl_stdout!([
          "-n",
          namespace(),
          "get",
          "configmap",
          "#{@openbao}-policies",
          "-o",
          "jsonpath={.data.#{account}\\.json}"
        ])

      assert {:ok, %Req.Response{status: 204}} =
               Req.put(session,
                 url: "/sys/policies/acl/ehos-#{account}",
                 body: body,
                 headers: [{"content-type", "application/json"}]
               )
    end

    password =
      kubectl_stdout!([
        "-n",
        @data,
        "get",
        "secret",
        "ehos-sessions-#{@instance}",
        "-o",
        "jsonpath={.data.password}"
      ])
      |> Base.decode64!()

    assert {:ok, %Req.Response{status: status}} =
             Req.post(session,
               url: "/ehos-operator/data/instances/#{@instance}/sessions",
               json: %{data: %{password: password}}
             )

    assert status in [200, 204]
  end

  # Runs `fun` with an OpenBao session of `account`, through a port forward, verifying OpenBao's
  # certificate for its service's name. The admin account's service account is ehos-openbao-admin.
  defp with_openbao(account, dir, fun) do
    service_account = if account == "admin", do: "#{@openbao}-admin", else: "ehos-#{account}"
    token = Path.join(dir, "#{account}.token")
    File.write!(token, token!(service_account))

    with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
      Ehos.OpenBao.stub_openbao_settings(
        url: "https://127.0.0.1:#{port}",
        role: "ehos-#{account}",
        ca_file: ca!(dir),
        token_file: token
      )

      {:ok, session} = SecretStoreImpl.session(hostname: "#{@openbao}.#{namespace()}.svc")
      fun.(session)
    end)
  end

  defp token!(service_account) do
    kubectl!([
      "-n",
      namespace(),
      "create",
      "token",
      service_account,
      "--duration",
      "10m",
      "--audience",
      @openbao
    ])
    |> last_line()
  end

  defp ca!(dir) do
    path = Path.join(dir, "openbao-ca.crt")

    unless File.exists?(path) do
      kubectl!([
        "-n",
        namespace(),
        "get",
        "secret",
        "#{@openbao}-ca",
        "-o",
        ~s|jsonpath={.data.ca\\.crt}|
      ])
      |> last_line()
      |> Base.decode64!()
      |> then(&File.write!(path, &1))
    end

    path
  end

  # A credential on the binding's role at `level`, as the governance plane asks for it.
  defp credential(app, level, dir) do
    with_openbao("governance", dir, fn session ->
      assert {:ok, %Req.Response{status: 200, body: body}} =
               Req.get(session, url: "/database/creds/#{app.schema}_#{level}")

      %{"lease_id" => lease, "data" => %{"username" => name, "password" => password}} = body
      %{lease: lease, login: {name, password}, name: name}
    end)
  end

  defp revoke(credential, dir) do
    with_openbao("governance", dir, fn session ->
      assert {:ok, %Req.Response{status: 204}} =
               Req.post(session,
                 url: "/sys/leases/revoke",
                 json: %{lease_id: credential.lease, sync: true}
               )
    end)
  end

  # Runs `query` as `{role, password}`, over TCP and TLS, in apps, inside the instance's pod. The
  # password and the query reach the pod on stdin, one line each.
  defp sql({role, password}, query) do
    remote =
      "read -r PGPASSWORD; read -r QUERY; export PGPASSWORD; PGCONNECT_TIMEOUT=5 exec psql " <>
        ~s|"host=127.0.0.1 user=#{role} dbname=apps sslmode=require" | <>
        ~s|-v ON_ERROR_STOP=1 -tAc "$QUERY"|

    local =
      ~s|printf '%s\\n%s\\n' "$PASSWORD" "$QUERY" \| | <>
        "kubectl --context #{Cluster.context(cluster())} -n #{@data} " <>
        "exec -i #{@instance}-1 -c postgres -- sh -c '#{remote}'"

    System.cmd("sh", ["-c", local],
      env: [{"PASSWORD", password}, {"QUERY", query}],
      stderr_to_stdout: true
    )
  end

  # Runs `query` as the instance's superuser, over its local socket.
  defp superuser!(query) do
    kubectl!(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  defp role_exists?(name),
    do: superuser!("SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(name)}") == "1"

  defp refused(result, why) do
    {output, status} = result
    assert status != 0, "#{why} was allowed: #{output}"
    output
  end

  test "a read credential selects, is refused an insert, and ends with its connection when revoked",
       %{keep: keep, dir: dir} do
    credential = credential(keep, :read, dir)
    assert credential.name =~ ~r/\Aehos_s_[a-z0-9]{20}\z/

    assert {output, 0} = sql(credential.login, "SELECT amount FROM entries WHERE id = 1")
    assert last_line(output) == "7"

    assert refused(sql(credential.login, "INSERT INTO entries (amount) VALUES (1)"), "INSERT") =~
             "permission denied"

    assert refused(sql(credential.login, "CREATE TABLE made (id int)"), "CREATE TABLE") =~
             "permission denied"

    # A large object needs no privilege: revoking drops it with the role.
    assert {_output, 0} = sql(credential.login, "SELECT lo_create(0)")

    held = Task.async(fn -> sql(credential.login, "SELECT pg_sleep(120)") end)

    await("the session's connection did not open", 30, fn ->
      superuser!(
        "SELECT count(*) FROM pg_stat_activity WHERE usename = #{sql_literal(credential.name)}"
      ) == "1"
    end)

    revoke(credential, dir)

    assert {_output, status} = Task.await(held, :timer.seconds(30))
    assert status != 0
    refute role_exists?(credential.name)
    refused(sql(credential.login, "SELECT 1"), "signing in after the revocation")
  end

  test "a write credential inserts and updates rows, and creates no table", %{
    keep: keep,
    dir: dir
  } do
    credential = credential(keep, :write, dir)

    try do
      assert {_output, 0} = sql(credential.login, "INSERT INTO entries (amount) VALUES (5)")

      assert {_output, 0} =
               sql(credential.login, "UPDATE entries SET amount = 6 WHERE amount = 5")

      assert refused(sql(credential.login, "CREATE TABLE made (id int)"), "CREATE TABLE") =~
               "permission denied"
    after
      revoke(credential, dir)
    end
  end

  # D-167: the operator may create a kept password and never replace one, whatever its request
  # says: OpenBao reads a write to a path that holds a value as an update, which its policy lacks.
  test "the operator may not replace a kept password", %{dir: dir} do
    with_openbao("operator", dir, fn session ->
      path = "/ehos-operator/data/instances/#{@instance}/sessions"
      assert {:ok, %Req.Response{status: 200}} = Req.get(session, url: path)

      assert {:ok, %Req.Response{status: 403}} =
               Req.post(session, url: path, json: %{data: %{password: "replaced"}})
    end)
  end

  # D-167: the operator writes the connection again from the password it kept, when it looks next;
  # the status says it looked long ago, so the next pass looks. A role made before is still dropped.
  # The status keeps when it looked: the cluster's definition holds the field, or it would be
  # pruned and every pass would write the connection.
  test "a connection OpenBao lost is written again, and a role made before it still ends", %{
    keep: keep,
    environment: environment,
    dir: dir
  } do
    before = credential(keep, :read, dir)

    with_openbao("operator", dir, fn session ->
      assert {:ok, %Req.Response{status: 204}} =
               Req.delete(session, url: "/database/config/#{@instance}")
    end)

    assert kubectl_stdout!([
             "-n",
             namespace(),
             "get",
             "ehosdeployment",
             deployment(keep, environment),
             "-o",
             "jsonpath={.status.sessions.checked}"
           ]) =~ ~r/\A\d{4}-\d{2}-\d{2}T/

    kubectl!([
      "-n",
      namespace(),
      "patch",
      "ehosdeployment",
      deployment(keep, environment),
      "--subresource=status",
      "--type=merge",
      "-p",
      ~s|{"status":{"sessions":{"checked":"2026-01-01T00:00:00Z"}}}|
    ])

    await("the connection was not written again", 120, fn ->
      with_openbao("operator", dir, fn session ->
        match?(
          {:ok, %Req.Response{status: 200}},
          Req.get(session, url: "/database/config/#{@instance}")
        )
      end)
    end)

    after_loss = credential(keep, :read, dir)
    assert {_output, 0} = sql(after_loss.login, "SELECT 1")

    revoke(before, dir)
    revoke(after_loss, dir)
    refute role_exists?(before.name)
    refute role_exists?(after_loss.name)
  end

  test "a removed deployment's credentials are revoked and its roles removed, and no other's", %{
    keep: keep,
    gone: gone,
    environment: environment,
    dir: dir
  } do
    kept = credential(keep, :read, dir)
    ended = credential(gone, :read, dir)
    assert role_exists?(ended.name)

    kubectl!([
      "-n",
      namespace(),
      "delete",
      "ehosdeployment",
      deployment(gone, environment),
      "--timeout=180s"
    ])

    # OpenBao took the revocation, and ends it on its own.
    await("the removed deployment's credential was not revoked", 60, fn ->
      not role_exists?(ended.name)
    end)

    assert {_output, 0} = sql(kept.login, "SELECT 1")

    with_openbao("operator", dir, fn session ->
      for level <- [:read, :write] do
        assert {:ok, %Req.Response{status: 404}} =
                 Req.get(session, url: "/database/roles/#{gone.schema}_#{level}")

        assert {:ok, %Req.Response{status: 200}} =
                 Req.get(session, url: "/database/roles/#{keep.schema}_#{level}")
      end
    end)

    revoke(kept, dir)
  end
end
