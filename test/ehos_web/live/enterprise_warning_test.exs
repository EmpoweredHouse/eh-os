defmodule EhosWeb.EnterpriseWarningTest do
  # D-247 (#2924): the console's layout shows every person in the console a banner from 30 days
  # before the Enterprise license ends, with the way to the License page only for a person who
  # may install a license; a person closes it until the last 7 days; after the lapse, the banner
  # says so for 30 days; a person's account pages show none. The banner reads the licenses the
  # node holds in memory, so each test starts the node under the name the console reads, after it
  # installs the licenses: the tests run one at a time.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock, ServerMock}

  @moduletag evidence: "D-247"

  @day 86_400
  @start 1_894_665_600
  @ends @start + 40 * @day

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
    stub(ServerMock, :address, fn -> nil end)
    at(@start)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    member = person_fixture()
    bind_role(member, "ehos.member")

    c = %{key: key, admin: admin, member: member, sub: Licensing.identifier()}
    install(c, claims(c.sub, @start - @day))
    install(c, ee_claims(c.sub, @start, exp: @ends))
    c
  end

  test "shows no banner 31 days before the end", c do
    node!(c)
    at(@ends - 31 * @day)

    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")

    refute has_element?(view, "#enterprise-warning")
  end

  test "from 30 days before the end, shows everyone the banner, with the link only to an administrator",
       c do
    node!(c)
    at(@ends - 30 * @day)

    {:ok, member, _html} = open(c, c.member, ~p"/account/roles")

    assert text(member, "#enterprise-warning-text") ==
             "The Enterprise license of this installation ends on #{day(@ends)}. Then the example feature sso adds nothing new."

    assert text(member, "#enterprise-warning-ask") == "An administrator of EHOS renews it."
    refute has_element?(member, "#enterprise-warning-license")

    {:ok, admin, _html} = open(c, c.admin, ~p"/applications")

    assert has_element?(admin, ~s(#enterprise-warning-license[href="/installation/license"]))
    refute has_element?(admin, "#enterprise-warning-ask")
  end

  test "once closed, shows again at 7 days, and then cannot be closed, also by a crafted event",
       c do
    node!(c)
    at(@ends - 30 * @day)

    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")
    view |> element("#enterprise-warning-close") |> render_click()
    refute has_element?(view, "#enterprise-warning")

    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")
    refute has_element?(view, "#enterprise-warning")

    at(@ends - 7 * @day)
    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")

    assert has_element?(view, "#enterprise-warning")
    refute has_element?(view, "#enterprise-warning-close")

    render_click(view, "close_enterprise_warning", %{})
    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")
    assert has_element?(view, "#enterprise-warning")
  end

  test "after the lapse, says so for 30 days, cannot be closed on its day, and can after it", c do
    node!(c)

    at(@ends)
    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")

    assert text(view, "#enterprise-warning-text") ==
             "The Enterprise license ended on #{day(@ends)}, so the example feature sso adds nothing new. What it set up still holds."

    assert text(view, "#enterprise-warning-ask") ==
             "Ask an administrator of EHOS for a new Enterprise license."

    refute has_element?(view, "#enterprise-warning-close")

    at(@ends + 29 * @day)
    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")
    assert has_element?(view, "#enterprise-warning-close")

    at(@ends + 30 * @day)
    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")
    refute has_element?(view, "#enterprise-warning")
  end

  test "shows none once a license turns the features on again", c do
    at(@ends + @day)
    install(c, ee_claims(c.sub, @ends + @day, exp: @ends + 400 * @day))
    node!(c)

    {:ok, view, _html} = open(c, c.member, ~p"/account/roles")

    refute has_element?(view, "#enterprise-warning")
  end

  test "shows none on a person's account pages", c do
    node!(c)
    at(@ends - 3 * @day)

    {:ok, view, _html} = open(c, c.admin, ~p"/account/profile")

    refute has_element?(view, "#enterprise-warning")
  end

  test "the License page says when Enterprise ends, the warning, and each lapse the warning is not about",
       c do
    node!(c)

    at(@ends - 3 * @day)
    {:ok, view, _html} = open(c, c.admin, ~p"/installation/license")

    assert text(view, "#license-enterprise-ends") == "#{day(@ends)}, in 3 days"

    assert text(view, "#license-warning") ==
             "The Enterprise license of this installation ends on #{day(@ends)}. Then the example feature sso adds nothing new."

    refute has_element?(view, "#enterprise-warning")

    at(@ends + 2 * @day)
    {:ok, view, _html} = open(c, c.admin, ~p"/installation/license")

    assert text(view, "#license-warning") ==
             "The Enterprise license ended on #{day(@ends)}, so the example feature sso adds nothing new. What it set up still holds."

    refute has_element?(view, "#license-lapses")

    at(@ends + 90 * @day)
    {:ok, view, _html} = open(c, c.admin, ~p"/installation/license")

    refute has_element?(view, "#license-warning")

    assert text(view, "#license-lapse-#{Date.to_iso8601(date(@ends))}") ==
             "The Enterprise license ended on #{day(@ends)}, so the example feature sso adds nothing new. What it set up still holds."
  end

  # Signed in at the clock's time, which each test moves: a session from before would have ended.
  defp open(c, person, path), do: c.conn |> log_in_person(person) |> live(path)

  defp node!(c) do
    _pid =
      start_supervised!({Node, keys: trusted([c.key]), features: [ExampleFeature.feature("sso")]})

    # Its first load has run once it answers.
    _state = :sys.get_state(Node)
  end

  defp install(c, claims) do
    assert {:ok, _reading} = Licensing.install(Scope.for_person(c.admin), sign(c.key, claims))
  end

  defp text(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> squish()

  defp squish(text), do: text |> String.split() |> Enum.join(" ")

  defp date(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_date()

  defp day(unix), do: Calendar.strftime(date(unix), "%-d %B %Y")

  defp at(unix), do: stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(unix) end)
end
