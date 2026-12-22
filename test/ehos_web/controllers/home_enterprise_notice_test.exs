defmodule EhosWeb.HomeEnterpriseNoticeTest do
  # #2751: from 60 days before the Enterprise license ends, and after it ended until a new one is
  # in force, Home says so to everyone, and leads whoever may open the License page there. Home
  # reads the licenses the node holds in memory, so each test starts the node under its own
  # name, which Home reads: the tests run one at a time.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock}

  @moduletag evidence: "D-212"

  @day 86_400

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    _pid =
      start_supervised!({Node, keys: trusted([key]), features: [ExampleFeature.feature("sso")]})

    %{
      administrator: administrator,
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now())
    }
  end

  test "59 days before Enterprise ends, Home says when, and leads an administrator to renew", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-title") =~ "Enterprise ends on"
    assert text(home, "#enterprise-notice-text") =~ "ends in 59 days"
    assert text(home, "#enterprise-notice-how") =~ "Renew Enterprise on the License page."

    assert home
           |> LazyHTML.query(~s(#enterprise-notice a[href="/installation/license"]))
           |> Enum.count() == 1

    assert home |> LazyHTML.query("#enterprise-notice.border-accent-border") |> Enum.count() == 1
  end

  test "61 days before Enterprise ends, Home says nothing of it", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 61 * @day))

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#enterprise-notice") |> Enum.empty?()
  end

  test "13 days before Enterprise ends, the notice has the error border", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 13 * @day))

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-text") =~ "ends in 13 days"
    assert home |> LazyHTML.query("#enterprise-notice.border-error-border") |> Enum.count() == 1
  end

  test "a person who may not renew is told that Enterprise ends, with no way there", c do
    install(c, ee_claims(c.sub, c.now, exp: c.now + 30 * @day))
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

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert text(home, "#enterprise-notice-title") =~ "Enterprise has ended"
    assert text(home, "#enterprise-notice-how") =~ "Ask for a new Enterprise license"
    assert home |> LazyHTML.query("#enterprise-notice.border-error-border") |> Enum.count() == 1

    install(c, ee_claims(c.sub, c.now, exp: c.now + 365 * @day))
    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#enterprise-notice") |> Enum.empty?()
  end

  # The node reads everything again, as it does each hour.
  defp install(c, claims) do
    assert {:ok, _reading} =
             Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims))

    send(Node, :check)
    _state = :sys.get_state(Node)
  end

  defp text(home, selector), do: home |> LazyHTML.query(selector) |> LazyHTML.text()

  defp home(conn),
    do: conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
end
