defmodule EhosWeb.InstallationFrameTest do
  # The installation is one object (D-223): each of its pages draws its header and its one row of
  # tabs, marks the tab it shows, and shows only the tabs whose pages let the reader in (D-82).
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  @moduletag evidence: "D-223"
  @moduletag :capture_log

  @tabs ~w(overview environments templates resources domains assistant-clients mail logs audit)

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
      {~p"/installation?tab=mail", "mail"},
      {~p"/environments", "environments"},
      {~p"/templates", "templates"},
      {~p"/resources", "resources"},
      {~p"/installation/domain", "domains"},
      {~p"/assistant-clients", "assistant-clients"},
      {~p"/logs", "logs"},
      {~p"/audit", "audit"}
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
      {~p"/environments/#{environment.name}", "environments", environment.name},
      {~p"/resources/#{resource.name}", "resources", resource.name}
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
    {:ok, view, _html} = live(conn, ~p"/domains")

    assert has_element?(view, "#object-header h1", "Domains of applications")
    assert has_element?(view, ~s(#object-path a[href="/installation/domain"]), "Domains")
    assert has_element?(view, "#object-tab-domains[aria-current=page]")

    {:ok, view, _html} = live(conn, ~p"/installation/domain")
    assert has_element?(view, ~s(#domains-link[href="/domains"]))
  end

  test "Overview and Mail patch the same page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/installation")

    view |> element("#object-tab-mail") |> render_click()

    assert_patch(view, ~p"/installation?tab=mail")
    assert has_element?(view, "#mail-requests")
    assert has_element?(view, "#installation-overview.hidden #node-use")

    view |> element("#object-tab-overview") |> render_click()

    assert_patch(view, ~p"/installation")
    refute has_element?(view, "#mail-requests")
  end

  test "Mail is not a tab for a platform viewer, who sees the overview at its address", %{
    conn: conn
  } do
    {:ok, view, _html} =
      conn |> log_in_person(platform_viewer_fixture()) |> live(~p"/installation?tab=mail")

    refute has_element?(view, "#object-tab-mail")
    refute has_element?(view, "#mail-requests")
    assert has_element?(view, "#object-tab-overview[aria-current=page]")
  end

  defp mock_environment_statuses(statuses),
    do: Hammox.stub(Ehos.Environments.ClusterMock, :environment_statuses, fn -> statuses end)
end
