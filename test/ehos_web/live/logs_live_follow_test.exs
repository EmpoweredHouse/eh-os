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
  import Ehos.LogStore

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

    # The implementation itself, at the address put below: a tail that stays open is a real
    # server's (Ehos.TailingStore).
    stub_log_store_over_http()

    telemetry = Application.get_env(:ehos, Telemetry)
    follower = Application.get_env(:ehos, Telemetry.Follower)

    Application.put_env(:ehos, Telemetry.Follower,
      check_every: 100,
      lasts: 5_000,
      answer_within: 300
    )

    url =
      Ehos.TailingStore.start!([%{"_time" => "2026-10-13T10:00:00Z", "_msg" => "a new line"}])

    Application.put_env(:ehos, Telemetry, Keyword.merge(telemetry, url: url))

    on_exit(fn ->
      Application.put_env(:ehos, Telemetry, telemetry)
      Application.put_env(:ehos, Telemetry.Follower, follower || [])
    end)

    path = ~p"/applications/#{application.name}/logs?#{[environment: staging.name]}"
    %{conn: log_in_person(conn, reader), path: path, binding: binding, person_id: reader.id}
  end

  test "follows until asked to stop", c do
    {:ok, view, _html} = live(c.conn, c.path)

    refute has_element?(view, "#log-lines tr", "a new line")
    view |> element("#follow-logs") |> render_click()
    assert_eventually(fn -> has_element?(view, "#log-lines tr", "a new line") end)
    assert has_element?(view, "#following")

    # From when the page was read: what was written in between is not missed.
    assert_receive {:tail, "/select/logsql/tail", _headers, %{"start_offset" => offset}}
    refute offset == "0s"

    view |> element("#stop-following") |> render_click()
    assert has_element?(view, "#follow-logs")
    refute has_element?(view, "#following")

    # The page let go of its follower; the test ends once it has gone.
    :ok = Ehos.Followers.let_go(c.person_id)
  end

  test "refuses a fourth tail at once", c do
    views =
      for _page <- 1..4 do
        {:ok, view, _html} = live(c.conn, c.path)
        view |> element("#follow-logs") |> render_click()
        view
      end

    assert render(List.last(views)) =~ "already follow 3"
    assert Enum.all?(Enum.take(views, 3), &has_element?(&1, "#following"))

    :ok = Ehos.Followers.let_go(c.person_id)
  end

  test "stops following once the binding is removed (FM-20)", c do
    {:ok, view, _html} = live(c.conn, c.path)
    view |> element("#follow-logs") |> render_click()
    assert has_element?(view, "#following")

    Repo.delete!(%RoleBinding{id: c.binding.id})
    assert_eventually(fn -> render(view) =~ "you can no longer read these logs" end)
  end

  test "ends the tail when the address names an environment it may not read", c do
    {:ok, view, _html} = live(c.conn, c.path)
    view |> element("#follow-logs") |> render_click()
    assert has_element?(view, "#following")

    render_patch(view, String.replace(c.path, ~r/environment=[^&]+/, "environment=nowhere"))
    refute has_element?(view, "#log-filters")

    assert_eventually(fn ->
      Registry.count_match(Ehos.Telemetry.Followers, c.person_id, :_) == 0
    end)
  end

  test "says following stopped when the store never begins its answer", c do
    {:ok, view, _html} = live(c.conn, c.path)

    telemetry = Application.get_env(:ehos, Telemetry)
    url = Ehos.TailingStore.start!([], stall: true, hold: 2_000)
    Application.put_env(:ehos, Telemetry, Keyword.put(telemetry, :url, url))

    view |> element("#follow-logs") |> render_click()
    assert_eventually(fn -> render(view) =~ "the log store stopped answering" end)
    assert has_element?(view, "#follow-logs")
  end

  defp assert_eventually(check, tries \\ 100) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not happen")
      true -> Process.sleep(20) && assert_eventually(check, tries - 1)
    end
  end
end
