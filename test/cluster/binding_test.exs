defmodule Ehos.Cluster.BindingTest do
  # D-54's confirmation, on the local cluster: two applications bound in one environment to the
  # shared instance each get a schema and two roles, and neither reaches the other's data (P-3).
  # The deployments are written as the governance plane writes them, and the operator provisions
  # them. Each role logs in from inside the instance's pod, over TLS, with its own password, which
  # reaches psql on stdin, never in a command's arguments.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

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
      for app <- apps, do: drop_data(app)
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

  # D-55: the environment's egress to its data is its applications' pods', each to its own.
  test "an application's pods reach their instance, and another pod in the environment does not",
       %{a: a, env_namespace: ns, dir: dir} do
    target =
      kubectl!(["-n", @data, "get", "pod", "#{@instance}-1", "-o", "jsonpath={.status.podIP}"])
      |> last_line()

    assert probe(ns, target, 5432, dir, %{"ehos.empowered.house/application" => a.name}) =~
             "reached"

    assert probe(ns, target, 5432, dir) =~ "blocked"
  end

  # Superuser cleanup of what the operator keeps on purpose (D-54): roles and schemas outlive
  # their deployment.
  defp drop_data(app) do
    for sql <- [
          "DROP SCHEMA IF EXISTS #{app.schema} CASCADE",
          "DROP ROLE IF EXISTS #{app.schema}_app",
          "DROP ROLE IF EXISTS #{app.schema}_owner"
        ] do
      kubectl([
        "-n",
        @data,
        "exec",
        "#{@instance}-1",
        "-c",
        "postgres",
        "--",
        "psql",
        "-d",
        "apps",
        "-c",
        sql
      ])
    end

    # And its entry among apps's schemas, which CloudNativePG would keep failing on without the
    # role, holding the Database's status back.
    with {output, 0} <-
           kubectl(["-n", @data, "get", "database", "#{@instance}-apps", "-o", "json"]),
         {start, _length} <- :binary.match(output, "{") do
      database = output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
      schemas = Enum.reject(database["spec"]["schemas"] || [], &(&1["name"] == app.schema))

      kubectl([
        "-n",
        @data,
        "patch",
        "database",
        "#{@instance}-apps",
        "--type=merge",
        "-p",
        Jason.encode!(%{"spec" => %{"schemas" => schemas}})
      ])
    end

    dashed = String.replace(app.schema, "_", "-")

    kubectl([
      "-n",
      @data,
      "delete",
      "databaserole",
      "#{dashed}-owner",
      "#{dashed}-app",
      "--wait=false"
    ])

    kubectl([
      "-n",
      @data,
      "delete",
      "secret",
      "ehos-role-#{dashed}-owner",
      "ehos-role-#{dashed}-app"
    ])
  end
end
