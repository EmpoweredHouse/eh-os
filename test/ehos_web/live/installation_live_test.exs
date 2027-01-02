defmodule EhosWeb.InstallationLiveTest do
  # D-87, D-90 (#349) in the console: where the installation runs and what it uses, from the
  # function `GET /api/v1/installation` calls, read again while the page is open.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.InstallationCluster
  import Hammox

  @moduletag evidence: "D-90"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup %{conn: conn} do
    %{conn: log_in_person(conn, platform_viewer_fixture())}
  end

  defp environment_named(prefix) do
    environment_fixture(%{name: "#{prefix}-#{System.unique_integer([:positive])}"})
  end

  test "shows the installation, its nodes, and each environment's use against its quota", %{
    conn: conn
  } do
    production = environment_named("production")
    new = environment_named("new")

    mock_list(%{
      nodes: [node_object()],
      node_metrics: [node_metrics()],
      quotas: [quota(production.name, %{"requests.cpu" => "200m", "requests.memory" => "512Mi"})],
      pod_metrics: [pod_metrics(production.name, "ledger", "8280561n", "286820Ki")]
    })

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    refute has_element?(view, "#nodes_loading")
    refute has_element?(view, "#nodes.hidden")
    refute has_element?(view, "#installation-applications_empty:only-child")
    assert has_element?(view, "#installation-console", "https://ehos.test")
    # #749: four eyes as the tests' configuration has it.
    assert has_element?(view, "#installation-four-eyes[data-four-eyes=true]", "On")
    # D-240: the tests' settings require channel binding, which the page does not warn about.
    refute has_element?(view, "#database-channel-binding")
    assert has_element?(view, "#node_k3d-ehos-server-0_cpu", "299m CPU of 14 CPU")
    assert has_element?(view, "#node_k3d-ehos-server-0_memory", "4.5 GiB of 7.7 GiB")

    assert has_element?(view, "#environment_#{production.name}_cpu", "8m CPU")
    assert has_element?(view, "#environment_#{production.name}_memory", "280.1 MiB")
    assert has_element?(view, "#environment_#{production.name}_cpu_quota", "200m CPU of 2 CPU")

    assert has_element?(
             view,
             ~s(#environment_#{production.name}-open[href="/installation/environments/#{production.name}"])
           )

    assert has_element?(
             view,
             "#environment_#{production.name}_memory_quota",
             "512 MiB of 4 GiB"
           )

    assert has_element?(view, "#environment_#{new.name}_cpu_quota", "no quota yet")
    assert has_element?(view, "#application_#{production.name}_ledger_cpu", "8m CPU")
    refute has_element?(view, "#usage-unavailable")
    refute has_element?(view, "#cluster-unavailable")
    assert has_element?(view, "#node-use-explained", "what it can give to pods")
    assert has_element?(view, "#application-use-explained", "in each environment")
    assert has_element?(view, "#environment-use-explained", "against the quota")
  end

  test "says which EHOS runs, from which commit, and when it was installed", %{conn: conn} do
    mock_list(%{nodes: [], node_metrics: [], quotas: [], pod_metrics: []})

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#installation-version", Ehos.Version.version())
    # The suite's build says no commit, and nothing recorded its installation.
    assert has_element?(view, "#installation-commit", "Not set")
    assert has_element?(view, "#installation-installed-at", "Not recorded")

    Ehos.Repo.insert!(%Ehos.Installation.Installed{
      version: Ehos.Version.version(),
      installed_at: ~U[2026-10-20 09:30:00.000000Z]
    })

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(
             view,
             "time#installation-installed-at[datetime='2026-10-20T09:30:00.000000Z']",
             "2026-10-20 09:30 UTC"
           )
  end

  @tag evidence: "D-270"
  test "links the list of EHOS's releases for a person who is no administrator", %{conn: conn} do
    mock_list(%{})

    {:ok, view, _html} = live(conn, ~p"/installation")

    assert has_element?(
             view,
             ~s(#installation-releases-link[href="https://github.com/EmpoweredHouse/eh-os/releases"]),
             "list of EHOS releases"
           )
  end

  test "renders without waiting for the cluster, which it reads once connected", %{conn: conn} do
    document = conn |> get(~p"/installation") |> html_response(200) |> LazyHTML.from_document()

    refute document |> LazyHTML.query("#installation-pending") |> Enum.empty?()
    # Placeholder rows hold the tables' places until the reading arrives.
    refute document |> LazyHTML.query("#nodes_loading[aria-busy] tr") |> Enum.empty?()
  end

  test "says the usage is unavailable without the metrics API, and shows the rest", %{
    conn: conn
  } do
    production = environment_named("production")

    mock_list(%{
      nodes: [node_object()],
      node_metrics: {:error, :not_found},
      quotas: [quota(production.name)],
      pod_metrics: {:error, :not_found}
    })

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#usage-unavailable")
    assert has_element?(view, "#node_k3d-ehos-server-0_cpu", "not known")
    assert has_element?(view, "#environment_#{production.name}_cpu", "not known")
    assert has_element?(view, "#environment_#{production.name}_cpu_quota", "0m CPU of 2 CPU")
    assert has_element?(view, "#application-use-empty #no-applications")
  end

  @tag evidence: "D-240"
  test "warns that the chart lowered the channel binding of EHOS's own database", %{conn: conn} do
    stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> :prefer end)
    mock_list(%{})

    {:ok, view, _html} = live(conn, ~p"/installation")

    assert has_element?(
             view,
             "#database-channel-binding",
             "EHOS signs in to its own database with channel binding at prefer, not require."
           )
  end

  test "says which lists could not be read, and shows the description", %{conn: conn} do
    mock_list_failing(:timeout)

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#nodes-unavailable")
    assert has_element?(view, "#quotas-unavailable")
    assert has_element?(view, "#usage-unavailable")
    assert has_element?(view, "#installation-console", "https://ehos.test")
  end

  # #349's review: a row's id and a cell's of another row never meet.
  test "gives every row and cell an id of its own, whatever the names", %{conn: conn} do
    web = environment_named("web")
    web_cpu = environment_fixture(%{name: web.name <> "-cpu"})
    mock_list(%{quotas: [quota(web.name), quota(web_cpu.name)]})

    # LiveViewTest refuses a page that renders one id twice.
    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#environment_#{web_cpu.name}")
    assert has_element?(view, "#environment_#{web.name}_cpu")
  end

  test "says a quota is not known, rather than not made, when the quotas cannot be listed", %{
    conn: conn
  } do
    production = environment_named("production")
    mock_list(%{nodes: [node_object()], quotas: {:error, :timeout}})

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#environment_#{production.name}_cpu_quota", "not known")
    refute has_element?(view, "#nodes-unavailable")

    # With the quotas listed and the nodes not, an environment without one has none yet.
    mock_list(%{nodes: {:error, :timeout}})
    send(view.pid, :refresh)
    render_async(view)

    assert has_element?(view, "#environment_#{production.name}_cpu_quota", "no quota yet")
  end

  test "shows a reading as it comes, a list that failed included, as the API does", %{
    conn: conn
  } do
    mock_list(%{nodes: [node_object()], node_metrics: [node_metrics()]})
    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    # A client that raises fails its list, not the page.
    mock_list_raising("the cluster's client fails")
    send(view.pid, :refresh)
    render_async(view)

    assert has_element?(view, "#nodes-unavailable")
    refute has_element?(view, "#node_k3d-ehos-server-0_cpu")
    refute has_element?(view, "#reading-stale")
  end

  # The reading's task itself fails only when what it asks besides the cluster does, the database,
  # which a test cannot stop for one process: its callback is called as LiveView calls it.
  test "keeps the last reading, said to be the last, when the reading's task fails" do
    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, reading: :read, stale?: false}}

    assert {:noreply, %{assigns: %{reading: :read, stale?: true}}} =
             EhosWeb.InstallationLive.handle_async(:reading, {:exit, :database_gone}, socket)

    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, reading: :pending}}

    assert {:noreply, %{assigns: %{reading: :failed}}} =
             EhosWeb.InstallationLive.handle_async(:reading, {:exit, :database_gone}, socket)
  end

  test "reads the cluster again while it is open", %{conn: conn} do
    mock_list(%{nodes: [node_object()], node_metrics: [node_metrics()]})
    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)
    assert has_element?(view, "#node_k3d-ehos-server-0_cpu", "299m CPU")

    used = %{"cpu" => "1500m", "memory" => "1Gi"}
    mock_list(%{nodes: [node_object()], node_metrics: [Map.put(node_metrics(), "usage", used)]})
    send(view.pid, :refresh)
    render_async(view)

    assert has_element?(view, "#node_k3d-ehos-server-0_cpu", "1.50 CPU of 14 CPU")
  end

  test "says what it did not read is not shown, not that there is none", %{conn: conn} do
    viewer = platform_viewer_fixture()
    environment_named("production")
    mock_list(%{nodes: [node_object()]})
    {:ok, view, _html} = conn |> log_in_person(viewer) |> live(~p"/installation")
    render_async(view)

    # The capability goes while the page is open: the next reading is refused, and none is shown.
    Ehos.Repo.delete_all(
      from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^viewer.id
    )

    send(view.pid, :refresh)
    render_async(view)

    for card <- ~w(node-use environment-use application-use) do
      assert has_element?(view, "##{card}-empty", "You need a platform capability to see this.")
    end
  end

  test "is refused, and recorded, without a platform capability", %{conn: conn} do
    person = person_fixture()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_person(person) |> live(~p"/installation")

    assert [%{outcome: :refused, details: %{"page" => "EhosWeb.InstallationLive"}}] =
             Ehos.Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "page.open" and e.actor_id == ^person.id,
                 select: %{outcome: e.outcome, details: e.details}
             )
  end

  defp mock_list_raising(message),
    do: stub(Ehos.Installation.ClusterMock, :list, fn _kind -> raise message end)
end
