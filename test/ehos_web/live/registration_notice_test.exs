defmodule EhosWeb.RegistrationNoticeTest do
  # While the installation waits for its registration, the console leads whoever may open the
  # License page there, with a banner above each other page. The tests start no
  # Ehos.Licensing.Node, so no license is in force here; Ehos.Licensing.NodeTest shows that one in
  # force ends the wait.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Licensing.ServerMock

  @moduletag evidence: "D-212"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  test "an administrator is led to the License page from Home and from another page, and not on the License page",
       c do
    serve_license_server()
    conn = log_in_person(c.conn, c.administrator)

    home = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert home
           |> LazyHTML.query(~s(#notices a#registration-notice[href="/installation/license"]))
           |> Enum.count() == 1

    {:ok, view, _html} = live(conn, ~p"/applications")
    assert has_element?(view, "#registration-notice", "No license is in force.")

    {:ok, view, _html} = live(conn, ~p"/installation/license")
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
