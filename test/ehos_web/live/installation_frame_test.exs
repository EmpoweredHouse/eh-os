defmodule EhosWeb.InstallationFrameTest do
  # The installation is one object (D-223): each of its pages draws its header and its one row of
  # tabs, marks the tab it shows, and shows only the tabs whose pages let the reader in (D-82).
  # The License page makes the installation's key pair, one row (Ehos.LicensingFixtures).
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  @moduletag evidence: "D-223"
  @moduletag :capture_log

  @tabs ~w(overview environments templates resources domains assistant-clients license mail logs audit)

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    mock_environment_statuses({:ok, %{}})
    Ehos.InstallationCluster.mock_list(%{})
    Ehos.LogStore.stub_log_store([])

    %{conn: log_in_person(conn, administrator)}
  end

  defp tabs(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("#object-tabs a")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "object-tab-", ""))
  end

  test "each tab's page draws the installation's header and every tab, its own marked", %{
    conn: conn
  } do
    pages = [
      {~p"/installation", "overview"},
      {~p"/installation/mail", "mail"},
      {~p"/installation/environments", "environments"},
      {~p"/installation/templates", "templates"},
      {~p"/installation/resources", "resources"},
      {~p"/installation/domains", "domains"},
      {~p"/installation/assistant-clients", "assistant-clients"},
      {~p"/installation/license", "license"},
      {~p"/installation/logs", "logs"},
      {~p"/installation/audit", "audit"}
    ]

    for {path, active} <- pages do
      {:ok, view, _html} = live(conn, path)

      assert has_element?(view, "#object-header h1", Ehos.Installation.display_name()), path
      assert tabs(view) == @tabs, path
      assert has_element?(view, "#object-tab-#{active}[aria-current=page]"), path
      assert has_element?(view, "#nav-installation[aria-current=page]"), path
    end
  end

  test "a page under a tab names its path, has a switcher, and marks the tab it is under", %{
    conn: conn
  } do
    environment = environment_fixture()
    resource = resource_fixture()

    pages = [
      {~p"/installation/environments/#{environment.name}", "environments", environment.name},
      {~p"/installation/resources/#{resource.name}", "resources", resource.name}
    ]

    for {path, active, name} <- pages do
      {:ok, view, _html} = live(conn, path)

      assert has_element?(view, "#object-path a", "Installation"), path
      assert has_element?(view, "#object-switcher summary", name), path
      assert has_element?(view, "#object-switcher-#{name}[aria-current=page]"), path
      assert has_element?(view, "#object-switcher-all"), path
      assert has_element?(view, "#object-tab-#{active}[aria-current=page]"), path
    end
  end

  test "the domains of every application are a page under the tab Domains", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/installation/domains/applications")

    assert has_element?(view, "#object-header h1", "Domains of applications")
    assert has_element?(view, ~s(#object-path a[href="/installation/domains"]), "Domains")
    assert has_element?(view, "#object-tab-domains[aria-current=page]")

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    assert has_element?(view, ~s(#domains-link[href="/installation/domains/applications"]))
  end

  test "Overview and Mail are pages of their own, each at its address", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/installation")
    # The overview's reads end before it is left, so none dies holding the test's connection.
    render_async(view)

    {:ok, mail, _html} =
      view |> element("#object-tab-mail") |> render_click() |> follow_redirect(conn)

    assert has_element?(mail, "#object-tab-mail[aria-current=page]")
    assert has_element?(mail, "#mail-requests")
    refute has_element?(mail, "#node-use")

    {:ok, overview, _html} =
      mail |> element("#object-tab-overview") |> render_click() |> follow_redirect(conn)

    assert has_element?(overview, "#node-use")
    refute has_element?(overview, "#mail-requests")
  end

  test "an earlier ?tab=mail that a navigation brings goes on to Mail", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert {:error, {:live_redirect, %{to: "/installation/mail"}}} =
             render_patch(view, "/installation?tab=mail")
  end

  test "Mail is not a tab for a platform viewer, whom its address sends to the overview", %{
    conn: conn
  } do
    conn = log_in_person(conn, platform_viewer_fixture())

    assert {:error, {:live_redirect, %{to: "/installation"}}} = live(conn, ~p"/installation/mail")

    {:ok, view, _html} = live(conn, ~p"/installation")
    refute has_element?(view, "#object-tab-mail")
    refute has_element?(view, "#mail-requests")
  end

  defp mock_environment_statuses(statuses),
    do: Hammox.stub(Ehos.Environments.ClusterMock, :environment_statuses, fn -> statuses end)
end
