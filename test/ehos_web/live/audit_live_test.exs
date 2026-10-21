defmodule EhosWeb.AuditLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.RoleBindings

  @moduletag evidence: "D-39"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, admin: Scope.for_person(administrator)}
  end

  test "an administrator reads decisions, allowed and refused, with who made them", c do
    grace = person_fixture()
    {:ok, _} = RoleBindings.bind(c.admin, grace.id, "ehos.platform_operator", :platform)

    {:error, :already_bound} =
      RoleBindings.bind(c.admin, grace.id, "ehos.platform_operator", :platform)

    [allowed, refused] = Repo.all(Event) |> Enum.sort_by(& &1.occurred_at, DateTime)

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/audit")

    assert has_element?(view, "#audit-events-#{allowed.id} .outcome-allowed")
    assert has_element?(view, "#audit-events-#{allowed.id}", c.administrator.email)
    assert has_element?(view, "#audit-events-#{allowed.id}", grace.email)
    assert has_element?(view, "#audit-events-#{refused.id} .reason", "already_bound")
  end

  test "says nothing is recorded only when no row is", c do
    # The empty row is shown, by CSS, only in a table with no row: what this selector asks.
    empty = "table:not(:has(>tbody.audit-row)) > #audit-events_empty"

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/audit")
    assert has_element?(view, empty)

    {:ok, _agent} = Ehos.Agents.create_agent(c.admin, "month-closer")
    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/audit")
    refute has_element?(view, empty)
  end

  test "a row's details are under it, closed, as indented JSON", c do
    {:ok, _agent} = Ehos.Agents.create_agent(c.admin, "month-closer")
    event = Repo.get_by!(Event, action: "agent.create")
    row = "#audit-events-#{event.id}"

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/audit")

    assert has_element?(view, "#{row}-toggle[aria-controls='audit-events-#{event.id}-details']")
    assert has_element?(view, "#{row}-details[hidden] .details")
    assert has_element?(view, "#{row}-details .json-key", ~s("name"))
    assert has_element?(view, "#{row}-details .json-string", ~s("month-closer"))
  end

  test "someone who reads one application's record sees none of the platform's", c do
    version = submit_manifest!(c.administrator)
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, version.application_id})
    submitted = Repo.get_by!(Event, action: "manifest.submit")
    {:error, :forbidden} = Ehos.Agents.create_agent(nil, "a platform row")
    platform = Repo.get_by!(Event, action: "agent.create")

    {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/audit")

    assert has_element?(view, "#audit-events-#{submitted.id}")
    refute has_element?(view, "#audit-events-#{platform.id}")
  end

  test "someone who does not read the record is sent away, and that is recorded", c do
    person = person_fixture()

    assert {:error, {:redirect, %{to: "/"}}} = c.conn |> log_in_person(person) |> live(~p"/audit")

    assert %Event{outcome: :refused, capability: "ehos.audit.read", actor_id: actor} =
             Repo.get_by!(Event, action: "page.open")

    assert actor == person.id
  end
end
