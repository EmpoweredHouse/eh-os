defmodule Ehos.Accounts.SecondFactorCoverTest do
  # D-257, amended for #2961: after the last Enterprise license that names
  # `required_second_factor` ends, the requirement covers only the people whose accounts existed
  # then, and does not start if its day had not come. A renewal covers everyone again, and gives
  # each person it newly covers 7 days, with the mail a new day gives. The answer follows the clock
  # alone: nothing has to run at the end for it to hold.
  #
  # Not async: the licensing node's process runs under its own name, as a release starts it, and
  # reads the clock and the database the test owns, as global mocks and a shared sandbox give them.
  use Ehos.DataCase, async: false, group: :licensing

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Ehos.SecondFactorFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope, SecondFactorCover, SecondFactorRenewal}
  alias Ehos.Licensing
  alias Ehos.Licensing.{Features, Node, ReleaseMock, Store}
  alias Ehos.RequiredSecondFactor

  @moduletag evidence: "D-257"

  @day 86_400
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600
  @today ~D[2030-01-15]
  # The end of the first license in most tests: 2030-01-25 00:00:00 UTC.
  @ends @start + 10 * @day

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    key = signing_key()
    feature = Features.required_second_factor()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [feature] end)

    clock = start_supervised!({Agent, fn -> %{unix: @start, monotonic: 0} end})
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(Agent.get(clock, & &1.unix)) end)
    stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(clock, & &1.monotonic) end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    _factor = second_factor_fixture(administrator)
    joined_at(administrator, @start - @day)

    _pid = start_supervised!({Node, keys: trusted([key]), features: [feature]})
    _state = :sys.get_state(Node)

    c = %{
      admin: Scope.for_person(Accounts.get_person!(administrator.id)),
      key: key,
      sub: Licensing.identifier(),
      clock: clock
    }

    install(c, claims(c.sub, @start))
    c
  end

  describe "after the license ends" do
    setup c do
      licensed(c, @start, @ends)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
      covered = joined(c)
      # Nothing reads the licenses again after this: the end holds by the clock alone.
      advance(c.clock, 11 * @day)
      %{covered: covered, newcomer: joined(c)}
    end

    test "it covers each person whose account existed then, and nobody who joins later", c do
      assert Accounts.get_person_by_session_token(person_session_token(c.covered)) == nil
      assert Accounts.second_factor_required_from(c.covered) == @today
      assert Accounts.second_factor_required_now?(c.covered)

      assert {_person, _at} =
               Accounts.get_person_by_session_token(person_session_token(c.newcomer))

      assert Accounts.second_factor_required_from(c.newcomer) == nil
      refute Accounts.second_factor_required_now?(c.newcomer)
    end

    test "the reading says when it ended, and how many people it does not cover", c do
      assert RequiredSecondFactor.show(c.admin) == %{
               starts_on: @today,
               in_force: true,
               without_second_factor: 1,
               lapsed_on: ~D[2030-01-25],
               started: true,
               not_covered: 1
             }
    end

    test "a person it covers cannot remove their last factor, and one who joined later can", c do
      _factor = second_factor_fixture(c.covered)
      _factor = second_factor_fixture(c.newcomer)

      for {person, answer} <- [
            {c.covered, {:error, :second_factor_required}},
            {c.newcomer, :removed}
          ] do
        keep = session_token_with(person, {:password, :totp})
        scope = scope_of(keep)
        [factor] = Accounts.list_own_second_factors(scope)

        assert removed(Accounts.remove_own_second_factor(scope, factor.id, keep)) == answer
      end
    end

    test "a later day moves the day of each person it covers, and covers nobody else", c do
      for later <- [~D[2030-02-10], ~D[2030-02-20]] do
        assert {:ok, reading} = RequiredSecondFactor.require_from(c.admin, later)

        assert reading == %{
                 starts_on: later,
                 in_force: false,
                 without_second_factor: 1,
                 lapsed_on: ~D[2030-01-25],
                 started: true,
                 not_covered: 1
               }

        assert Accounts.second_factor_required_from(c.covered) == later
        assert Accounts.second_factor_required_from(c.newcomer) == nil
      end
    end

    test "a renewal after a later day mails only the people it newly covers", c do
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-02-10])
      # The new day's own mail, to each person it covers.
      covered = c.covered.email
      assert_receive {:email, %Swoosh.Email{to: [{_, ^covered}]}}, 1_000
      # 2030-01-27: the renewal.
      advance(c.clock, @day)
      licensed(c, now(c), now(c) + 365 * @day)
      newcomer = c.newcomer.email

      assert_receive {:email, %Swoosh.Email{to: [{_, ^newcomer}]}}, 1_000
      refute_receive {:email, %Swoosh.Email{}}, 200
      assert Accounts.second_factor_required_from(c.covered) == ~D[2030-02-10]
      assert Accounts.second_factor_required_from(c.newcomer) == ~D[2030-02-10]
    end

    test "it can be turned off with no license", c do
      assert {:ok, %{starts_on: nil}} = RequiredSecondFactor.turn_off(c.admin)
      assert Accounts.second_factor_required_from(c.covered) == nil
    end
  end

  test "an account made a second before the end is covered, and one made at the end is not", c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    before = person_fixture() |> joined_at(@ends - 1)
    at_the_end = person_fixture() |> joined_at(@ends)

    advance(c.clock, 11 * @day)

    assert Accounts.second_factor_required_from(before) == @today
    assert Accounts.second_factor_required_from(at_the_end) == nil
  end

  test "a license revoked ends the cover when the installation stores the revocation", c do
    claims = licensed(c, @start, @start + 365 * @day)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    advance(c.clock, 3 * @day)
    before = joined(c)
    advance(c.clock, 60)

    :ok = Store.revoke(:jti, claims["jti"], claims["exp"])
    read_licenses(c)
    advance(c.clock, 60)
    later = joined(c)

    assert Accounts.second_factor_required_from(before) == @today
    assert Accounts.second_factor_required_from(later) == nil
    assert %{lapsed_on: ~D[2030-01-18], not_covered: 1} = RequiredSecondFactor.show(c.admin)
  end

  describe "a gap before a license bought ahead" do
    setup c do
      licensed(c, @start, @ends)
      ahead = licensed(c, @start + 20 * @day, @start + 400 * @day)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
      advance(c.clock, 15 * @day)
      read_licenses(c)
      %{ahead: ahead, in_gap: joined(c)}
    end

    test "is no end: a person who joins in it is covered", c do
      assert Accounts.second_factor_required_from(c.in_gap) == @today
      assert Accounts.get_person_by_session_token(person_session_token(c.in_gap)) == nil
      assert %{lapsed_on: nil, not_covered: 0} = RequiredSecondFactor.show(c.admin)
    end

    test "ends at the license before it, if the one bought ahead is revoked before it starts",
         c do
      :ok = Store.revoke(:jti, c.ahead["jti"], c.ahead["exp"])
      read_licenses(c)

      assert Accounts.second_factor_required_from(c.in_gap) == nil
      assert %{lapsed_on: ~D[2030-01-25], not_covered: 1} = RequiredSecondFactor.show(c.admin)
    end
  end

  describe "a renewal" do
    setup c do
      licensed(c, @start, @ends)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
      covered = joined(c)
      advance(c.clock, 11 * @day)
      newcomer = joined(c)
      # 2030-01-27: the renewal.
      advance(c.clock, @day)
      licensed(c, now(c), now(c) + 365 * @day)
      %{covered: covered, newcomer: newcomer}
    end

    test "covers everyone again, and gives each person it newly covers 7 days", c do
      assert Accounts.second_factor_required_from(c.newcomer) == ~D[2030-02-03]
      assert Accounts.second_factor_required_from(c.covered) == @today

      token = person_session_token(c.newcomer)
      assert {_person, _at} = Accounts.get_person_by_session_token(token)
      assert Accounts.session_ends_at(token) == ~U[2030-02-03 00:00:00Z]

      advance(c.clock, 7 * @day)

      assert Accounts.get_person_by_session_token(token) == nil
    end

    test "mails each person it newly covers, once, and nobody it covered already", c do
      address = c.newcomer.email

      assert_receive {:email, %Swoosh.Email{to: [{_, ^address}], subject: subject}}, 1_000
      assert subject == "Add a second factor by 3 February 2030"

      :ok = Node.changed()
      refute_receive {:email, %Swoosh.Email{}}, 200
    end

    test "is a decision of EHOS itself in the audit record, as it changes whom it covers", c do
      [renewal] = Repo.all(SecondFactorRenewal)

      assert [event] =
               Repo.all(
                 from e in Ehos.Audit.Event,
                   where: e.action == "installation.second_factor_renewal"
               )

      assert {event.via, event.outcome, event.actor_id} == {:governance, :allowed, nil}

      assert event.details == %{
               "renewal_id" => renewal.id,
               "lapsed_at" => "2030-01-25T00:00:00Z",
               "renewed_at" => DateTime.to_iso8601(DateTime.from_unix!(now(c))),
               "day_at_end" => "2030-01-15"
             }
    end

    test "the reading covers everyone again", c do
      assert %{lapsed_on: nil, not_covered: 0, without_second_factor: 2} =
               RequiredSecondFactor.show(c.admin)
    end
  end

  test "after a second end and renewal, each person keeps the day of the renewal that covered them",
       c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    advance(c.clock, 11 * @day)
    first = joined(c)
    # 2030-01-27: a renewal of 5 days, which ends on 2030-02-01.
    advance(c.clock, @day)
    licensed(c, now(c), now(c) + 5 * @day)
    assert Accounts.second_factor_required_from(first) == ~D[2030-02-03]

    # 2030-02-02: the second end. `first` existed then, and keeps their day.
    advance(c.clock, 6 * @day)
    second = joined(c)
    assert Accounts.second_factor_required_from(first) == ~D[2030-02-03]
    assert Accounts.second_factor_required_from(second) == nil

    # 2030-02-05: the second renewal newly covers `second` alone.
    advance(c.clock, 3 * @day)
    licensed(c, now(c), now(c) + 365 * @day)
    assert Accounts.second_factor_required_from(first) == ~D[2030-02-03]
    assert Accounts.second_factor_required_from(second) == ~D[2030-02-12]
  end

  test "after a renewal and a second end, whom it covers follows the day at the second end", c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    covered = joined(c)
    # 2030-01-26: after the first end, a later day.
    advance(c.clock, 11 * @day)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-03-01])
    assert Accounts.second_factor_required_from(covered) == ~D[2030-03-01]

    # 2030-01-27: a renewal of 5 days, which ends on 2030-02-01, before the day.
    advance(c.clock, @day)
    licensed(c, now(c), now(c) + 5 * @day)
    advance(c.clock, 6 * @day)

    assert Accounts.second_factor_required_from(covered) == nil
    assert %{lapsed_on: ~D[2030-02-01], started: false} = RequiredSecondFactor.show(c.admin)
  end

  # D-266: only a decision changes whom it covers. Each write of licenses that moves the end is
  # traced beside its decision, and a renewal comes with a decision of EHOS itself.
  test "the database traces each move of the end, the later day and each renewal", c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    advance(c.clock, 11 * @day)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-03-01])
    advance(c.clock, @day)
    licensed(c, now(c), now(c) + 5 * @day)
    advance(c.clock, 6 * @day)
    licensed(c, now(c), now(c) + 5 * @day)
    _mailed = mailed()

    traces =
      Repo.query!(
        "SELECT table_name, operation, columns FROM state_changes " <>
          "WHERE table_name IN ('second_factor_cover', 'second_factor_renewals') " <>
          "ORDER BY id"
      ).rows

    renewal = ~w(day_at_end id lapsed_at renewed_at)

    moved = ["second_factor_cover", "update", ["covered_until", "updated_at"]]

    assert traces == [
             ["second_factor_cover", "insert", ["id", "inserted_at", "updated_at"]],
             ["second_factor_cover", "update", ["covered_until"]],
             ["second_factor_cover", "update", ["day_at_end", "day_kept_for", "updated_at"]],
             moved,
             ["second_factor_renewals", "insert", renewal],
             moved,
             ["second_factor_renewals", "insert", renewal]
           ]
  end

  test "with no end stored, it covers everyone, until the node's next load stores it", c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    {1, _rows} = Repo.delete_all(SecondFactorCover)
    advance(c.clock, 11 * @day)
    newcomer = joined(c)

    assert Accounts.second_factor_required_from(newcomer) == @today

    :ok = Node.changed()

    assert Repo.one(from c in SecondFactorCover, select: c.covered_until) ==
             DateTime.from_unix!(@ends)

    assert Accounts.second_factor_required_from(newcomer) == nil
  end

  test "an end that a release which did not keep it left out of date is corrected at the next load",
       c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    advance(c.clock, 11 * @day)
    newcomer = joined(c)
    address = newcomer.email

    # 2030-01-27: a renewal, written as such a release writes it: the stored end stays the old one.
    advance(c.clock, @day)
    licensed(c, now(c), now(c) + 365 * @day)
    assert_receive {:email, %Swoosh.Email{to: [{_, ^address}]}}, 1_000

    {1, _rows} =
      Repo.update_all(SecondFactorCover, set: [covered_until: DateTime.from_unix!(@ends)])

    {1, _rows} = Repo.delete_all(SecondFactorRenewal)
    written = governance_decisions("license.second_factor_cover")

    assert Accounts.second_factor_required_from(newcomer) == nil

    loaded()

    assert Repo.one(from c in SecondFactorCover, select: c.covered_until) ==
             DateTime.from_unix!(now(c) + 365 * @day)

    # D-266: no person decided it, so the governance plane records it; a load that finds the end
    # as it should be writes nothing.
    until = DateTime.to_iso8601(DateTime.from_unix!(now(c) + 365 * @day))

    assert governance_decisions("license.second_factor_cover") ==
             written ++ [%{"covered_until" => until}]

    loaded()
    assert length(governance_decisions("license.second_factor_cover")) == length(written) + 1

    assert Accounts.second_factor_required_from(newcomer) == ~D[2030-02-03]
    assert mailed() == [~U[2030-01-27 00:00:00Z]]
  end

  test "a renewal whose mail did not start is mailed at the next load", c do
    licensed(c, @start, @ends)
    {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)
    advance(c.clock, 11 * @day)
    newcomer = joined(c)
    address = newcomer.email
    advance(c.clock, @day)
    licensed(c, now(c), now(c) + 365 * @day)
    assert_receive {:email, %Swoosh.Email{to: [{_, ^address}]}}, 1_000
    {1, _rows} = Repo.update_all(SecondFactorRenewal, set: [mailed_at: nil])

    loaded()

    assert mailed() == [~U[2030-01-27 00:00:00Z]]
  end

  ## Helpers

  defp licensed(c, nbf, exp) do
    claims =
      ee_claims(c.sub, min(nbf, now(c)),
        features: ["required_second_factor"],
        nbf: nbf,
        exp: exp
      )

    install(c, claims)
    claims
  end

  defp install(c, claims) do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    read_licenses(c)
  end

  # The node reads now, not inside the action's transaction: in the test's sandbox it would wait
  # for the one connection that transaction holds.
  defp read_licenses(c) do
    Agent.update(c.clock, &%{&1 | monotonic: &1.monotonic + 5_000})
    _ = Node.enabled?("required_second_factor", Node)
    _state = :sys.get_state(Node)
  end

  # When each renewal was mailed, once the mail that the node started is done. The node sends it,
  # so Swoosh's test adapter hands it to the node and not to the test.
  defp mailed do
    for pid <- Task.Supervisor.children(Ehos.Accounts.SecondFactorMail) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 1_000
    end

    Repo.all(from r in SecondFactorRenewal, order_by: r.id, select: r.mailed_at)
  end

  # The node's next load, as its timer starts it.
  defp loaded do
    send(Node, :check)
    _state = :sys.get_state(Node)
  end

  defp now(c), do: Agent.get(c.clock, & &1.unix)

  defp advance(clock, seconds),
    do: Agent.update(clock, &%{&1 | unix: &1.unix + seconds, monotonic: &1.monotonic + 1})

  # A person whose account is made now on the test's clock: Ecto stamps a row with the system's.
  defp joined(c), do: person_fixture() |> joined_at(now(c))

  defp joined_at(%Person{id: id}, unix) do
    at = DateTime.from_unix!(unix)
    {1, _rows} = Repo.update_all(from(p in Person, where: p.id == ^id), set: [inserted_at: at])
    Accounts.get_person!(id)
  end

  defp scope_of(token) do
    {person, _at} = Accounts.get_person_by_session_token(token)
    Scope.for_person(person)
  end

  defp removed({:ok, %{last: true}}), do: :removed
  defp removed(other), do: other
end
