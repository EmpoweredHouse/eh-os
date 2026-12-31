defmodule EhosWeb.SecondFactorRequirementLiveTest do
  # D-257 (#2952): the installation's tab Second factor and its routes in EHOS's API. An
  # administrator of the platform sets the first day, moves it or turns the requirement off. Without
  # an Enterprise license that names `required_second_factor`, the card says why and stops the
  # button that turns the requirement on, and the API refuses as `enterprise_required` (D-247).
  # After the license ends, both say how many people the requirement does not cover (#2961).
  #
  # Not async: the licensing node's process runs under its own name, as a release starts it, and
  # reads the clock and the database the test owns, as global mocks and a shared sandbox give them.
  use EhosWeb.ConnCase, async: false, group: :licensing

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Ehos.SecondFactorFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Licensing
  alias Ehos.Licensing.{Features, Node, ReleaseMock}

  @moduletag evidence: "D-257"

  @day 86_400

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    key = signing_key()
    feature = Features.required_second_factor()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [feature] end)
    # The time of day, with a monotonic clock the test moves: the node reads the licenses when the
    # test has it read them, never inside an action's transaction.
    monotonic = start_supervised!({Agent, fn -> 0 end})
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.utc_now() end)
    stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(monotonic, & &1) end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    _factor = second_factor_fixture(administrator)

    _pid = start_supervised!({Node, keys: trusted([key]), features: [feature]})
    _state = :sys.get_state(Node)

    %{
      administrator: administrator,
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now()),
      monotonic: monotonic
    }
  end

  describe "the tab Second factor" do
    test "without the feature, says why, and stops the button that turns it on", c do
      unlicensed(c)
      view = page(c)

      assert has_element?(view, "#required-second-factor-off[data-state=not_licensed]")
      assert has_element?(view, ~s(#require-submit[aria-disabled="true"]))
      assert has_element?(view, "#requirement-state", "does not require a second factor")

      view |> form("#requirement-form", requirement: %{starts_on: in_days(7)}) |> render_submit()

      assert Accounts.second_factor_requirement_day() == nil

      assert has_element?(
               view,
               "#flash-error",
               "Required second factor is an Enterprise feature"
             )

      assert has_element?(view, "#flash-error", "or with ehosctl license install <file>.")
    end

    test "with the feature, sets the day, moves it and turns it off", c do
      licensed(c)
      view = page(c)
      refute has_element?(view, "#required-second-factor-off")
      assert has_element?(view, "#requirement-day #requirement-form #require-submit")
      refute has_element?(view, "#requirement-off")

      view |> form("#requirement-form", requirement: %{starts_on: in_days(7)}) |> render_submit()

      assert Accounts.second_factor_requirement_day() == Date.from_iso8601!(in_days(7))
      assert has_element?(view, "#requirement-state", "from")
      assert has_element?(view, "#without-second-factor")
      assert has_element?(view, "#requirement-day #requirement-form #move-submit")
      assert has_element?(view, "#requirement-off #turn-off")
      refute has_element?(view, "#requirement-day #turn-off")

      view |> form("#requirement-form", requirement: %{starts_on: in_days(14)}) |> render_submit()
      assert Accounts.second_factor_requirement_day() == Date.from_iso8601!(in_days(14))

      view |> element("#turn-off") |> render_click()
      assert Accounts.second_factor_requirement_day() == nil
    end

    test "after the license ended, says how many people the requirement does not cover, and why",
         c do
      ended(c)
      view = page_with_second_factor(c)

      assert has_element?(view, "#requirement-state", "of the people it still covers")

      assert has_element?(
               view,
               "#requirement-not-covered",
               "It does not cover 1 person who joined later."
             )

      assert has_element?(view, "#without-second-factor", "Every person the requirement covers")
      assert has_element?(view, "#requirement-day", "each person the requirement covers")
    end

    test "says that a requirement whose day had not come by the end does not start", c do
      ended(c, Date.add(Date.utc_today(), 7))
      view = page(c)

      assert has_element?(view, "#requirement-state", "does not require a second factor")
      assert has_element?(view, "#requirement-not-covered", "covers none of the 2 people")
    end

    test "is not open to a person who is no administrator of the platform", c do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      assert {:error, {:redirect, _to}} =
               c.conn |> log_in_person(reader) |> live(~p"/installation/second-factor")
    end
  end

  describe "EHOS's API" do
    test "without the feature, a day is refused as enterprise_required", c do
      unlicensed(c)

      body =
        c.conn
        |> as(c.administrator)
        |> put(~p"/api/v1/installation/second-factor-requirement", %{"starts_on" => in_days(7)})
        |> json_response(409)

      assert %{"error" => "enterprise_required", "feature" => "required_second_factor"} = body
      assert body["state"] == "not_licensed"
    end

    test "sets the day, reads it, and turns the requirement off", c do
      licensed(c)
      put_path = ~p"/api/v1/installation/second-factor-requirement"

      assert c.conn
             |> as(c.administrator)
             |> put(put_path, %{"starts_on" => in_days(7)})
             |> json_response(200) == %{
               "starts_on" => in_days(7),
               "in_force" => false,
               "without_second_factor" => 0,
               "lapsed_on" => nil,
               "started" => true,
               "not_covered" => 0
             }

      assert %{"starts_on" => day} =
               build_conn() |> as(c.administrator) |> get(put_path) |> json_response(200)

      assert day == in_days(7)

      assert %{"starts_on" => nil} =
               build_conn() |> as(c.administrator) |> delete(put_path) |> json_response(200)
    end

    test "refuses a day that has passed, and a caller who is no administrator", c do
      licensed(c)
      path = ~p"/api/v1/installation/second-factor-requirement"

      assert %{"error" => "date_passed"} =
               c.conn
               |> as(c.administrator)
               |> put(path, %{"starts_on" => in_days(-1)})
               |> json_response(422)

      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      assert %{"error" => "missing_capability"} =
               build_conn() |> as(reader) |> get(path) |> json_response(403)

      assert %{"error" => "missing_capability"} =
               build_conn() |> as(reader) |> delete(path) |> json_response(403)
    end

    test "after the license ended, the reading says how many people it does not cover", c do
      ended(c)

      assert build_conn()
             |> as(c.administrator)
             |> get(~p"/api/v1/installation/second-factor-requirement")
             |> json_response(200) == %{
               "starts_on" => Date.to_iso8601(Date.utc_today()),
               "in_force" => true,
               "without_second_factor" => 0,
               "lapsed_on" => Date.to_iso8601(Date.utc_today()),
               "started" => true,
               "not_covered" => 1
             }
    end

    test "an administrator without a second factor of their own is refused", c do
      licensed(c)
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      assert %{"error" => "no_second_factor"} =
               c.conn
               |> as(other)
               |> put(~p"/api/v1/installation/second-factor-requirement", %{
                 "starts_on" => in_days(7)
               })
               |> json_response(409)
    end
  end

  ## Helpers

  defp page(c) do
    {:ok, view, _html} =
      c.conn |> log_in_person(c.administrator) |> live(~p"/installation/second-factor")

    view
  end

  # Signed in with the second factor: the requirement is in force for the administrator.
  defp page_with_second_factor(c) do
    Ehos.Authority.bind_member(c.administrator)
    token = session_token_with(c.administrator, {:password, :totp})

    {:ok, view, _html} =
      c.conn
      |> init_test_session(%{})
      |> put_session(:person_token, token)
      |> live(~p"/installation/second-factor")

    view
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  defp in_days(days), do: Date.utc_today() |> Date.add(days) |> Date.to_iso8601()

  # A license in force that turns nothing on, read by the node before the action, so the action's
  # check reads no database: in the test's sandbox it would wait for the one connection that the
  # action's transaction holds.
  defp unlicensed(c) do
    admin = Scope.for_person(c.administrator)
    assert {:ok, _} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))
    read_licenses(c)
  end

  defp licensed(c) do
    admin = Scope.for_person(c.administrator)
    unlicensed(c)

    claims =
      ee_claims(c.sub, c.now, features: ["required_second_factor"], exp: c.now + 365 * @day)

    assert {:ok, _} = Licensing.install(admin, sign(c.key, claims))
    read_licenses(c)
  end

  # The requirement from `day`, then the end of the license's cover a second ago, as a write of
  # licenses stores it: the administrator joined a day before, and a newcomer now.
  defp ended(c, day \\ Date.utc_today()) do
    licensed(c)

    {:ok, _reading} =
      Ehos.RequiredSecondFactor.require_from(Scope.for_person(c.administrator), day)

    now = DateTime.utc_now()

    {1, _rows} =
      Ehos.Repo.update_all(
        from(p in Ehos.Accounts.Person, where: p.id == ^c.administrator.id),
        set: [inserted_at: DateTime.add(now, -@day)]
      )

    _newcomer = person_fixture()
    _ended = Accounts.put_second_factor_cover!(DateTime.add(now, -1), now)
    :ok
  end

  # Five seconds on, a question has the node read the version now, so the next read is not due
  # while the action runs.
  defp read_licenses(c) do
    :ok = Agent.update(c.monotonic, &(&1 + 5_000))
    _ = Node.enabled?(Features.required_second_factor().name)
    _state = :sys.get_state(Node)
  end
end
