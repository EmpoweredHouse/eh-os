defmodule Ehos.Cluster.BindingConnectionsTest do
  # D-149, on the local cluster: a role that is not an application's, as a session's is not,
  # cannot take the connections the shared instance keeps for the applications; with every other
  # slot taken, an application's runtime role still signs in. The application is bound as in
  # binding_test.exs, written as the governance plane writes it and provisioned by the operator.
  #
  # Not async: it fills every unreserved connection of `shared` for up to a minute, and a test
  # that signed in there meanwhile as a role that is not an application's would be refused.
  # ExUnit runs every async module before the first that is not.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-149"
  @moduletag timeout: :timer.minutes(8)

  @data "ehos-data"
  @instance "shared"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-binding-conn-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])
    environment = "cluster-test-bindc-#{suffix}"
    ns = "ehos-env-#{environment}"
    app = "tc#{suffix}"
    schema = "ehos_#{app}_#{String.replace(environment, "-", "_")}"
    deployment = "#{app}-#{environment}"

    # Registered before anything is made, so a setup that fails part way leaves nothing behind;
    # each step is one that what it removes need not exist for.
    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", deployment, "--ignore-not-found"])

      kubectl([
        "-n",
        namespace(),
        "delete",
        "ehosenvironment",
        environment,
        "--wait=false",
        "--ignore-not-found"
      ])

      drop_binding_data(schema)
      File.rm_rf!(dir)
    end)

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    deploy!(app, deployment, environment, schema, dir)

    await("#{app} was not provisioned", 240, fn ->
      data_ready(deployment) == "Provisioned"
    end)

    %{runtime: {"#{schema}_app", password!(ns, schema, "app")}}
  end

  # The test's own role fills the unreserved slots, as the instance's superuser makes it, for a
  # moment.
  test "with the unreserved connections full, an application still connects", %{
    runtime: {runtime, runtime_password}
  } do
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
    # October 2026, so the 57 of the chart's defaults take about 210, and the 117 the local
    # cluster leaves (`mix ehos.cluster`, #1158) about 430, within its 1 Gi. The count is of client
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

  defp deploy!(app, deployment, environment, schema, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => deployment},
      "spec" => %{
        "application" => app,
        "environment" => environment,
        "image" => "ghcr.io/empoweredhouse/#{app}@sha256:" <> String.duplicate("a", 64),
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "data" => %{"resource" => @instance, "schema" => schema}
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

  defp data_ready(deployment) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      deployment,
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
end
