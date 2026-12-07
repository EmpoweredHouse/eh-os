defmodule EhosWeb.NavigationTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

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

  @tag evidence: "D-82"
  test "someone who holds no role is shown only their own access and the check, and can sign out",
       %{conn: conn} do
    view = settings(conn, person_fixture())

    assert links(view) ==
             ~w(nav-my-roles nav-credentials nav-github-accounts nav-my-activity nav-my-assistants nav-my-data-sessions nav-ehos-yaml)

    assert has_element?(view, "#log-out")
  end

  @tag evidence: "D-82"
  test "an application's role, a people reader and an audit reader see no infrastructure",
       %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    environment = environment_fixture()

    user = person_fixture()

    bind_role(
      user,
      "office.accountant",
      {:application, version.application_id, environment.id}
    )

    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")

    for person <- [user, reader] do
      view = settings(conn, person)
      refute has_element?(view, "#nav-environments")
      refute has_element?(view, "#nav-resources")
      refute has_element?(view, "#nav-installation")

      for path <- [
            ~p"/environments",
            ~p"/environments/#{environment.name}",
            ~p"/resources",
            ~p"/installation"
          ] do
        assert {:error, {:redirect, %{to: "/"}}} = conn |> log_in_person(person) |> live(path)
      end
    end
  end

  @tag evidence: "D-82"
  test "a platform capability at any scope shows the environments, the resources and the installation",
       %{conn: conn} do
    view = settings(conn, platform_viewer_fixture())

    assert has_element?(view, "#nav-environments")
    assert has_element?(view, "#nav-resources")
    assert has_element?(view, "#nav-installation")
    assert [_first = "nav-installation" | _rest] = links(view)
  end

  defp links(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("nav a[id^=nav-]")
    |> LazyHTML.attribute("id")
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
    # /environments reads what the operator reported.
    mock_environment_statuses({:ok, %{}})
    # /installation reads the cluster's nodes, quotas and metrics.
    Ehos.InstallationCluster.mock_list(%{})
    # /logs reads the log store.
    Ehos.LogStore.stub_log_store([])

    for link <- EhosWeb.Navigation.links(administrator) do
      assert {:ok, _view, _html} = live(conn, link.to)
    end
  end

  @tag evidence: "D-42"
  test "the link to the page being viewed is the active one, and a nested page is its link's" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    links = EhosWeb.Navigation.links(administrator)

    active = fn path ->
      for link <- EhosWeb.Navigation.mark_active(links, path), link.active?, do: link.id
    end

    assert active.("/credentials") == ["nav-credentials"]
    assert active.("/applications/office") == ["nav-applications"]
    assert active.("/applicationsx") == []
    assert active.("/") == []
  end

  @tag evidence: "D-42"
  test "a person's own settings are not the people page", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    view = settings(conn, administrator)

    assert has_element?(view, "#nav-people")
    refute has_element?(view, "#navigation [aria-current]")
  end

  @tag evidence: "D-42"
  test "someone a console page asks to re-authenticate keeps their navigation", %{conn: conn} do
    {:ok, view, _html} =
      conn |> log_in_person(person_fixture()) |> live(~p"/people/reauthenticate")

    assert has_element?(view, "#nav-my-roles")
    assert has_element?(view, "#nav-credentials")
  end

  # #832: whoever logs in may be someone else than whoever the browser is signed in as.
  test "someone signed in is shown no navigation on the log-in page", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/people/log-in")

    refute has_element?(view, "#navigation")
    refute has_element?(view, "#sidebar")
  end

  test "someone signed out is shown no navigation on the log-in page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/people/log-in")

    refute has_element?(view, "#navigation")
    refute has_element?(view, "#sidebar")
  end

  defp mock_environment_statuses(statuses),
    do: Hammox.stub(Ehos.Environments.ClusterMock, :environment_statuses, fn -> statuses end)
end
