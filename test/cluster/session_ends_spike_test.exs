defmodule Ehos.Cluster.SessionEndsSpikeTest do
  # A spike for steps 3c and 3d of Stage 14, not a test to merge: it measures what D-171 lists as
  # not checked, in four tests, each on its own: why a session's role waits about
  # 30 s for its first sign-in, and three ways to open one; what a connection keeps after D-171's
  # end of its role, and after its drop; what a role that owns something needs before it is
  # dropped; and, on a throwaway Cluster of two pods, the keeper's sign-in by certificate and
  # `podSelectorRefs`, and how a client with no access to the cluster's API reaches each pod.
  #
  # Every object is written with the cluster's own access, not as the operator, carries the spike's
  # label, and is removed by clean_up/1, also when a test fails. The chart's Cluster `shared` is
  # not changed: a test does not patch an object the chart owns, so the keeper's `pg_hba` is tried
  # on a Cluster of the spike's own. Each finding is printed on a line that starts with
  # `[spike-3cd]`, for the report on the issue.
  use Ehos.ClusterCase, async: false

  require Record

  alias Ehos.Dev.Cluster

  Record.defrecordp(
    :tbs,
    :OTPTBSCertificate,
    Record.extract(:OTPTBSCertificate, from_lib: "public_key/include/public_key.hrl")
  )

  @moduletag timeout: :timer.minutes(90)

  # Other sessions share the local cluster: the spike runs in CI's Cluster job alone.
  if System.get_env("GITHUB_ACTIONS") != "true",
    do: @moduletag(skip: "the spike for steps 3c and 3d runs in CI's Cluster job only")

  @data "ehos-data"
  @instance "shared"
  @label "ehos.empowered.house/spike"
  @batch_label "ehos.empowered.house/spike-batch"
  @client_label "ehos.empowered.house/spike-client"
  @keeper_label "ehos.empowered.house/spike-keeper"
  # Every connection the spike opens carries it, so the clean-up ends the ones a failure left.
  @application "spike3cd"
  @sessions 20
  # The server's clock, in Unix milliseconds, as a column.
  @server_ms "(extract(epoch FROM clock_timestamp()) * 1000)::bigint"

  # Signs in once per line of stdin after the first two (`<host>` and `<seconds>`), each line
  # `<role> <password>`, all at once, each until it succeeds or the seconds pass, and prints per
  # role `ok <role> <epoch ms> <attempts>` or `timeout <role> <epoch ms> <attempts> <last error>`.
  # 0.1 s apart for the first 20 attempts, then 0.5 s, so 20 at once load the instance less.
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

  # One statement as `<user>`, from stdin: host, user, password, the client certificate and its
  # key in base64 (each line may be empty), and the statement on one line.
  @psql_script """
  read -r host
  read -r user
  read -r password
  read -r crt
  read -r key
  read -r query
  umask 077
  args="host=$host user=$user dbname=apps sslmode=require application_name=#{@application}"
  if [ -n "$crt" ]; then
    printf '%s' "$crt" | base64 -d > /tmp/spike.crt
    printf '%s' "$key" | base64 -d > /tmp/spike.key
    args="$args sslcert=/tmp/spike.crt sslkey=/tmp/spike.key"
  fi
  if [ -n "$password" ]; then export PGPASSWORD="$password"; fi
  PGCONNECT_TIMEOUT=5 exec psql -X -w "$args" -v ON_ERROR_STOP=1 -tAc "$query"
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-spike-3cd-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    schema = "ehos_spike#{suffix}_x"
    owner = "#{schema}_owner"
    owner_password = random(32)

    image =
      kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    spike = %{
      suffix: suffix,
      schema: schema,
      owner: {owner, owner_password},
      read: "#{schema}_read",
      write: "#{schema}_write",
      keeper: "ehos_spike#{suffix}_keeper",
      cert_keeper: "ehos_spike#{suffix}_ckeeper",
      client: "spike-client-#{suffix}",
      keeper_pod: "spike-keeper-#{suffix}",
      throwaway: "spike-#{suffix}",
      image: image,
      dir: dir
    }

    on_exit(fn -> clean_up(spike) end)

    create!(
      network_policies(spike) ++
        [client_pod(spike, spike.client, %{})] ++
        role(spike, owner, %{"login" => true, "connectionLimit" => 5}, owner_password) ++
        role(spike, spike.read, %{"login" => false}) ++
        role(spike, spike.write, %{"login" => false}),
      dir
    )

    await("the owner and the groups were not made", 120, fn ->
      superuser!(
        "SELECT count(*) FROM pg_roles WHERE rolname IN " <>
          "(#{Enum.map_join([owner, spike.read, spike.write], ", ", &sql_literal/1)})"
      ) == "3"
    end)

    superuser!("CREATE SCHEMA #{schema} AUTHORIZATION #{owner}")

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
          "INSERT INTO #{schema}.entries (amount) SELECT g FROM generate_series(1, 100) g"
        ],
        "; "
      )

    {output, status} = await_sql(spike.owner, grants, 60)
    assert status == 0, "the owner's grants failed: #{output}"

    await("the client pod did not start", 180, fn -> pod_phase(spike.client) == "Running" end)
    # kube-router programs a new pod's rules a moment after it starts (G-23).
    Process.sleep(5_000)

    # Each part signs in from this pod: a run that cannot fails here, not after hours of waits.
    {output, status} =
      pod_sql(spike.client, ["#{@instance}-rw", owner, owner_password, "", "", "SELECT 1"])

    assert status == 0,
           "the client pod cannot sign in through #{@instance}-rw: #{error_line(output)}"

    report(
      "setup",
      "CloudNativePG's operator: " <>
        (kubectl!([
           "-n",
           "cnpg-system",
           "get",
           "deployments",
           "-o",
           "jsonpath={.items[*].spec.template.spec.containers[*].image}"
         ])
         |> last_line())
    )

    report("setup", "the instances' image: #{image}")
    {_objects, granted} = sample(@instance)
    report("setup", "Role #{@instance} in #{@data} names #{MapSet.size(granted)} Secret(s)")

    spike
  end

  # Measured in runs 43403512258 and 43431583575 (#1538); the third run measures 2 and 5.
  @tag skip: "measured in the first two runs"
  test "1 · why a session's role waits for its first sign-in, and three ways to open one",
       spike do
    one_by_one =
      for method <- [:together, :secret_first, :touched] do
        since = utc_iso_now()
        results = for n <- 1..@sessions, do: measure_one(spike, method, n)
        summarise("one by one, #{method}", results)
        log_lines("one by one, #{method}", results, since)
        delete_batch(spike, batch(method), results)
        results
      end

    at_once =
      for method <- [:together, :touched] do
        since = utc_iso_now()
        results = measure_at_once(spike, method)
        summarise("#{@sessions} at once, #{method}", results)
        log_lines("#{@sessions} at once, #{method}", results, since)
        delete_batch(spike, batch({:at_once, method}), results)
        results
      end

    signed_in = Enum.count(List.flatten(one_by_one ++ at_once), &is_integer(&1.sign_in_ms))
    assert signed_in > 0, "no session's role signed in"
  end

  test "2 · what a connection keeps after D-171's end of its role, and after its drop", spike do
    # Five connections of one session, so its limit is 8 here, not D-171's 3.
    session = open_session(spike, spike.write, in_minutes(30), "end", 8)

    report(
      "end",
      "#{session.name} opened: first sign-in #{session.sign_in_ms} ms after its create"
    )

    table = "#{spike.schema}.entries"

    then(spike.client, fn pod ->
      {:ok, owner} = connect(pod, spike.owner)

      conns =
        for key <- [:plain, :set_role, :cursor, :committed, :written], into: %{} do
          {:ok, conn} = connect(pod, session.login)
          {key, conn}
        end

      run_all("end, before", conns, [
        {:plain, "SELECT current_user"},
        {:set_role, "SET ROLE #{spike.write}"},
        {:cursor, "BEGIN"},
        {:cursor, "DECLARE spike CURSOR FOR SELECT id FROM #{table} ORDER BY id"},
        {:cursor, "FETCH 1 FROM spike"},
        {:committed, "BEGIN"},
        {:committed, "INSERT INTO #{table} (amount) VALUES (1011) RETURNING id"},
        {:written, "BEGIN"},
        {:written, "INSERT INTO #{table} (amount) VALUES (1012) RETURNING id"}
      ])

      started = os_now()

      kubectl!([
        "-n",
        @data,
        "patch",
        "databaserole",
        session.object,
        "--type=merge",
        "-p",
        Jason.encode!(%{
          "spec" => %{
            "login" => false,
            "inRoles" => [],
            "validUntil" => iso(DateTime.utc_now())
          }
        })
      ])

      report("end", "the object patched to its end in #{os_now() - started} ms")
      report("end", "PostgreSQL shows it: #{await_end(owner, session.name, started, 90)}")
      report("end", "the object then: " <> object_state(session.object))

      run_all("end, after", conns, [
        {:plain, "SELECT current_user"},
        {:plain, "SELECT count(*) FROM #{table}"},
        {:plain, "INSERT INTO #{table} (amount) VALUES (1013)"},
        {:set_role, "SELECT current_user || ' session_user=' || session_user"},
        {:set_role, "SELECT count(*) FROM #{table}"},
        {:set_role, "INSERT INTO #{table} (amount) VALUES (1014) RETURNING id"},
        {:cursor, "FETCH 1 FROM spike"},
        {:cursor, "FETCH 2 FROM spike"},
        {:committed,
         "SELECT count(*) FROM pg_locks WHERE pid = pg_backend_pid() AND locktype = 'relation' " <>
           "AND granted"},
        {:committed, "COMMIT"},
        {:written, "INSERT INTO #{table} (amount) VALUES (1015) RETURNING id"},
        {:written, "COMMIT"}
      ])

      report(
        "end, after",
        "the rows the ended role wrote, as the owner sees them (amount: count): " <>
          q(
            owner,
            "SELECT string_agg(amount || ': ' || n, ', ') FROM (SELECT amount, count(*) n " <>
              "FROM #{table} WHERE amount > 1000 GROUP BY amount ORDER BY amount) s"
          )
      )

      report("end, after", "a new sign-in: #{connect_outcome(pod, session.login)}")

      started = os_now()
      kubectl!(["-n", @data, "delete", "databaserole", session.object, "--wait=false"])
      gone = time_until_gone(owner, session.name, 120, started)

      report(
        "drop",
        "the object deleted with connections open: role gone after #{inspect(gone)} ms"
      )

      run_all("drop, after", conns, [
        {:plain, "SELECT current_user"},
        {:plain, "SELECT 1"},
        {:plain, "SELECT count(*) FROM #{table}"},
        {:set_role, "SELECT current_user"},
        {:set_role, "SELECT session_user"},
        {:set_role, "SELECT count(*) FROM #{table}"},
        {:set_role, "INSERT INTO #{table} (amount) VALUES (1016) RETURNING id"},
        {:cursor, "FETCH 1 FROM spike"},
        {:cursor, "SELECT count(*) FROM #{table}"},
        {:cursor, "ROLLBACK"},
        {:set_role, "RESET ROLE"},
        {:set_role, "SET ROLE #{spike.write}"}
      ])

      report(
        "drop, after",
        "the spike's backends whose role is gone, as the superuser sees them: " <>
          superuser!(
            "SELECT count(*) FROM pg_stat_activity a WHERE a.application_name = " <>
              "#{sql_literal(@application)} AND a.usesysid IS NOT NULL AND NOT EXISTS " <>
              "(SELECT 1 FROM pg_roles r WHERE r.oid = a.usesysid)"
          )
      )

      Enum.each([owner | Map.values(conns)], &disconnect/1)
    end)
  end

  test "5 · what an ended session's role owns, and what a member's DROP OWNED BY frees", spike do
    table = "#{spike.schema}.entries"
    keeper_password = random(32)

    create!(
      role(
        spike,
        spike.keeper,
        %{
          "login" => true,
          "connectionLimit" => 3,
          "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"]
        },
        keeper_password
      ),
      spike.dir
    )

    own = open_session(spike, spike.read, in_minutes(30), "owned")
    large = open_session(spike, spike.write, in_minutes(30), "owned")
    group_acl = open_session(spike, spike.write, in_minutes(30), "owned")

    then(spike.client, fn pod ->
      {:ok, owner} = connect(pod, spike.owner)

      {:ok, conn} = connect(pod, own.login)
      made = q(conn, "ALTER DEFAULT PRIVILEGES GRANT SELECT ON TABLES TO PUBLIC")
      report("owned", "#{own.name} sets default privileges for itself: #{made}")
      disconnect(conn)

      {:ok, conn} = connect(pod, large.login)

      report(
        "owned",
        "#{large.name}: SET ROLE #{spike.write}: #{q(conn, "SET ROLE #{spike.write}")}"
      )

      oid = q(conn, "SELECT lo_from_bytea(0, convert_to('spike', 'UTF8'))")
      report("owned", "#{large.name} makes a large object as its group: #{oid}")
      oid = if String.starts_with?(oid, "ok: "), do: String.replace(oid, ~r/[^0-9]/, ""), else: ""
      disconnect(conn)

      {:ok, conn} = connect(pod, group_acl.login)
      report("owned", "#{group_acl.name}: SET ROLE: #{q(conn, "SET ROLE #{spike.write}")}")

      report(
        "owned",
        "#{group_acl.name} sets default privileges as its group: " <>
          q(conn, "ALTER DEFAULT PRIVILEGES GRANT SELECT ON TABLES TO PUBLIC")
      )

      disconnect(conn)

      for role <- [own.name, large.name, group_acl.name, spike.write] do
        report("owned", "#{role} owns: #{owned(role)}")
      end

      sessions = [own, large, group_acl]

      for session <- sessions do
        started = os_now()
        end_role(session)
        report("owned", "#{session.name} ended: #{await_end(owner, session.name, started, 90)}")
      end

      for session <- sessions,
          do: kubectl!(["-n", @data, "delete", "databaserole", session.object, "--wait=false"])

      Process.sleep(15_000)

      blocked =
        for session <- sessions, reduce: [] do
          blocked ->
            present? = role_exists?(session.name)

            report(
              "owned",
              "#{session.name} 15 s after its object's deletion: in pg_roles=#{present?}, " <>
                "object: " <> object_state(session.object)
            )

            if present?, do: blocked ++ [session], else: blocked
        end

      {:ok, keeper} = await_connect(pod, {spike.keeper, keeper_password}, 120)

      report(
        "owned",
        "#{spike.keeper}: " <>
          q(
            keeper,
            "SELECT 'signal_backend=' || pg_has_role('pg_signal_backend', 'MEMBER') || " <>
              "' reserved=' || pg_has_role('pg_use_reserved_connections', 'MEMBER') || " <>
              "' schema_usage=' || has_schema_privilege(#{sql_literal(spike.schema)}, 'USAGE')"
          )
      )

      for session <- blocked do
        started = os_now()
        keeper_in_roles(spike, [session.name])

        member =
          await_value(90, fn ->
            q(
              owner,
              "SELECT count(*) FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid " <>
                "JOIN pg_roles r ON r.oid = m.member WHERE g.rolname = " <>
                "#{sql_literal(session.name)} AND r.rolname = #{sql_literal(spike.keeper)}"
            ) == "ok: 1"
          end)

        report(
          "owned",
          "#{spike.keeper} made a member of #{session.name}: after #{elapsed(member, started)} " <>
            "ms; membership: " <> membership(spike.keeper)
        )

        report(
          "owned",
          "the keeper reads the schema meanwhile: #{q(keeper, "SELECT count(*) FROM #{table}")}"
        )

        report(
          "owned",
          "the keeper, DROP OWNED BY #{session.name}: #{q(keeper, "DROP OWNED BY #{session.name}")}"
        )

        report("owned", "#{session.name} owns then: #{owned(session.name)}")

        started = os_now()
        touch(session.object)
        gone = time_until_gone(owner, session.name, 120, started)

        report(
          "owned",
          "#{session.name} gone after the keeper's DROP OWNED and a touch, ms: #{inspect(gone)}"
        )

        report("owned", "#{session.object} then: " <> object_state(session.object))

        touch(object_name(spike.keeper))
        Process.sleep(3_000)

        report(
          "owned",
          "the keeper's object, its inRoles naming the role that is gone: " <>
            object_state(object_name(spike.keeper))
        )

        keeper_in_roles(spike, [])
        Process.sleep(3_000)

        report(
          "owned",
          "the keeper's object, the name taken out: " <> object_state(object_name(spike.keeper))
        )
      end

      report("owned", "#{spike.write}, the group, owns after: #{owned(spike.write)}")

      if oid != "" do
        next = open_session(spike, spike.write, in_minutes(30), "owned")
        {:ok, conn} = connect(pod, next.login)

        report(
          "owned",
          "the next write session reads the group's large object: " <>
            q(conn, "SELECT convert_from(lo_get(#{oid}), 'UTF8')")
        )

        report(
          "owned",
          "and unlinks it (rolled back): " <>
            q(conn, "BEGIN") <>
            " " <>
            q(conn, "SELECT lo_unlink(#{oid})") <> " " <> q(conn, "ROLLBACK")
        )

        disconnect(conn)
      end

      Enum.each([owner, keeper], &disconnect/1)
    end)
  end

  # Measured in runs 43403512258 and 43431583575 (#1538); the third run measures 2 and 5.
  @tag skip: "measured in the first two runs"
  test "3 and 4 · the keeper's sign-in, and every pod of an instance of two", spike do
    t = spike.throwaway
    # Here, not in setup_all's clean-up: ExUnit bounds a setup_all's on_exit by the run's
    # --timeout, 60 s in CI's Cluster job, and a test's by this module's tag.
    on_exit(fn -> clean_up_throwaway(spike) end)
    create!([throwaway(spike)], spike.dir)

    started = os_now()

    await("the throwaway Cluster #{t} did not get two ready instances", 900, fn ->
      kubectl!(["-n", @data, "get", "cluster", t, "-o", "jsonpath={.status.readyInstances}"])
      |> last_line() == "2"
    end)

    status =
      Jason.decode!(kubectl_stdout!(["-n", @data, "get", "cluster", t, "-o", "json"]))["status"]

    primary = status["currentPrimary"]
    standby = Enum.find(status["instanceNames"], &(&1 != primary))

    report(
      "throwaway",
      "#{t} ready after #{os_now() - started} ms: primary #{primary}, standby #{standby}"
    )

    # Q3: the keeper's role, its certificate, and pg_hba by podSelectorRefs.
    create!(
      role(
        spike,
        spike.cert_keeper,
        %{
          "login" => true,
          "disablePassword" => true,
          "connectionLimit" => 3,
          "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"],
          "clientCertificate" => %{"enabled" => true}
        },
        nil,
        t
      ),
      spike.dir
    )

    object = object_name(spike.cert_keeper)
    started = os_now()

    issued =
      await_value(180, fn ->
        case kubectl_stdout(["-n", @data, "get", "secret", "#{object}-client-cert", "-o", "json"]) do
          {json, _stderr, 0} -> Jason.decode!(json)
          _other -> nil
        end
      end)

    report("keeper", "Secret #{object}-client-cert after #{elapsed(issued, started)} ms")
    cert_secret = if issued, do: elem(issued, 0)
    report("keeper", "the object: " <> object_state(object))

    report(
      "keeper",
      "the role on #{primary}: " <>
        superuser!(
          "SELECT 'login=' || rolcanlogin || ' connlimit=' || rolconnlimit || ' password_null=' || " <>
            "(rolpassword IS NULL) || ' memberof=' || coalesce((SELECT string_agg(g.rolname, ',') " <>
            "FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid WHERE m.member = a.oid), '') " <>
            "FROM pg_authid a WHERE rolname = #{sql_literal(spike.cert_keeper)}",
          primary
        )
    )

    {crt, key} =
      case cert_secret do
        %{"data" => %{"tls.crt" => _crt, "tls.key" => _key} = data, "metadata" => metadata} ->
          report(
            "keeper",
            "its keys: #{Enum.join(Enum.sort(Map.keys(data)), ", ")}; type #{cert_secret["type"]}; " <>
              "owner: #{inspect(Enum.map(metadata["ownerReferences"] || [], &{&1["kind"], &1["name"]}))}"
          )

          report(
            "keeper",
            "its certificate: " <> describe_certificate(Base.decode64!(data["tls.crt"]))
          )

          {data["tls.crt"], data["tls.key"]}

        other ->
          report(
            "keeper",
            "no tls.crt and tls.key to use: #{inspect(other && Map.keys(other["data"] || %{}))}"
          )

          {"", ""}
      end

    report("pg_hba", "on #{primary}, no pod matches the selector: " <> hba(primary))

    create!([client_pod(spike, spike.keeper_pod, %{@keeper_label => spike.suffix})], spike.dir)

    await("the keeper's pod did not start", 180, fn ->
      pod_phase(spike.keeper_pod) == "Running"
    end)

    started = os_now()
    keeper_ip = pod_ip(spike.keeper_pod)

    listed =
      await_value(180, fn ->
        polled(
          "SELECT count(*) FROM pg_hba_file_rules WHERE address = #{sql_literal(keeper_ip)}",
          primary
        ) not in ["0", ""]
      end)

    report(
      "pg_hba",
      "the keeper's pod #{keeper_ip} in pg_hba on #{primary} after #{elapsed(listed, started)} ms"
    )

    report("pg_hba", "on #{primary}, the keeper's pod running: " <> hba(primary))
    report("pg_hba", "on #{standby}, the keeper's pod running: " <> hba(standby))
    Process.sleep(5_000)

    keeper = fn pod, host, password, with_cert?, query ->
      {c, k} = if with_cert?, do: {crt, key}, else: {"", ""}
      pod_sql(pod, [host, spike.cert_keeper, password, c, k, query])
    end

    whoami =
      "SELECT current_user || ' ssl=' || s.ssl || ' client_dn=' || coalesce(s.client_dn, '') || " <>
        "' recovery=' || pg_is_in_recovery() FROM pg_stat_ssl s WHERE s.pid = pg_backend_pid()"

    for {why, pod, password, cert?} <- [
          {"from the keeper's pod, with the certificate", spike.keeper_pod, "", true},
          {"from another pod, with the same certificate", spike.client, "", true},
          {"from the keeper's pod, with a password", spike.keeper_pod, random(16), false},
          {"from another pod, with a password", spike.client, random(16), false}
        ] do
      report(
        "keeper sign-in",
        "#{why}: #{outcome(keeper.(pod, "#{t}-rw", password, cert?, whoami))}"
      )
    end

    # Q4: what reaches each pod, for a client with no access to the cluster's API.
    services =
      Jason.decode!(
        kubectl_stdout!([
          "-n",
          @data,
          "get",
          "services",
          "-l",
          "cnpg.io/cluster=#{t}",
          "-o",
          "json"
        ])
      )

    for service <- services["items"] do
      spec = service["spec"]

      report(
        "pods",
        "service #{service["metadata"]["name"]}: type=#{spec["type"]} clusterIP=#{spec["clusterIP"]} " <>
          "publishNotReadyAddresses=#{inspect(spec["publishNotReadyAddresses"])} selector=#{inspect(spec["selector"])}"
      )
    end

    pods =
      Jason.decode!(
        kubectl_stdout!([
          "-n",
          @data,
          "get",
          "pods",
          "-l",
          "cnpg.io/podRole=instance,cnpg.io/cluster=#{t}",
          "-o",
          "json"
        ])
      )

    ips =
      for pod <- pods["items"], into: %{} do
        report(
          "pods",
          "pod #{pod["metadata"]["name"]}: ip=#{pod["status"]["podIP"]} role=#{pod["metadata"]["labels"]["cnpg.io/instanceRole"]} " <>
            "hostname=#{inspect(pod["spec"]["hostname"])} subdomain=#{inspect(pod["spec"]["subdomain"])}"
        )

        {pod["status"]["podIP"], pod["metadata"]["name"]}
      end

    report("pods", "CloudNativePG's operator configuration: " <> operator_configuration())

    names =
      Enum.join(
        [
          "#{t}-rw",
          "#{t}-ro",
          "#{t}-r",
          "#{t}-any",
          primary,
          standby,
          "#{primary}.#{t}-any",
          "#{standby}.#{t}-any",
          "#{primary}.#{t}-any.#{@data}.svc.cluster.local"
        ],
        " "
      )

    {dns, _status} =
      in_pod(
        spike.client,
        """
        read -r names
        for name in $names; do
          printf '%s => %s\\n' "$name" "$(getent ahostsv4 "$name" | awk '{print $1}' | sort -u | tr '\\n' ' ')"
        done
        echo "service account token: $(ls /var/run/secrets/kubernetes.io/serviceaccount 2>&1 | tr '\\n' ' ')"
        """,
        names <> "\n"
      )

    for line <- String.split(dns, "\n", trim: true),
        do: report("pods", "from a pod with no API access: #{line}")

    session =
      new_session(spike, nil, DateTime.add(DateTime.utc_now(), 240, :second),
        cluster: t,
        batch: "standby"
      )

    started = os_now()
    create!([session.secret, session.role], spike.dir)
    signed = sign_in_batch(spike.client, "#{t}-rw", [session], 150)

    report(
      "standby",
      "a session's role on #{t}: #{describe_sign_in(signed[session.name], started)}"
    )

    for service <- ["#{t}-rw", "#{t}-ro", "#{t}-r"] do
      reached =
        for _n <- 1..6 do
          {output, status} =
            pod_sql(spike.client, [
              service,
              session.name,
              elem(session.login, 1),
              "",
              "",
              "SELECT host(inet_server_addr())"
            ])

          if status == 0,
            do: Map.get(ips, last_line(output), last_line(output)),
            else: error_line(output)
        end

      report(
        "pods",
        "6 sign-ins through #{service} reached: #{inspect(Enum.frequencies(reached))}"
      )
    end

    held =
      Task.async(fn ->
        pod_sql(spike.client, [
          "#{t}-ro",
          session.name,
          elem(session.login, 1),
          "",
          "",
          "SELECT pg_sleep(600)"
        ])
      end)

    count = "SELECT count(*) FROM pg_stat_activity WHERE usename = #{sql_literal(session.name)}"
    await_value(30, fn -> polled(count, standby) not in ["0", ""] end)

    report(
      "standby",
      "the session's connection through #{t}-ro: on #{standby}=#{superuser!(count, standby)}, " <>
        "on #{primary}=#{superuser!(count, primary)}"
    )

    standby_pid =
      superuser!(
        "SELECT max(pid) FROM pg_stat_activity WHERE usename = #{sql_literal(session.name)}",
        standby
      )

    wait_until(session.valid_until, 3_000)

    expired =
      "FROM pg_stat_activity a JOIN pg_roles r ON r.rolname = a.usename WHERE a.usename = " <>
        "#{sql_literal(session.name)} AND r.rolvaliduntil < now()"

    report(
      "standby",
      "past validUntil, the keeper through #{t}-rw counts its backends: " <>
        outcome(keeper.(spike.keeper_pod, "#{t}-rw", "", true, "SELECT count(*) #{expired}"))
    )

    report(
      "standby",
      "the keeper through #{t}-rw ends the standby's pid #{standby_pid}: " <>
        outcome(
          keeper.(
            spike.keeper_pod,
            "#{t}-rw",
            "",
            true,
            "SELECT pg_terminate_backend(#{standby_pid})"
          )
        )
    )

    report(
      "standby",
      "the keeper through #{t}-ro counts them: " <>
        outcome(keeper.(spike.keeper_pod, "#{t}-ro", "", true, "SELECT count(*) #{expired}"))
    )

    report(
      "standby",
      "the keeper through #{t}-ro ends them: " <>
        outcome(
          keeper.(
            spike.keeper_pod,
            "#{t}-ro",
            "",
            true,
            "SELECT bool_and(pg_terminate_backend(a.pid)) #{expired}"
          )
        )
    )

    case Task.yield(held, 30_000) || Task.shutdown(held, :brutal_kill) do
      {:ok, {output, status}} ->
        report("standby", "the held connection: exit #{status}: #{error_line(output)}")

      _other ->
        report("standby", "the held connection did not end within 30 s")
    end

    started = os_now()
    kubectl!(["-n", @data, "delete", "pod", spike.keeper_pod, "--wait=false"])

    dropped =
      await_value(180, fn ->
        polled(
          "SELECT count(*) FROM pg_hba_file_rules WHERE address = #{sql_literal(keeper_ip)}",
          primary
        ) == "0"
      end)

    report(
      "pg_hba",
      "the keeper's pod deleted: its line gone from #{primary} after #{elapsed(dropped, started)} ms"
    )

    report("pg_hba", "on #{primary}, no pod matches the selector again: " <> hba(primary))
  end

  ## Part 1: opening sessions

  defp measure_one(spike, method, n) do
    session = new_session(spike, group(spike, n), in_minutes(60), batch: batch(method))

    {t0, created_ms} =
      case method do
        :secret_first ->
          create!([session.secret], spike.dir)
          Process.sleep(2_000)
          t0 = os_now()
          create!([session.role], spike.dir)
          {t0, os_now() - t0}

        _other ->
          t0 = os_now()
          create!([session.secret, session.role], spike.dir)
          {t0, os_now() - t0}
      end

    session = Map.put(session, :t0, t0)
    watcher = Task.async(fn -> watch([session], method == :touched, t0 + 150_000) end)
    signed = sign_in_batch(spike.client, "#{@instance}-rw", [session], 150)
    {seen, touched} = Task.await(watcher, :timer.minutes(4))
    result(session, n, created_ms, signed, seen, touched)
  end

  defp measure_at_once(spike, method) do
    sessions =
      for n <- 1..@sessions,
          do:
            new_session(spike, group(spike, n), in_minutes(60), batch: batch({:at_once, method}))

    t0 = os_now()
    create!(Enum.flat_map(sessions, &[&1.secret, &1.role]), spike.dir)
    created_ms = os_now() - t0
    sessions = Enum.map(sessions, &Map.put(&1, :t0, t0))
    watcher = Task.async(fn -> watch(sessions, method == :touched, t0 + 150_000) end)
    signed = sign_in_batch(spike.client, "#{@instance}-rw", sessions, 150)
    {seen, touched} = Task.await(watcher, :timer.minutes(4))

    sessions
    |> Enum.with_index(1)
    |> Enum.map(fn {session, n} -> result(session, n, created_ms, signed, seen, touched) end)
  end

  defp result(session, n, created_ms, signed, seen, touched) do
    sign_in = signed[session.name]

    %{
      n: n,
      name: session.name,
      object: session.object,
      secret: session.secret_name,
      created_ms: created_ms,
      sign_in_ms: if(match?(%{ok?: true}, sign_in), do: sign_in.at - session.t0),
      sign_in: sign_in,
      t0: session.t0,
      transitions: Enum.reverse(Map.get(seen, session.object, [])),
      touched_ms: Map.get(touched, session.object)
    }
  end

  defp summarise(label, results) do
    for r <- results do
      report(
        label,
        "#{r.n}: #{r.name}: create #{r.created_ms} ms, #{describe_sign_in(r.sign_in, r.t0)}" <>
          if(r.touched_ms, do: ", touched at +#{r.touched_ms} ms", else: "") <>
          "; the object: " <> Enum.map_join(r.transitions, "; ", &describe_transition/1)
      )
    end

    values = for r <- results, is_integer(r.sign_in_ms), do: r.sign_in_ms
    missing = Enum.count(results, &is_nil(&1.sign_in_ms))
    over = Enum.count(values, &(&1 > 2_000))

    report(
      label,
      "create to first sign-in, ms: #{summary(values)}; past 2 s: #{over}; never signed in: #{missing}"
    )

    applied =
      for r <- results,
          ms = first_ms(r.transitions, &(&1[:applied] == true)),
          is_integer(ms),
          do: ms

    report(label, "create to status applied, as seen every 200 ms: #{summary(applied)}")

    listed =
      for r <- results,
          ms = first_ms(r.transitions, &(&1[:secret_in_role] == true)),
          is_integer(ms),
          do: ms

    report(label, "create to the Secret named in the instance's Role: #{summary(listed)}")

    refused =
      Enum.count(results, fn r -> Enum.any?(r.transitions, fn {_ms, s} -> unreadable?(s) end) end)

    report(label, "objects whose status said once that the Secret could not be read: #{refused}")
  end

  defp first_ms(transitions, fun) do
    Enum.find_value(transitions, fn {ms, state} -> if fun.(state), do: ms end)
  end

  # Samples every DatabaseRole and Role in ehos-data every 200 ms until each session's object is
  # applied or `deadline` passes; answers each object's states, as they changed, and when it was
  # touched. With `touch?`, an object whose status says its Secret could not be read is annotated
  # once.
  defp watch(sessions, touch?, deadline), do: watch(sessions, touch?, deadline, %{}, %{})

  defp watch(sessions, touch?, deadline, seen, touched) do
    tick = os_now()
    {objects, granted} = sample(@instance)

    {seen, touched} =
      Enum.reduce(sessions, {seen, touched}, fn session, {seen, touched} ->
        state = state_of(objects[session.object], MapSet.member?(granted, session.secret_name))
        ms = tick - session.t0

        seen =
          Map.update(seen, session.object, [{ms, state}], fn
            [{_ms, ^state} | _rest] = states -> states
            states -> [{ms, state} | states]
          end)

        touched =
          if touch? and not Map.has_key?(touched, session.object) and unreadable?(state) do
            touch(session.object)
            Map.put(touched, session.object, os_now() - session.t0)
          else
            touched
          end

        {seen, touched}
      end)

    applied? =
      Enum.all?(sessions, fn session ->
        match?([{_ms, %{applied: true}} | _rest], seen[session.object])
      end)

    if applied? or os_now() > deadline do
      {seen, touched}
    else
      Process.sleep(max(0, 200 - (os_now() - tick)))
      watch(sessions, touch?, deadline, seen, touched)
    end
  end

  defp sample(cluster_role) do
    case kubectl_stdout([
           "-n",
           @data,
           "get",
           "databaseroles.postgresql.cnpg.io,roles.rbac.authorization.k8s.io",
           "-o",
           "json"
         ]) do
      {json, _stderr, 0} ->
        items = Jason.decode!(json)["items"]

        objects =
          for %{"kind" => "DatabaseRole"} = item <- items,
              into: %{},
              do: {item["metadata"]["name"], item}

        granted =
          for %{"kind" => "Role", "metadata" => %{"name" => ^cluster_role}} = role <- items,
              rule <- role["rules"] || [],
              "secrets" in (rule["resources"] || []),
              name <- rule["resourceNames"] || [],
              into: MapSet.new(),
              do: name

        {objects, granted}

      _other ->
        {%{}, MapSet.new()}
    end
  end

  defp state_of(nil, granted), do: %{exists: false, secret_in_role: granted}

  defp state_of(object, granted) do
    status = object["status"] || %{}

    changed =
      Enum.find_value(status["conditions"] || [], fn condition ->
        if condition["type"] == "PasswordSecretChange", do: condition["message"]
      end)

    %{
      applied: status["applied"],
      message: short(status["message"]),
      secret_change: changed,
      observed: status["observedGeneration"] == object["metadata"]["generation"],
      secret_in_role: granted
    }
  end

  defp unreadable?(state),
    do: state[:applied] == false and is_binary(state[:message]) and state[:message] =~ ~r/secret/i

  defp describe_transition({ms, state}) do
    fields =
      for {key, value} <- Enum.sort(state), not is_nil(value), do: "#{key}=#{inspect(value)}"

    "+#{ms} ms " <> Enum.join(fields, " ")
  end

  defp describe_sign_in(%{ok?: true} = s, t0),
    do: "first sign-in #{s.at - t0} ms after the create, #{s.attempts} attempt(s)"

  defp describe_sign_in(%{ok?: false} = s, t0),
    do: "no sign-in by +#{s.at - t0} ms, #{s.attempts} attempt(s): #{s.error}"

  defp describe_sign_in(nil, _t0), do: "no answer from the sign-in"

  # Every line the instance's pod logged since `since` that names a slow role, and one fast one.
  defp log_lines(label, results, since) do
    {out, _stderr, _status} =
      kubectl_stdout([
        "-n",
        @data,
        "logs",
        "#{@instance}-1",
        "-c",
        "postgres",
        "--since-time=#{since}"
      ])

    {operator_out, _stderr, _status} =
      kubectl_stdout([
        "-n",
        "cnpg-system",
        "logs",
        "-l",
        "app.kubernetes.io/name=cloudnative-pg",
        "--tail=-1",
        "--since-time=#{since}"
      ])

    lines = out |> String.split("\n", trim: true) |> Enum.map(&decode_line/1)
    operator = operator_out |> String.split("\n", trim: true) |> Enum.map(&decode_line/1)

    slow =
      results |> Enum.filter(&(is_nil(&1.sign_in_ms) or &1.sign_in_ms > 2_000)) |> Enum.take(3)

    fast = Enum.find(results, &(is_integer(&1.sign_in_ms) and &1.sign_in_ms <= 2_000))

    for r <- slow ++ List.wrap(fast), do: log_lines_of(label, r, lines, operator)
  end

  defp log_lines_of(label, r, lines, operator) do
    names = [r.object, r.name, r.secret]
    tag = "#{label} log, #{r.name} (#{inspect(r.sign_in_ms)} ms)"

    manager =
      for line <- lines,
          line["logger"] != "postgres",
          String.contains?(line["raw"], names),
          do: describe_line(line, r.t0)

    report(tag, "the instance manager's lines naming it: #{length(manager)}")
    for line <- Enum.take(manager, 8), do: report(tag, "instance: " <> line)

    postgres =
      for line <- lines,
          line["logger"] == "postgres",
          String.contains?(line["raw"], r.name),
          record = line["record"] || %{},
          do: "#{record["message"]} | #{record["detail"]}"

    for {line, count} <- Enum.frequencies(postgres),
        do: report(tag, "postgres, #{count} time(s): #{short(line)}")

    ops =
      for line <- operator, String.contains?(line["raw"], names), do: describe_line(line, r.t0)

    report(tag, "CloudNativePG's operator's lines naming it: #{length(ops)}")
    for line <- Enum.take(ops, 8), do: report(tag, "operator: " <> line)
  end

  defp decode_line(raw) do
    case Jason.decode(raw) do
      {:ok, map} when is_map(map) -> Map.put(map, "raw", raw)
      _other -> %{"raw" => raw}
    end
  end

  defp describe_line(%{"msg" => msg} = line, t0) do
    at =
      case line["ts"] && DateTime.from_iso8601(to_string(line["ts"])) do
        {:ok, ts, _offset} -> "+#{DateTime.to_unix(ts, :millisecond) - t0} ms"
        _other -> inspect(line["ts"])
      end

    extra =
      line
      |> Map.drop(["raw", "msg", "ts", "level", "logger", "caller", "logging_pod"])
      |> Jason.encode!()

    short("#{at} #{line["level"]} #{line["logger"]}: #{msg} #{extra}", 500)
  end

  defp describe_line(line, _t0), do: short(line["raw"], 500)

  # Deletes a batch's objects and waits until its roles are gone: its own alone, since another
  # test may have left a session's role of this run.
  defp delete_batch(spike, batch, results) do
    started = os_now()
    names = Enum.map_join(results, ", ", &sql_literal(&1.name))
    selector = "#{@batch_label}=#{batch},#{@label}=#{spike.suffix}"
    kubectl(["-n", @data, "delete", "databaserole", "-l", selector, "--wait=false"])

    gone =
      await_value(180, fn ->
        polled("SELECT count(*) FROM pg_roles WHERE rolname IN (#{names})") == "0"
      end)

    kubectl(["-n", @data, "delete", "secret", "-l", selector, "--wait=false"])
    report("clean-up", "batch #{batch}: every role dropped after #{elapsed(gone, started)} ms")
  end

  defp batch({:at_once, method}), do: "at-once-#{method}" |> String.replace("_", "-")
  defp batch(method), do: "one-#{method}" |> String.replace("_", "-")

  defp group(spike, n), do: if(rem(n, 2) == 1, do: spike.read, else: spike.write)

  ## Sessions

  defp new_session(spike, group, valid_until, opts) do
    cluster = Keyword.get(opts, :cluster, @instance)
    name = session_name(spike)
    password = random(32)

    [secret, role] =
      role(
        spike,
        name,
        %{
          "login" => true,
          "validUntil" => iso(valid_until),
          "connectionLimit" => Keyword.get(opts, :limit, 3),
          "inRoles" => if(group, do: [group], else: [])
        },
        scram_verifier(password),
        cluster
      )

    batch = %{@batch_label => Keyword.get(opts, :batch, "single")}

    %{
      name: name,
      object: object_name(name),
      secret_name: secret_name(name),
      login: {name, password},
      valid_until: valid_until,
      secret: update_in(secret, ["metadata", "labels"], &Map.merge(&1, batch)),
      role: update_in(role, ["metadata", "labels"], &Map.merge(&1, batch))
    }
  end

  defp open_session(spike, group, valid_until, batch, limit \\ 3) do
    session = new_session(spike, group, valid_until, batch: batch, limit: limit)
    t0 = os_now()
    create!([session.secret, session.role], spike.dir)
    signed = sign_in_batch(spike.client, "#{@instance}-rw", [session], 150)

    case signed[session.name] do
      %{ok?: true, at: at} -> Map.put(session, :sign_in_ms, at - t0)
      other -> flunk("#{session.name} did not sign in: #{inspect(other)}")
    end
  end

  defp end_role(session) do
    kubectl!([
      "-n",
      @data,
      "patch",
      "databaserole",
      session.object,
      "--type=merge",
      "-p",
      Jason.encode!(%{
        "spec" => %{"login" => false, "inRoles" => [], "validUntil" => iso(DateTime.utc_now())}
      })
    ])
  end

  defp keeper_in_roles(spike, extra) do
    kubectl!([
      "-n",
      @data,
      "patch",
      "databaserole",
      object_name(spike.keeper),
      "--type=merge",
      "-p",
      Jason.encode!(%{
        "spec" => %{"inRoles" => ["pg_signal_backend", "pg_use_reserved_connections" | extra]}
      })
    ])
  end

  # Signs each session in at once from `pod`, through `host`.
  defp sign_in_batch(pod, host, sessions, seconds) do
    input =
      Enum.join(
        [host, Integer.to_string(seconds)] ++
          Enum.map(sessions, fn %{login: {name, password}} -> "#{name} #{password}" end),
        "\n"
      ) <> "\n"

    {output, _status} = in_pod(pod, @sign_in_script, input)

    unless output =~ ~r/^(ok|timeout) /m,
      do: report("sign-in", "no answer from #{pod}: #{short(output, 500)}")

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

  # What PostgreSQL shows of a role's end, polled over `conn` from `started` (the runner's clock,
  # which the node shares). Each poll is one `kubectl exec`, so it carries the server's own
  # time: the milliseconds are the server's, and polls come one exec's round trip apart.
  defp await_end(conn, name, started, seconds) do
    deadline = started + :timer.seconds(seconds)

    query =
      "SELECT r.rolcanlogin, coalesce(r.rolvaliduntil <= now(), false), " <>
        "(SELECT count(*) FROM pg_auth_members m WHERE m.member = r.oid), #{@server_ms} " <>
        "FROM (SELECT 1) one LEFT JOIN pg_roles r ON r.rolname = #{sql_literal(name)}"

    Stream.repeatedly(fn -> q(conn, query) end)
    |> Enum.reduce_while(%{polls: 0}, fn answer, seen ->
      seen = Map.update!(seen, :polls, &(&1 + 1))

      {seen, at} = end_poll(seen, answer, started)

      done? =
        Enum.all?([:no_login, :valid_until_past, :no_group], &Map.has_key?(seen, &1)) or
          Map.has_key?(seen, :gone)

      if done? or at > deadline, do: {:halt, seen}, else: {:cont, seen}
    end)
    |> inspect()
  end

  # One poll's answer, added to what was seen, and the server's time of it.
  defp end_poll(seen, "ok: " <> row, started) do
    case String.split(row, "|") do
      ["", _expired, _members, ms] ->
        at = String.to_integer(ms)
        {mark(seen, :gone, true, at - started), at}

      [_login, _expired, _members, ms] = fields ->
        at = String.to_integer(ms)
        {role_state(seen, fields, at - started), at}

      other ->
        {Map.put(seen, :error, Enum.join(other, "|")), os_now()}
    end
  end

  defp end_poll(seen, answer, _started), do: {Map.put(seen, :error, answer), os_now()}

  defp role_state(seen, [login, expired, members, _ms], ms) do
    seen
    |> mark(:no_login, login == "f", ms)
    |> mark(:valid_until_past, expired == "t", ms)
    |> mark(:no_group, members == "0", ms)
    |> Map.put(:last, "login=#{login} valid_until_past=#{expired} memberships=#{members}")
  end

  defp mark(seen, key, true, ms), do: Map.put_new(seen, key, ms)
  defp mark(seen, _key, _false, _ms), do: seen

  # When the role is gone, in the server's milliseconds from `started`, or :still_there.
  defp time_until_gone(conn, name, seconds, started) do
    deadline = started + :timer.seconds(seconds)
    query = "SELECT count(*), #{@server_ms} FROM pg_roles WHERE rolname = #{sql_literal(name)}"

    Stream.repeatedly(fn -> q(conn, query) end)
    |> Enum.find_value(fn
      "ok: 0|" <> ms -> String.to_integer(ms) - started
      _other -> if os_now() > deadline, do: :still_there
    end)
  end

  defp owned(role) do
    superuser!(
      "SELECT 'large_objects=' || (SELECT count(*) FROM pg_largeobject_metadata WHERE lomowner = " <>
        "r.oid) || ' default_acls=' || (SELECT count(*) FROM pg_default_acl WHERE defaclrole = " <>
        "r.oid) || ' shared_dependencies=' || (SELECT count(*) FROM pg_shdepend WHERE " <>
        "refobjid = r.oid AND refclassid = 'pg_authid'::regclass) FROM pg_roles r WHERE " <>
        "r.rolname = #{sql_literal(role)}"
    )
  end

  defp membership(role) do
    superuser!(
      "SELECT string_agg(g.rolname || ' inherit=' || m.inherit_option || ' set=' || " <>
        "m.set_option || ' admin=' || m.admin_option, ', ') FROM pg_auth_members m JOIN " <>
        "pg_roles g ON g.oid = m.roleid JOIN pg_roles r ON r.oid = m.member WHERE " <>
        "r.rolname = #{sql_literal(role)}"
    )
  end

  ## Sessions of psql held in a client pod

  # A psql of `login`'s in `pod`, through the instance's -rw service, that runs in the pod's
  # background and reads its statements from a FIFO, which a `sleep` holds open so that psql never
  # reads its end. Each statement is one short `kubectl exec` that writes it to the FIFO and waits
  # for its answer in psql's output file.
  #
  # Run 43403512258 held Postgrex over `kubectl port-forward`, which ended after the first
  # connection it carried closed; run 43431583575 fed psql over `kubectl exec -i`, and each psql
  # ended after its first statement.
  @start_session_script ~S"""
  read -r PGPASSWORD
  read -r dir
  read -r conninfo
  export PGPASSWORD
  mkdir -p "$dir"
  mkfifo "$dir/in"
  : > "$dir/out"
  setsid sleep infinity 3<>"$dir/in" </dev/null >/dev/null 2>&1 &
  echo $! > "$dir/holder"
  # The pod's PID 1 is `sleep`, which reaps no child: a subshell waits for psql and writes its
  # exit status, which is how a statement learns that psql ended.
  (
    PGCONNECT_TIMEOUT=5 setsid stdbuf -oL -eL psql -X -w -t -A "$conninfo" \
      < "$dir/in" > "$dir/out" 2>&1 &
    echo $! > "$dir/pid"
    wait $!
    echo $? > "$dir/exit"
  ) </dev/null >/dev/null 2>&1 &
  """

  # Writes one statement, from stdin's second line, to the session in the first line's directory,
  # and prints its answer: the output after the statement until a marker that psql echoes. Exit
  # 3 when psql ended first (or the session is gone), 4 after 30 s.
  @statement_script ~S"""
  read -r dir
  read -r sql
  marker="__spike_$RANDOM$RANDOM__"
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

  defp connect(pod, {name, password}) do
    conn = %{pod: pod, dir: "/tmp/spike-sessions/#{System.unique_integer([:positive])}"}

    conninfo =
      "host=#{@instance}-rw user=#{name} dbname=apps sslmode=require " <>
        "application_name=#{@application}"

    {output, status} =
      in_pod(pod, @start_session_script, Enum.join([password, conn.dir, conninfo], "\n") <> "\n")

    # A test that fails leaves no session open for the next one.
    on_exit(fn -> disconnect(conn) end)

    case {status, q(conn, "SELECT 'ready'")} do
      {0, "ok: ready"} ->
        {:ok, conn}

      {_status, answer} ->
        # psql writes why it could not sign in before the first statement's output starts.
        {said, _status} = in_pod(pod, ~s|read -r dir; cat "$dir/out"|, conn.dir <> "\n")
        disconnect(conn)
        {:error, "#{answer} #{short(error_line(said))} #{short(output)}"}
    end
  end

  defp connect_outcome(pod, {name, password}) do
    case pod_sql(pod, ["#{@instance}-rw", name, password, "", "", "SELECT 1"]) do
      {_output, 0} -> "ok"
      {output, _status} -> "refused: " <> error_line(output)
    end
  end

  defp await_connect(pod, login, seconds) do
    deadline = os_now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> connect_outcome(pod, login) end)
    |> Enum.find(fn answer ->
      answer == "ok" or os_now() > deadline or (Process.sleep(500) && false)
    end)
    |> case do
      "ok" -> connect(pod, login)
      refused -> {:error, refused}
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

  # Runs `statement` in the session, and answers `ok: <rows and tags, / between lines>`, the
  # error PostgreSQL gave, or how psql ended. A session whose statement times out is ended, so
  # its answer cannot join the next one.
  defp q(%{pod: pod, dir: dir} = conn, statement) do
    {output, status} = in_pod(pod, @statement_script, "#{dir}\n#{statement}\n", 60)

    case status do
      0 ->
        answer(output)

      3 ->
        "exit: psql ended: " <> short(error_line(output))

      4 ->
        disconnect(conn)
        "timeout, the session closed: " <> short(output)

      # kubectl failed or timed out after the statement may have been written: its answer would
      # join the next one.
      other ->
        disconnect(conn)
        "exit #{other}, the session closed: " <> short(error_line(output))
    end
  end

  defp answer(text) do
    lines = String.split(text, "\n", trim: true)

    case Enum.find_value(lines, &Regex.run(~r/(ERROR|FATAL):.*/, &1)) do
      [error | _groups] -> error
      nil -> "ok: " <> Enum.join(lines, " / ")
    end
  end

  defp run_all(topic, conns, statements) do
    for {key, statement} <- statements,
        do: report(topic, "#{key}: #{statement}: #{q(conns[key], statement)}")
  end

  ## The throwaway Cluster and the pods

  defp throwaway(spike) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "Cluster",
      "metadata" => %{
        "name" => spike.throwaway,
        "namespace" => @data,
        "labels" => %{@label => spike.suffix}
      },
      "spec" => %{
        "instances" => 2,
        "imageName" => spike.image,
        "enableSuperuserAccess" => false,
        "bootstrap" => %{"initdb" => %{"database" => "apps", "owner" => "apps_owner"}},
        "podSelectorRefs" => [
          %{
            "name" => "keeper",
            "selector" => %{"matchLabels" => %{@keeper_label => spike.suffix}}
          }
        ],
        "postgresql" => %{
          "parameters" => %{"shared_buffers" => "32MB"},
          "pg_hba" => [
            "hostssl apps #{spike.cert_keeper} ${podselector:keeper} cert",
            "host all #{spike.cert_keeper} all reject",
            "hostssl apps all all scram-sha-256",
            "host all all all reject"
          ]
        },
        "storage" => %{"size" => "512Mi"},
        "resources" => %{
          "requests" => %{"cpu" => "50m", "memory" => "128Mi"},
          "limits" => %{"memory" => "256Mi"}
        }
      }
    }
  end

  # The spike's pods reach every instance's pods on 5432, and the throwaway's pods each other.
  defp network_policies(spike) do
    clients = %{"matchLabels" => %{@client_label => spike.suffix}}
    instances = %{"matchLabels" => %{"cnpg.io/podRole" => "instance"}}
    throwaway = %{"matchLabels" => %{"cnpg.io/cluster" => spike.throwaway}}
    port = [%{"port" => 5432, "protocol" => "TCP"}]

    [
      network_policy(spike, "to-instances", %{
        "podSelector" => instances,
        "policyTypes" => ["Ingress"],
        "ingress" => [%{"from" => [%{"podSelector" => clients}], "ports" => port}]
      }),
      network_policy(spike, "from-clients", %{
        "podSelector" => clients,
        "policyTypes" => ["Egress"],
        "egress" => [%{"to" => [%{"podSelector" => instances}], "ports" => port}]
      }),
      network_policy(spike, "throwaway", %{
        "podSelector" => throwaway,
        "policyTypes" => ["Ingress", "Egress"],
        "ingress" => [%{"from" => [%{"podSelector" => throwaway}]}],
        "egress" => [%{"to" => [%{"podSelector" => throwaway}]}]
      })
    ]
  end

  defp network_policy(spike, name, spec) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{
        "name" => "ehos-spike-#{spike.suffix}-#{name}",
        "namespace" => @data,
        "labels" => %{@label => spike.suffix}
      },
      "spec" => spec
    }
  end

  # PostgreSQL's image, restricted as ehos-data requires, with no service account's token.
  defp client_pod(spike, name, labels) do
    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => name,
        "namespace" => @data,
        "labels" => Map.merge(%{@label => spike.suffix, @client_label => spike.suffix}, labels)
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
            "image" => spike.image,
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

  defp pod_phase(pod) do
    {output, _status} =
      kubectl(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])

    last_line(output)
  end

  defp pod_ip(pod),
    do:
      kubectl!(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.podIP}"]) |> last_line()

  defp hba(pod) do
    superuser!(
      "SELECT string_agg(line_number || ': ' || coalesce(type, '?') || ' ' || " <>
        "coalesce(array_to_string(database, ','), '?') || ' ' || " <>
        "coalesce(array_to_string(user_name, ','), '?') || ' ' || coalesce(address, '') || " <>
        "coalesce('/' || netmask, '') || ' ' || coalesce(auth_method, '') || " <>
        "coalesce(' error=' || error, ''), ' | ' ORDER BY line_number) FROM pg_hba_file_rules",
      pod
    )
  end

  defp operator_configuration do
    {json, _stderr, _status} =
      kubectl_stdout(["-n", "cnpg-system", "get", "configmaps,deployments", "-o", "json"])

    items =
      case Jason.decode(json) do
        {:ok, %{"items" => items}} -> items
        _other -> []
      end

    data =
      for %{"kind" => "ConfigMap"} = cm <- items,
          {key, value} <- cm["data"] || %{},
          key =~ ~r/SERVICE|INHERITED|WATCH/,
          do: "#{cm["metadata"]["name"]}: #{key}=#{value}"

    env =
      for %{"kind" => "Deployment"} = d <- items,
          container <- d["spec"]["template"]["spec"]["containers"],
          var <- container["env"] || [],
          var["name"] =~ ~r/SERVICE|CONFIG/,
          do: "#{var["name"]}=#{var["value"] || inspect(var["valueFrom"])}"

    Enum.join(data ++ env, "; ")
    |> then(&if(&1 == "", do: "no setting names a service (CREATE_ANY_SERVICE unset)", else: &1))
  end

  defp describe_certificate(pem) do
    [{:Certificate, der, _encrypted} | _rest] = :public_key.pem_decode(pem)

    {:OTPCertificate, certificate, _algorithm, _signature} =
      :public_key.pkix_decode_cert(der, :otp)

    {:Validity, not_before, not_after} = tbs(certificate, :validity)

    days =
      try do
        div(
          :pubkey_cert.time_str_2_gregorian_sec(not_after) -
            :pubkey_cert.time_str_2_gregorian_sec(not_before),
          86_400
        )
      rescue
        _error -> "?"
      end

    usages =
      for {:Extension, id, _critical, value} <- tbs(certificate, :extensions) || [],
          id in [{2, 5, 29, 15}, {2, 5, 29, 37}],
          do: inspect(value)

    "subject=#{rdn(tbs(certificate, :subject))} issuer=#{rdn(tbs(certificate, :issuer))} " <>
      "notBefore=#{elem(not_before, 1)} notAfter=#{elem(not_after, 1)} lifetime_days=#{days} " <>
      "usages=#{Enum.join(usages, " ")}"
  end

  defp rdn({:rdnSequence, sets}) do
    names = %{{2, 5, 4, 3} => "CN", {2, 5, 4, 10} => "O", {2, 5, 4, 11} => "OU"}

    for set <- sets, {:AttributeTypeAndValue, oid, value} <- set, into: [] do
      "#{Map.get(names, oid, inspect(oid))}=#{rdn_value(value)}"
    end
    |> Enum.join(",")
  end

  defp rdn_value({_kind, value}) when is_list(value) or is_binary(value), do: to_string(value)
  defp rdn_value(value) when is_binary(value), do: value
  defp rdn_value(value), do: inspect(value)

  ## kubectl, psql and the instance's superuser

  # Runs `script` with bash in `pod` in ehos-data, its stdin `input`; kubectl is ended after
  # `seconds`, so a stalled exec does not hold the test.
  defp in_pod(pod, script, input, seconds \\ 600) do
    local =
      ~s|printf '%s' "$INPUT" \| timeout #{seconds} kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -- bash -c "$SCRIPT"|

    System.cmd("sh", ["-c", local],
      env: [{"INPUT", input}, {"SCRIPT", script}],
      stderr_to_stdout: true
    )
  end

  defp pod_sql(pod, [_host, _user, _password, _crt, _key, _query] = lines),
    do: in_pod(pod, @psql_script, Enum.join(lines, "\n") <> "\n")

  defp touch(object) do
    kubectl([
      "-n",
      @data,
      "annotate",
      "databaserole",
      object,
      "#{@label}-touch=#{System.unique_integer([:positive])}",
      "--overwrite"
    ])
  end

  defp object_state(object) do
    case kubectl_stdout(["-n", @data, "get", "databaserole", object, "-o", "json"]) do
      {json, _stderr, 0} ->
        decoded = Jason.decode!(json)

        Jason.encode!(%{
          generation: decoded["metadata"]["generation"],
          deletionTimestamp: decoded["metadata"]["deletionTimestamp"],
          finalizers: decoded["metadata"]["finalizers"],
          status: decoded["status"]
        })

      {_stdout, stderr, _status} ->
        String.trim(stderr)
    end
  end

  defp role_exists?(name),
    do: superuser!("SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(name)}") == "1"

  # A role of the spike's, with a password Secret when `password` is given, dropped with its object.
  defp role(spike, name, spec, password \\ nil, cluster \\ @instance) do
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
            "cluster" => %{"name" => cluster},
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

  # ehos_s_ and 20 characters, as D-171 names a session's role; the first 8 are the run's suffix,
  # so the clean-up finds a role whose object is gone.
  defp session_name(spike), do: "ehos_s_#{spike.suffix}#{random(12)}"

  defp object_name(name), do: String.replace(name, "_", "-")
  defp secret_name(name), do: "spike-" <> object_name(name)

  defp create!(manifests, dir) do
    # Removed at once: the manifests hold verifiers and passwords.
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

  # Everything the spike made, in few calls, since ExUnit bounds this on_exit by the run's timeout:
  # its pods, its roles' objects, then, as the superuser, every connection the spike opened, its
  # schema and its roles, the finalizer of any object CloudNativePG could not finish, and last the
  # throwaway Cluster, its Secrets and the network rules.
  defp clean_up(spike) do
    selector = "#{@label}=#{spike.suffix}"
    kubectl(["-n", @data, "delete", "pod", "-l", selector, "--wait=false", "--grace-period=1"])
    kubectl(["-n", @data, "delete", "databaserole", "-l", selector, "--wait=false"])

    {output, status} =
      superuser("""
      DO $$
      DECLARE r text;
      BEGIN
        PERFORM pg_terminate_backend(pid) FROM pg_stat_activity
          WHERE application_name LIKE '#{@application}%' AND pid <> pg_backend_pid();
        DROP SCHEMA IF EXISTS #{spike.schema} CASCADE;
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

    # Again, in case the throwaway's test did not get to its own clean-up.
    kubectl(["-n", @data, "delete", "cluster", "-l", selector, "--wait=false"])
    release_throwaway(spike)
    kubectl(["-n", @data, "delete", "secret,networkpolicy", "-l", selector, "--wait=false"])
    report("clean-up", "left with the spike's label: " <> leftovers(selector))
    File.rm_rf!(spike.dir)
  end

  # The Cluster first: EHOS's operator writes a DatabaseRole for `ehos_sessions` and a Database
  # on every Cluster in ehos-data (D-171, step 3a), the throwaway's too, without the spike's
  # label, and stops once the Cluster is being deleted. A pass the operator listed before the
  # delete can still write them once more, so they are released again after its 30 s period.
  defp clean_up_throwaway(spike) do
    kubectl(["-n", @data, "delete", "cluster", spike.throwaway, "--wait=false"])

    kubectl([
      "-n",
      @data,
      "delete",
      "pod",
      spike.keeper_pod,
      "--wait=false",
      "--ignore-not-found"
    ])

    release_throwaway(spike)
    Process.sleep(35_000)
    release_throwaway(spike)

    kubectl([
      "-n",
      @data,
      "delete",
      "secret",
      "#{object_name(spike.cert_keeper)}-client-cert",
      "--ignore-not-found",
      "--wait=false"
    ])

    report(
      "clean-up",
      "objects for #{spike.throwaway} left: " <>
        Enum.map_join(throwaway_objects(spike), ", ", fn {kind, name} -> "#{kind}/#{name}" end)
    )
  end

  defp release_throwaway(spike),
    do: for({kind, name} <- throwaway_objects(spike), do: release(kind, name))

  # Every DatabaseRole and Database in ehos-data whose Cluster is the throwaway.
  defp throwaway_objects(spike) do
    case kubectl_stdout([
           "-n",
           @data,
           "get",
           "databaseroles.postgresql.cnpg.io,databases.postgresql.cnpg.io",
           "-o",
           "json"
         ]) do
      {json, _stderr, 0} ->
        for %{"kind" => kind, "metadata" => %{"name" => name}} = item <-
              Jason.decode!(json)["items"],
            get_in(item, ["spec", "cluster", "name"]) == spike.throwaway,
            do: {kind, name}

      {_stdout, stderr, _status} ->
        report("clean-up", "the throwaway's objects could not be listed: #{String.trim(stderr)}")
        []
    end
  end

  # Deletes an object EHOS's operator wrote for the throwaway, and lets it go without its finalizer.
  defp release(kind, name) do
    resource =
      if kind == "Database",
        do: "databases.postgresql.cnpg.io",
        else: "databaseroles.postgresql.cnpg.io"

    kubectl(["-n", @data, "delete", resource, name, "--wait=false"])

    kubectl([
      "-n",
      @data,
      "patch",
      resource,
      name,
      "--type=merge",
      "-p",
      ~s|{"metadata":{"finalizers":null}}|
    ])
  end

  defp leftovers(selector) do
    case kubectl_stdout([
           "-n",
           @data,
           "get",
           "cluster,databaserole,database,pod,networkpolicy,secret",
           "-l",
           selector,
           "-o",
           "name"
         ]) do
      {out, _stderr, 0} -> out |> String.split() |> Enum.join(", ")
      {_out, stderr, _status} -> String.trim(stderr)
    end
  end

  # Runs `query` as `{role, password}`, over TCP and TLS, in apps, inside the instance's pod.
  defp sql({role, password}, query) do
    remote =
      "read -r PGPASSWORD; read -r QUERY; export PGPASSWORD; PGCONNECT_TIMEOUT=5 exec psql " <>
        ~s|"host=127.0.0.1 user=#{role} dbname=apps sslmode=require | <>
        ~s|application_name=#{@application}" | <>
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

  defp await_sql(login, query, seconds) do
    deadline = os_now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> sql(login, query) end)
    |> Enum.find(fn {_output, status} ->
      done? = status == 0 or os_now() > deadline
      unless done?, do: Process.sleep(500)
      done?
    end)
  end

  defp superuser(query, pod \\ "#{@instance}-1") do
    kubectl(
      ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
  end

  # The superuser's answer, or "" when kubectl failed: for a poll, which tries again.
  defp polled(query, pod \\ "#{@instance}-1") do
    case kubectl_stdout(
           ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
             ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
         ) do
      {stdout, _stderr, 0} -> last_line(stdout)
      _other -> ""
    end
  end

  defp superuser!(query, pod \\ "#{@instance}-1") do
    kubectl_stdout!(
      ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  ## Small things

  # Polls `fun` every 200 ms for `seconds`, and answers `{value, epoch ms}` once it is truthy, or
  # nil.
  defp await_value(seconds, fun) do
    deadline = os_now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> {fun.(), os_now()} end)
    |> Enum.find_value(fn
      {value, at} when value not in [nil, false] -> {value, at}
      {_value, at} when at > deadline -> :timeout
      _other -> Process.sleep(200) && nil
    end)
    |> case do
      :timeout -> nil
      found -> found
    end
  end

  defp elapsed({_value, at}, started), do: at - started
  defp elapsed(nil, _started), do: "never"

  defp wait_until(datetime, margin_ms) do
    ms = DateTime.diff(datetime, DateTime.utc_now(), :millisecond) + margin_ms
    if ms > 0, do: Process.sleep(ms)
  end

  defp outcome({output, 0}), do: "ok: #{last_line(output)}"
  defp outcome({output, status}), do: "exit #{status}: #{error_line(output)}"

  defp error_line(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.find(
      List.last(String.split(output, "\n", trim: true), ""),
      &(&1 =~ ~r/ERROR|FATAL|WARNING|denied|error/i)
    )
  end

  defp summary([]), do: "none"

  defp summary(values) do
    sorted = Enum.sort(values)
    count = length(sorted)

    "n=#{count} min=#{List.first(sorted)} median=#{Enum.at(sorted, div(count, 2))} " <>
      "max=#{List.last(sorted)} all=#{inspect(values)}"
  end

  defp short(text, length \\ 240)
  defp short(nil, _length), do: nil
  defp short(text, length), do: String.slice(to_string(text), 0, length)

  defp report(topic, line), do: IO.puts("[spike-3cd] #{topic}: #{line}")

  defp iso(datetime), do: datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp utc_iso_now, do: iso(DateTime.add(DateTime.utc_now(), -1, :second))
  defp in_minutes(n), do: DateTime.add(DateTime.utc_now(), n * 60, :second)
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
