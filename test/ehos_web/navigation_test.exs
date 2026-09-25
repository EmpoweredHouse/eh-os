defmodule EhosWeb.NavigationTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  @moduletag evidence: "D-31"

  defp settings(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/people/settings")
    view
  end

  test "an administrator is shown every page, and who they are signed in as", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    view = settings(conn, administrator)

    assert has_element?(view, "#nav-people")
    assert has_element?(view, "#nav-applications")
    assert has_element?(view, "#signed-in-as", administrator.email)
    assert has_element?(view, "#log-out")
  end

  test "a link is shown only for a page its capability opens", %{conn: conn} do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator")

    view = settings(conn, registrar)

    assert has_element?(view, "#nav-applications")
    refute has_element?(view, "#nav-people")
  end

  test "someone who holds no role is shown no pages, and can still sign out", %{conn: conn} do
    view = settings(conn, person_fixture())

    refute has_element?(view, "#navigation")
    assert has_element?(view, "#log-out")
  end

  test "every link leads to a page that lets its viewer in", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    conn = log_in_person(conn, administrator)

    for link <- EhosWeb.Navigation.links(administrator) do
      assert {:ok, _view, _html} = live(conn, link.to)
    end
  end
end
