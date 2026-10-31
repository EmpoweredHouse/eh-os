defmodule Ehos.Cluster.BindingTest do
  # D-54's confirmation, on the local cluster: two applications bound in one environment to the
  # shared instance each get a schema and two roles, and neither reaches the other's data (P-3).
  # The deployments are written as the governance plane writes them, and the operator provisions
  # them. Each role logs in from inside the instance's pod, over TLS, with its own password, which
  # reaches psql on stdin, never in a command's arguments.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster
  alias Ehos.Operator.Binding

  @moduletag :tmp_dir
  @moduletag evidence: "P-3"
  @moduletag timeout: :timer.minutes(8)

  @data "ehos-data"
  @instance "shared"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-binding-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])
    environment = "cluster-test-bind-#{suffix}"
    ns = "ehos-env-#{environment}"

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    apps =
      for app <- ["ta#{suffix}", "tb#{suffix}"],
          do: %{name: app, schema: "ehos_#{app}_#{String.replace(environment, "-", "_")}"}

    for app <- apps, do: deploy!(app, environment, dir)

    on_exit(fn ->
      for app <- apps do
        kubectl([
          "-n",
          namespace(),
          "delete",
          "ehosdeployment",
          deployment_name(app, environment)
        ])
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      for app <- apps, do: drop_binding_data(app.schema)
      File.rm_rf!(dir)
    end)

    for app <- apps do
      await("#{app.name} was not provisioned", 240, fn ->
        data_ready(app, environment) == "Provisioned"
      end)
    end

    [a, b] =
      for app <- apps do
        Map.merge(app, %{
          owner: {"#{app.schema}_owner", password!(ns, app.schema, "owner")},
          runtime: {"#{app.schema}_app", password!(ns, app.schema, "app")}
        })
      end

    # B's first migration, so A has something of B's to be refused.
    {_output, 0} = sql(b.owner, "CREATE TABLE #{b.schema}.secret (value text)")

    %{a: a, b: b, env_namespace: ns, environment: environment, dir: dir}
  end

  defp deployment_name(app, environment), do: "#{app.name}-#{environment}"

  defp deploy!(app, environment, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => deployment_name(app, environment)},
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

  defp data_ready(app, environment) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      deployment_name(app, environment),
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="DataReady")].reason}|
    ])
    |> last_line()
  end

  # The copy in the environment's namespace, which the workload will be given.
  defp password!(ns, schema, role) do
    kubectl!([
      "-n",
      ns,
      "get",
      "secret",
      "ehos-role-" <> String.replace("#{schema}_#{role}", "_", "-"),
      "-o",
      "jsonpath={.data.password}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  # Runs `query` as `{role, password}`, over TCP and TLS, in `database`. The password and the query
  # reach the pod on stdin, one line each; the role and the database are names this test made.
  # Returns psql's output and its exit status.
  defp sql({role, password}, query, database \\ "apps") do
    remote =
      "read -r PGPASSWORD; read -r QUERY; export PGPASSWORD; PGCONNECT_TIMEOUT=5 exec psql " <>
        ~s|"host=127.0.0.1 user=#{role} dbname=#{database} sslmode=require" | <>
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

  defp refused(result, why) do
    {output, status} = result
    assert status != 0, "#{why} was allowed: #{output}"
    output
  end

  test "the runtime role cannot change its schema's structure, nor read another application's", %{
    a: a,
    b: b
  } do
    assert refused(sql(a.runtime, "CREATE TABLE #{a.schema}.t (id int)"), "CREATE TABLE") =~
             "permission denied"

    assert refused(sql(a.runtime, "SELECT * FROM #{b.schema}.secret"), "reading B's table") =~
             "permission denied"
  end

  test "the owner migrates its own schema, and creates nothing in public or another schema", %{
    a: a,
    b: b
  } do
    assert {_output, 0} = sql(a.owner, "CREATE TABLE #{a.schema}.migrated (id int)")

    assert refused(sql(a.owner, "CREATE TABLE public.t (id int)"), "a table in public") =~
             "permission denied"

    assert refused(sql(a.owner, "CREATE TABLE #{b.schema}.t (id int)"), "a table in B's schema") =~
             "permission denied"
  end

  test "neither role connects to postgres, nor creates temporary tables in apps", %{a: a} do
    for role <- [a.owner, a.runtime] do
      assert refused(sql(role, "SELECT 1", "postgres"), "connecting to postgres") =~
               "pg_hba.conf rejects connection"

      assert refused(sql(role, "CREATE TEMPORARY TABLE t (id int)"), "a temporary table") =~
               "permission denied"
    end
  end

  test "a table the first migration creates is the runtime role's to read and write", %{a: a} do
    assert {_output, 0} =
             sql(
               a.owner,
               "CREATE TABLE #{a.schema}.entries (id bigserial PRIMARY KEY, amount int)"
             )

    assert {_output, 0} = sql(a.runtime, "INSERT INTO #{a.schema}.entries (amount) VALUES (7)")
    assert {output, 0} = sql(a.runtime, "SELECT sum(amount) FROM #{a.schema}.entries")
    assert last_line(output) == "7"

    assert refused(sql(a.runtime, "DROP TABLE #{a.schema}.entries"), "dropping a table") =~
             "must be owner"
  end

  # D-116: what OpenBao will run as the instance's managing role for a person's session, run here
  # by the test: the session's role reads the schema, and makes nothing, calls no routine a later
  # migration made, ends with its connection, and is dropped with the large object it made.
  test "the managing role makes a session's role, ends its connection and drops it", %{a: a} do
    # D-150: CloudNativePG made it and holds it no more, so nothing revokes what it makes.
    assert kubectl!([
             "-n",
             @data,
             "get",
             "databaserole",
             "#{@instance}-ehos-sessions",
             "--ignore-not-found",
             "-o",
             "name"
           ])
           |> String.trim() == ""

    # A jsonpath names an annotation with its dots escaped.
    mark = String.replace(Binding.sessions_mark(), ".", "\\.")

    assert kubectl_stdout!([
             "-n",
             @data,
             "get",
             "database",
             "#{@instance}-apps",
             "-o",
             "jsonpath={.metadata.annotations.#{mark}}"
           ]) ==
             kubectl_stdout!([
               "-n",
               @data,
               "get",
               "cluster",
               @instance,
               "-o",
               "jsonpath={.metadata.uid}"
             ])

    sessions = {"ehos_sessions", sessions_password!()}
    suffix = System.unique_integer([:positive])
    person = {"ehos_s_test#{suffix}", Base.encode16(:crypto.strong_rand_bytes(16))}
    {name, password} = person

    # A later migration: a table, a row, and a routine, all after the grants ran.
    assert {_output, 0} =
             sql(
               a.owner,
               "CREATE TABLE #{a.schema}.rows_#{suffix} (v int); " <>
                 "INSERT INTO #{a.schema}.rows_#{suffix} VALUES (1); " <>
                 "CREATE FUNCTION #{a.schema}.later_#{suffix}() RETURNS int LANGUAGE sql AS 'SELECT 42'"
             )

    assert {_output, 0} =
             sql(
               sessions,
               "CREATE ROLE #{name} LOGIN PASSWORD '#{password}' CONNECTION LIMIT 3; " <>
                 "GRANT #{name} TO ehos_sessions WITH INHERIT TRUE, SET FALSE; " <>
                 "GRANT USAGE ON SCHEMA #{a.schema} TO #{name}; " <>
                 "GRANT SELECT ON ALL TABLES IN SCHEMA #{a.schema} TO #{name}; " <>
                 "GRANT SELECT ON ALL SEQUENCES IN SCHEMA #{a.schema} TO #{name}"
             )

    on_exit(fn -> superuser("DROP OWNED BY #{name}; DROP ROLE IF EXISTS #{name}") end)

    assert {output, 0} = sql(person, "SELECT v FROM #{a.schema}.rows_#{suffix}")
    assert last_line(output) == "1"

    assert refused(sql(person, "CREATE TABLE #{a.schema}.made (id int)"), "CREATE TABLE") =~
             "permission denied"

    assert refused(sql(person, "SELECT #{a.schema}.later_#{suffix}()"), "a later routine") =~
             "permission denied for function"

    # The application still calls what its migrations make.
    assert {output, 0} = sql(a.runtime, "SELECT #{a.schema}.later_#{suffix}()")
    assert last_line(output) == "42"

    assert {_output, 0} = sql(person, "SELECT lo_create(0)")

    held = Task.async(fn -> sql(person, "SELECT pg_sleep(120)") end)

    await("the session's connection did not open", 30, fn ->
      case sql(sessions, "SELECT count(*) FROM pg_stat_activity WHERE usename = '#{name}'") do
        {output, 0} -> last_line(output) == "1"
        _not_yet -> false
      end
    end)

    assert {output, 0} =
             sql(
               sessions,
               "ALTER ROLE #{name} NOLOGIN; " <>
                 "SELECT bool_and(pg_terminate_backend(pid, 10000)) FROM pg_stat_activity " <>
                 "WHERE usename = '#{name}'"
             )

    assert last_line(output) == "t"
    assert {_output, status} = Task.await(held, :timer.seconds(30))
    assert status != 0

    # DROP ROLE refuses a role that still owns a large object: DROP OWNED BY took it.
    assert {_output, 0} = sql(sessions, "DROP OWNED BY #{name}; DROP ROLE #{name}")
  end

  # D-149: a role that is not an application's, as a session's is not, cannot take the connections
  # the instance keeps for the applications; with every other slot taken, the runtime role still
  # signs in. The test's own role fills them, as the instance's superuser makes it, for a moment.
  test "with the unreserved connections full, an application still connects", %{a: a} do
    {runtime, runtime_password} = a.runtime
    filler = "ehos_filler_#{System.unique_integer([:positive])}"
    password = Base.encode16(:crypto.strong_rand_bytes(16))

    on_exit(fn -> superuser("DROP ROLE IF EXISTS #{filler}") end)

    tls = "host=127.0.0.1 dbname=apps sslmode=require"

    # After a line with how many slots are taken, each line is the role it signs in as, once the
    # filler's connections have taken every unreserved slot (#1105); if they have not within half a
    # minute, the script prints their errors instead, and fails. It starts two more than there are
    # slots free, and each second starts as many as are still missing: PostgreSQL takes a slot
    # before it refuses a role the reserved ones, so a refused connection can turn away one that
    # fits. They hold for a minute: 20 such connections took 73 Mi of the instance's 512 Mi on 28
    # October 2026, so the 57 of the chart's defaults take about 210. The count is of client
    # backends but the one counting, and not those still starting, which PostgreSQL 18 lists before
    # it refuses them; one that fails counts none. The instance's /tmp is read-only, so the
    # filler's errors are kept in /run, and each is printed once, with how often it came.
    script = """
    psql -d apps -tAc "CREATE ROLE #{filler} LOGIN PASSWORD '#{password}'" >/dev/null
    unreserved=$(psql -d apps -tAc "SELECT current_setting('max_connections')::int - current_setting('superuser_reserved_connections')::int - current_setting('reserved_connections')::int")
    used="SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND state IS DISTINCT FROM 'starting' AND pid <> pg_backend_pid()"
    count() { PGCONNECT_TIMEOUT=5 PGOPTIONS='-c statement_timeout=5000' psql -d apps -tAc "$used"; }
    errors=$(mktemp /run/filler.XXXXXX) || exit 1
    start=$(date +%s)
    taken=$(count)
    missing=$((unreserved - ${taken:-0} + 2))
    while :; do
      i=0
      while [ "$i" -lt "$missing" ]; do
        PGPASSWORD='#{password}' psql "#{tls} user=#{filler}" -tAc 'SELECT pg_sleep(60)' >/dev/null 2>>"$errors" &
        i=$((i + 1))
      done
      sleep 1
      taken=$(count)
      waited=$(($(date +%s) - start))
      [ "${taken:-0}" -lt "$unreserved" ] && [ "$waited" -lt 30 ] || break
      missing=$((unreserved - ${taken:-0}))
    done
    echo "taken: $taken of $unreserved after $waited s"
    if [ "${taken:-0}" -ge "$unreserved" ]; then
      echo "filler: $(PGCONNECT_TIMEOUT=5 PGPASSWORD='#{password}' psql "#{tls} user=#{filler}" -tAc 'SELECT 1' 2>&1)"
      echo "runtime: $(PGCONNECT_TIMEOUT=5 PGPASSWORD='#{runtime_password}' psql "#{tls} user=#{runtime}" -tAc 'SELECT 1' 2>&1)"
      status=0
    else
      sort "$errors" | uniq -c
      status=1
    fi
    psql -d apps -tAc "SELECT count(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE usename = '#{filler}'" >/dev/null
    wait
    rm -f "$errors"
    exit $status
    """

    assert {output, 0} = in_instance(script)
    assert output =~ ~r/^runtime: 1$/m
    assert output =~ ~r/^filler: .*pg_use_reserved_connections/m
  end

  # The managing role's password, which the operator wrote once in ehos-data (D-116).
  defp sessions_password! do
    kubectl!([
      "-n",
      @data,
      "get",
      "secret",
      "ehos-sessions-#{@instance}",
      "-o",
      "jsonpath={.data.password}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  # Runs `query` as the instance's superuser, over its local socket, as the cleanup does.
  defp superuser(query) do
    kubectl(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
  end

  # Runs `script` in the instance's container: it reaches the pod on stdin, so what it holds is in
  # no command's arguments.
  defp in_instance(script) do
    System.cmd(
      "sh",
      [
        "-c",
        ~s|printf '%s' "$SCRIPT" \| kubectl --context #{Cluster.context(cluster())} | <>
          "-n #{@data} exec -i #{@instance}-1 -c postgres -- sh -s"
      ],
      env: [{"SCRIPT", script}],
      stderr_to_stdout: true
    )
  end

  # D-55: the environment's egress to its data is its applications' pods', each to its own.
  test "an application's pods reach their instance, and another pod in the environment does not",
       %{a: a, env_namespace: ns, dir: dir} do
    target =
      kubectl!(["-n", @data, "get", "pod", "#{@instance}-1", "-o", "jsonpath={.status.podIP}"])
      |> last_line()

    assert probe(ns, target, 5432, dir, %{"ehos.empowered.house/application" => a.name},
             as: replicaset_controller()
           ) =~
             "reached"

    assert probe(ns, target, 5432, dir) =~ "blocked"
  end
end
