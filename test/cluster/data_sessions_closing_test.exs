defmodule Ehos.Cluster.DataSessionsClosingTest do
  # Stage 14's closing test (docs/plans/stage-14-reaching-an-applications-data-through-ehos.md,
  # step 8; #1668): a person's data session, end to end, as people do it with the released
  # `ehosctl` in terminals of their own, on ledger in production, served by `shared`:
  #
  # 1. a reader runs `ehosctl db connect`, selects, and is refused an insert;
  # 2. a person with no data role, and a reader bound in another environment, are refused, and no
  #    EhosSession is written;
  # 3. a writer inserts with `db connect --write`, and cannot create a table;
  # 4. two sessions through `db tunnel`, one whose role made a large object, each with a
  #    connection through its tunnel and one held from a client in ehos-data that stands in for
  #    the data relay (D-194): with the governance plane
  #    and the operator stopped, at the sessions' end the keeper ends the held connections, the
  #    gateway's tunnels close, and a new sign-in is refused; once the platform runs again, each is
  #    recorded as expired, and its role and the large object are gone;
  # 5. a session ended as the console ends it closes its tunnel, and its connection answers no
  #    more statements;
  # 6. a client other than psql connects through `db tunnel` with what it prints, the CA verified
  #    and channel binding required, and selects;
  # 7. an opening, a refusal and an end are in the audit record, and the session's password is in
  #    nothing EHOS keeps, returns or logs;
  # 8. no role of an instance, but the instance's own, holds a privilege on more than one schema;
  # 9. a session in production ends with the role binding it is held through (D-203, #1930): a
  #    person who manages role bindings binds a reader `ehos.data_reader` there with
  #    `ehosctl role-bindings bind --for … --reason …`, the reader holds a connection through
  #    `ehosctl db connect`, the role binding is shortened, and with the governance plane stopped,
  #    at the session's moved end the keeper ends the connection and a new sign-in is refused.
  #
  # The people are invited, given passwords and bound through the functions the console calls
  # (test/support/cluster/data_sessions_closing.exs), and sign in with `ehosctl login`
  # (Ehos.Ehosctl). The table the sessions read and write is made by ledger's owner role in its
  # schema, as a migration makes one, so the grants of its two groups apply to it (D-171). It is
  # named with its schema: a session's answer names no schema yet, so `ehosctl` sets no
  # `search_path` (#1656).
  #
  # `db connect` starts psql on the terminal it runs in, so it runs in a pseudo-terminal of
  # `script`'s. psql runs the statements of a `PSQLRC` file, which ends with a marker; the test
  # then types `\q` on the terminal, since a `\q` in the file ends only the file. psql 16 or
  # later is needed for `require_auth` (CI's runner has 16).
  #
  # What it needs, besides Stage 7's closing test's (ehosctl's release, ehos.localhost
  # resolving to 127.0.0.1): data.ehos.localhost resolving to 127.0.0.1, `script`, psql 16 or
  # later and `java` 11 or later on the PATH (CI's runner has psql 16 and Java 17), and Maven
  # Central, where point 6 downloads PostgreSQL's JDBC driver.
  #
  # Not async: a test stops the governance plane and the operator. Nothing it prints holds a
  # password, a credential or a sign-in link: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  import Ehos.Ehosctl

  alias Ehos.Dev.Cluster

  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(30)

  @script "test/support/cluster/data_sessions_closing.exs"
  @marker "DATA_SESSIONS_CLOSING"
  @data "ehos-data"
  @instance "shared"
  @schema "ehos_ledger_production"
  @table "#{@schema}.data_closing"
  @app ["ledger", "--env", "production"]

  # Who is bound what on ledger (nil: nothing); those in @elsewhere in `data-closing`, the others
  # in production. Each test takes people of its own, so one open session does not refuse the
  # next, and none passes the ten openings an hour a person has.
  @people %{
    "reader" => "ehos.data_reader",
    "writer" => "ehos.data_writer",
    "outsider" => nil,
    "elsewhere" => "ehos.data_reader",
    "expiring" => "ehos.data_reader",
    "expiring-lo" => "ehos.data_reader",
    "ended" => "ehos.data_reader",
    "client" => "ehos.data_reader",
    "audited" => "ehos.data_reader",
    "manager" => "ehos.application_administrator",
    "shortened" => nil
  }
  @elsewhere ["elsewhere"]

  # Point 6's client: PostgreSQL's JDBC driver, the client family `db tunnel` prints a line of
  # its own for, from Maven Central, checked against the SHA-256 pinned here. Maven Central
  # publishes a SHA-1 alone; this SHA-256 is of the jar whose SHA-1 is the published one.
  @pgjdbc_version "42.7.14"
  @pgjdbc_sha256 "73914527305a40cce504b0d3d90b23caf565136912d607ae8ae7c5895512332c"
  @pgjdbc_url "https://repo1.maven.org/maven2/org/postgresql/postgresql/#{@pgjdbc_version}/postgresql-#{@pgjdbc_version}.jar"

  # A JDBC client of one query, run from source by `java` 11 or later: the URL ehosctl printed,
  # the password from the environment.
  @probe """
  import java.sql.*;

  public class Probe {
    public static void main(String[] args) throws Exception {
      java.util.Properties p = new java.util.Properties();
      p.setProperty("password", System.getenv("PROBE_PASSWORD"));
      p.setProperty("loginTimeout", "30");
      p.setProperty("socketTimeout", "60");
      try (Connection c = DriverManager.getConnection(args[0], p);
           Statement s = c.createStatement();
           ResultSet r = s.executeQuery("SELECT 'rows:' || count(*) FROM " + args[1])) {
        r.next();
        System.out.println(r.getString(1));
      }
    }
  }
  """

  # The application name of point 4's connections held from the relay's stand-in, as hold_on!/2's
  # script names it.
  @held "data-closing-held"

  # What ehosctl's exit code says of a refusal (Ehosctl.Output).
  @refused 3

  # The gateway's check runs every fifteen seconds; a close reaches the client a moment after.
  @check_ms 20_000
  # What a sweep of the keeper needs at most: its interval, 5 s, and its waits, with room.
  @keeper_ms 20_000

  setup_all do
    _deployed = Ehos.FirstDeployment.deploy!()

    for host <- [Cluster.host(), "data.#{Cluster.host()}"] do
      case :inet.getaddr(String.to_charlist(host), :inet) do
        {:ok, {127, 0, 0, 1}} ->
          :ok

        other ->
          flunk("#{host} resolves to #{inspect(other)}, not 127.0.0.1, which ehosctl needs")
      end
    end

    psql_16!()
    if System.find_executable("script") == nil, do: flunk("script is not on the PATH")

    # In the repository rather than a shared temporary directory, the user's alone, as ehosctl
    # asks of where it keeps a sign-in; removed with the sign-ins in it.
    root = Path.expand("_build/cluster-tests/data-closing-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    binary = binary!()

    # Matched without printing it: what does not match would show the passwords in CI's log.
    people =
      case governance_eval!(@script, @marker,
             action: "people",
             run: System.system_time(:millisecond),
             people: @people,
             elsewhere: @elsewhere
           ) do
        %{"people" => %{} = people} when map_size(people) == map_size(@people) -> people
        other -> flunk("#{@script} printed #{inspect(Map.keys(other))}, not the people")
      end

    url = "https://#{Cluster.host()}"

    terminals =
      for {name, person} <- people, into: %{} do
        terminal = terminal!(root, name, binary)
        _signed_in = login!(terminal, url, person)
        {name, terminal}
      end

    # The table, made as ledger's owner role makes its tables: its groups' default privileges
    # give it to them (D-171). Two rows to read.
    primary = primary!(@instance)

    superuser!(primary, """
    SET ROLE #{@schema}_owner;
    DROP TABLE IF EXISTS #{@table};
    CREATE TABLE #{@table} (id bigserial PRIMARY KEY, note text NOT NULL);
    INSERT INTO #{@table} (note) VALUES ('first'), ('second');
    """)

    on_exit(fn -> superuser(primary!(@instance), "DROP TABLE IF EXISTS #{@table}") end)

    %{
      ids: Map.new(people, fn {name, person} -> {name, person["id"]} end),
      terminals: terminals,
      root: root
    }
  end

  test "1. a reader selects through ehosctl db connect, and is refused an insert", c do
    # Another test's writer may have added a row, in whichever order the tests run.
    rows = count!("SELECT count(*) FROM #{@table}")

    output =
      db_connect(c.terminals["reader"], [], """
      SELECT 'rows:' || count(*) FROM #{@table};
      SELECT 'user:' || current_user || ':' || pg_has_role(current_user, '#{@schema}_read', 'MEMBER');
      INSERT INTO #{@table} (note) VALUES ('by a reader');
      """)

    shown = shown(output)

    assert output =~ ~r/Opened the data session [0-9a-f-]{36} on ledger in production, to read/,
           shown

    assert output =~ "rows:#{rows}", shown
    assert output =~ ~r/user:\S+:t/, shown
    assert output =~ "permission denied for table data_closing", shown
    refute output =~ "INSERT 0 1", shown
    assert count!("SELECT count(*) FROM #{@table}") == rows
  end

  test "2. a person without a data role, and one bound in another environment, are refused, and no session object is written",
       c do
    before = session_objects()

    for name <- ["outsider", "elsewhere"] do
      {status, output} = run(c.terminals[name], ["db", "tunnel" | @app])
      assert status == @refused, "#{name}: ehosctl exited #{status}:\n#{shown(output)}"
      refute output =~ "Opened the data session"
    end

    # Another test's ended session may lose its object meanwhile; none is added.
    assert session_objects() -- before == []

    %{"events" => events, "sessions" => sessions} =
      records([c.ids["outsider"], c.ids["elsewhere"]])

    assert sessions == []

    for name <- ["outsider", "elsewhere"] do
      assert Enum.any?(
               events,
               &(match?(
                   %{
                     "action" => "data.session.open",
                     "outcome" => "refused",
                     "capability" => "ehos.data.read"
                   },
                   &1
                 ) and &1["actor_id"] == c.ids[name])
             ),
             "no refusal of #{name}'s opening is recorded"
    end
  end

  test "3. a writer inserts through ehosctl db connect --write, and cannot create a table", c do
    output =
      db_connect(c.terminals["writer"], ["--write"], """
      INSERT INTO #{@table} (note) VALUES ('by a writer');
      CREATE TABLE #{@schema}.by_a_writer (id int);
      CREATE TABLE public.by_a_writer (id int);
      """)

    shown = shown(output)

    assert output =~ ~r/Opened the data session [0-9a-f-]{36} on ledger in production, to write/,
           shown

    assert output =~ "INSERT 0 1", shown
    assert output =~ "permission denied for schema #{@schema}", shown
    assert output =~ "permission denied for schema public", shown

    assert count!("SELECT count(*) FROM #{@table} WHERE note = 'by a writer'") == "1"

    assert count!("SELECT count(*) FROM pg_class WHERE relname = 'by_a_writer'") == "0"
  end

  @tag evidence: "D-178"
  test "4. at its end a session's connections end and its sign-in is refused with the governance plane and the operator stopped, also for a role that made a large object",
       c do
    # A client that stands in for the data relay, the one place the instance admits a session's
    # role from (D-194), made before the sessions open so its start takes none of their time.
    dir = Path.join(System.tmp_dir!(), "data-closing-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    client =
      relay_stand_in!("data-closing-client-#{System.unique_integer([:positive])}", @instance, dir)

    # Longer than what comes before the end: each role applied, up to 30 s each (#1542), a
    # sign-in through each tunnel, one held from the relay's stand-in, and the stop of two
    # Deployments, which their pods' 30 s grace bounds.
    plain = tunnel!(c.terminals["expiring"], ["--ttl", "240s"])
    with_lo = tunnel!(c.terminals["expiring-lo"], ["--ttl", "240s"])

    plain_conn = sign_in(plain)
    lo_conn = sign_in(with_lo)
    %Postgrex.Result{rows: [[oid]]} = Postgrex.query!(lo_conn, "SELECT lo_create(0)", [])
    assert count!("SELECT count(*) FROM pg_largeobject_metadata WHERE oid = #{oid}") == "1"

    # The gateway closes a tunnel at its session's end by itself, so a connection through it says
    # nothing of the keeper. Each role also holds a connection opened from the relay's stand-in,
    # which passes no gateway and which only the keeper ends.
    primary = primary!(@instance)
    held = for session <- [plain, with_lo], do: {session, hold_on!(client, session)}

    replicas = platform_replicas!()
    on_exit(fn -> start_platform!(replicas) end)
    stop_platform!(replicas)

    ends = Enum.max([plain.expires_at, with_lo.expires_at], DateTime)
    first_end = Enum.min([plain.expires_at, with_lo.expires_at], DateTime)

    assert DateTime.compare(DateTime.utc_now(), first_end) == :lt,
           "the governance plane and the operator took until after the sessions' end to stop"

    for {session, port} <- held do
      waited = DateTime.diff(session.expires_at, DateTime.utc_now(), :millisecond) + @keeper_ms
      {status, output, ended_at} = held_end(port, max(waited, @keeper_ms), session)
      assert status != 0, "#{session.user}'s held connection ended on its own: #{output}"

      # Not before its end: the keeper ends a role's connections once its VALID UNTIL has passed.
      # The instance's clock and this machine's may differ by a moment.
      assert DateTime.diff(ended_at, session.expires_at, :millisecond) >= -2_000,
             "#{session.user}'s held connection ended #{DateTime.diff(session.expires_at, ended_at)} s before its end"

      # Nor later than a sweep of the keeper after it, each connection on its own clock.
      assert DateTime.diff(ended_at, session.expires_at, :millisecond) <= @keeper_ms,
             "#{session.user}'s held connection ended #{DateTime.diff(ended_at, session.expires_at)} s after its end"

      assert output =~ "terminating connection due to administrator command",
             "#{session.user}'s held connection ended otherwise than by the keeper: #{output}"
    end

    Process.sleep(max(DateTime.diff(ends, DateTime.utc_now(), :millisecond), 0))
    for conn <- [plain_conn, lo_conn], do: refute(answers?(conn))

    for session <- [plain, with_lo] do
      assert superuser!(primary, backends_of(session.user)) == "0"
      {output, status} = sign_in_on(client, session)
      assert status != 0, "#{session.user} signed in after its end: #{output}"
    end

    start_platform!(replicas)

    await("the sessions were not recorded as expired", 300, fn ->
      %{"events" => events} = records([c.ids["expiring"], c.ids["expiring-lo"]])

      Enum.all?([plain, with_lo], fn session ->
        Enum.any?(
          events,
          &(&1["action"] == "data.session.end" and
              &1["details"]["role"] == session.user and
              &1["details"]["reason"] == "expired")
        )
      end)
    end)

    await("the sessions' roles and the large object were not dropped", 300, fn ->
      count!(
        "SELECT count(*) FROM pg_roles WHERE rolname IN (#{sql_literal(plain.user)}, #{sql_literal(with_lo.user)})"
      ) ==
        "0" and count!("SELECT count(*) FROM pg_largeobject_metadata WHERE oid = #{oid}") == "0"
    end)
  end

  @tag evidence: "FM-20"
  test "5. a session ended as the console ends it closes its tunnel, and its connection answers no more",
       c do
    session = tunnel!(c.terminals["ended"], [])
    conn = sign_in(session)
    assert answers?(conn)

    assert %{"state" => "ended", "end_reason" => "ended"} =
             governance_eval!(@script, @marker, action: "end", session_id: session.id)

    # The gateway's check closes the tunnel, and with it the connection.
    await("the connection still answered after the session's end", div(@check_ms, 1000), fn ->
      not answers?(conn)
    end)

    # A new connection's tunnel is refused for the session's end, which ehosctl says, and exits.
    {_status, output} = provoke_end(session)
    assert output =~ "the data session was ended", shown(output)
  end

  test "6. a client other than psql connects through ehosctl db tunnel with the CA verified and channel binding required",
       c do
    jar = pgjdbc!(c.root)
    session = tunnel!(c.terminals["client"], [])

    # The JDBC URL as ehosctl printed it: verify-ca against the data CA it wrote, and channel
    # binding required, which pgjdbc enforces from 42.7.12.
    assert session.jdbc =~ "sslmode=verify-ca"
    assert session.jdbc =~ "channelBinding=require"

    probe = Path.join(c.root, "Probe.java")
    File.write!(probe, @probe)

    # The password on the environment, never in a command's arguments.
    # Bounded as every call to another program here is: pgjdbc waits forever by default.
    {output, status} =
      System.cmd("timeout", ["180", "java", "-cp", jar, probe, session.jdbc, @table],
        env: [{"PROBE_PASSWORD", session.password}],
        stderr_to_stdout: true
      )

    output = String.replace(output, session.password, "[password]")
    assert status == 0, "the JDBC client failed:\n#{output}"
    assert output =~ ~r/^rows:\d+$/m, output
  end

  test "7. an opening, a refusal and an end are recorded, and the session's password is in nothing EHOS keeps, returns or logs",
       c do
    since = DateTime.utc_now() |> DateTime.add(-5, :second) |> DateTime.to_iso8601()
    session = tunnel!(c.terminals["audited"], [])
    _conn = sign_in(session)

    # The session's object, and its role's DatabaseRole and Secret, which the operator writes from
    # it in ehos-data, while the session is open; the Secret's values decoded.
    object = String.replace(session.user, "_", "-")
    objects = kubectl!(["-n", namespace(), "get", "ehossessions", "-o", "json"])
    database_role = kubectl!(["-n", @data, "get", "databaserole", object, "-o", "json"])

    secret =
      kubectl!(["-n", @data, "get", "secret", "ehos-role-" <> object, "-o", "jsonpath={.data}"])
      |> last_line()
      |> Jason.decode!()
      |> Enum.map_join("\n", fn {_key, value} -> Base.decode64!(value) end)

    {status, listed} = run(c.terminals["audited"], ["db", "sessions", "--mine", "--json"])
    assert status == 0 and listed =~ session.id, shown(listed)

    {refused, _output} = run(c.terminals["outsider"], ["db", "tunnel" | @app])
    assert refused == @refused

    {status, ended} = run(c.terminals["audited"], ["db", "end", session.id, "--json"])
    assert status == 0, shown(ended)
    {_status, rest} = provoke_end(session)
    tunnel_output = session.output <> rest

    %{"events" => events, "sessions" => sessions} =
      records([c.ids["audited"], c.ids["outsider"]])

    audited = c.ids["audited"]

    assert Enum.any?(
             events,
             &match?(
               %{
                 "action" => "data.session.open",
                 "outcome" => "allowed",
                 "subject_id" => ^audited
               },
               &1
             )
           )

    assert Enum.any?(
             events,
             &match?(
               %{
                 "action" => "data.session.end",
                 "outcome" => "allowed",
                 "subject_id" => ^audited
               },
               &1
             )
           )

    assert Enum.any?(
             events,
             &(&1["action"] == "data.session.open" and &1["outcome"] == "refused" and
                 &1["actor_id"] == c.ids["outsider"])
           )

    logs =
      for target <- [
            ["-n", namespace(), "deployment/ehos-governance", "--all-containers"],
            ["-n", namespace(), "deployment/ehos-operator"],
            # Each of the gateway's pods: a tunnel may go through any.
            [
              "-n",
              namespace(),
              "-l",
              "app.kubernetes.io/component=gateway",
              "--prefix",
              "--tail=-1"
            ],
            ["-n", @data, "deployment/ehos-keeper"]
          ],
          do: kubectl!(["logs", "--since-time=#{since}" | target])

    kept = [
      Jason.encode!(events),
      Jason.encode!(sessions),
      objects,
      database_role,
      secret,
      listed,
      ended,
      tunnel_output | logs
    ]

    for {text, where} <-
          Enum.zip(
            kept,
            ~w(audit sessions objects database-role secret listed ended tunnel governance operator
               gateway keeper)
          ) do
      refute String.contains?(text, session.password), "the session's password is in #{where}"
    end
  end

  test "8. no role of an instance, but the instance's own, holds a privilege on more than one schema" do
    for instance <- ["shared", "trial"] do
      assert superuser!(primary!(instance), roles_on_schemas()) == "",
             "#{instance} has roles with privileges on more than one schema"
    end
  end

  # How far from now point 9 moves the reader's role binding's end: room for the watch to move the
  # session's end, the operator to apply it to the session's role, and the governance plane to stop,
  # whose pod's 30 s grace bounds it. Each wait counts its attempts, not seconds, and an attempt
  # runs a command besides its second's pause.
  @shortened_s 240
  # What psql shows when the keeper ends its connection (pg_terminate_backend), and the marker
  # point 9's PSQLRC echoes once psql has connected.
  @terminated "terminating connection due to administrator command"
  @connected "shortened-connected"

  @tag evidence: "D-203"
  test "9. a session in production ends with its shortened role binding: with the governance plane stopped, the keeper ends its connection and a new sign-in is refused",
       c do
    reader = c.ids["shortened"]
    terminal = c.terminals["shortened"]
    reason = "To check that a data session ends with its role binding (D-203)"

    # Bound as a person who manages role bindings there binds it, with an end and a reason.
    %{"role_binding" => bound} =
      json!(c.terminals["manager"], [
        "role-bindings",
        "bind",
        "ehos.data_reader",
        "--to",
        reader,
        "--app",
        "ledger",
        "--env",
        "production",
        "--for",
        "1h",
        "--reason",
        reason
      ])

    assert %{"role" => "ehos.data_reader", "reason" => ^reason, "expires_at" => bound_end} = bound
    assert_in_delta DateTime.diff(at!(bound_end), DateTime.utc_now()), 3_600, 120

    dir = Path.join(System.tmp_dir!(), "data-closing-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    client =
      relay_stand_in!(
        "data-closing-shortened-#{System.unique_integer([:positive])}",
        @instance,
        dir
      )

    # psql holds its connection in a statement that outlasts the session. Through the tunnel: with
    # the governance plane stopped, the gateway keeps an open tunnel to the end it was given when
    # it opened, half an hour on, so only the keeper ends the connection at the moved end.
    rc = Path.join(terminal.dir, "psqlrc-shortened")

    File.write!(rc, """
    \\pset pager off
    SELECT 'user:' || current_user;
    \\echo #{@connected}
    SELECT pg_sleep(900);
    """)

    on_exit(fn -> File.rm(rc) end)
    port = pty!(terminal, ["--ttl", "30m"], rc)
    shown = read_pty(port, "", fn seen -> seen =~ "\n#{@connected}" end)

    {id, user} =
      with true <- shown =~ "\n#{@connected}",
           [_all, id] <- Regex.run(~r/Opened the data session ([0-9a-f-]{36}) /, shown),
           [_all, user] <- Regex.run(~r/user:(\w+)/, shown) do
        {id, user}
      else
        _other -> flunk("ehosctl db connect did not connect:\n#{shown(shown)}")
      end

    session = %{user: user, password: password!(terminal, id)}

    # Its own end first, the role binding's an hour on.
    assert %{"ends_with_role_binding" => false} = listed!(terminal, id)
    {output, status} = sign_in_on(client, session)
    assert status == 0, "#{user} did not sign in before the role binding was shortened: #{output}"

    %{"expires_at" => shortened, "reason" => ^reason} =
      governance_eval!(@script, @marker,
        action: "shorten",
        person_id: reader,
        seconds: @shortened_s
      )

    # The session ends 10 s before its role binding: Ehos.DataAccess's clock margin, which this
    # repeats, so a change of the margin times out both waits below.
    ends = shortened |> at!() |> DateTime.add(-10, :second)

    await("the session's end did not move to its role binding's", 60, fn ->
      listed = listed!(terminal, id)
      listed["ends_with_role_binding"] and same_second?(at!(listed["expires_at"]), ends)
    end)

    primary = primary!(@instance)

    await("#{user} on #{@instance} did not take the moved end as its VALID UNTIL", 90, fn ->
      case superuser!(primary, valid_until(user)) do
        "" -> false
        epoch -> abs(String.to_integer(epoch) - DateTime.to_unix(ends)) <= 1
      end
    end)

    replicas = platform_replicas!(["governance"])
    on_exit(fn -> start_platform!(replicas) end)
    stop_platform!(replicas)

    assert DateTime.compare(DateTime.utc_now(), ends) == :lt,
           "the governance plane took until after the session's end to stop"

    waited = DateTime.diff(ends, DateTime.utc_now(), :millisecond) + @keeper_ms
    {output, ended_at} = shown_at!(port, shown, @terminated, max(waited, @keeper_ms))

    # Not before its end, nor later than a sweep of the keeper after it, as in point 4.
    assert DateTime.diff(ended_at, ends, :millisecond) >= -2_000,
           "#{user}'s connection ended #{DateTime.diff(ends, ended_at)} s before its end"

    assert DateTime.diff(ended_at, ends, :millisecond) <= @keeper_ms,
           "#{user}'s connection ended #{DateTime.diff(ended_at, ends)} s after its end:\n#{shown(output)}"

    if Port.info(port), do: Port.command(port, "\\q\n")

    await("#{user} still had a connection after its end", div(@keeper_ms, 1000), fn ->
      superuser!(primary, backends_of(user)) == "0"
    end)

    {output, status} = sign_in_on(client, session)
    assert status != 0, "#{user} signed in after its end: #{output}"
    assert output =~ "password authentication failed", output

    start_platform!(replicas)

    # Once the governance plane runs again, the role binding is removed and the session recorded
    # as expired.
    await("the role binding was not removed, or the session not recorded as expired", 300, fn ->
      %{"events" => events} = records([reader])

      Enum.any?(
        events,
        &(&1["action"] == "role_binding.expire" and &1["subject_id"] == reader and
            &1["details"]["reason"] == reason)
      ) and
        Enum.any?(
          events,
          &(&1["action"] == "data.session.end" and &1["details"]["role"] == user and
              &1["details"]["reason"] == "expired")
        )
    end)
  end

  ## ehosctl db connect in a pseudo-terminal

  # `db connect` runs psql on its terminal, so it runs in `script`'s pseudo-terminal. psql runs
  # `statements` from its PSQLRC, then echoes a marker; `\q` then reaches it through the terminal,
  # as a person types it, since a `\q` in the PSQLRC ends only the file. Returns what the terminal
  # showed, with its line ends made plain.
  @done "closing-statements-done"

  defp db_connect(terminal, flags, statements) do
    rc = Path.join(terminal.dir, "psqlrc-#{System.unique_integer([:positive])}")
    File.write!(rc, "\\pset pager off\n" <> statements <> "\\echo #{@done}\n")
    port = pty!(terminal, flags, rc)

    try do
      shown = read_pty(port, "", fn seen -> seen =~ "\n#{@done}" end)
      if Port.info(port), do: Port.command(port, "\\q\n")
      read_pty(port, shown, fn _seen -> false end) |> String.replace("\r\n", "\n")
    after
      File.rm(rc)
    end
  end

  # `ehosctl db connect` with `flags` in `script`'s pseudo-terminal, psql reading the PSQLRC `rc`;
  # the port that takes what the terminal shows. It is ended when the test ends.
  defp pty!(terminal, flags, rc) do
    args = [terminal.binary, "db", "connect" | @app ++ flags]

    script_args =
      case :os.type() do
        {:unix, :darwin} -> ["-q", "/dev/null" | args]
        _linux -> ["-q", "-e", "-c", Enum.map_join(args, " ", &quoted/1), "/dev/null"]
      end

    env =
      for {name, value} <- terminal.env ++ [{"PSQLRC", rc}, {"PAGER", nil}, {"PSQL_PAGER", nil}],
          do: {String.to_charlist(name), if(value, do: String.to_charlist(value), else: false)}

    port =
      Port.open({:spawn_executable, System.find_executable("script")}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: script_args,
        env: env,
        cd: String.to_charlist(terminal.dir)
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)
    # Its command line names the binary, which another process that took its number does not.
    on_exit(fn -> stop_program(os_pid, terminal.binary) end)
    port
  end

  # What the terminal showed, until `done?` holds or `script` exits; a session opens within
  # ehosctl's two minutes.
  defp read_pty(port, seen, done?) do
    if done?.(seen) do
      seen
    else
      receive do
        {^port, {:data, data}} -> read_pty(port, seen <> data, done?)
        {^port, {:exit_status, _status}} -> seen
      after
        180_000 -> flunk("ehosctl db connect showed nothing for 180 s:\n#{shown(seen)}")
      end
    end
  end

  # What the terminal showed until it showed `text`, and when, within `ms`.
  defp shown_at!(port, seen, text, ms) do
    if seen =~ text do
      {seen, DateTime.utc_now()}
    else
      receive do
        {^port, {:data, data}} -> shown_at!(port, seen <> data, text, ms)
        {^port, {:exit_status, status}} -> flunk("script exited #{status}:\n#{shown(seen)}")
      after
        ms ->
          flunk(
            "the terminal did not show #{inspect(text)} within #{div(ms, 1000)} s:\n#{shown(seen)}"
          )
      end
    end
  end

  defp quoted(arg), do: "'" <> String.replace(arg, "'", ~S('\'')) <> "'"

  ## ehosctl db tunnel

  # `ehosctl db tunnel` with no terminal: it prints the connection and waits until the session's
  # end, or until a tunnel says it ended. What it printed is read until the connection's last line:
  # each value on a line of its own, its label at the line's start and the value after spaces, as
  # ehosctl's `Output.fields/1` writes it from 0.75.0 on.
  defp tunnel!(terminal, flags) do
    port = open_port(terminal, ["db", "tunnel" | @app ++ flags])
    {:os_pid, os_pid} = Port.info(port, :os_pid)
    on_exit(fn -> stop_program(os_pid, terminal.binary) end)
    output = until_printed(port, "", 150_000)

    [_all, id] = Regex.run(~r/Opened the data session ([0-9a-f-]{36}) /, output)

    printed = fn label ->
      Regex.run(~r/^#{label} +(.+)$/m, output) |> List.last() |> String.trim()
    end

    passfile = Regex.run(~r/in the password file (\S+)/, output) |> List.last()

    %{
      port_ref: port,
      output: output,
      id: id,
      expires_at: expires_at!(terminal, id),
      host: printed.("Host"),
      port: String.to_integer(printed.("Port")),
      database: printed.("Database"),
      user: printed.("User"),
      ca: printed.("CA"),
      jdbc: Regex.run(~r/^JDBC +(\S+)$/m, output) |> List.last(),
      password: passfile |> File.read!() |> String.trim_trailing() |> pgpass_password()
    }
  end

  defp until_printed(port, seen, ms) do
    receive do
      {^port, {:data, data}} ->
        seen = seen <> data
        if seen =~ "Press Ctrl-C", do: seen, else: until_printed(port, seen, ms)

      {^port, {:exit_status, status}} ->
        flunk("ehosctl db tunnel exited #{status}:\n#{shown(seen)}")
    after
      ms ->
        flunk(
          "ehosctl db tunnel printed no connection within #{div(ms, 1000)} s:\n#{shown(seen)}"
        )
    end
  end

  # What it printed after the connection, once it exited.
  defp await_exit(session, ms) do
    port = session.port_ref

    collect = fn collect, seen ->
      receive do
        {^port, {:data, data}} -> collect.(collect, seen <> data)
        {^port, {:exit_status, status}} -> {status, seen}
      after
        ms -> flunk("ehosctl db tunnel did not exit within #{div(ms, 1000)} s:\n#{shown(seen)}")
      end
    end

    collect.(collect, "")
  end

  # A new connection to the session's local port: its tunnel is refused for the session's end,
  # and ehosctl exits on it. What it printed after the connection, and its exit status.
  # ehosctl may have exited already, on the gateway's close of an open tunnel for the end.
  defp provoke_end(session) do
    _connected = :gen_tcp.connect(~c"127.0.0.1", session.port, [:binary, active: false], 5_000)
    await_exit(session, 30_000)
  end

  # A program the test started, and what it started, ended from on_exit, where the test's process
  # and its port are gone: closing a port ends neither Burrito's wrapper nor the BEAM it runs
  # (Ehos.Ehosctl). Only while `pid` still runs `program`, so a process that took the number of
  # one that exited is left alone. Children first, then the process.
  defp stop_program(pid, program) do
    case System.cmd("ps", ["-p", Integer.to_string(pid), "-o", "command="],
           stderr_to_stdout: true
         ) do
      {command, 0} -> if String.contains?(command, program), do: stop_tree(Integer.to_string(pid))
      {_none, _status} -> :ok
    end

    :ok
  end

  defp stop_tree(pid) do
    case System.find_executable("pgrep") do
      nil ->
        :ok

      pgrep ->
        for child <- pgrep |> System.cmd(["-P", pid]) |> elem(0) |> String.split(),
            do: stop_tree(child)
    end

    System.cmd("kill", ["-TERM", pid], stderr_to_stdout: true)
  end

  defp open_port(terminal, args) do
    env =
      for {name, value} <- terminal.env,
          do: {String.to_charlist(name), if(value, do: String.to_charlist(value), else: false)}

    Port.open({:spawn_executable, String.to_charlist(terminal.binary)}, [
      :binary,
      :exit_status,
      :stderr_to_stdout,
      args: args,
      env: env,
      cd: String.to_charlist(terminal.dir)
    ])
  end

  # When the session ends, to the second, as `ehosctl db sessions --mine --json` lists it: the
  # tunnel's own line names only the minute.
  defp expires_at!(terminal, id) do
    %{"sessions" => sessions} = json!(terminal, ["db", "sessions", "--mine"])

    with %{"expires_at" => at} <- Enum.find(sessions, &(&1["id"] == id)),
         {:ok, expires_at, _offset} <- DateTime.from_iso8601(at) do
      expires_at
    else
      _other -> flunk("ehosctl db sessions --mine does not list #{id} with its end")
    end
  end

  # The session as `ehosctl db sessions --mine --json` lists it.
  defp listed!(terminal, id) do
    %{"sessions" => sessions} = json!(terminal, ["db", "sessions", "--mine"])

    Enum.find(sessions, &(&1["id"] == id)) ||
      flunk("ehosctl db sessions --mine does not list #{id}")
  end

  # The password `ehosctl db connect` wrote for the session `id`, in the password file it keeps in
  # the terminal's state directory while the command runs (Ehosctl.SessionFiles).
  defp password!(terminal, id) do
    {"EHOSCTL_STATE_DIR", state} = List.keyfind(terminal.env, "EHOSCTL_STATE_DIR", 0)

    case Path.wildcard(Path.join(state, "**/data-sessions/*-#{id}.pgpass")) do
      [passfile] -> passfile |> File.read!() |> String.trim_trailing() |> pgpass_password()
      found -> flunk("ehosctl db connect kept #{length(found)} password files for #{id}, not one")
    end
  end

  defp at!(iso8601) do
    {:ok, at, _offset} = DateTime.from_iso8601(iso8601)
    at
  end

  defp same_second?(one, other), do: abs(DateTime.diff(one, other, :millisecond)) < 1_000

  # The last field of a line of a password file, `host:port:database:user:password`, each with
  # `\` and `:` escaped by a `\`.
  defp pgpass_password(line), do: line |> fields("", []) |> List.last()

  defp fields(<<"\\", char::utf8, rest::binary>>, field, acc),
    do: fields(rest, field <> <<char::utf8>>, acc)

  defp fields(<<":", rest::binary>>, field, acc), do: fields(rest, "", [field | acc])

  defp fields(<<char::utf8, rest::binary>>, field, acc),
    do: fields(rest, field <> <<char::utf8>>, acc)

  defp fields("", field, acc), do: Enum.reverse([field | acc])

  # A sign-in through the session's tunnel, verifying the instance against the data CA ehosctl
  # wrote and by the name it printed, TLS end to end inside the tunnel. A temporary child of the
  # test's supervisor, which stops when its tunnel closes (`backoff_type: :stop`), as in
  # data_gateway_test.exs. A failed start's error carries the password: only its reason is shown.
  defp sign_in(session) do
    [{:Certificate, ca, :not_encrypted}] = session.ca |> File.read!() |> :public_key.pem_decode()

    case start_supervised(
           {Postgrex,
            hostname: "127.0.0.1",
            port: session.port,
            username: session.user,
            password: session.password,
            database: session.database,
            ssl: [
              verify: :verify_peer,
              cacerts: [ca],
              server_name_indication: String.to_charlist(session.host)
            ],
            pool_size: 1,
            backoff_type: :stop,
            queue_target: 10_000,
            queue_interval: 20_000},
           id: {:session, session.id},
           restart: :temporary
         ) do
      {:ok, conn} ->
        {:ok, %Postgrex.Result{rows: [[1]]}} = Postgrex.query(conn, "SELECT 1", [])
        conn

      {:error, {reason, _child}} ->
        flunk("The connection did not start: #{Exception.format_exit(reason)}")
    end
  end

  defp answers?(conn) do
    match?(
      {:ok, %Postgrex.Result{rows: [[1]]}},
      Postgrex.query(conn, "SELECT 1", [], timeout: 5_000)
    )
  catch
    :exit, _stopped -> false
  end

  ## The instance, as its superuser and from its pod

  defp primary!(instance) do
    kubectl!(["-n", @data, "get", "cluster", instance, "-o", "jsonpath={.status.currentPrimary}"])
    |> last_line()
  end

  defp superuser!(pod, query) do
    kubectl_stdout!(
      ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
        ["psql", "-X", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> String.trim()
  end

  defp superuser(pod, query) do
    kubectl([
      "-n",
      @data,
      "exec",
      pod,
      "-c",
      "postgres",
      "--",
      "psql",
      "-X",
      "-d",
      "apps",
      "-c",
      query
    ])
  end

  defp count!(query), do: superuser!(primary!(@instance), query)

  # A sign-in as the session's role from the client `pod`, which stands in for the data relay, over
  # TLS with its password: the password goes on stdin, never in a command's arguments.
  defp sign_in_on(pod, session) do
    script = ~S"""
    read -r user
    read -r PGPASSWORD
    export PGPASSWORD
    PGCONNECT_TIMEOUT=5 psql -X -w "host=shared-rw user=$user dbname=apps sslmode=require" -tAc 'SELECT 1' 2>&1
    """

    local =
      ~s|printf '%s\\n%s\\n' "$ROLE" "$PASSWORD" \| timeout 60 kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -c client -- bash -c "$SCRIPT"|

    {output, status} =
      System.cmd("sh", ["-c", local],
        env: [{"ROLE", session.user}, {"PASSWORD", session.password}, {"SCRIPT", script}],
        stderr_to_stdout: true
      )

    {String.replace(output, session.password, "[password]"), status}
  end

  # A connection as the session's role, opened from the client `pod` over TLS and held in a
  # statement that outlasts the session, until the keeper ends it: `kubectl exec` stays attached
  # while psql runs. Answers once its backend runs. The password goes on stdin.
  defp hold_on!(pod, session) do
    script = ~S"""
    read -r user
    read -r PGPASSWORD
    export PGPASSWORD
    exec psql -X -w "host=shared-rw user=$user dbname=apps sslmode=require application_name=data-closing-held" -tAc 'SELECT pg_sleep(900)' 2>&1
    """

    local =
      ~s|printf '%s\\n%s\\n' "$ROLE" "$PASSWORD" \| kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -c client -- bash -c "$SCRIPT"|

    env =
      for {name, value} <- [
            {"ROLE", session.user},
            {"PASSWORD", session.password},
            {"SCRIPT", script}
          ],
          do: {String.to_charlist(name), String.to_charlist(value)}

    port =
      Port.open({:spawn_executable, "/bin/sh"}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["-c", local],
        env: env
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)
    on_exit(fn -> stop_program(os_pid, "kubectl") end)

    # A process of its own takes the port's messages, and notes the time it ends as it ends, so a
    # connection that ends while the test waits for another is timed when it ended.
    test = self()

    watcher =
      spawn_link(fn ->
        receive do
          :watch -> watch_held(port, test, "")
        end
      end)

    true = Port.connect(port, watcher)
    send(watcher, :watch)

    await("#{session.user}'s held connection did not start", 60, fn ->
      superuser!(primary!(@instance), held_backends(session.user)) == "1"
    end)

    port
  end

  defp watch_held(port, test, seen) do
    receive do
      {^port, {:data, data}} ->
        watch_held(port, test, seen <> data)

      {^port, {:exit_status, status}} ->
        send(test, {:held_end, port, status, seen, DateTime.utc_now()})
    end
  end

  # How the held connection ended, within `ms`: kubectl's exit status, what psql said, its
  # password taken out, and when it ended.
  defp held_end(port, ms, session) do
    receive do
      {:held_end, ^port, status, output, ended_at} ->
        {status, String.replace(output, session.password, "[password]"), ended_at}
    after
      ms -> flunk("#{session.user}'s held connection still ran #{div(ms, 1000)} s on")
    end
  end

  defp held_backends(role),
    do:
      "SELECT count(*) FROM pg_stat_activity a JOIN pg_roles r ON r.oid = a.usesysid " <>
        "WHERE r.rolname = #{sql_literal(role)} AND a.application_name = #{sql_literal(@held)}"

  defp valid_until(role),
    do:
      "SELECT extract(epoch FROM rolvaliduntil)::bigint FROM pg_roles " <>
        "WHERE rolname = #{sql_literal(role)}"

  defp backends_of(role),
    do:
      "SELECT count(*) FROM pg_stat_activity a JOIN pg_roles r ON r.oid = a.usesysid " <>
        "WHERE r.rolname = #{sql_literal(role)}"

  # Each role that is not the instance's own (a superuser, PostgreSQL's predefined roles,
  # CloudNativePG's replication role, the database's owner) with a privilege on, or on a relation
  # in, more than one schema that is not PostgreSQL's own or `public`; one line each.
  defp roles_on_schemas do
    """
    SELECT string_agg(rolname || ': ' || schemas, E'\\n') FROM (
      SELECT r.rolname, string_agg(n.nspname, ', ' ORDER BY n.nspname) AS schemas
      FROM pg_roles r CROSS JOIN pg_namespace n
      WHERE NOT r.rolsuper AND NOT r.rolreplication
        AND r.rolname NOT LIKE 'pg\\_%' AND r.rolname NOT IN ('apps_owner', 'streaming_replica')
        AND n.nspname NOT LIKE 'pg\\_%' AND n.nspname NOT IN ('information_schema', 'public')
        AND (has_schema_privilege(r.oid, n.oid, 'USAGE') OR has_schema_privilege(r.oid, n.oid, 'CREATE')
          OR EXISTS (SELECT 1 FROM pg_class c WHERE c.relnamespace = n.oid
                       AND c.relkind IN ('r', 'p', 'v', 'm', 'f', 'S')
                       AND CASE WHEN c.relkind = 'S'
                             THEN has_sequence_privilege(r.oid, c.oid, 'USAGE, SELECT, UPDATE')
                             ELSE has_table_privilege(r.oid, c.oid,
                                    'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
                                  OR has_any_column_privilege(r.oid, c.oid,
                                       'SELECT, INSERT, UPDATE, REFERENCES') END))
      GROUP BY r.rolname HAVING count(*) > 1) many
    """
  end

  ## The platform

  defp platform_replicas!(components \\ ["governance", "operator"]) do
    for component <- components, into: %{} do
      target = ["-n", namespace(), "deployment/ehos-#{component}"]

      {component,
       kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | target])
       |> last_line()
       |> String.to_integer()}
    end
  end

  defp stop_platform!(replicas) do
    for component <- Map.keys(replicas),
        do: kubectl!(["scale", "--replicas=0", "-n", namespace(), "deployment/ehos-#{component}"])

    for component <- Map.keys(replicas) do
      kubectl!([
        "-n",
        namespace(),
        "wait",
        "--for=delete",
        "pod",
        "-l",
        "app.kubernetes.io/component=#{component}",
        "--timeout=2m"
      ])
    end
  end

  defp start_platform!(replicas) do
    for {component, count} <- replicas,
        do:
          kubectl!([
            "scale",
            "--replicas=#{count}",
            "-n",
            namespace(),
            "deployment/ehos-#{component}"
          ])

    for {component, _count} <- replicas,
        do:
          kubectl!([
            "rollout",
            "status",
            "--timeout=5m",
            "-n",
            namespace(),
            "deployment/ehos-#{component}"
          ])
  end

  defp session_objects do
    kubectl!(["-n", namespace(), "get", "ehossessions", "-o", "name"])
    |> String.split("\n", trim: true)
    |> Enum.sort()
  end

  # PostgreSQL's JDBC driver in `root`, downloaded and kept only when its SHA-256 is the pinned one.
  defp pgjdbc!(root) do
    if System.find_executable("java") == nil,
      do: flunk("java is not on the PATH: point 6 runs pgjdbc")

    path = Path.join(root, "postgresql-#{@pgjdbc_version}.jar")

    body =
      case Req.get(@pgjdbc_url, retry: :transient, max_retries: 3, receive_timeout: 60_000) do
        {:ok, %Req.Response{status: 200, body: body}} when is_binary(body) -> body
        {:ok, %Req.Response{status: status}} -> flunk("#{@pgjdbc_url} answered #{status}")
        {:error, exception} -> flunk("#{@pgjdbc_url}: #{Exception.message(exception)}")
      end

    sha256 = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
    assert sha256 == @pgjdbc_sha256, "pgjdbc #{@pgjdbc_version} is not the jar pinned here"
    File.write!(path, body)
    path
  end

  defp records(ids), do: governance_eval!(@script, @marker, action: "records", person_ids: ids)

  defp psql_16! do
    case System.find_executable("psql") do
      nil -> flunk("psql is not on the PATH: ehosctl db connect starts it")
      psql -> psql |> System.cmd(["--version"]) |> elem(0) |> at_least_16!()
    end
  end

  defp at_least_16!(version) do
    case Regex.run(~r/(\d+)(?:\.\d+)?/, version) do
      [_, major] when byte_size(major) >= 2 and major >= "16" -> :ok
      _other -> flunk("ehosctl db connect needs psql 16 or later: #{String.trim(version)}")
    end
  end
end
