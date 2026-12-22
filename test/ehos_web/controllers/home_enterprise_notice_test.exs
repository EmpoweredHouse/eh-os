defmodule EhosWeb.HomeEnterpriseNoticeTest do
  # #2751: from 60 days before the Enterprise license ends, and after it ended until a new one is
  # in force, Home says so to everyone, and leads whoever may open the License page there. Home
  # reads the licenses the node holds in memory, so each test starts the node under the name
  # Home reads, after it installs the licenses: the tests run one at a time.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock, ServerMock}

  @moduletag evidence: "D-212"

  @day 86_400

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    %{
      administrator: administrator,
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now())
    }
  end

  test "59 days before Enterprise ends, Home says when, and leads an administrator to renew", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-title") =~ "Enterprise ends on"
    assert text(home, "#enterprise-notice-text") =~ "ends in 59 days"
    assert text(home, "#enterprise-notice-how") =~ "Renew Enterprise on the License page."

    assert home
           |> LazyHTML.query(~s(#enterprise-notice a[href="/installation/license"]))
           |> Enum.count() == 1

    assert home |> LazyHTML.query("#enterprise-notice.border-accent-border") |> Enum.count() == 1
  end

  test "without a license server, Home leads an administrator to install the next license", c do
    stub(ServerMock, :address, fn -> nil end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-how") =~
             "Install the next Enterprise license from a file on the License page."
  end

  test "after Enterprise lapsed with no license server, Home leads to install a file", c do
    stub(ServerMock, :address, fn -> nil end)
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 3 * @day) end)
    install(c, ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day))
    install(c, claims(c.sub, c.now - 30 * @day))
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-how") =~
             "Install a new Enterprise license from a file on the License page."
  end

  test "61 days before Enterprise ends, Home says nothing of it", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 61 * @day))
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#enterprise-notice") |> Enum.empty?()
  end

  test "13 days before Enterprise ends, the notice has the error border", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 13 * @day))
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-text") =~ "ends in 13 days"
    assert home |> LazyHTML.query("#enterprise-notice.border-error-border") |> Enum.count() == 1
  end

  test "a person who may not renew is told that Enterprise ends, with no way there", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 30 * @day))
    node!(c)
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    home = c.conn |> log_in_person(person) |> home()

    assert text(home, "#enterprise-notice-ask") =~ "An administrator of the installation renews"
    assert home |> LazyHTML.query("#enterprise-notice-open") |> Enum.empty?()
  end

  test "after Enterprise lapsed, Home says so until a new Enterprise license is in force", c do
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 3 * @day) end)
    install(c, ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day))
    install(c, claims(c.sub, c.now - 30 * @day))
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)
    node!(c)

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-title") =~ "Enterprise has ended"
    assert text(home, "#enterprise-notice-how") =~ "Ask for a new Enterprise license"
    assert home |> LazyHTML.query("#enterprise-notice.border-error-border") |> Enum.count() == 1

    install(c, ee_claims(c.sub, c.now, exp: c.now + 365 * @day))
    stop_supervised!(Node)
    node!(c)
    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#enterprise-notice") |> Enum.empty?()
  end

  test "a renewal installed while the notice shows ends it at the next visit", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))
    node!(c)

    # Memory still holds the 59 days: the notice makes Home read the version first.
    install(c, ee_claims(c.sub, c.now + 59 * @day, iat: c.now, exp: c.now + 424 * @day))
    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#enterprise-notice") |> Enum.empty?()
  end

  defp node!(c) do
    _pid =
      start_supervised!({Node, keys: trusted([c.key]), features: [ExampleFeature.feature("sso")]})

    # Its first load has run once it answers.
    _state = :sys.get_state(Node)
  end

  defp install(c, claims) do
    assert {:ok, _reading} =
             Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims))
  end

  defp text(home, selector), do: home |> LazyHTML.query(selector) |> LazyHTML.text()

  defp home(conn),
    do: conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
end
