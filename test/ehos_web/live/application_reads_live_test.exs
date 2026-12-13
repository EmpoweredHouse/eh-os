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

  # What the page of an environment reads besides its secrets: its deployments and their events,
  # its agreements, its database's binding and its data sessions.
  @environment_page ~w(deployments audit_events sign_in_agreements people_agreements
                       mail_agreements service_agreements resource_bindings data_sessions)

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

    {_html, read} =
      Ehos.Queries.answered_by(view.pid, fn -> render_patch(view, ~p"/applications/office") end)

    # More than 5, so the Builds tab is linked.
    assert has_element?(view, "#latest-builds-all")
    assert for({"deployments", _rows} <- read, do: :in_force) == [:in_force]
    assert for({"application_builds", rows} <- read, do: rows) == [6]
  end

  test "the tab Secrets reads the environment's secrets, and nothing else of its page", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/office?environment=staging")

    {_html, read} =
      Ehos.Queries.made_by(view.pid, fn ->
        render_patch(view, ~p"/applications/office?#{[tab: "secrets", environment: "staging"]}")
      end)

    assert has_element?(view, "#no-secrets")
    assert "secrets" in read

    assert Enum.filter(read, &(&1 in @environment_page)) == []
  end

  test "the mount reads nothing of the Previews tab, which the frame's hook said is the reader's",
       c do
    {{:ok, view, _html}, read} =
      Ehos.Queries.mounted(fn -> live(c.conn, ~p"/applications/office") end)

    assert has_element?(view, "#object-tab-previews")
    refute "environment_templates" in read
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
end
