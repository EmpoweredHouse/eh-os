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

  test "someone who holds no role is shown only their own roles and credentials, and can sign out",
       %{conn: conn} do
    view = settings(conn, person_fixture())

    assert has_element?(view, "#nav-my-roles")
    assert has_element?(view, "#nav-credentials")
    refute has_element?(view, "#nav-people")
    refute has_element?(view, "#nav-applications")
    refute has_element?(view, "#nav-bindings")
    assert has_element?(view, "#log-out")
  end

  test "someone who manages bindings in one environment is shown the bindings", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application_id = submit_manifest!(administrator).application_id
    staging_admin = person_fixture()

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, application_id, environment_fixture().id}
    )

    view = settings(conn, staging_admin)

    assert has_element?(view, "#nav-bindings")
    refute has_element?(view, "#nav-applications")
  end

  test "every link leads to a page that lets its viewer in", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    conn = log_in_person(conn, administrator)

    for link <- EhosWeb.Navigation.links(administrator) do
      assert {:ok, _view, _html} = live(conn, link.to)
    end
  end

  @tag evidence: "D-42"
  test "the link to the page being viewed, or to the page it is under, is the active one" do
    links =
      EhosWeb.Navigation.links(person_fixture()) ++
        [
          %{
            id: "nav-x",
            label: "X",
            to: "/applications",
            icon: "hero-x-mark",
            section: nil,
            active?: false
          }
        ]

    active = fn path ->
      for link <- EhosWeb.Navigation.mark_active(links, path), link.active?, do: link.id
    end

    assert active.("/credentials") == ["nav-credentials"]
    assert active.("/applications/taxvision") == ["nav-x"]
    assert active.("/applicationsx") == []
    assert active.("/") == []
  end
end
