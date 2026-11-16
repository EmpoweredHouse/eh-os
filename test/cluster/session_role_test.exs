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
  # the step's issue (#1590).
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(20)

  @data "ehos-data"
  @instance "shared"
  @writes "ehos-operator-writes"
  @label "ehos.empowered.house/session-test"
  @client_label "ehos.empowered.house/session-test-client"
  # Every connection the test opens carries it, so the clean-up ends what a failure left.
  @application "session3c"
  @at_once 50

  # Signs in once per line of stdin after the first two (`<host>` and `<seconds>`), each line
  # `<role> <password>`, all at once, each until it succeeds or the seconds pass, and prints per
  # role `ok <role> <epoch ms> <attempts>` or `timeout <role> <epoch ms> <attempts> <last error>`.
  @sign_in_script """
  read -r host
  read -r seconds
  deadline=$(( $(date +%s) + seconds ))
  while read -r name password; do
    [ -z "$name" ] && continue
    (
      n=0
      while :; do
        n=$((n + 1))
        if err=$(PGPASSWORD="$password" PGCONNECT_TIMEOUT=5 psql -X -w \
            "host=$host user=$name dbname=apps sslmode=require application_name=#{@application}" \
            -tAc 'SELECT 1' 2>&1 >/dev/null </dev/null); then
          echo "ok $name $(date +%s%3N) $n"
          break
        fi
        if [ "$(date +%s)" -gt "$deadline" ]; then
          echo "timeout $name $(date +%s%3N) $n $(echo "$err" | tr '\\n' ' ')"
          break
        fi
        if [ "$n" -lt 20 ]; then sleep 0.1; else sleep 0.5; fi
      done
    ) </dev/null &
  done
  wait
  """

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
    dir = Path.join(System.tmp_dir!(), "ehos-session-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    environment = "cluster-test-session-#{suffix}"
    application = "ts#{suffix}"
    schema = "ehos_#{application}_#{String.replace(environment, "-", "_")}"
    ns = "ehos-env-#{environment}"
    client = "session-client-#{suffix}"

    image =
      kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    context = %{
      suffix: suffix,
      environment: environment,
      application: application,
      schema: schema,
      table: "#{schema}.entries",
      client: client,
      image: image,
      dir: dir
    }

    on_exit(fn -> clean_up(context, ns) end)

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    deploy!(context)
    create!(network_policies(context) ++ [client_pod(context)], dir)

    await("#{application} was not provisioned", 240, fn ->
      data_ready(context) == "Provisioned"
    end)

    available!(context)

    # Each statement runs from the client pod.
    await("the client pod did not start", 180, fn -> pod_phase(client) == "Running" end)
    # kube-router programs a new pod's rules a moment after it starts (G-23).
    Process.sleep(5_000)

    owner = {"#{schema}_owner", password!(ns, schema, "owner")}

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

    for {why, patch} <- [
          later: %{"spec" => %{"validUntil" => iso(in_seconds(7200))}},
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

  # D-171's bound: a session opens within 2 seconds. The time from each EhosSession to its role's
  # first sign-in, for sessions written at once, is recorded on #1590; the user decides the bound
  # with these numbers, so the test fails only when a session never signs in.
  test "sessions written at once each sign in, and how long each took is recorded", context do
    sessions = for n <- 1..@at_once, do: session(context, level(n), in_seconds(1800))

    started = os_now()
    create!(Enum.map(sessions, & &1.object), context.dir)
    signed = sign_in_batch(context, sessions, 90)

    times =
      for session <- sessions, %{ok?: true, at: at} <- [signed[session.role]], do: at - started

    refused_slot =
      Enum.count(signed, fn {_name, result} -> result.error =~ "remaining connection slots" end)

    report(
      "at once",
      "#{@at_once} EhosSessions to the first sign-in, ms: #{summary(times)}; past 2 s: " <>
        "#{Enum.count(times, &(&1 > 2_000))}; never signed in: #{@at_once - length(times)}; " <>
        "refused a connection slot: #{refused_slot}"
    )

    touched =
      kubectl!([
        "-n",
        @data,
        "get",
        "databaserole",
        "-l",
        "ehos.empowered.house/schema=#{context.schema}",
        "-o",
        ~s|jsonpath={range .items[*]}{.metadata.annotations.ehos\\.empowered\\.house/touched}{"\\n"}{end}|
      ])
      |> String.split("\n", trim: true)
      |> Enum.frequencies()

    report("at once", "the operator's touches per role (count: roles): #{inspect(touched)}")

    assert length(times) == @at_once,
           "#{@at_once - length(times)} sessions never signed in: " <>
             inspect(for {name, %{ok?: false} = r} <- signed, do: {name, r.error})

    kubectl([
      "-n",
      namespace(),
      "delete",
      "ehossession",
      "-l",
      "#{@label}=#{context.suffix}",
      "--wait=false"
    ])
  end

  ## What the test makes

  defp session(context, level, ends, opts \\ []) do
    role = "ehos_s_" <> random(20)
    name = String.replace(role, "_", "-")
    password = random(32)
    verifier = scram_verifier(password)

    object = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosSession",
      "metadata" => %{
        "name" => name,
        "namespace" => namespace(),
        "labels" => %{@label => context.suffix}
      },
      "spec" => %{
        "application" => Keyword.get(opts, :application, context.application),
        "environment" => context.environment,
        "level" => level,
        "role" => role,
        "verifier" => verifier,
        "publicKey" => Base.encode64(:crypto.strong_rand_bytes(32)),
        "end" => iso(ends)
      }
    }

    %{name: name, role: role, verifier: verifier, login: {role, password}, object: object}
  end

  defp level(n), do: if(rem(n, 2) == 0, do: "write", else: "read")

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

  defp deploy!(context) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{context.application}-#{context.environment}"},
      "spec" => deployment_spec(context)
    }

    kubectl!(
      ["--as", service_account("governance"), "-n", namespace(), "apply", "-f"] ++
        [write!(manifest, context.dir)]
    )
  end

  defp deployment_spec(context) do
    %{
      "application" => context.application,
      "environment" => context.environment,
      "image" =>
        "ghcr.io/empoweredhouse/#{context.application}@sha256:" <> String.duplicate("a", 64),
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
      "data" => %{"resource" => @instance, "schema" => context.schema}
    }
  end

  # Its image never runs, so its spec never becomes available, and the operator refuses a session
  # while a deployment rolls out (D-149): the test says the spec is available, as a deployment
  # that ran would.
  defp available!(context) do
    kubectl!([
      "-n",
      namespace(),
      "patch",
      "ehosdeployment",
      "#{context.application}-#{context.environment}",
      "--subresource=status",
      "--type=merge",
      "-p",
      Jason.encode!(%{"status" => %{"lastAvailable" => deployment_spec(context)}})
    ])
  end

  defp data_ready(context) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      "#{context.application}-#{context.environment}",
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="DataReady")].reason}|
    ])
    |> last_line()
  end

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

  # The client pod reaches every instance's pods on 5432, and nothing else.
  defp network_policies(context) do
    clients = %{"matchLabels" => %{@client_label => context.suffix}}
    instances = %{"matchLabels" => %{"cnpg.io/podRole" => "instance"}}
    port = [%{"port" => 5432, "protocol" => "TCP"}]

    for {name, spec} <- [
          {"to-instances",
           %{
             "podSelector" => instances,
             "policyTypes" => ["Ingress"],
             "ingress" => [%{"from" => [%{"podSelector" => clients}], "ports" => port}]
           }},
          {"from-clients",
           %{
             "podSelector" => clients,
             "policyTypes" => ["Egress"],
             "egress" => [%{"to" => [%{"podSelector" => instances}], "ports" => port}]
           }}
        ] do
      %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "NetworkPolicy",
        "metadata" => %{
          "name" => "ehos-session-test-#{context.suffix}-#{name}",
          "namespace" => @data,
          "labels" => %{@label => context.suffix}
        },
        "spec" => spec
      }
    end
  end

  # PostgreSQL's image, restricted as ehos-data requires, with no service account's token.
  defp client_pod(context) do
    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => context.client,
        "namespace" => @data,
        "labels" => %{@label => context.suffix, @client_label => context.suffix}
      },
      "spec" => %{
        "automountServiceAccountToken" => false,
        "restartPolicy" => "Never",
        "terminationGracePeriodSeconds" => 1,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 26,
          "runAsGroup" => 26,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "client",
            "image" => context.image,
            "imagePullPolicy" => "IfNotPresent",
            "command" => ["sleep", "infinity"],
            "resources" => %{
              "requests" => %{"cpu" => "10m", "memory" => "64Mi"},
              "limits" => %{"memory" => "768Mi"}
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }
  end

  defp create!(manifests, dir) do
    # Removed at once: the manifests hold verifiers and passwords.
    path = write!(%{"apiVersion" => "v1", "kind" => "List", "items" => List.wrap(manifests)}, dir)

    try do
      kubectl!(["create", "-f", path])
    after
      File.rm(path)
    end
  end

  # Created with the cluster's own access, as step 4's governance plane will, but not made.
  defp dry_run_create(manifest, dir),
    do: kubectl(["-n", namespace(), "create", "--dry-run=server", "-f", write!(manifest, dir)])

  ## Reading what the operator says

  defp condition(name, type), do: condition_field(name, type, "status")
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

  defp sign_in_batch(context, sessions, seconds) do
    input =
      Enum.join(
        ["#{@instance}-rw", Integer.to_string(seconds)] ++
          Enum.map(sessions, fn %{login: {name, password}} -> "#{name} #{password}" end),
        "\n"
      ) <> "\n"

    {output, _status} = in_pod(context.client, @sign_in_script, input)

    for line <- String.split(output, "\n", trim: true),
        [kind, name, at, attempts | rest] <- [String.split(line, " ")],
        kind in ["ok", "timeout"],
        into: %{} do
      {name,
       %{
         ok?: kind == "ok",
         at: String.to_integer(at),
         attempts: String.to_integer(attempts),
         error: Enum.join(rest, " ")
       }}
    end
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

  # Runs `script` with bash in `pod` in ehos-data, its stdin `input`; kubectl is ended after
  # `seconds`, so a stalled exec does not hold the test.
  defp in_pod(pod, script, input, seconds \\ 300) do
    local =
      ~s|printf '%s' "$INPUT" \| timeout #{seconds} kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -- bash -c "$SCRIPT"|

    System.cmd("sh", ["-c", local],
      env: [{"INPUT", input}, {"SCRIPT", script}],
      stderr_to_stdout: true
    )
  end

  defp pod_phase(pod) do
    {output, _status} =
      kubectl(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])

    last_line(output)
  end

  defp superuser!(query) do
    kubectl_stdout!(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  defp superuser(query) do
    kubectl(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-tAc", query]
    )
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

  # Everything the test made: its sessions, whose roles the operator ends, then what a failure
  # left, as the superuser, then the deployment, its environment and the binding's data.
  defp clean_up(context, ns) do
    selector = "#{@label}=#{context.suffix}"
    kubectl(["-n", namespace(), "delete", "ehossession", "-l", selector, "--wait=false"])
    kubectl(["-n", @data, "delete", "pod", context.client, "--wait=false", "--grace-period=1"])

    # Given a minute, then let go: a role the operator did not end is dropped below.
    await_gone = fn ->
      match?(
        {"", 0},
        kubectl_stdout_only([
          "-n",
          namespace(),
          "get",
          "ehossession",
          "-l",
          selector,
          "-o",
          "name"
        ])
      )
    end

    _gone = Enum.find(1..30, fn _try -> await_gone.() || (Process.sleep(2_000) && false) end)

    {names, _status} =
      kubectl_stdout_only(["-n", namespace(), "get", "ehossession", "-l", selector, "-o", "name"])

    for name <- String.split(names, "\n", trim: true) do
      kubectl([
        "-n",
        namespace(),
        "patch",
        name,
        "--type=merge",
        "-p",
        ~s|{"metadata":{"finalizers":[]}}|
      ])
    end

    superuser(
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = " <>
        sql_literal(@application)
    )

    kubectl([
      "-n",
      namespace(),
      "delete",
      "ehosdeployment",
      "#{context.application}-#{context.environment}"
    ])

    kubectl(["-n", @data, "delete", "networkpolicy", "-l", selector, "--wait=false"])
    kubectl(["-n", namespace(), "delete", "ehosenvironment", context.environment, "--wait=false"])
    drop_binding_data(context.schema)
    File.rm_rf!(context.dir)
    _ = ns
    :ok
  end

  defp kubectl_stdout_only(args) do
    {stdout, _stderr, status} = kubectl_stdout(args)
    {String.trim(stdout), status}
  end

  ## Small things

  # PostgreSQL's SCRAM-SHA-256 verifier (RFC 7677), as libpq's PQencryptPasswordConn writes it.
  defp scram_verifier(password) do
    salt = :crypto.strong_rand_bytes(16)
    iterations = 4096
    salted = :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)
    stored = :crypto.hash(:sha256, :crypto.mac(:hmac, :sha256, salted, "Client Key"))
    server = :crypto.mac(:hmac, :sha256, salted, "Server Key")

    "SCRAM-SHA-256$#{iterations}:#{Base.encode64(salt)}$" <>
      "#{Base.encode64(stored)}:#{Base.encode64(server)}"
  end

  defp summary([]), do: "none"

  defp summary(values) do
    sorted = Enum.sort(values)
    at = fn q -> Enum.at(sorted, min(length(sorted) - 1, trunc(q * length(sorted)))) end

    "n=#{length(sorted)} min=#{List.first(sorted)} median=#{at.(0.5)} p90=#{at.(0.9)} " <>
      "max=#{List.last(sorted)}"
  end

  defp report(topic, line), do: IO.puts("[session-3c] #{topic}: #{line}")

  defp iso(datetime), do: datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp in_seconds(n), do: DateTime.add(DateTime.utc_now(), n, :second)
  defp os_now, do: System.os_time(:millisecond)

  defp random(length),
    do:
      (length * 5)
      |> div(8)
      |> Kernel.+(1)
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, length)
end
