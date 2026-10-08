defmodule EhosWeb.MyActivityLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-82"

  defp row(actor_id, action, subject_id \\ nil) do
    Repo.insert!(%Event{
      actor_id: actor_id,
      via: :console,
      action: action,
      outcome: :allowed,
      subject_id: subject_id
    })
  end

  test "shows what the person and their agents did, never what someone else did to them",
       %{conn: conn} do
    person = person_fixture()
    {:ok, agent} = Agents.create_agent(Scope.for_person(person), "helper")
    other = person_fixture()

    own = row(person.id, "person.rename")
    agents = row(agent.id, "credential.issue")
    to_them = row(other.id, "person.disable", person.id)
    elsewhere = row(other.id, "person.rename")

    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/me/activity")

    assert has_element?(view, "#my-activity-#{own.id}")
    assert has_element?(view, "#my-activity-#{agents.id}")
    refute has_element?(view, "#my-activity-#{to_them.id}")
    refute has_element?(view, "#my-activity-#{elsewhere.id}")
  end

  test "pages through older rows, merging the person's and their agents'", %{conn: conn} do
    person = person_fixture()
    {:ok, agent} = Agents.create_agent(Scope.for_person(person), "helper")
    now = DateTime.utc_now()

    rows =
      for n <- 1..150 do
        actor = if rem(n, 2) == 0, do: agent.id, else: person.id

        Repo.insert!(%Event{
          actor_id: actor,
          via: :console,
          action: "person.rename",
          outcome: :allowed,
          occurred_at: DateTime.add(now, -n, :second)
        })
      end

    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/me/activity")
    [newest | _] = rows
    oldest = List.last(rows)

    assert has_element?(view, "#my-activity-#{newest.id}")
    refute has_element?(view, "#my-activity-#{oldest.id}")

    view |> element("#older") |> render_click()
    assert has_element?(view, "#my-activity-#{oldest.id}")
    refute has_element?(view, "#older")
  end

  test "needs no capability, and someone signed out is asked to sign in", %{conn: conn} do
    assert {:ok, _view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/me/activity")
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/me/activity")
  end
end
