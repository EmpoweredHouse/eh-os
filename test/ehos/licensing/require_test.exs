defmodule Ehos.Licensing.RequireTest do
  # D-247 (#2907): `Ehos.Licensing.require/2` answers whether an Enterprise feature may widen
  # access now, or why not with its date, from the node's memory: no query in the caller's
  # process, a read of the version at most every 5 seconds, and memory saying on that counts for
  # an hour after the last read.
  #
  # Not async: the node's process reads the clock and the database the test owns, as global mocks
  # and a shared sandbox give them.
  use Ehos.DataCase, async: false, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock}
  alias Ehos.Queries

  @moduletag evidence: "D-247"

  @day 86_400
  @hour_ms :timer.hours(1)
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600
  @node :licensing_require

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

    _pid =
      start_supervised!(
        {Node, name: @node, keys: trusted([key]), features: [ExampleFeature.feature("sso")]},
        id: @node
      )

    _state = :sys.get_state(@node)

    %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier(), clock: clock}
  end

  test "an EE license in force that names the feature lets it widen access", c do
    install(c, ee_claims(c.sub, @start))

    assert require_sso() == :ok
  end

  test "with no license that names it, the feature is not licensed, with no date", c do
    install(c, ee_claims(c.sub, @start, features: []))

    assert require_sso() == refused(:not_licensed, nil)
  end

  test "an EE license that names it and starts later gives the day it starts", c do
    install(c, claims(c.sub, @start))
    install(c, ee_claims(c.sub, @start, nbf: @start + 3 * @day, exp: @start + 30 * @day))

    assert require_sso() == refused(:starts_later, ~D[2030-01-18])
  end

  test "once the EE license that named it ends, the feature is lapsed, with the day it ended",
       c do
    install(c, claims(c.sub, @start))
    install(c, ee_claims(c.sub, @start, exp: @start + 2 * @day))
    assert require_sso() == :ok

    advance(c.clock, 3 * @day, 5_000)

    assert require_sso() == refused(:lapsed, ~D[2030-01-17])
  end

  test "the caller's process makes no query, and the node reads the version at most every 5 seconds",
       c do
    advance(c.clock, 0, 5_000)

    # Memory says off and a read is due: the node reads once, and the caller waits for it.
    assert {{refused, []}, version_reads} =
             Queries.made_by(Process.whereis(@node), fn ->
               Queries.made(fn -> for _ <- 1..5, do: require_sso() end)
             end)

    assert refused == List.duplicate(refused(:not_licensed, nil), 5)
    assert Enum.count(version_reads, &(&1 == "licensing_version")) == 1

    install(c, ee_claims(c.sub, @start))
    advance(c.clock, 0, 1_000)

    # Within 5 seconds of that read, memory answers, and the node reads nothing.
    assert {{[:ok, :ok], []}, []} =
             Queries.made_by(Process.whereis(@node), fn ->
               Queries.made(fn -> [require_sso(), require_sso()] end)
             end)
  end

  test "memory saying on more than an hour after the last read waits for a read", c do
    install(c, ee_claims(c.sub, @start))
    assert require_sso() == :ok

    advance(c.clock, 0, @hour_ms + 1)

    # The version has not changed, so the node reads it and nothing else.
    assert Queries.made_by(Process.whereis(@node), fn -> require_sso() end) ==
             {:ok, ["licensing_version"]}
  end

  test "callers past the hour together wait for one read of the version", c do
    install(c, ee_claims(c.sub, @start))
    advance(c.clock, 0, @hour_ms + 1)

    assert Queries.made_by(Process.whereis(@node), fn ->
             1..5 |> Enum.map(fn _ -> Task.async(&require_sso/0) end) |> Task.await_many()
           end) == {List.duplicate(:ok, 5), ["licensing_version"]}
  end

  test "memory saying on more than an hour after the last read fails the decision when no read comes",
       c do
    install(c, ee_claims(c.sub, @start))
    advance(c.clock, 0, @hour_ms + 1)
    :ok = :sys.suspend(@node)

    try do
      assert_raise RuntimeError, ~r/not confirmed/, fn -> require_sso() end
    after
      :ok = :sys.resume(@node)
    end
  end

  test "a node that has not started the process answers that the feature is not licensed" do
    assert Licensing.require(ExampleFeature.feature("sso"), :no_such_node) ==
             refused(:not_licensed, nil)
  end

  defp require_sso, do: Licensing.require(ExampleFeature.feature("sso"), @node)

  defp refused(state, date) do
    {:error,
     {:enterprise_required,
      %{feature: "sso", label: "The example feature sso", state: state, date: date}},
     details: %{"feature" => "sso", "state" => Atom.to_string(state)}}
  end

  # Installs through the default node, then has the test's node read the licenses.
  defp install(c, claims) do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    advance(c.clock, 0, 5_000)
    _ = Node.enabled?("sso", @node)
    _state = :sys.get_state(@node)
  end

  defp advance(clock, seconds, ms),
    do:
      Agent.update(clock, fn time ->
        %{unix: time.unix + seconds, monotonic: time.monotonic + ms}
      end)
end
