defmodule Ehos.Cluster.SessionRoleTest do
  # D-171's Confirmation for a session's role, on the local cluster: the operator makes it from an
  # EhosSession on the instance its deployment's binding names, a member of one group of the
  # schema, holding exactly the verifier the session carries; at its end the role signs in no more
  # and a statement over a connection opened before has no privilege; then it is dropped. The
  # kind's schema and the admission policy hold the session and its role to their shapes, and
  # what the governance plane may write in a session.
  #
  # The EhosSessions are written with the cluster's own access, as the governance plane writes
  # them (test/cluster/data_session_test.exs writes them through EHOS's API). Each session's role signs in from a client pod in ehos-data, outside the instance's
  # pod, over TLS, through the instance's read-write Service; its password reaches the pod on
  # stdin, never in a command's arguments. Lines that start `[session-3c]` are measurements for
  # the step's issue (#1590). What the module makes is Ehos.ClusterSessionRoles's; sessions written
  # at once, under load, are in session_role_load_test.exs.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterSessionRoles

  @moduletag :tmp_dir
  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(20)

  @data Ehos.ClusterSessionRoles.data_namespace()
  @instance Ehos.ClusterSessionRoles.instance()
  @writes "ehos-operator-writes"
  # Every connection the test opens carries it, so the clean-up ends what a failure left.
  @application Ehos.ClusterSessionRoles.connection_name()

  # One statement as a role, from stdin: its name, its password and the statement, one line each.
  @psql_script """
  read -r user
  read -r PGPASSWORD
  read -r query
  export PGPASSWORD
  PGCONNECT_TIMEOUT=5 exec psql -X -w \
    "host=#{@instance}-rw user=$user dbname=apps sslmode=require application_name=#{@application}" \
    -v ON_ERROR_STOP=1 -tAc "$query"
  """

  # A psql of a role's in the client pod, through the instance's -rw Service, that runs in the
  # pod's background and reads its statements from a FIFO, which a `sleep` holds open so psql never
  # reads its end. Each statement is one short `kubectl exec` that writes it to the FIFO and waits
  # for its answer in psql's output file.
  @start_connection_script ~S"""
  read -r PGPASSWORD
  read -r dir
  read -r conninfo
  export PGPASSWORD
  mkdir -p "$dir"
  mkfifo "$dir/in"
  : > "$dir/out"
  setsid sleep infinity 3<>"$dir/in" </dev/null >/dev/null 2>&1 &
  echo $! > "$dir/holder"
  (
    PGCONNECT_TIMEOUT=5 setsid stdbuf -oL -eL psql -X -w -t -A "$conninfo" \
      < "$dir/in" > "$dir/out" 2>&1 &
    echo $! > "$dir/pid"
    wait $!
    echo $? > "$dir/exit"
  ) </dev/null >/dev/null 2>&1 &
  """

  # Writes one statement, from stdin's second line, to the connection in the first line's
  # directory, and prints its answer: what psql wrote after it until a marker psql echoes. Exit 3
  # when psql ended first, 4 after 30 s.
  @statement_script ~S"""
  read -r dir
  read -r sql
  marker="__session_$RANDOM$RANDOM__"
  start=$(( $(wc -c < "$dir/out") + 1 ))
  printf '%s;\n%s\n' "$sql" "\\echo $marker" > "$dir/in"
  for _ in $(seq 1 600); do
    if tail -c +"$start" "$dir/out" | grep -q "^$marker\$"; then
      tail -c +"$start" "$dir/out" | sed "/^$marker\$/,\$d"
      exit 0
    fi
    if [ -e "$dir/exit" ] || [ ! -d "$dir" ]; then
      tail -c +"$start" "$dir/out"
      exit 3
    fi
    sleep 0.05
  done
  tail -c +"$start" "$dir/out"
  exit 4
  """

  setup_all do
    context = set_up!()
    schema = context.schema
    context = Map.put(context, :table, "#{schema}.entries")

    owner = {"#{schema}_owner", password!(context.env_namespace, schema, "owner")}

    {output, status} =
      await_sql(
        context,
        owner,
        "CREATE TABLE #{context.table} (id bigserial PRIMARY KEY, amount int); " <>
          "INSERT INTO #{context.table} (amount) VALUES (1)",
        60
      )

    assert status == 0, "the owner's first migration failed: #{output}"

    Map.put(context, :owner, owner)
  end

  test "a session's role signs in from its object, reads at its level, and its end takes both",
       context do
    session = session(context, "read", in_seconds(1800))
    created_at = os_now()
    create!([session.object], context.dir)

    await("#{session.role} was not applied", 120, fn ->
      condition(session.name, "RoleApplied") == "True"
    end)

    {output, status} = await_sql(context, session.login, "SELECT current_user", 60)
    assert status == 0, "#{session.role} did not sign in: #{output}"

    report(
      "one",
      "#{session.role}: applied and signed in #{os_now() - created_at} ms after its create"
    )

    # D-171: the role holds exactly the verifier the session carries, never a password.
    assert superuser!(
             "SELECT rolpassword FROM pg_authid WHERE rolname = #{sql_literal(session.role)}"
           ) == session.verifier

    assert superuser!(
             "SELECT string_agg(g.rolname, ',') FROM pg_auth_members m " <>
               "JOIN pg_roles g ON g.oid = m.roleid JOIN pg_roles r ON r.oid = m.member " <>
               "WHERE r.rolname = #{sql_literal(session.role)}"
           ) == "#{context.schema}_read"

    assert superuser!(
             "SELECT rolconnlimit || ' ' || rolcanlogin || ' ' || (rolvaliduntil IS NOT NULL) " <>
               "FROM pg_roles WHERE rolname = #{sql_literal(session.role)}"
           ) == "3 true true"

    # Another test's writer adds rows to the same table, so the reader sees what the owner sees.
    rows = superuser!("SELECT count(*) FROM #{context.table}")
    assert {output, 0} = sql(context, session.login, "SELECT count(*) FROM #{context.table}")
    assert last_line(output) == rows

    assert {output, status} =
             sql(context, session.login, "INSERT INTO #{context.table} (amount) VALUES (2)")

    assert status != 0 and output =~ "permission denied", "a reader's INSERT: #{output}"

    {:ok, held} = connect(context, session.login)
    assert q(held, "SELECT count(*) FROM #{context.table}") == "ok: #{rows}"

    # #1594: the operator recorded the Secret's version before it wrote the role, and
    # CloudNativePG first applied that one.
    written = status_field(session.name, "writtenSecretResourceVersion")
    assert written != "", "the operator recorded no version of #{session.role}'s Secret"
    assert written == status_field(session.name, "secretResourceVersion")

    # #1595: an end moved earlier, still ahead, reaches the role while it lives, which still signs
    # in until it.
    earlier = DateTime.utc_now() |> DateTime.add(1200) |> DateTime.truncate(:second)
    end_session(session.name, earlier)

    await("#{session.role}'s earlier end was not applied", 120, fn ->
      superuser!(
        "SELECT rolvaliduntil = #{sql_literal(DateTime.to_iso8601(earlier))}::timestamptz " <>
          "FROM pg_roles WHERE rolname = #{sql_literal(session.role)}"
      ) == "t"
    end)

    assert condition(session.name, "RoleApplied") == "True"
    assert {_output, 0} = sql(context, session.login, "SELECT 1")

    ended_at = os_now()
    end_session(session.name, DateTime.utc_now())

    await("#{session.role}'s end was not applied", 120, fn ->
      condition(session.name, "Ended") == "True"
    end)

    report("one", "#{session.role}: its end applied #{os_now() - ended_at} ms after it was asked")

    # A new sign-in is refused, and a new statement over the connection still open has no
    # privilege through the group (D-171). The keeper ends the connection itself within its
    # interval (test/cluster/keeper_test.exs), which may come first.
    assert {output, status} = sql(context, session.login, "SELECT 1")
    assert status != 0, "#{session.role} signed in after its end: #{output}"

    answer = q(held, "SELECT count(*) FROM #{context.table}")
    report("one", "a statement over a connection opened before the end: #{answer}")

    assert answer =~ ~r/permission denied|terminating connection|psql ended/,
           "the held connection read after its end: #{answer}"

    await("#{session.role} was not dropped", 120, fn ->
      condition(session.name, "RoleDropped") == "True"
    end)

    assert superuser!(
             "SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(session.role)}"
           ) ==
             "0"

    answer = q(held, "SELECT count(*) FROM #{context.table}")
    report("one", "a statement over a connection whose role was dropped: #{answer}")
    refute answer =~ ~r/^ok:/, "the held connection read after its role was dropped: #{answer}"

    assert {_output, 1} =
             kubectl(["-n", @data, "get", "secret", "ehos-role-#{session.name}"])

    # The session's object goes once the operator lets go of it.
    kubectl!(["-n", namespace(), "delete", "ehossession", session.name, "--wait=false"])

    await("#{session.name} was not let go", 60, fn ->
      match?({_output, 1}, kubectl(["-n", namespace(), "get", "ehossession", session.name]))
    end)
  end

  test "a session deleted before its end has its role ended and dropped first", context do
    session = session(context, "write", in_seconds(1800))
    create!([session.object], context.dir)

    await("#{session.role} was not applied", 120, fn ->
      condition(session.name, "RoleApplied") == "True"
    end)

    {output, status} =
      await_sql(context, session.login, "INSERT INTO #{context.table} (amount) VALUES (3)", 60)

    assert status == 0, "a writer's INSERT: #{output}"

    kubectl!(["-n", namespace(), "delete", "ehossession", session.name, "--wait=false"])

    await("#{session.name} was not let go", 120, fn ->
      match?({_output, 1}, kubectl(["-n", namespace(), "get", "ehossession", session.name]))
    end)

    assert {_output, status} = sql(context, session.login, "SELECT 1")
    assert status != 0

    await("#{session.role} was not dropped", 60, fn ->
      superuser!("SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(session.role)}") ==
        "0"
    end)
  end

  test "an EhosSession is refused a value that is not a verifier, and any change but an earlier end",
       context do
    session = session(context, "read", in_seconds(1800))
    verifier = session.verifier
    key = verifier |> String.split(":") |> List.last()
    unpadded = String.replace(verifier, "=", "")

    for {why, value} <- [
          line_end: verifier <> "\n",
          unpadded: unpadded,
          a_password: "a password",
          md5: "md5" <> String.duplicate("a", 32),
          too_few_iterations: String.replace(verifier, "$4096:", "$1000:"),
          one_key: String.replace(verifier, ":" <> key, "")
        ] do
      object = put_in(session.object, ["spec", "verifier"], value)
      {refused, status} = dry_run_create(object, context.dir)

      assert status != 0, "an EhosSession with #{why} was admitted"
      assert refused =~ "spec.verifier", "#{why}: #{refused}"
    end

    other = put_in(session.object, ["metadata", "name"], "ehos-s-" <> random(20))
    {refused, status} = dry_run_create(other, context.dir)
    assert status != 0 and refused =~ "named after its role", refused

    # A session that is never applied: its deployment does not exist, so the operator writes no
    # role for it.
    unbound = session(context, "read", in_seconds(1800), application: "nothing#{context.suffix}")
    create!([unbound.object], context.dir)

    for {why, patch} <- [
          verifier: %{
            "spec" => %{"verifier" => session(context, "read", in_seconds(60)).verifier}
          },
          level: %{"spec" => %{"level" => "write"}},
          role: %{"spec" => %{"role" => "ehos_s_" <> random(20)}},
          later_end: %{"spec" => %{"end" => iso(in_seconds(3600))}}
        ] do
      assert {output, status} =
               kubectl([
                 "-n",
                 namespace(),
                 "patch",
                 "ehossession",
                 unbound.name,
                 "--type=merge",
                 "-p",
                 Jason.encode!(patch),
                 "--dry-run=server"
               ])

      assert status != 0, "a change of the session's #{why} was admitted: #{output}"
    end

    assert {_output, 0} =
             kubectl([
               "-n",
               namespace(),
               "patch",
               "ehossession",
               unbound.name,
               "--type=merge",
               "-p",
               Jason.encode!(%{"spec" => %{"end" => iso(in_seconds(600))}}),
               "--dry-run=server"
             ])

    await("#{unbound.name} was not refused", 60, fn ->
      condition_reason(unbound.name, "Ended") == "NoDeployment"
    end)
  end

  # D-171: the governance plane creates a session, moves its end and deletes it (#1606), and the
  # admission policy holds what it writes: an end within the installation's ceiling, and no
  # finalizer, label or annotation of its own. It never updates one whole.
  test "the governance plane writes an EhosSession only within the ceiling, with nothing of the operator's",
       context do
    governance = service_account("governance")

    for verb <- ["create", "patch", "delete"],
        do: assert(can_i?(governance, verb, "ehossessions", namespace()), verb)

    refute can_i?(governance, "update", "ehossessions", namespace())
    refute can_i?(governance, "patch", "ehossessions", namespace(), subresource: "status")

    bare = fn session -> update_in(session.object, ["metadata"], &Map.delete(&1, "labels")) end

    assert create_as(
             governance,
             namespace(),
             bare.(session(context, "read", in_seconds(600))),
             context.dir
           ) ==
             :allowed

    past_ceiling = bare.(session(context, "read", in_seconds(9 * 3600)))
    labelled = session(context, "read", in_seconds(600)).object

    finalized =
      put_in(bare.(session(context, "read", in_seconds(600))), ["metadata", "finalizers"], [
        "ehos.empowered.house/session"
      ])

    for {why, object} <- [past_ceiling: past_ceiling, labelled: labelled, finalized: finalized] do
      assert create_as(governance, namespace(), object, context.dir) ==
               {:denied, "ehos-governance-sessions"},
             "#{why} was admitted"
    end
  end

  # D-171: what the operator may write for a session's role. The objects name an instance that does
  # not exist and are dry runs, or made for the test, so CloudNativePG touches no real role.
  test "the operator writes a session's role only in its shape, and changes it only to its end",
       context do
    operator = service_account("operator")
    instance = "cluster-test-#{context.suffix}"
    schema = "ehos_billing_production"
    role = session_role("ehos_s_" <> random(20), schema, instance)

    assert create_as(operator, @data, role, context.dir) == :allowed

    for {why, answer} <-
          [
            two_groups: put_spec(role, "inRoles", ["#{schema}_read", "#{schema}_write"]),
            another_schemas_group: put_spec(role, "inRoles", ["ehos_x_production_read"]),
            an_application_role: put_spec(role, "inRoles", ["#{schema}_app"]),
            reserved:
              put_spec(role, "inRoles", ["#{schema}_read", "pg_use_reserved_connections"]),
            signal: put_spec(role, "inRoles", ["pg_signal_backend"]),
            createrole: put_spec(role, "createrole", true),
            superuser: put_spec(role, "superuser", true),
            no_valid_until: update_in(role["spec"], &Map.delete(&1, "validUntil")),
            past_the_ceiling: put_spec(role, "validUntil", iso(in_seconds(8 * 3600 + 600))),
            kept_when_its_object_goes: put_spec(role, "databaseRoleReclaimPolicy", "retain"),
            more_connections: put_spec(role, "connectionLimit", 4),
            another_password: put_spec(role, "passwordSecret", %{"name" => "ehos-role-x"}),
            certificate_block: put_spec(role, "clientCertificate", %{"enabled" => false}),
            no_login: put_spec(role, "login", false),
            short_name: session_role("ehos_s_short", schema, instance),
            another_object: put_in(role, ["metadata", "name"], "ehos-s-" <> random(20)),
            another_session_label:
              put_in(role, ["metadata", "labels", "ehos.empowered.house/session"], "other"),
            # Its deletion is admitted only once ended, which the reclaim label would bypass.
            reclaim_label:
              put_in(role, ["metadata", "labels", "ehos.empowered.house/reclaim"], "delete"),
            no_schema_label:
              update_in(
                role,
                ["metadata", "labels"],
                &Map.delete(&1, "ehos.empowered.house/schema")
              )
          ]
          |> each_created_as(operator, context.dir) do
      assert {:denied, @writes} == answer, "a session's role with #{why} was admitted"
    end

    # A live one, the operator's own for a session: only its end is admitted, and it is deleted
    # only ended. A role with no session would be ended by the operator at once.
    session = session(context, "read", in_seconds(1800))
    create!([session.object], context.dir)
    live = %{"metadata" => %{"name" => session.name}}

    await("#{session.role}'s object was not written", 60, fn ->
      match?({_output, 0}, kubectl(["-n", @data, "get", "databaserole", session.name]))
    end)

    assert {:denied, @writes} = delete_as(operator, live)

    # #1595: an earlier end alone, as the session's end moves earlier while it lives.
    assert patch_as(operator, live, %{"spec" => %{"validUntil" => iso(in_seconds(600))}}) ==
             :allowed

    for {why, patch} <- [
          later: %{"spec" => %{"validUntil" => iso(in_seconds(7200))}},
          earlier_with_another_group: %{
            "spec" => %{
              "validUntil" => iso(in_seconds(600)),
              "inRoles" => ["#{context.schema}_write"]
            }
          },
          earlier_without_inheriting: %{
            "spec" => %{"validUntil" => iso(in_seconds(600)), "inherit" => false}
          },
          another_group: %{"spec" => %{"inRoles" => ["#{context.schema}_write"]}},
          ended_with_a_group: %{"spec" => %{"login" => false}},
          signing_in_without_a_group: %{"spec" => %{"inRoles" => []}},
          a_label: %{"metadata" => %{"labels" => %{"ehos.empowered.house/schema" => "ehos_x_y"}}}
        ] do
      assert {:denied, @writes} == patch_as(operator, live, patch), "#{why} was admitted"
    end

    ending = %{
      "spec" => %{"login" => false, "inRoles" => [], "validUntil" => iso(DateTime.utc_now())}
    }

    assert patch_as(operator, live, ending) == :allowed

    # Its session deleted, the operator ends the role, as admission admits, then deletes it.
    kubectl!(["-n", namespace(), "delete", "ehossession", session.name, "--wait=false"])

    await("#{session.name} was not let go", 120, fn ->
      match?({_output, 1}, kubectl(["-n", namespace(), "get", "ehossession", session.name]))
    end)
  end

  ## What the test makes

  defp session_role(role, schema, instance) do
    name = String.replace(role, "_", "-")

    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => name,
        "namespace" => @data,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/session" => name,
          "ehos.empowered.house/schema" => schema
        }
      },
      "spec" => %{
        "cluster" => %{"name" => instance},
        "name" => role,
        "login" => true,
        "connectionLimit" => 3,
        "validUntil" => iso(in_seconds(3600)),
        "inRoles" => ["#{schema}_read"],
        "databaseRoleReclaimPolicy" => "delete",
        "passwordSecret" => %{"name" => "ehos-role-" <> name}
      }
    }
  end

  defp put_spec(role, key, value), do: put_in(role, ["spec", key], value)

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

  # Created with the cluster's own access, as step 4's governance plane will, but not made.
  defp dry_run_create(manifest, dir),
    do: kubectl(["-n", namespace(), "create", "--dry-run=server", "-f", write!(manifest, dir)])

  ## Reading what the operator says

  defp condition(name, type), do: condition_field(name, type, "status")

  defp status_field(name, field) do
    {output, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehossession",
        name,
        "-o",
        "jsonpath={.status.#{field}}"
      ])

    last_line(output)
  end

  defp condition_reason(name, type), do: condition_field(name, type, "reason")

  defp condition_field(name, type, field) do
    {output, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehossession",
        name,
        "-o",
        ~s|jsonpath={.status.conditions[?(@.type=="#{type}")].#{field}}|
      ])

    last_line(output)
  end

  defp end_session(name, at) do
    kubectl!([
      "-n",
      namespace(),
      "patch",
      "ehossession",
      name,
      "--type=merge",
      "-p",
      Jason.encode!(%{"spec" => %{"end" => iso(at)}})
    ])
  end

  ## psql in the client pod, and the instance's superuser

  defp sql(context, {name, password}, query),
    do: in_pod(context.client, @psql_script, Enum.join([name, password, query], "\n") <> "\n")

  defp await_sql(context, login, query, seconds) do
    deadline = os_now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> sql(context, login, query) end)
    |> Enum.find(fn {_output, status} ->
      status == 0 or os_now() > deadline or (Process.sleep(500) && false)
    end)
  end

  defp connect(context, {name, password}) do
    conn = %{
      pod: context.client,
      dir: "/tmp/session-connections/#{System.unique_integer([:positive])}"
    }

    conninfo =
      "host=#{@instance}-rw user=#{name} dbname=apps sslmode=require " <>
        "application_name=#{@application}"

    {output, status} =
      in_pod(
        conn.pod,
        @start_connection_script,
        Enum.join([password, conn.dir, conninfo], "\n") <> "\n"
      )

    on_exit(fn -> disconnect(conn) end)

    case {status, q(conn, "SELECT 'ready'")} do
      {0, "ok: ready"} -> {:ok, conn}
      {_status, answer} -> {:error, "#{answer} #{output}"}
    end
  end

  defp disconnect(%{pod: pod, dir: dir}) do
    in_pod(
      pod,
      ~s|read -r dir; kill "$(cat "$dir/pid")" "$(cat "$dir/holder")" 2>/dev/null; rm -rf "$dir"|,
      dir <> "\n"
    )

    :ok
  end

  # Runs `statement` over the held connection, and answers `ok: <rows, / between lines>`, the
  # error PostgreSQL gave, or how psql ended.
  defp q(%{pod: pod, dir: dir}, statement) do
    {output, status} = in_pod(pod, @statement_script, "#{dir}\n#{statement}\n", 60)
    lines = String.split(output, "\n", trim: true)

    case {status, Enum.find_value(lines, &Regex.run(~r/(ERROR|FATAL):.*/, &1))} do
      {0, nil} -> "ok: " <> Enum.join(lines, " / ")
      {0, [error | _groups]} -> error
      {3, _error} -> "psql ended: " <> Enum.join(lines, " / ")
      {other, _error} -> "exit #{other}: " <> Enum.join(lines, " / ")
    end
  end

  defp superuser!(query) do
    kubectl_stdout!(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  # Each asked in one kubectl, as create_each_as/4 does (#978).
  defp each_created_as(cases, user, dir) do
    {whys, manifests} = Enum.unzip(cases)
    Enum.zip(whys, create_each_as(user, @data, manifests, dir))
  end

  defp patch_as(user, %{"metadata" => %{"name" => name}}, patch),
    do:
      as(user, [
        "-n",
        @data,
        "patch",
        "databaserole",
        name,
        "--type=merge",
        "-p",
        Jason.encode!(patch),
        "--dry-run=server"
      ])

  defp delete_as(user, %{"metadata" => %{"name" => name}}),
    do: as(user, ["-n", @data, "delete", "databaserole", name, "--dry-run=server"])
end
