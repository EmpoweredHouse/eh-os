defmodule Ehos.Accounts.SecondFactorRequirementTest do
  # D-257 (#2952): an administrator of the platform requires a second factor of everyone from a
  # date. Turning it on, or bringing its date forward, needs an Enterprise license that names
  # `required_second_factor`; turning it off, or putting its date back, does not. From the date, a
  # session without a second factor is no session for anything but the page that adds a factor. A
  # date not reached when the license lapses does not start (#2961); whom a lapse leaves covered is
  # in `second_factor_cover_test.exs`. Each change is a row of the audit record.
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
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Licensing
  alias Ehos.Licensing.{Features, Node, ReleaseMock}
  alias Ehos.RequiredSecondFactor

  @moduletag evidence: "D-257"

  @day 86_400
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600
  @today ~D[2030-01-15]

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

    _pid = start_supervised!({Node, keys: trusted([key]), features: [feature]})
    _state = :sys.get_state(Node)

    %{
      administrator: administrator,
      admin: Scope.for_person(Accounts.get_person!(administrator.id)),
      key: key,
      sub: Licensing.identifier(),
      clock: clock
    }
  end

  describe "require_from/2" do
    test "with a license that names the feature, sets the date, and records it", c do
      licensed(c)

      assert {:ok, %{starts_on: ~D[2030-02-01], in_force: false}} =
               RequiredSecondFactor.require_from(c.admin, ~D[2030-02-01])

      assert Accounts.second_factor_requirement_day() == ~D[2030-02-01]

      assert events() == [
               {:allowed, nil, %{"starts_on" => "2030-02-01", "was" => nil}}
             ]
    end

    test "tells every open page of each change, once it is made, so a page reads its end again",
         c do
      licensed(c)
      :ok = RequiredSecondFactor.subscribe()

      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-02-01])
      assert_receive {RequiredSecondFactor, :changed}

      {:ok, _reading} = RequiredSecondFactor.turn_off(c.admin)
      assert_receive {RequiredSecondFactor, :changed}

      {:error, :date_passed} = RequiredSecondFactor.require_from(c.admin, ~D[2020-01-01])
      refute_received {RequiredSecondFactor, :changed}
    end

    test "without a license that names the feature, is refused as enterprise_required", c do
      install(c, ee_claims(c.sub, @start, features: []))

      assert {:error,
              {:enterprise_required,
               %{feature: "required_second_factor", label: "Required second factor"} = refused}} =
               RequiredSecondFactor.require_from(c.admin, ~D[2030-02-01])

      assert refused.state == :not_licensed
      assert Accounts.second_factor_requirement_day() == nil

      assert events() == [
               {:refused, "enterprise_required",
                %{"feature" => "required_second_factor", "state" => "not_licensed"}}
             ]
    end

    test "for an administrator who has no second factor, is refused", c do
      licensed(c)
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      assert RequiredSecondFactor.require_from(Scope.for_person(other), ~D[2030-02-01]) ==
               {:error, :no_second_factor}

      assert Accounts.second_factor_requirement_day() == nil
    end

    test "for a person who is no administrator of the platform, is refused", c do
      licensed(c)
      manager = person_fixture()
      bind_role(manager, "ehos.platform_operator")
      _factor = second_factor_fixture(manager)

      assert RequiredSecondFactor.require_from(Scope.for_person(manager), ~D[2030-02-01]) ==
               {:error, :missing_capability}
    end

    test "refuses a day that has passed, and accepts today", c do
      licensed(c)

      assert RequiredSecondFactor.require_from(c.admin, Date.add(@today, -1)) ==
               {:error, :date_passed}

      assert {:ok, %{in_force: true}} = RequiredSecondFactor.require_from(c.admin, @today)
    end

    test "mails each enabled person with no second factor, and nobody else", c do
      licensed(c)
      without = person_fixture()
      with_factor = person_fixture()
      _factor = second_factor_fixture(with_factor)
      disabled = person_fixture()
      {:ok, _disabled} = Accounts.disable_person(c.admin, disabled)

      assert {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-02-01])

      assert_receive {:email, %Swoosh.Email{to: [{_, address}], subject: subject} = email}, 1_000
      assert address == without.email
      assert subject == "Add a second factor by 1 February 2030"
      # The mail's button opens the account's page that adds a factor.
      assert email.text_body =~ "/account/second-factor"

      assert %{phoenix_live_view: {EhosWeb.PersonLive.Settings.SecondFactors, _, _, _}} =
               Phoenix.Router.route_info(EhosWeb.Router, "GET", "/account/second-factor", "")

      refute_receive {:email, %Swoosh.Email{to: [{_, _}]}}, 200
    end
  end

  describe "a session without a second factor" do
    setup c do
      licensed(c)
      person = person_fixture()
      %{person: person, token: person_session_token(person)}
    end

    test "is live until the date, and from it opens only the page that adds a factor", c do
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-01-17])

      assert {_person, _at} = Accounts.get_person_by_session_token(c.token)

      advance(c.clock, 2 * @day)

      assert Accounts.get_person_by_session_token(c.token) == nil
      assert Accounts.get_person_to_add_second_factor(c.token).id == c.person.id
    end

    test "with a second factor given, stays live", c do
      _factor = second_factor_fixture(c.person)
      token = session_token_with(c.person, {:password, :totp})
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, @today)

      assert {_person, _at} = Accounts.get_person_by_session_token(token)
      assert Accounts.get_person_to_add_second_factor(token) == nil
    end

    test "ends for the console's pages at the date", c do
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-01-17])

      assert Accounts.session_ends_at(c.token) == ~U[2030-01-17 00:00:00Z]
    end
  end

  describe "one's own last factor" do
    test "cannot be removed once a date is set, even one still ahead", c do
      licensed(c)
      keep = session_token_with(c.administrator, {:password, :totp})
      scope = scope_of(keep)
      [factor] = Accounts.list_own_second_factors(scope)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-03-01])

      assert Accounts.remove_own_second_factor(scope, factor.id, keep) ==
               {:error, :second_factor_required}

      assert [_factor] = Accounts.list_own_second_factors(scope)
    end
  end

  describe "after the license lapses" do
    setup c do
      licensed(c, exp: @start + 10 * @day)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-01-30])
      advance(c.clock, 11 * @day)
      read_licenses(c)
      :ok
    end

    test "a date not reached by then does not start, for anyone", c do
      person = person_fixture()
      token = person_session_token(person)

      advance(c.clock, 5 * @day)

      assert {_person, _at} = Accounts.get_person_by_session_token(token)
      assert Accounts.second_factor_requirement_day() == ~D[2030-01-30]
      assert Accounts.second_factor_required_from(Accounts.get_person!(person.id)) == nil

      assert %{starts_on: ~D[2030-01-30], in_force: false, started: false} =
               RequiredSecondFactor.show(c.admin)
    end

    test "it can be turned off, and the date put back", c do
      assert {:ok, %{starts_on: ~D[2030-03-01]}} =
               RequiredSecondFactor.require_from(c.admin, ~D[2030-03-01])

      assert {:ok, %{starts_on: nil, in_force: false}} = RequiredSecondFactor.turn_off(c.admin)
      assert Accounts.second_factor_requirement_day() == nil

      assert [
               {:allowed, nil, %{"starts_on" => "2030-01-30", "was" => nil}},
               {:allowed, nil, %{"starts_on" => "2030-03-01", "was" => "2030-01-30"}},
               {:allowed, nil, %{"starts_on" => nil, "was" => "2030-03-01"}}
             ] = events()
    end

    test "bringing the date forward, or turning it on again, is refused as enterprise_required",
         c do
      assert {:error, {:enterprise_required, %{state: :lapsed}}} =
               RequiredSecondFactor.require_from(c.admin, ~D[2030-01-27])

      assert {:ok, _off} = RequiredSecondFactor.turn_off(c.admin)

      assert {:error, {:enterprise_required, %{state: :lapsed}}} =
               RequiredSecondFactor.require_from(c.admin, ~D[2030-03-01])
    end
  end

  describe "turn_off/1" do
    test "needs no license, and is refused to a person who is no administrator", c do
      licensed(c)
      {:ok, _reading} = RequiredSecondFactor.require_from(c.admin, ~D[2030-02-01])
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      assert RequiredSecondFactor.turn_off(Scope.for_person(reader)) ==
               {:error, :missing_capability}

      assert Accounts.second_factor_requirement_day() == ~D[2030-02-01]
    end
  end

  ## Helpers

  defp licensed(c, opts \\ []) do
    install(c, claims(c.sub, @start))

    install(
      c,
      ee_claims(c.sub, @start,
        features: ["required_second_factor"],
        exp: Keyword.get(opts, :exp, @start + 365 * @day)
      )
    )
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

  defp advance(clock, seconds),
    do: Agent.update(clock, &%{&1 | unix: &1.unix + seconds, monotonic: &1.monotonic + 1})

  defp scope_of(token) do
    {person, _at} = Accounts.get_person_by_session_token(token)
    Scope.for_person(person)
  end

  defp events do
    Repo.all(
      from e in Event,
        where: e.action == "installation.second_factor_requirement",
        order_by: [asc: e.occurred_at, asc: e.id],
        select: {e.outcome, e.reason, e.details}
    )
  end
end
