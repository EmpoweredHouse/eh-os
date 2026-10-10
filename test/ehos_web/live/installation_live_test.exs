defmodule EhosWeb.InstallationLiveTest do
  # D-87, D-90 (#349) in the console: where the installation runs and what it uses, from the
  # function `GET /api/installation` calls, read again while the page is open.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.InstallationCluster
  import Mox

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

    stub!(%{
      nodes: [node_object()],
      node_metrics: [node_metrics()],
      quotas: [quota(production.name, %{"requests.cpu" => "200m", "requests.memory" => "512Mi"})],
      pod_metrics: [pod_metrics(production.name, "ledger", "8280561n", "286820Ki")]
    })

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#installation-console", "https://ehos.test")
    assert has_element?(view, "#node-k3d-ehos-server-0-cpu", "299m CPU of 14 CPU")
    assert has_element?(view, "#node-k3d-ehos-server-0-memory", "4.5 GiB of 7.7 GiB")

    assert has_element?(view, "#environment-#{production.name}-cpu", "8m CPU")
    assert has_element?(view, "#environment-#{production.name}-memory", "280.1 MiB")
    assert has_element?(view, "#environment-#{production.name}-cpu-quota", "200m CPU of 2 CPU")

    assert has_element?(
             view,
             "#environment-#{production.name}-memory-quota",
             "512 MiB of 4 GiB"
           )

    assert has_element?(view, "#environment-#{new.name}-cpu-quota", "no quota yet")
    assert has_element?(view, "#application-#{production.name}_ledger-cpu", "8m CPU")
    refute has_element?(view, "#usage-unavailable")
    refute has_element?(view, "#cluster-unavailable")
  end

  test "renders without waiting for the cluster, which it reads once connected", %{conn: conn} do
    document = conn |> get(~p"/installation") |> html_response(200) |> LazyHTML.from_document()

    refute document |> LazyHTML.query("#installation-pending") |> Enum.empty?()
  end

  test "says the usage is unavailable without the metrics API, and shows the rest", %{
    conn: conn
  } do
    production = environment_named("production")

    stub!(%{
      nodes: [node_object()],
      node_metrics: {:error, :not_found},
      quotas: [quota(production.name)],
      pod_metrics: {:error, :not_found}
    })

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#usage-unavailable")
    assert has_element?(view, "#node-k3d-ehos-server-0-cpu", "not known")
    assert has_element?(view, "#environment-#{production.name}-cpu", "not known")
    assert has_element?(view, "#environment-#{production.name}-cpu-quota", "0m CPU of 2 CPU")
    assert has_element?(view, "#no-applications")
  end

  test "says so when the cluster cannot be read", %{conn: conn} do
    stub(Ehos.Installation.ClusterMock, :list, fn _kind -> {:error, :timeout} end)

    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)

    assert has_element?(view, "#cluster-unavailable")
    assert has_element?(view, "#installation-console", "https://ehos.test")
  end

  test "reads the cluster again while it is open", %{conn: conn} do
    stub!(%{nodes: [node_object()], node_metrics: [node_metrics()]})
    {:ok, view, _html} = live(conn, ~p"/installation")
    render_async(view)
    assert has_element?(view, "#node-k3d-ehos-server-0-cpu", "299m CPU")

    used = %{"cpu" => "1500m", "memory" => "1Gi"}
    stub!(%{nodes: [node_object()], node_metrics: [Map.put(node_metrics(), "usage", used)]})
    send(view.pid, :refresh)
    render_async(view)

    assert has_element?(view, "#node-k3d-ehos-server-0-cpu", "1.50 CPU of 14 CPU")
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
end
