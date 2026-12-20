defmodule EhosWeb.HomeRegistrationTest do
  # While the installation waits for its registration, Home starts with it for whoever may open
  # the License page, and leads there. The tests start no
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

  test "Home starts with the registration for an administrator, and leads to the License page",
       c do
    serve_license_server()
    conn = log_in_person(c.conn, c.administrator)

    home = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert home
           |> LazyHTML.query(~s(main section#registration-due:first-of-type))
           |> Enum.count() == 1

    assert home
           |> LazyHTML.query(
             ~s(#registration-due a#registration-due-open[href="/installation/license"])
           )
           |> Enum.count() == 1

    {:ok, view, _html} = live(conn, ~p"/applications")
    refute has_element?(view, "#registration-due")
  end

  test "an installation with no license server does not ask for a registration on Home", c do
    refute c.conn |> log_in_person(c.administrator) |> home_asks?()
  end

  test "someone who may not open the License page is not asked for a registration on Home", c do
    serve_license_server()
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    refute c.conn |> log_in_person(person) |> home_asks?()
  end

  defp home_asks?(conn) do
    conn
    |> get(~p"/")
    |> html_response(200)
    |> LazyHTML.from_document()
    |> LazyHTML.query("#registration-due")
    |> Enum.any?()
  end

  defp serve_license_server,
    do: stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
end
