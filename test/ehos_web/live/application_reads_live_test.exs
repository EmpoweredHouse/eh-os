defmodule EhosWeb.ApplicationReadsLiveTest do
  # #2375: an application's page reads what it shows, once: the Overview the deployments in force
  # once and 6 builds for its 5 rows, the tab Secrets the secrets alone, and the mount none of
  # what the Previews tab shows.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.OpenBao

  alias Ehos.Applications
  alias Ehos.Builds.Build
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    submit_manifest!(administrator)
    environment_fixture(%{name: "staging"})
    stub_openbao()

    %{
      conn: log_in_person(conn, administrator),
      administrator: administrator,
      application: Applications.get_application_by_name("office")
    }
  end

  test "the overview reads the deployments in force once, and 6 builds to show 5", c do
    for run_id <- 1..8, do: build!(c, run_id)
    {:ok, view, _html} = live(c.conn, ~p"/applications/office?tab=environments")

    queries = queries_of(view, fn -> render_patch(view, ~p"/applications/office") end)

    # More than 5, so the Builds tab is linked.
    assert has_element?(view, "#latest-builds-all")

    in_force = Enum.filter(queries, &(&1.source == "deployments"))
    assert length(in_force) == 1
    assert [%{rows: 6}] = Enum.filter(queries, &(&1.source == "application_builds"))
  end

  defp build!(c, run_id) do
    Repo.insert!(%Build{
      application_id: c.application.id,
      image: "ghcr.io/empoweredhouse/office@sha256:" <> String.duplicate("b", 64),
      image_digest: "sha256:" <> String.duplicate("b", 64),
      manifest: "{}",
      manifest_digest: "sha256:" <> String.duplicate("d", 64),
      bundle_digest: String.duplicate("e", 64),
      repository_id: 7,
      repository: "EmpoweredHouse/office",
      ref: "refs/heads/main",
      commit: String.duplicate("c", 40),
      event: "push",
      run_id: run_id,
      run_attempt: 1,
      stated: %{},
      registered_by_id: c.administrator.id,
      registered_at: DateTime.utc_now()
    })
  end

  # The queries the view's process makes while `act` runs, each with its table and the rows it
  # answered.
  defp queries_of(view, act) do
    ref = make_ref()
    handler = "reads-#{inspect(ref)}"
    :ok = :telemetry.attach(handler, [:ehos, :repo, :query], &__MODULE__.sent/4, {self(), ref})

    try do
      act.()
    after
      :telemetry.detach(handler)
    end

    for {pid, query} <- received(ref, []), pid == view.pid, do: query
  end

  defp received(ref, queries) do
    receive do
      {^ref, pid, query} -> received(ref, [{pid, query} | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end

  @doc false
  def sent(_event, _measurements, metadata, {test, ref}) do
    rows =
      case metadata.result do
        {:ok, %{num_rows: rows}} -> rows
        _error -> nil
      end

    send(test, {ref, self(), %{source: metadata.source, rows: rows}})
  end
end
