defmodule EhosWeb.EnvironmentQuotaLiveTest do
  # D-143 (#1013): the environment page sets, changes and clears an environment's own quota and
  # limits, as the API does, through the same decision.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Audit.Event
  alias Ehos.Environments.ClusterMock
  alias Ehos.Repo

  @moduletag evidence: "D-143"

  setup :verify_on_exit!

  @ready %{
    type: "production",
    ready: true,
    reason: "Realised",
    message: "In place.",
    clamped: nil,
    deleting: false,
    delivery: [],
    parked: %{
      count: 0,
      counts: nil,
      full: false,
      unseen: 0,
      messages: [],
      lost: [],
      requested: []
    }
  }

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    mock_environment_status({:ok, @ready})
    mock_apply_environment_ok()

    %{
      conn: log_in_person(conn, administrator),
      production: environment_fixture(%{type: "production"})
    }
  end

  defp allowed,
    do:
      Repo.aggregate(
        from(e in Event, where: e.action == "environment_quota.set" and e.outcome == :allowed),
        :count
      )

  test "sets, changes and clears the quota and limits, beside the installation's and the ceiling",
       %{conn: conn, production: production} do
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    assert has_element?(view, "#environment-quota-table-row-requests-memory", "4Gi")
    assert has_element?(view, "#environment-quota-table-requests-memory")

    view
    |> form("#environment-quota-form", %{
      "resources" => %{
        "quota" => %{"requests.memory" => " 2Gi ", "pods" => ""},
        "limits" => %{"memory" => %{"default" => "1Gi"}}
      }
    })
    |> render_submit()

    assert render(view) =~ "You saved the quota and limits of"
    production = Repo.reload!(production)
    assert production.quota == %{"requests.memory" => "2Gi"}
    assert [%{"type" => "Container", "default" => %{"memory" => "1Gi"}}] = production.limits

    view
    |> form("#environment-quota-form", %{
      "resources" => %{
        "quota" => %{"requests.memory" => ""},
        "limits" => %{"memory" => %{"default" => ""}}
      }
    })
    |> render_submit()

    production = Repo.reload!(production)
    assert production.quota == nil and production.limits == nil
    assert allowed() == 2
  end

  test "says under the quota why a quota above the ceiling is refused", %{
    conn: conn,
    production: production
  } do
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    view
    |> form("#environment-quota-form", %{
      "resources" => %{"quota" => %{"requests.memory" => "64Gi"}}
    })
    |> render_submit()

    assert has_element?(
             view,
             "#environment-quota-table-errors",
             "Check the quota: requests.memory is more than the ceiling's 4Gi."
           )

    refute has_element?(view, "#flash-error")
    assert Repo.reload!(production).quota == nil
  end

  # #1226
  test "keeps what was typed in the quota and limits when a save is refused", %{
    conn: conn,
    production: production
  } do
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    view
    |> form("#environment-quota-form", %{
      "resources" => %{
        "quota" => %{"requests.memory" => "64Gi", "pods" => "12"},
        "limits" => %{"memory" => %{"default" => "1Gi"}}
      }
    })
    |> render_submit()

    assert has_element?(view, "#environment-quota-table-errors")
    assert has_element?(view, "#environment-quota-table-requests-memory[value='64Gi']")
    assert has_element?(view, "#environment-quota-table-pods[value='12']")
    assert has_element?(view, "#environment-limits-fields-memory-default[value='1Gi']")
    assert has_element?(view, "#environment-limits-fields-memory-whose", "its own")
    assert Repo.reload!(production).limits == nil
  end

  test "keeps the stored limits when a refused save sends no limits", %{
    conn: conn,
    production: production
  } do
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    view
    |> form("#environment-quota-form", %{
      "resources" => %{"limits" => %{"memory" => %{"default" => "1Gi"}}}
    })
    |> render_submit()

    render_submit(view, "quota", %{"resources" => %{"quota" => %{"requests.memory" => "64Gi"}}})

    assert has_element?(view, "#environment-quota-table-errors")
    assert has_element?(view, "#environment-limits-fields-memory-default[value='1Gi']")
    assert has_element?(view, "#environment-limits-fields-memory-whose", "its own")
  end

  test "says a refused key as it was sent, and says nothing of it once a save is accepted", %{
    conn: conn,
    production: production
  } do
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    log =
      capture_log(fn ->
        render_submit(view, "quota", %{"resources" => %{"quota" => %{"%{x}" => "1"}}})
      end)

    assert has_element?(view, "#environment-quota-table-errors", "%{x} is not a key")
    refute log =~ "%{x}"

    view
    |> form("#environment-quota-form", %{
      "resources" => %{"quota" => %{"requests.memory" => "2Gi"}}
    })
    |> render_submit()

    assert has_element?(view, "#flash-info", "You saved the quota and limits")
    refute has_element?(view, "#environment-quota-table-errors")
  end

  test "shows what the operator held to the ceiling", %{conn: conn, production: production} do
    mock_environment_status(
      {:ok, Map.put(@ready, :clamped, "pods 30 is held to the ceiling's 20")}
    )

    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")
    render_async(view)

    assert has_element?(view, "#environment-quota-clamped", "pods 30 is held to the ceiling's 20")
  end

  test "is not offered for an ephemeral environment", %{conn: conn} do
    ephemeral = environment_fixture()
    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{ephemeral.name}")
    refute has_element?(view, "#environment-quota")
  end

  test "shows the quota, without a form, to someone who may not change it", %{
    conn: conn,
    production: production
  } do
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator")
    conn = log_in_person(conn, reader)

    {:ok, view, _html} = live(conn, ~p"/installation/environments/#{production.name}")

    assert has_element?(view, "#environment-quota-table-requests-memory-text")
    refute has_element?(view, "#environment-quota-button")
  end

  defp mock_environment_status(status),
    do: stub(ClusterMock, :environment_status, fn _name -> status end)
end
