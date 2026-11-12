defmodule Ehos.Cluster.SessionRolesSpikeTest do
  # A spike for #1541, not a test to merge: it measures, on the shared instance, the design that
  # makes a person's session's role with CloudNativePG alone. Per schema, two group roles without
  # login, as `DatabaseRole`s, given the schema's privileges by its owner; per session, a
  # `DatabaseRole` that logs in until `validUntil`, a member of one group, whose Secret holds a
  # SCRAM-SHA-256 verifier this test computes; and a reaper role that holds `pg_signal_backend`
  # alone. Every object is written with the cluster's own access, not as the operator, whose
  # admission policy refuses these roles today. Each finding is printed on a line that starts with
  # `[spike-1541]`, for the report on the issue.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(30)

  # Other sessions share the local cluster: the spike runs in CI's Cluster job alone.
  if System.get_env("GITHUB_ACTIONS") != "true",
    do: @moduletag(skip: "the spike for #1541 runs in CI's Cluster job only")

  @data "ehos-data"
  @instance "shared"
  @label "ehos.empowered.house/spike"
  # Every connection the spike opens carries it, so the clean-up ends the ones a failure left.
  @application "spike1541"
  @denied "not a session's role of the schema it names"

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-spike-1541-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    schema = "ehos_spike#{suffix}_x"
    other = "ehos_spike#{suffix}_y"
    owner = "#{schema}_owner"
    owner_password = random(32)
    reaper = "ehos_spike#{suffix}_reaper"
    reaper_password = random(32)

    spike = %{
      suffix: suffix,
      schema: schema,
      other: other,
      owner: {owner, owner_password},
      read: "#{schema}_read",
      write: "#{schema}_write",
      reaper: {reaper, reaper_password},
      dir: dir
    }

    on_exit(fn -> clean_up(spike) end)

    create!(
      [
        role(spike, owner, %{"login" => true, "connectionLimit" => 5}, owner_password),
        role(spike, spike.read, %{"login" => false}),
        role(spike, spike.write, %{"login" => false}),
        role(
          spike,
          reaper,
          %{"login" => true, "connectionLimit" => 2, "inRoles" => ["pg_signal_backend"]},
          reaper_password
        )
      ]
      |> List.flatten(),
      dir
    )

    await("the owner and the groups were not made", 120, fn ->
      superuser!(
        "SELECT count(*) FROM pg_roles WHERE rolname IN " <>
          "(#{Enum.map_join([owner, spike.read, spike.write, reaper], ", ", &sql_literal/1)})"
      ) == "4"
    end)

    # The schemas as the operator's Database makes them: owned by the owner, made by the superuser.
    superuser!("CREATE SCHEMA #{schema} AUTHORIZATION #{owner}")
    superuser!("CREATE SCHEMA #{other} AUTHORIZATION #{owner}")

    # The grants, as the grants Job runs them: connected as the schema's owner, over TLS.
    grants =
      Enum.join(
        [
          "GRANT USAGE ON SCHEMA #{schema} TO #{spike.read}, #{spike.write}",
          "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
            "GRANT SELECT ON TABLES TO #{spike.read}",
          "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
            "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{spike.write}",
          "ALTER DEFAULT PRIVILEGES FOR ROLE #{owner} IN SCHEMA #{schema} " <>
            "GRANT USAGE, SELECT ON SEQUENCES TO #{spike.write}",
          "CREATE TABLE #{schema}.entries (id bigserial PRIMARY KEY, amount int)",
          "INSERT INTO #{schema}.entries (amount) VALUES (7)",
          "CREATE TABLE #{other}.secret (value text)",
          "INSERT INTO #{other}.secret VALUES ('hidden')"
        ],
        "; "
      )

    {output, status} = await_sql(spike.owner, grants, 60)
    assert status == 0, "the owner's grants failed: #{output}"

    report("setup", "grants run as #{owner}: ok")

    report(
      "setup",
      "roles with CREATEROLE or SUPERUSER among the spike's: " <>
        superuser!(
          "SELECT count(*) FROM pg_roles WHERE (rolcreaterole OR rolsuper) AND rolname LIKE " <>
            sql_literal("ehos_spike#{suffix}%")
        )
    )

    report(
      "setup",
      "every role on the instance with CREATEROLE: " <>
        superuser!(
          "SELECT string_agg(rolname || CASE WHEN rolsuper THEN ' (superuser)' ELSE '' END, ', ') " <>
            "FROM pg_roles WHERE rolcreaterole"
        )
    )

    spike
  end

  test "a session's role signs in with a forwarded SCRAM verifier, with its group's privileges alone",
       spike do
    sessions =
      for n <- 1..12 do
        group = if rem(n, 2) == 1, do: spike.read, else: spike.write
        session = open_session(spike, group, minutes(60))
        report("latency", "session #{n} (#{group}): #{describe(session.timing)}")
        session
      end

    latencies = Enum.map(sessions, & &1.timing.sign_in_ms)
    report("latency", "create to first sign-in, ms: #{summary(latencies)}")

    report(
      "latency",
      "kubectl create of Secret and DatabaseRole, ms: " <>
        summary(Enum.map(sessions, & &1.timing.create_ms))
    )

    report(
      "latency",
      "the sign-in's own resolution: one attempt takes, ms: " <>
        summary(Enum.map(sessions, & &1.timing.attempt_ms))
    )

    [reader, writer | _rest] = sessions

    # Digests compared, so the verifier itself is in no command's arguments.
    digest = :crypto.hash(:sha256, reader.verifier) |> Base.encode16(case: :lower)

    stored =
      superuser!(
        "SELECT encode(sha256(convert_to(rolpassword, 'UTF8')), 'hex') FROM pg_authid " <>
          "WHERE rolname = #{sql_literal(reader.name)}"
      )

    report("privileges", "pg_authid holds the verifier the test computed: #{stored == digest}")
    forwarded = unless stored == digest, do: "the verifier was not forwarded unchanged"

    report(
      "privileges",
      "#{reader.name}: " <>
        superuser!(
          "SELECT 'connlimit=' || rolconnlimit || ' validuntil=' || rolvaliduntil || " <>
            "' login=' || rolcanlogin || ' createrole=' || rolcreaterole || ' memberof=' || " <>
            "coalesce((SELECT string_agg(g.rolname, ',') FROM pg_auth_members m " <>
            "JOIN pg_roles g ON g.oid = m.roleid WHERE m.member = r.oid), '') " <>
            "FROM pg_roles r WHERE rolname = #{sql_literal(reader.name)}"
        )
    )

    selected = sql(reader.login, "SELECT amount FROM #{spike.schema}.entries")
    report("privileges", "read: SELECT on its schema: #{outcome(selected)}")

    read_refusals =
      for {why, query} <- [
            {"INSERT", "INSERT INTO #{spike.schema}.entries (amount) VALUES (1)"},
            {"SELECT on another schema", "SELECT * FROM #{spike.other}.secret"},
            {"CREATE TABLE", "CREATE TABLE #{spike.schema}.made (id int)"},
            {"CREATE TEMP TABLE", "CREATE TEMPORARY TABLE made (id int)"},
            {"SET ROLE to its group's sibling", "SET ROLE #{spike.write}"}
          ] do
        refusal("privileges", "read: #{why}", sql(reader.login, query), "permission denied")
      end

    inserted = sql(writer.login, "INSERT INTO #{spike.schema}.entries (amount) VALUES (5)")
    report("privileges", "write: INSERT on its schema: #{outcome(inserted)}")

    write_refusals =
      for {why, query} <- [
            {"CREATE TABLE", "CREATE TABLE #{spike.schema}.made (id int)"},
            {"SELECT on another schema", "SELECT * FROM #{spike.other}.secret"}
          ] do
        refusal("privileges", "write: #{why}", sql(writer.login, query), "permission denied")
      end

    drops =
      for session <- sessions do
        ms = delete_session(session)
        report("drop", "#{session.name}: DatabaseRole deleted to role gone, ms: #{ms}")
        ms
      end

    report("drop", "DatabaseRole deleted to role gone from pg_roles, ms: #{summary(drops)}")

    surprises =
      [forwarded, allowed(selected, "7"), allowed(inserted, "") | read_refusals ++ write_refusals]

    assert Enum.reject(surprises, &is_nil/1) == []
  end

  test "an expired session keeps its connection, and the reaper ends it", spike do
    # Longer than open_session/3 waits from its create to the first sign-in, 180 s and one attempt.
    session = open_session(spike, spike.read, :timer.seconds(240))
    report("expiry", "session signed in: #{describe(session.timing)}")

    held = Task.async(fn -> sql(session.login, "SELECT pg_sleep(300)") end)

    await("the session's connection did not open", 30, fn ->
      backends(session.name) == "1"
    end)

    wait_until(session.valid_until, :timer.seconds(5))

    report(
      "expiry",
      "after validUntil (#{DateTime.to_iso8601(session.valid_until)}, now " <>
        "#{superuser!("SELECT now()")}): open backends of the role: #{backends(session.name)}"
    )

    stayed = unless backends(session.name) == "1", do: "the connection ended at validUntil"

    signed_in =
      refusal(
        "expiry",
        "a new sign-in after validUntil",
        sql(session.login, "SELECT 1"),
        "password authentication failed"
      )

    expired =
      "FROM pg_stat_activity a JOIN pg_roles r ON r.rolname = a.usename " <>
        "WHERE r.rolvaliduntil < now() AND a.usename = #{sql_literal(session.name)}"

    assert {seen, 0} = sql(spike.reaper, "SELECT count(*) #{expired}")
    report("reaper", "the reaper sees the expired backend: #{last_line(seen)}")

    assert {ended, 0} =
             sql(spike.reaper, "SELECT bool_and(pg_terminate_backend(a.pid)) #{expired}")

    report("reaper", "pg_terminate_backend as the reaper: #{last_line(ended)}")

    assert {output, status} = Task.await(held, :timer.seconds(30))
    assert status != 0
    report("reaper", "the held connection ended: #{error_line(output)}")
    await("the session's backend did not end", 10, fn -> backends(session.name) == "0" end)

    refusals =
      for {why, query} <- [
            {"SELECT on the schema", "SELECT * FROM #{spike.schema}.entries"},
            {"SET ROLE to the session's role", "SET ROLE #{session.name}"}
          ] do
        refusal("reaper", why, sql(spike.reaper, query), "permission denied")
      end

    # Its reach, on backends of the test's own: the superuser's is refused; an application's role's
    # is not, as pg_signal_backend gives.
    superuser_ended =
      with_held_superuser(fn pid ->
        refusal(
          "reaper",
          "terminating a superuser's backend",
          sql(spike.reaper, "SELECT pg_terminate_backend(#{pid})"),
          "permission denied"
        )
      end)

    with_held(spike.owner, fn pid ->
      result = sql(spike.reaper, "SELECT pg_terminate_backend(#{pid})")
      report("reaper", "terminating the schema owner's backend: #{outcome(result)}")
    end)

    report("drop", "the expired session, deleted: role gone after #{delete_session(session)} ms")
    assert Enum.reject([stayed, signed_in, superuser_ended | refusals], &is_nil/1) == []
  end

  test "a session deleted while connected keeps its connection until the reaper ends it", spike do
    session = open_session(spike, spike.read, minutes(60))
    held = Task.async(fn -> sql(session.login, "SELECT pg_sleep(300)") end)
    await("the session's connection did not open", 30, fn -> backends(session.name) == "1" end)

    pid =
      superuser!(
        "SELECT pid FROM pg_stat_activity WHERE usename = #{sql_literal(session.name)} LIMIT 1"
      )

    ms = delete_session(session)
    report("early end", "deleted with a connection open: role gone after #{ms} ms")

    report(
      "early end",
      "the backend after the drop: " <>
        superuser!(
          "SELECT coalesce(count(*), 0) || ' backend(s), usename=' || " <>
            "coalesce(max(usename::text), '<null>') FROM pg_stat_activity WHERE pid = #{pid}"
        )
    )

    # By its pid alone: without pg_read_all_stats the reaper reads backend_type as NULL on another
    # role's backend, which the line below reports.
    orphaned =
      "FROM pg_stat_activity a WHERE a.pid = #{pid} " <>
        "AND NOT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid = a.usesysid)"

    assert {seen, 0} =
             sql(
               spike.reaper,
               "SELECT count(*) || ' backend_type=' || coalesce(max(a.backend_type), '<null>') " <>
                 orphaned
             )

    report("early end", "the reaper sees it as a backend of no role: #{last_line(seen)}")
    assert String.starts_with?(last_line(seen), "1 "), "the reaper did not see the backend"

    assert {ended, 0} =
             sql(spike.reaper, "SELECT bool_and(pg_terminate_backend(a.pid)) #{orphaned}")

    report("early end", "pg_terminate_backend as the reaper: #{last_line(ended)}")

    assert {output, status} = Task.await(held, :timer.seconds(30))
    assert status != 0
    report("early end", "the held connection ended: #{error_line(output)}")
  end

  test "a role that owns something stays until it is dropped, and what unblocks it", spike do
    large = open_session(spike, spike.write, minutes(60))
    acl = open_session(spike, spike.read, minutes(60))

    assert {oid, 0} = sql(large.login, "SELECT lo_create(0)")
    oid = last_line(oid)
    report("owned", "#{large.name} made large object #{oid}")

    assert {_output, 0} =
             sql(acl.login, "ALTER DEFAULT PRIVILEGES GRANT SELECT ON TABLES TO PUBLIC")

    report("owned", "#{acl.name} set its own default privileges: ok")

    # Whether taking the large-object functions from PUBLIC refuses one: inside a transaction the
    # superuser rolls back, so the shared instance never sees it.
    {output, _status} =
      superuser(
        "BEGIN; REVOKE EXECUTE ON FUNCTION lo_create(oid), lo_creat(integer), " <>
          "lo_from_bytea(oid, bytea) FROM PUBLIC; SET ROLE #{acl.name}; " <>
          "SELECT lo_create(0); ROLLBACK"
      )

    report("owned", "lo_create after REVOKE EXECUTE FROM PUBLIC: #{error_line(output)}")

    for session <- [large, acl] do
      kubectl!(["-n", @data, "delete", "databaserole", session.object, "--wait=false"])
    end

    Process.sleep(:timer.seconds(30))

    for session <- [large, acl] do
      report(
        "owned",
        "#{session.name} 30 s after its object's deletion: in pg_roles=#{role_exists?(session.name)}, " <>
          "object: " <> object_state(session.object)
      )
    end

    for {why, query} <- [
          {"lo_unlink", "SELECT lo_unlink(#{oid})"},
          {"DROP OWNED BY", "DROP OWNED BY #{large.name}"},
          {"REASSIGN OWNED BY", "REASSIGN OWNED BY #{large.name} TO CURRENT_USER"}
        ] do
      report("owned", "the reaper, #{why}: #{outcome(sql(spike.reaper, query))}")
    end

    # A janitor role that CloudNativePG makes a member of the stuck role.
    janitor = "ehos_spike#{spike.suffix}_janitor"
    janitor_password = random(32)

    create!(
      role(
        spike,
        janitor,
        %{"login" => true, "connectionLimit" => 2, "inRoles" => [large.name]},
        janitor_password
      ),
      spike.dir
    )

    {output, status} = await_sql({janitor, janitor_password}, "SELECT 1", 120)

    report(
      "owned",
      "the janitor, a member of #{large.name}, signs in: #{outcome({output, status})}"
    )

    report(
      "owned",
      "the janitor's membership: " <>
        superuser!(
          "SELECT string_agg(g.rolname || ' inherit=' || m.inherit_option || ' set=' || " <>
            "m.set_option, ', ') FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid " <>
            "JOIN pg_roles r ON r.oid = m.member WHERE r.rolname = #{sql_literal(janitor)}"
        )
    )

    dropped = sql({janitor, janitor_password}, "DROP OWNED BY #{large.name}")
    report("owned", "the janitor, DROP OWNED BY #{large.name}: #{outcome(dropped)}")

    # A fresh reconcile, so CloudNativePG's backoff after its failed drops is not measured.
    poke(large.object)
    gone_ms = time_until_gone(large.name, 300)
    report("owned", "#{large.name} gone after the janitor's DROP OWNED, ms: #{inspect(gone_ms)}")
    report("owned", "#{large.object} then: " <> object_state(large.object))
    report("owned", "the janitor's object then: " <> object_state(object_name(janitor)))

    superuser!("DROP OWNED BY #{acl.name}")
    poke(acl.object)
    acl_ms = time_until_gone(acl.name, 300)
    report("owned", "#{acl.name} gone after the superuser's DROP OWNED, ms: #{inspect(acl_ms)}")
    report("owned", "#{acl.object} then: " <> object_state(acl.object))
  end

  # The rule a session's role would need, tried in a policy of the test's own that matches only its
  # objects; every request is a server-side dry run.
  test "a policy that sees one object holds inRoles to a group's name and the schema it names",
       spike do
    policy = "ehos-spike-1541-#{spike.suffix}"
    create!(policy(policy, spike.suffix), spike.dir)

    good = fn group, extra ->
      name = session_name(spike)

      session_role(spike, name, [group], DateTime.add(DateTime.utc_now(), 3600, :second))
      |> put_in(["metadata", "labels", "ehos.empowered.house/schema"], spike.schema)
      |> put_in(["metadata", "labels", "ehos.empowered.house/spike-policy"], spike.suffix)
      |> update_in(["spec"], &Map.merge(&1, extra))
    end

    await("the test's policy did not take effect", 60, fn ->
      {output, _status} = dry_run(good.("pg_signal_backend", %{}), spike)
      report("admission", "waiting for the policy: #{error_line(output)}")
      output =~ @denied
    end)

    cases = [
      {"read group", good.(spike.read, %{}), :allowed},
      {"write group", good.(spike.write, %{}), :allowed},
      {"both groups", good.(spike.read, %{"inRoles" => [spike.read, spike.write]}), :denied},
      {"another schema's group", good.("ehos_other_schema_read", %{}), :denied},
      {"pg_signal_backend", good.("pg_signal_backend", %{}), :denied},
      {"no group", good.(spike.read, %{"inRoles" => []}), :denied},
      {"createrole", good.(spike.read, %{"createrole" => true}), :denied},
      {"valid for 30 days",
       good.(spike.read, %{
         "validUntil" => DateTime.utc_now() |> DateTime.add(30, :day) |> iso()
       }), :denied},
      {"no validUntil",
       update_in(good.(spike.read, %{}), ["spec"], &Map.delete(&1, "validUntil")), :denied},
      {"kept when its object goes", good.(spike.read, %{"databaseRoleReclaimPolicy" => "retain"}),
       :denied},
      {"another name", put_in(good.(spike.read, %{}), ["spec", "name"], "ehos_x_app"), :denied},
      # What one object cannot show: the label names the schema, and nothing names its instance.
      {"another instance, not checked",
       put_in(good.(spike.read, %{}), ["spec", "cluster", "name"], "another"), :reported}
    ]

    answers =
      for {why, manifest, expected} <- cases do
        {output, status} = dry_run(manifest, spike)

        answer =
          cond do
            status == 0 -> :allowed
            output =~ @denied -> :denied
            true -> :refused_otherwise
          end

        report("admission", "#{why}: #{answer}: #{error_line(output)}")
        {why, answer, expected}
      end

    assert Enum.reject(answers, fn {_why, answer, expected} ->
             expected == :reported or answer == expected
           end) == []
  end

  # A session: its Secret with a verifier and its DatabaseRole, created together, and the time
  # from the create to its first sign-in with the plain password.
  defp open_session(spike, group, valid_for_ms) do
    name = session_name(spike)
    password = random(32)
    verifier = scram_verifier(password)
    valid_until = DateTime.add(DateTime.utc_now(), valid_for_ms, :millisecond)
    role = session_role(spike, name, [group], valid_until)

    started = now()
    create!([secret(spike, name, verifier), role], spike.dir)
    created = now()
    # The bound counts from before the create, so a slow create leaves the sign-in less time,
    # and a role made to expire in 240 s always signs in with time left to hold a connection.
    {attempts, attempt_ms} = await_sign_in({name, password}, started + :timer.seconds(180))
    signed_in = now()

    %{
      name: name,
      object: object_name(name),
      login: {name, password},
      verifier: verifier,
      valid_until: valid_until,
      timing: %{
        create_ms: created - started,
        sign_in_ms: signed_in - started,
        attempts: attempts,
        attempt_ms: attempt_ms
      }
    }
  end

  defp describe(timing),
    do:
      "create #{timing.create_ms} ms, first sign-in #{timing.sign_in_ms} ms after the create, " <>
        "#{timing.attempts} attempt(s), the last took #{timing.attempt_ms} ms"

  # Signs in until it succeeds or `deadline` passes, and answers how many attempts it took and how
  # long the last took. An attempt gives up after 5 s, so the last one ends by `deadline` + 5 s.
  defp await_sign_in(login, deadline) do
    Stream.iterate(1, &(&1 + 1))
    |> Enum.reduce_while(nil, fn attempt, _acc ->
      started = now()
      {output, status} = sql(login, "SELECT current_user")

      cond do
        status == 0 -> {:halt, {attempt, now() - started}}
        now() > deadline -> flunk("#{elem(login, 0)} did not sign in: #{output}")
        true -> Process.sleep(100) && {:cont, nil}
      end
    end)
  end

  defp await_sql(login, query, seconds) do
    deadline = now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> sql(login, query) end)
    |> Enum.find(fn {_output, status} ->
      done? = status == 0 or now() > deadline
      unless done?, do: Process.sleep(500)
      done?
    end)
  end

  defp delete_session(session) do
    started = now()
    kubectl!(["-n", @data, "delete", "databaserole", session.object, "--wait=false"])
    ms = time_until_gone(session.name, 180, started) || flunk("#{session.name} was not dropped")
    kubectl(["-n", @data, "delete", "secret", secret_name(session.name), "--wait=false"])
    ms
  end

  defp time_until_gone(name, seconds, started \\ now()) do
    deadline = started + :timer.seconds(seconds)

    Stream.repeatedly(fn -> {role_exists?(name), now()} end)
    |> Enum.find_value(fn
      {false, at} -> at - started
      {true, at} when at > deadline -> :still_there
      {true, _at} -> Process.sleep(100) && nil
    end)
    |> case do
      :still_there -> nil
      ms -> ms
    end
  end

  defp wait_until(datetime, margin_ms) do
    ms = DateTime.diff(datetime, DateTime.utc_now(), :millisecond) + margin_ms
    if ms > 0, do: Process.sleep(ms)
  end

  # Runs `fun` with the pid of a connection of `login`'s that sleeps, and ends it after.
  defp with_held(login, fun) do
    marker = "#{@application}-#{random(8)}"
    held = Task.async(fn -> sql(login, "SELECT pg_sleep(60)", marker) end)

    pid =
      await("the held connection did not open", 30, fn ->
        case superuser!(held_pid(marker)) do
          "" -> nil
          pid -> pid
        end
      end)

    try do
      fun.(pid)
    after
      superuser(
        "SELECT pg_terminate_backend(pid) FROM pg_stat_activity " <>
          "WHERE pid = #{pid} AND application_name = #{sql_literal(marker)}"
      )

      Task.shutdown(held, :brutal_kill)
    end
  end

  defp with_held_superuser(fun) do
    marker = "#{@application}-#{random(8)}"

    held =
      Task.async(fn ->
        kubectl(
          ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
            ["psql", "dbname=apps application_name=#{marker}", "-tAc", "SELECT pg_sleep(60)"]
        )
      end)

    pid =
      await("the superuser's held connection did not open", 30, fn ->
        case superuser!(held_pid(marker)) do
          "" -> nil
          pid -> pid
        end
      end)

    try do
      fun.(pid)
    after
      superuser(
        "SELECT pg_terminate_backend(pid) FROM pg_stat_activity " <>
          "WHERE pid = #{pid} AND application_name = #{sql_literal(marker)}"
      )

      Task.shutdown(held, :brutal_kill)
    end
  end

  defp held_pid(marker),
    do:
      "SELECT coalesce(max(pid)::text, '') FROM pg_stat_activity " <>
        "WHERE application_name = #{sql_literal(marker)} AND state = 'active'"

  defp poke(object) do
    kubectl([
      "-n",
      @data,
      "annotate",
      "databaserole",
      object,
      "#{@label}-poke=#{System.unique_integer([:positive])}",
      "--overwrite"
    ])
  end

  defp object_state(object) do
    case kubectl_stdout(["-n", @data, "get", "databaserole", object, "-o", "json"]) do
      {json, _stderr, 0} ->
        decoded = Jason.decode!(json)

        Jason.encode!(%{
          deletionTimestamp: decoded["metadata"]["deletionTimestamp"],
          finalizers: decoded["metadata"]["finalizers"],
          status: decoded["status"]
        })

      {_stdout, stderr, _status} ->
        String.trim(stderr)
    end
  end

  defp backends(name),
    do: superuser!("SELECT count(*) FROM pg_stat_activity WHERE usename = #{sql_literal(name)}")

  defp role_exists?(name),
    do: superuser!("SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(name)}") == "1"

  defp dry_run(manifest, spike) do
    path = write!(manifest, spike.dir)

    try do
      kubectl(["-n", @data, "create", "--dry-run=server", "-f", path])
    after
      File.rm(path)
    end
  end

  # A role of the spike's, with a password Secret when it logs in, dropped with its object.
  defp role(spike, name, spec, password \\ nil) do
    secret = if password, do: [secret(spike, name, password)], else: []

    role = %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => object_name(name),
        "namespace" => @data,
        "labels" => %{@label => spike.suffix}
      },
      "spec" =>
        Map.merge(
          %{
            "cluster" => %{"name" => @instance},
            "name" => name,
            "databaseRoleReclaimPolicy" => "delete"
          },
          if(password,
            do: Map.put(spec, "passwordSecret", %{"name" => secret_name(name)}),
            else: spec
          )
        )
    }

    secret ++ [role]
  end

  defp session_role(spike, name, groups, valid_until) do
    [_secret, role] =
      role(
        spike,
        name,
        %{
          "login" => true,
          "validUntil" => iso(valid_until),
          "connectionLimit" => 3,
          "inRoles" => groups
        },
        "unused"
      )

    role
  end

  defp secret(spike, name, password) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{
        "name" => secret_name(name),
        "namespace" => @data,
        "labels" => %{@label => spike.suffix, "cnpg.io/reload" => "true"}
      },
      "stringData" => %{"username" => name, "password" => password}
    }
  end

  # ehos_s_ and 20 characters, as the design names a session's role; the first 8 are the run's
  # suffix, so the clean-up finds a role whose object is gone.
  defp session_name(spike), do: "ehos_s_#{spike.suffix}#{random(12)}"

  defp object_name(name), do: String.replace(name, "_", "-")
  defp secret_name(name), do: "spike-" <> object_name(name)

  defp create!(manifests, dir) do
    # Removed at once: the manifests hold passwords.
    path = write!(%{"apiVersion" => "v1", "kind" => "List", "items" => List.wrap(manifests)}, dir)

    try do
      kubectl!(["create", "-f", path])
    after
      File.rm(path)
    end
  end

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

  defp policy(name, suffix) do
    rule = """
    variables.name.matches('^ehos_s_[a-z0-9]{20}$') &&
    variables.schema.matches('^ehos_[a-z0-9][a-z0-9_]{0,51}$') &&
    object.spec.?inRoles.orValue([]).size() == 1 &&
    object.spec.inRoles[0] in [variables.schema + '_read', variables.schema + '_write'] &&
    object.spec.?login.orValue(false) &&
    !object.spec.?superuser.orValue(false) && !object.spec.?createrole.orValue(false) &&
    !object.spec.?createdb.orValue(false) && !object.spec.?replication.orValue(false) &&
    !object.spec.?bypassrls.orValue(false) && !has(object.spec.clientCertificate) &&
    object.spec.?connectionLimit.orValue(-1) > 0 && object.spec.connectionLimit <= 3 &&
    object.spec.?ensure.orValue('present') == 'present' &&
    object.spec.?databaseRoleReclaimPolicy.orValue('') == 'delete' &&
    object.spec.?passwordSecret.name.orValue('') == 'spike-' + object.metadata.name &&
    has(object.spec.validUntil) && has(object.metadata.creationTimestamp) &&
    timestamp(object.spec.validUntil) - timestamp(object.metadata.creationTimestamp) <= duration('8h') &&
    (request.operation == 'CREATE' ||
     (object.spec.name == oldObject.spec.name && object.spec.cluster == oldObject.spec.cluster &&
      object.spec.inRoles == oldObject.spec.inRoles))
    """

    [
      %{
        "apiVersion" => "admissionregistration.k8s.io/v1",
        "kind" => "ValidatingAdmissionPolicy",
        "metadata" => %{"name" => name, "labels" => %{@label => suffix}},
        "spec" => %{
          "failurePolicy" => "Fail",
          # A label selector, which cannot fail as an expression could, so the policy never refuses
          # another test's role.
          "matchConstraints" => %{
            "objectSelector" => %{
              "matchLabels" => %{"ehos.empowered.house/spike-policy" => suffix}
            },
            "resourceRules" => [
              %{
                "apiGroups" => ["postgresql.cnpg.io"],
                "apiVersions" => ["*"],
                "resources" => ["databaseroles"],
                "operations" => ["CREATE", "UPDATE"]
              }
            ]
          },
          "variables" => [
            %{"name" => "name", "expression" => "object.spec.name"},
            %{
              "name" => "schema",
              "expression" =>
                "object.metadata.?labels.orValue({})[?'ehos.empowered.house/schema'].orValue('')"
            }
          ],
          "validations" => [
            %{
              "expression" => rule,
              "message" => @denied,
              "reason" => "Forbidden"
            }
          ]
        }
      },
      %{
        "apiVersion" => "admissionregistration.k8s.io/v1",
        "kind" => "ValidatingAdmissionPolicyBinding",
        "metadata" => %{"name" => name, "labels" => %{@label => suffix}},
        "spec" => %{"policyName" => name, "validationActions" => ["Deny"]}
      }
    ]
  end

  # Everything the spike made, in few calls, since ExUnit bounds an on_exit by the run's timeout:
  # the admission policy, the objects, then, as the superuser, every connection the spike opened,
  # its schemas and its roles, and last the finalizer of any object CloudNativePG could not finish.
  defp clean_up(spike) do
    selector = "#{@label}=#{spike.suffix}"

    kubectl([
      "delete",
      "validatingadmissionpolicybinding,validatingadmissionpolicy",
      "-l",
      selector
    ])

    kubectl(["-n", @data, "delete", "databaserole,secret", "-l", selector, "--wait=false"])

    {output, status} =
      superuser("""
      DO $$
      DECLARE r text;
      BEGIN
        PERFORM pg_terminate_backend(pid) FROM pg_stat_activity
          WHERE application_name LIKE '#{@application}%' AND pid <> pg_backend_pid();
        DROP SCHEMA IF EXISTS #{spike.schema} CASCADE;
        DROP SCHEMA IF EXISTS #{spike.other} CASCADE;
        FOR r IN SELECT rolname FROM pg_roles
          WHERE rolname LIKE 'ehos\\_spike#{spike.suffix}%' OR rolname LIKE 'ehos\\_s\\_#{spike.suffix}%'
        LOOP
          BEGIN
            EXECUTE format('DROP OWNED BY %I', r);
            EXECUTE format('DROP ROLE IF EXISTS %I', r);
          EXCEPTION WHEN others THEN
            RAISE NOTICE '%: %', r, SQLERRM;
          END;
        END LOOP;
      END
      $$
      """)

    if status != 0, do: report("clean-up", "the drops failed: #{error_line(output)}")

    with {out, _stderr, 0} <-
           kubectl_stdout(["-n", @data, "get", "databaserole", "-l", selector, "-o", "name"]) do
      for object <- String.split(out) do
        kubectl([
          "-n",
          @data,
          "patch",
          object,
          "--type=merge",
          "-p",
          ~s|{"metadata":{"finalizers":null}}|
        ])
      end
    end

    File.rm_rf!(spike.dir)
  end

  # Runs `query` as `{role, password}`, over TCP and TLS, in apps, inside the instance's pod. The
  # password and the query reach the pod on stdin, one line each.
  defp sql({role, password}, query, application \\ @application) do
    remote =
      "read -r PGPASSWORD; read -r QUERY; export PGPASSWORD; PGCONNECT_TIMEOUT=5 exec psql " <>
        ~s|"host=127.0.0.1 user=#{role} dbname=apps sslmode=require | <>
        ~s|application_name=#{application}" | <>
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

  defp superuser(query) do
    kubectl(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
  end

  defp superuser!(query) do
    kubectl_stdout!(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  # Reports whether `result` was refused for `cause`, and answers what surprised, or nil.
  defp refusal(topic, why, {output, status}, cause) do
    report(topic, "#{why}: exit #{status}: #{error_line(output)}")

    cond do
      status == 0 -> "#{why} was allowed"
      output =~ cause -> nil
      true -> "#{why} was refused for another cause: #{error_line(output)}"
    end
  end

  defp allowed({output, 0}, expected) do
    if expected == "" or last_line(output) == expected,
      do: nil,
      else: "answered #{last_line(output)}, not #{expected}"
  end

  defp allowed({output, status}, _expected), do: "refused (#{status}): #{error_line(output)}"

  defp outcome({output, 0}), do: "ok: #{last_line(output)}"
  defp outcome({output, status}), do: "exit #{status}: #{error_line(output)}"

  defp error_line(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.find(
      List.last(String.split(output, "\n", trim: true), ""),
      &(&1 =~ ~r/ERROR|FATAL|denied|error/i)
    )
  end

  defp summary(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    median = Enum.at(sorted, div(count, 2))

    "n=#{count} min=#{List.first(sorted)} median=#{median} max=#{List.last(sorted)} all=#{inspect(values)}"
  end

  defp report(topic, line), do: IO.puts("[spike-1541] #{topic}: #{line}")

  defp iso(datetime), do: datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp minutes(n), do: :timer.minutes(n)
  defp now, do: System.monotonic_time(:millisecond)

  defp random(length),
    do:
      (length * 5)
      |> div(8)
      |> Kernel.+(1)
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, length)
end
