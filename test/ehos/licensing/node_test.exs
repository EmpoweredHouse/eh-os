defmodule Ehos.Licensing.NodeTest do
  # D-212 (#2589): two processes stand for two governance nodes, which are not clustered. A license
  # installed through one turns a feature on in the other at the first check refused there, a
  # revocation reaches both within the hour, and a feature on in memory reads nothing.
  #
  # Not async: the two processes read the clock and the database the test owns, as global mocks
  # and a shared sandbox give them.
  use Ehos.DataCase, async: false, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Authority
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock, ServerMock, Store}

  @moduletag evidence: "D-212"

  @day 86_400
  @start 1_800_000_000

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> ["sso"] end)

    clock = start_supervised!({Agent, fn -> %{unix: @start, monotonic: 0} end})
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(Agent.get(clock, & &1.unix)) end)
    stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(clock, & &1.monotonic) end)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")

    for name <- [:licensing_a, :licensing_b] do
      _pid =
        start_supervised!(
          {Node, name: name, keys: trusted([key]), features: ["sso"]},
          id: name
        )

      # Its first load has run once it answers.
      _state = :sys.get_state(name)
    end

    %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier(), clock: clock}
  end

  test "a license installed through one node turns a feature on in the other at its first refused check",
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
        {Node, name: :licensing_c, keys: trusted([c.key]), features: ["sso"]},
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

  test "a revoked key reaches every node at its hourly check", c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee_claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    assert Node.enabled?("sso", :licensing_a)
    assert Node.enabled?("sso", :licensing_b)

    :ok = Store.revoke(:kid, kid(c.key, :ee))

    # Memory says on, so neither node reads anything until its hour comes.
    assert Node.enabled?("sso", :licensing_b)

    for name <- [:licensing_a, :licensing_b] do
      send(name, :check)
      _state = :sys.get_state(name)
      refute Node.enabled?("sso", name)
    end
  end

  test "asking whether a feature is on reads no database while memory says on", c do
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

    # The handler sees a read when there is one.
    _version = Store.version()
    assert_received {^ref, _query}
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

  test "the installation waits for its registration until a license is in force, then reads nothing",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    held = Authority.held(c.admin.person)

    assert Licensing.registration_due?(held, :licensing_a)
    refute Licensing.registration_due?(%{}, :licensing_a)
    refute Node.in_force?(:no_such_node)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, @start)))
    advance(c.clock, 0, 5_000)
    refute Licensing.registration_due?(held, :licensing_a)

    # A read is due again, so only memory saying a license is in force keeps it from the database.
    advance(c.clock, 0, 5_000)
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

    for _ <- 1..20, do: refute(Licensing.registration_due?(held, :licensing_a))

    refute_received {^ref, _query}
  end

  test "an installation with no license server waits for no registration", c do
    stub(ServerMock, :address, fn -> nil end)

    refute Licensing.registration_due?(Authority.held(c.admin.person), :licensing_a)
  end

  defp advance(clock, seconds, ms),
    do:
      Agent.update(clock, fn time ->
        %{unix: time.unix + seconds, monotonic: time.monotonic + ms}
      end)
end
