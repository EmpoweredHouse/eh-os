defmodule Ehos.Cluster.SessionsRoleTest do
  # D-171's confirmation, on the local cluster: the managing role ehos_sessions, which EHOS 0.24.0
  # to 0.28.0 made on each instance it bound a schema on, is disarmed on every instance, and dropped
  # where nothing it holds refuses it.
  #
  # CI upgrades a release that bound nothing, so no instance it made has the role. The test makes
  # an instance of its own that has it, from its bootstrap, as a 0.28.0 instance has it: signing
  # in, making roles, ending connections, holding two schemas kept from removed deployments with
  # grant option, and a session's role it made and granted on. Its statements run as the
  # instance's superuser, over the pod's local socket.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster
  alias Ehos.Operator.{Binding, Grants}

  @moduletag :tmp_dir
  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(12)

  @data "ehos-data"
  @password "a-password-0-24-0-gave-it"
  @dropped "ehos.empowered.house/sessions-role-dropped"
  @waits "ehos.empowered.house/sessions-role-waits"

  # Run once, when the instance is made: the role and what 0.24.0 to 0.28.0 granted it.
  @released [
    "CREATE ROLE ehos_sessions LOGIN CREATEROLE PASSWORD '#{@password}' CONNECTION LIMIT 3",
    "GRANT pg_signal_backend, pg_use_reserved_connections TO ehos_sessions",
    "CREATE ROLE ehos_kept_a_owner NOLOGIN",
    "CREATE ROLE ehos_kept_b_owner NOLOGIN",
    "CREATE SCHEMA ehos_kept_a AUTHORIZATION ehos_kept_a_owner",
    "CREATE SCHEMA ehos_kept_b AUTHORIZATION ehos_kept_b_owner",
    "SET ROLE ehos_kept_a_owner",
    "CREATE TABLE ehos_kept_a.entries (id bigserial PRIMARY KEY)",
    "GRANT USAGE ON SCHEMA ehos_kept_a TO ehos_sessions WITH GRANT OPTION",
    "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA ehos_kept_a TO ehos_sessions WITH GRANT OPTION",
    "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA ehos_kept_a TO ehos_sessions WITH GRANT OPTION",
    "ALTER DEFAULT PRIVILEGES FOR ROLE ehos_kept_a_owner IN SCHEMA ehos_kept_a GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO ehos_sessions WITH GRANT OPTION",
    "SET ROLE ehos_kept_b_owner",
    "CREATE TABLE ehos_kept_b.entries (id bigserial PRIMARY KEY)",
    "GRANT USAGE ON SCHEMA ehos_kept_b TO ehos_sessions WITH GRANT OPTION",
    "GRANT SELECT ON ALL TABLES IN SCHEMA ehos_kept_b TO ehos_sessions WITH GRANT OPTION",
    "ALTER DEFAULT PRIVILEGES FOR ROLE ehos_kept_b_owner IN SCHEMA ehos_kept_b GRANT SELECT ON TABLES TO ehos_sessions WITH GRANT OPTION",
    # A session's role a test left, made by the managing role and granted on by it.
    "SET ROLE ehos_sessions",
    "CREATE ROLE ehos_s_left NOLOGIN",
    "GRANT USAGE ON SCHEMA ehos_kept_a TO ehos_s_left",
    "GRANT SELECT ON ehos_kept_a.entries TO ehos_s_left",
    "RESET ROLE"
  ]

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-sessions-role-#{System.unique_integer([:positive])}")
    instance = "sessions-test-#{System.unique_integer([:positive])}"

    kubectl!(["-n", @data, "create", "-f", write!(released_instance(instance), dir)])

    on_exit(fn ->
      kubectl(["-n", @data, "delete", "cluster", instance, "--wait=false"])

      kubectl([
        "-n",
        @data,
        "delete",
        "database",
        Binding.database_name(instance),
        "--wait=false"
      ])

      kubectl(
        ["-n", @data, "delete", "databaserole", Binding.sessions_object_name(instance)] ++
          ["--wait=false"]
      )

      File.rm_rf!(dir)
    end)

    await("the instance #{instance} was not ready", 300, fn ->
      match?({"t\n", 0}, superuser(instance, "SELECT true"))
    end)

    %{instance: instance}
  end

  test "an instance 0.28.0 left the role on keeps it disarmed while a kept schema holds it, " <>
         "and drops it once the guide's statement ran",
       %{instance: instance} do
    # CloudNativePG applies the disarmed object: the role cannot sign in, make a role or end a
    # connection, and has no password.
    await("ehos_sessions on #{instance} was not disarmed", 240, fn ->
      role(instance) == "f|f|t|f"
    end)

    # Refused by the role itself: its password is gone, or it may not sign in; not by the network.
    assert {output, status} = sign_in(instance, "ehos_sessions", @password)
    assert status != 0, "ehos_sessions signed in:\n#{output}"
    assert output =~ ~r/password authentication failed|is not permitted to log in/
    assert creating_roles(instance) == []

    # Nothing is bound to its schemas, so nothing waits for a grants Job: the operator deletes the
    # object, and CloudNativePG cannot drop the role, which the kept schemas' grants hold.
    await("the drop of ehos_sessions on #{instance} was not refused", 180, fn ->
      deleting?(instance) and
        (annotation(instance, @waits) || "") =~ "CloudNativePG to drop ehos_sessions, which says:"
    end)

    assert role(instance) == "f|f|t|f"

    # The grants Job's revocation, run as the first kept schema's owner, takes back what the role
    # holds there, with what it granted on to the session's role it made.
    revocation =
      Grants.statements("ehos_kept_a", "ehos_kept_a_owner", "ehos_kept_a_app")
      |> Enum.filter(&String.starts_with?(&1, "DO $$"))

    assert [_one] = revocation

    assert {_output, 0} =
             superuser(instance, "SET ROLE ehos_kept_a_owner; #{hd(revocation)}; RESET ROLE")

    assert query(
             instance,
             "SELECT has_schema_privilege('ehos_sessions', 'ehos_kept_a', 'USAGE') OR " <>
               "has_table_privilege('ehos_sessions', 'ehos_kept_a.entries', 'SELECT') OR " <>
               "has_table_privilege('ehos_s_left', 'ehos_kept_a.entries', 'SELECT')"
           ) == "f"

    # The second needs the statement the guide gives the installation administrator.
    assert deleting?(instance)
    assert {_output, 0} = superuser(instance, "DROP OWNED BY ehos_sessions")

    await("ehos_sessions on #{instance} was not dropped", 180, fn ->
      role(instance) == "" and not object?(instance)
    end)

    await("#{instance} was not marked", 90, fn ->
      annotation(instance, @dropped) == uid(instance) and annotation(instance, @waits) == ""
    end)
  end

  # Every instance the chart made, one with no binding among them: CI upgrades a release that made
  # none, so each is marked once the operator found no role there, or dropped it.
  test "no instance the chart made has ehos_sessions, and no role there but the superuser makes roles",
       %{instance: instance} do
    instances =
      kubectl_stdout!(["-n", @data, "get", "cluster", "-o", "jsonpath={.items[*].metadata.name}"])
      |> String.split()
      |> Enum.reject(&(&1 == instance or String.starts_with?(&1, "sessions-test-")))

    assert "shared" in instances

    for name <- instances do
      await("ehos_sessions on #{name} was not dropped", 180, fn ->
        annotation(name, @dropped) == uid(name) and role(name) == "" and not object?(name)
      end)

      assert creating_roles(name) == []
    end
  end

  # The chart's instance, with what 0.24.0 to 0.28.0 left on it run as it is made: its own
  # name, one pod, and CloudNativePG's own server certificate, since nothing connects from outside.
  defp released_instance(instance) do
    shared =
      kubectl_stdout!(["-n", @data, "get", "cluster", "shared", "-o", "json"]) |> Jason.decode!()

    spec =
      shared["spec"]
      |> Map.take(
        ~w(imageName priorityClassName enableSuperuserAccess podSelectorRefs bootstrap postgresql resources)
      )
      |> Map.merge(%{"instances" => 1, "storage" => %{"size" => "1Gi"}})
      |> update_in(["bootstrap", "initdb", "postInitApplicationSQL"], &((&1 || []) ++ @released))

    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Cluster",
      "metadata" => %{"name" => instance, "namespace" => @data},
      "spec" => spec
    }
  end

  # Can it sign in, make roles; has it no password; may it end connections: psql's `t` or `f`
  # each, separated by `|`, or "" when the role is not there.
  defp role(instance) do
    query(
      instance,
      "SELECT rolcanlogin, rolcreaterole, rolpassword IS NULL, " <>
        "pg_has_role(oid, 'pg_signal_backend', 'MEMBER') FROM pg_authid WHERE rolname = 'ehos_sessions'"
    )
  end

  defp creating_roles(instance) do
    instance
    |> query("SELECT string_agg(rolname, ' ') FROM pg_roles WHERE rolcreaterole AND NOT rolsuper")
    |> String.split()
  end

  defp query(instance, sql) do
    case superuser(instance, sql) do
      {output, 0} -> String.trim(output)
      {output, _status} -> flunk("#{sql} failed on #{instance}:\n#{output}")
    end
  end

  defp superuser(instance, sql) do
    kubectl(
      ["-n", @data, "exec", "#{instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-F", "|", "-tAc", sql]
    )
  end

  # Over TLS from the pod itself, which pg_hba admits for every role but apps_owner; the
  # password reaches psql in its environment, never in a command's arguments.
  defp sign_in(instance, role, password) do
    System.cmd(
      "sh",
      [
        "-c",
        ~s|printf '%s' "$SCRIPT" \| kubectl --context #{Cluster.context(cluster())} | <>
          "-n #{@data} exec -i #{instance}-1 -c postgres -- sh -s"
      ],
      env: [
        {"SCRIPT",
         "PGPASSWORD='#{password}' psql 'host=127.0.0.1 dbname=apps user=#{role} sslmode=require' -tAc 'SELECT 1'"}
      ],
      stderr_to_stdout: true
    )
  end

  defp object?(instance) do
    kubectl_stdout!(
      ["-n", @data, "get", "databaserole", Binding.sessions_object_name(instance)] ++
        ["--ignore-not-found", "-o", "name"]
    ) != ""
  end

  defp deleting?(instance) do
    kubectl_stdout!(
      ["-n", @data, "get", "databaserole", Binding.sessions_object_name(instance)] ++
        ["--ignore-not-found", "-o", "jsonpath={.metadata.deletionTimestamp}"]
    ) != ""
  end

  defp annotation(instance, key) do
    # A jsonpath names an annotation with its dots escaped.
    escaped = String.replace(key, ".", "\\.")

    case kubectl_stdout(
           ["-n", @data, "get", "database", Binding.database_name(instance)] ++
             ["-o", "jsonpath={.metadata.annotations.#{escaped}}"]
         ) do
      {value, _stderr, 0} -> value
      _missing -> nil
    end
  end

  defp uid(instance),
    do:
      kubectl_stdout!(["-n", @data, "get", "cluster", instance, "-o", "jsonpath={.metadata.uid}"])
end
