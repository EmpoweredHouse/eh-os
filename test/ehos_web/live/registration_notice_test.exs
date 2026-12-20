defmodule EhosWeb.RegistrationNoticeTest do
  # While the installation waits for its registration, the console leads whoever may open the
  # License page there, with a banner above each other page.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Licensing
  alias Ehos.Licensing.{ReleaseMock, ServerMock}

  @moduletag evidence: "D-212"

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, key: key}
  end

  test "an administrator is led to the License page from Home and from each other page", c do
    serve_license_server()
    conn = log_in_person(c.conn, c.administrator)

    home = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert home
           |> LazyHTML.query(~s(#notices a#registration-notice[href="/installation/license"]))
           |> Enum.count() == 1

    {:ok, view, _html} = live(conn, ~p"/applications")
    assert has_element?(view, "#registration-notice", "This installation is not registered.")

    {:ok, view, _html} = live(conn, ~p"/installation/license")
    refute has_element?(view, "#notices")
  end

  test "a license in force ends the banner", c do
    serve_license_server()
    now = DateTime.to_unix(DateTime.utc_now())
    scope = Scope.for_person(c.administrator)
    {:ok, _license} = Licensing.install(scope, sign(c.key, claims(Licensing.identifier(), now)))

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/applications")

    refute has_element?(view, "#notices")
  end

  test "an installation with no license server shows no banner", c do
    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/applications")

    refute has_element?(view, "#notices")
  end

  test "someone who may not open the License page sees no banner", c do
    serve_license_server()
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    {:ok, view, _html} = c.conn |> log_in_person(person) |> live(~p"/applications")

    refute has_element?(view, "#notices")
  end

  defp serve_license_server,
    do: stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
end
