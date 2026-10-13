defmodule EhosWeb.LogsLiveFollowTest do
  # #464, D-97: following in the console against a store whose tail stays open: stopping it, a
  # fourth refused, and the binding removed while it runs.
  #
  # Not async: the store's address and the tail's bounds are the application's settings, set here
  # to a store of the test's own and to a tail of seconds.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo
  alias Ehos.Telemetry

  @moduletag evidence: "D-97"
  @moduletag :capture_log

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

    telemetry = Application.get_env(:ehos, Telemetry)
    follower = Application.get_env(:ehos, Telemetry.Follower)
    Application.put_env(:ehos, Telemetry.Follower, check_every: 100, lasts: 5_000)

    url =
      Ehos.TailingStore.start!([%{"_time" => "2026-10-13T10:00:00Z", "_msg" => "a new line"}])

    Application.put_env(:ehos, Telemetry, Keyword.merge(telemetry, url: url, req_options: []))

    on_exit(fn ->
      Application.put_env(:ehos, Telemetry, telemetry)
      Application.put_env(:ehos, Telemetry.Follower, follower || [])
    end)

    path = ~p"/applications/#{application.name}/logs?#{[environment: staging.name]}"
    %{conn: log_in_person(conn, reader), path: path, binding: binding}
  end

  test "follows until asked to stop", c do
    {:ok, view, _html} = live(c.conn, c.path)

    view |> element("#follow-logs") |> render_click()
    assert_eventually(fn -> has_element?(view, "#log-lines tr", "a new line") end)
    assert has_element?(view, "#following")

    view |> element("#stop-following") |> render_click()
    assert has_element?(view, "#follow-logs")
    refute has_element?(view, "#following")
  end

  test "refuses a fourth tail at once", c do
    views =
      for _page <- 1..4 do
        {:ok, view, _html} = live(c.conn, c.path)
        view |> element("#follow-logs") |> render_click()
        view
      end

    assert render(List.last(views)) =~ "already follow three"
    assert Enum.all?(Enum.take(views, 3), &has_element?(&1, "#following"))
  end

  test "stops following once the binding is removed (FM-20)", c do
    {:ok, view, _html} = live(c.conn, c.path)
    view |> element("#follow-logs") |> render_click()
    assert has_element?(view, "#following")

    Repo.delete!(%RoleBinding{id: c.binding.id})
    assert_eventually(fn -> render(view) =~ "you may no longer read these logs" end)
  end

  defp assert_eventually(check, tries \\ 100) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not happen")
      true -> Process.sleep(20) && assert_eventually(check, tries - 1)
    end
  end
end
