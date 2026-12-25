defmodule Ehos.Licensing.NodeTest do
  # D-212 (#2589): two processes stand for two governance nodes, which are not clustered. A license
  # installed through one turns a feature on in the other at the first check refused there, a
  # write tells its own node at once, the other reads the version at most every 5 seconds whatever
  # memory says (#2743), and between two reads nothing is read.
  #
  # The default name stands for the node a write runs on, which the write tells.
  #
  # Not async: the two processes read the clock and the database the test owns, as global mocks
  # and a shared sandbox give them.
  use Ehos.DataCase, async: false, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{ClientMock, Node, ReleaseMock, Report, ServerMock, Store}

  @moduletag evidence: "D-212"

  @day 86_400
  @start 1_800_000_000

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)

    clock = start_supervised!({Agent, fn -> %{unix: @start, monotonic: 0} end})
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(Agent.get(clock, & &1.unix)) end)
    stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(clock, & &1.monotonic) end)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")

    for name <- [:licensing_a, :licensing_b], do: start_node(name, key)

    %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier(), clock: clock}
  end

  test "a license installed through one node turns a feature on in the other at its first question with a read due",
       c do
    refute Node.enabled?("sso", :licensing_b)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))

    # Read at most once every 5 seconds: the check just made read the database.
    refute Node.enabled?("sso", :licensing_b)
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_b)
    assert Node.enabled?("sso", :licensing_a)
  end

  test "a node started while the monotonic clock is negative reads at its first refused check",
       c do
    # The monotonic clock starts at a point the runtime chooses, and it can be below zero.
    Agent.update(c.clock, &%{&1 | monotonic: -10_000_000})

    _pid =
      start_supervised!(
        {Node,
         name: :licensing_c, keys: trusted([c.key]), features: [ExampleFeature.feature("sso")]},
        id: :licensing_c
      )

    _state = :sys.get_state(:licensing_c)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    assert Node.enabled?("sso", :licensing_c)
  end

  test "a node that does not answer in time leaves what memory holds, and stops no caller", c do
    advance(c.clock, 0, 5_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      # A feature the release does not know asks for no read at all.
      refute Node.enabled?("unknown", :licensing_a)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 0}

      # Due for a read, and the read does not come: off, as memory says.
      refute Node.enabled?("sso", :licensing_a)
    after
      :ok = :sys.resume(:licensing_a)
    end
  end

  test "an answer that revokes the license in force takes it from its own node's memory at once",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    start_node(Node, c.key)
    license = claims(c.sub, @start)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, license))
    refute Licensing.waits_for_license?(Node)

    mock_report(fn _server, _body, _opts ->
      {:ok, answer(revoked_licenses: [%{jti: license["jti"], exp: nil}])}
    end)

    assert Report.run("https://get-license.empowered.house", @start, force: true) == {:sent, :ok}

    # No read is due on the clock: the answer told the node.
    refute Node.in_force?(Node)
    assert Licensing.waits_for_license?(Node)
  end

  test "a license installed through one node is in force on it at once", c do
    start_node(Node, c.key)
    # The read due at start is made now, so none is due when the license comes.
    refute Node.in_force?(Node)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))

    assert Node.in_force?(Node)
    assert Node.enabled?("sso", Node)
  end

  test "a license revoked through another node is gone after the read the first question with a read due makes",
       c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_b)

    :ok = Store.revoke(:kid, kid(c.key, :ee))

    # The node read the version just now, so it holds the license until its next read.
    advance(c.clock, 0, 4_999)
    assert Node.enabled?("sso", :licensing_b)
    advance(c.clock, 0, 1)

    # Memory says on, so the question is answered at once and has the read made after it.
    assert Node.enabled?("sso", :licensing_b)
    _state = :sys.get_state(:licensing_b)
    refute Node.enabled?("sso", :licensing_b)
    refute Node.in_force?(:licensing_b)
  end

  test "a busy node holds one read asked for at most, however many questions find a read due",
       c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)
    advance(c.clock, 0, 5_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      for _ <- 1..20, do: assert(Node.enabled?("sso", :licensing_a))
      for _ <- 1..20, do: assert(Node.in_force?(:licensing_a))

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}

      # However long the node stays busy, the read asked for waits alone.
      for _ <- 1..3 do
        advance(c.clock, 0, 5_000)
        assert Node.enabled?("sso", :licensing_a)
      end

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}
    after
      :ok = :sys.resume(:licensing_a)
    end

    # Once that read starts, a question with a read due asks for one again.
    _state = :sys.get_state(:licensing_a)
    advance(c.clock, 0, 5_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      assert Node.enabled?("sso", :licensing_a)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}
    after
      :ok = :sys.resume(:licensing_a)
    end
  end

  test "a question that finds a message waiting asks for nothing, and the message reads the revocation",
       c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)
    # The read that question asked for is made before the revocation.
    _state = :sys.get_state(:licensing_a)
    :ok = Store.revoke(:kid, kid(c.key, :ee))
    advance(c.clock, 0, 5_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      send(:licensing_a, :check)
      assert Node.enabled?("sso", :licensing_a)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}
    after
      :ok = :sys.resume(:licensing_a)
    end

    _state = :sys.get_state(:licensing_a)
    refute Node.enabled?("sso", :licensing_a)
  end

  test "a read asked for and lost is asked for again at the next read due", c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)
    advance(c.clock, 0, 5_000)

    # A caller stopped after it marked the read as asked for, and before its message went.
    [{:read_asked_at, asked}] = :ets.lookup(:licensing_a, :read_asked_at)
    :ok = :atomics.put(asked, 1, 10_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      assert Node.enabled?("sso", :licensing_a)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 0}

      advance(c.clock, 0, 5_000)
      assert Node.enabled?("sso", :licensing_a)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}
    after
      :ok = :sys.resume(:licensing_a)
    end
  end

  test "reads asked for behind a slow read of the version read nothing more", c do
    advance(c.clock, 0, 5_000)
    ref = make_ref()
    test = self()
    node = Process.whereis(:licensing_a)

    # Each query of the node takes 6 seconds on its clock, longer than the 5 between two reads.
    :ok =
      :telemetry.attach(
        "licensing-#{inspect(ref)}",
        [:ehos, :repo, :query],
        fn _event, _measurements, _metadata, _config ->
          if self() == node do
            advance(c.clock, 0, 6_000)
            send(test, {ref, :query})
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach("licensing-#{inspect(ref)}") end)
    :ok = :sys.suspend(:licensing_a)
    for _ <- 1..5, do: GenServer.cast(:licensing_a, :read)
    :ok = :sys.resume(:licensing_a)
    _state = :sys.get_state(:licensing_a)

    assert_received {^ref, :query}
    refute_received {^ref, :query}
  end

  test "a node that waits for a license holds one question's read at most while it is busy", c do
    advance(c.clock, 0, 5_000)
    :ok = :sys.suspend(:licensing_a)

    try do
      answers =
        1..10
        |> Task.async_stream(fn _ -> Node.in_force?(:licensing_a) end, timeout: :infinity)
        |> Enum.map(fn {:ok, answer} -> answer end)

      # Memory says off, and the read does not come in time: off, as memory says.
      assert answers == List.duplicate(false, 10)

      assert Process.info(Process.whereis(:licensing_a), :message_queue_len) ==
               {:message_queue_len, 1}
    after
      :ok = :sys.resume(:licensing_a)
    end
  end

  test "a read asked for after an answer keeps no question with memory saying off from waiting for one",
       c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.in_force?(:licensing_b)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)

    # Memory says a license is in force, and asks for a read after its answer, which waits; memory
    # says sso is off, and that question still asks for a read, and waits for it.
    node = Process.whereis(:licensing_b)
    :ok = :sys.suspend(node)
    assert Node.in_force?(:licensing_b)
    question = Task.async(fn -> Node.enabled?("sso", :licensing_b) end)
    :ok = wait_for_messages(node, 2)
    :ok = :sys.resume(node)

    assert Task.await(question) == true
  end

  test "a revoked key reaches a node at its hourly check with no feature asked", c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)

    :ok = Store.revoke(:kid, kid(c.key, :ee))
    send(:licensing_a, :check)
    _state = :sys.get_state(:licensing_a)

    # No read is due on the clock: the hourly check read the revocation.
    refute Node.enabled?("sso", :licensing_a)
  end

  test "a node loads again a minute before the hour its load marks ends", _c do
    # The clock stands still, so the load took no time: the next is due 59 minutes after it.
    remaining = :licensing_a |> :sys.get_state() |> Map.fetch!(:timer) |> Process.read_timer()
    assert remaining in (:timer.minutes(59) - 1_000)..:timer.minutes(59)
  end

  test "asking whether a feature is on reads nothing between two reads of the version", c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)

    ref = make_ref()
    test = self()

    :ok =
      :telemetry.attach(
        "licensing-#{inspect(ref)}",
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config -> send(test, {ref, metadata.query}) end,
        nil
      )

    on_exit(fn -> :telemetry.detach("licensing-#{inspect(ref)}") end)

    for _ <- 1..20, do: assert(Node.enabled?("sso", :licensing_a))

    refute_received {^ref, _query}

    # Once a read is due, the version alone is read, once, after the answers.
    advance(c.clock, 0, 5_000)
    for _ <- 1..20, do: assert(Node.enabled?("sso", :licensing_a))
    _state = :sys.get_state(:licensing_a)
    assert_received {^ref, _query}
    refute_received {^ref, _query}
  end

  test "a license bought ahead takes over at its nbf with nothing written", c do
    exp = @start + 30 * @day
    current = ee_claims(c.sub, @start, features: ["sso"], exp: exp)
    ahead = ee_claims(c.sub, @start, features: [], nbf: exp, exp: exp + 30 * @day)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, current))
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ahead))
    send(:licensing_a, :check)
    _state = :sys.get_state(:licensing_a)
    version = Store.version()

    advance(c.clock, 30 * @day - 1, 0)
    assert Node.enabled?("sso", :licensing_a)
    advance(c.clock, 1, 0)
    refute Node.enabled?("sso", :licensing_a)
    assert Store.version() == version
  end

  test "a name the release does not know turns nothing on", c do
    claims = ee_claims(c.sub, @start, features: ["sso", "cross-application-reasoning"])
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    advance(c.clock, 0, 5_000)

    assert Node.enabled?("sso", :licensing_a)
    refute Node.enabled?("cross-application-reasoning", :licensing_a)
  end

  test "an EE license that lapsed leaves the features off, and a node with no process has none on",
       c do
    claims = ee_claims(c.sub, @start, exp: @start + @day)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)

    advance(c.clock, @day, 5_000)
    refute Node.enabled?("sso", :licensing_a)
    refute Node.enabled?("sso", :no_such_node)
  end

  test "the installation waits for a license until one is in force, and reads nothing between two reads",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    assert Licensing.waits_for_license?(:licensing_a)
    refute Node.in_force?(:no_such_node)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    refute Licensing.waits_for_license?(:licensing_a)

    ref = make_ref()
    test = self()

    :ok =
      :telemetry.attach(
        "licensing-#{inspect(ref)}",
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config -> send(test, {ref, metadata.query}) end,
        nil
      )

    on_exit(fn -> :telemetry.detach("licensing-#{inspect(ref)}") end)

    for _ <- 1..20, do: refute(Licensing.waits_for_license?(:licensing_a))

    refute_received {^ref, _query}
  end

  test "an installation with no license server waits for no license" do
    stub(ServerMock, :address, fn -> nil end)

    refute Licensing.waits_for_license?(:licensing_a)
  end

  test "a node of a release that revokes the key of a stored license shows its features lapsed from its first load",
       c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    assert Node.feature("sso", :licensing_a) == :on

    advance(c.clock, @day, 0)
    keys = %{trusted([c.key]) | revoked_kids: MapSet.new([kid(c.key, :ee)])}

    _pid =
      start_supervised!(
        {Node, name: :licensing_c, keys: keys, features: [ExampleFeature.feature("sso")]},
        id: :licensing_c
      )

    _state = :sys.get_state(:licensing_c)

    assert Node.feature("sso", :licensing_c) == {:lapsed, @start + @day}
  end

  defp start_node(name, key) do
    _pid =
      start_supervised!(
        {Node, name: name, keys: trusted([key]), features: [ExampleFeature.feature("sso")]},
        id: name
      )

    # Its first load has run once it answers.
    _state = :sys.get_state(name)
  end

  defp answer(fields),
    do:
      Map.merge(
        %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil},
        Map.new(fields)
      )

  defp advance(clock, seconds, ms),
    do:
      Agent.update(clock, fn time ->
        %{unix: time.unix + seconds, monotonic: time.monotonic + ms}
      end)

  defp mock_report(report), do: expect(ClientMock, :report, report)

  # Waits up to a second for `pid` to hold `count` messages.
  defp wait_for_messages(pid, count, tries \\ 100) do
    case {Process.info(pid, :message_queue_len), tries} do
      {{:message_queue_len, ^count}, _tries} ->
        :ok

      {_other, 0} ->
        {:error, Process.info(pid, :message_queue_len)}

      {_other, tries} ->
        Process.sleep(10)
        wait_for_messages(pid, count, tries - 1)
    end
  end
end
