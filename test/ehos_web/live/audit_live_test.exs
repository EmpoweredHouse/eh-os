defmodule EhosWeb.AuditLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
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

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/installation/audit")

    assert has_element?(view, "#audit-events-#{allowed.id} .outcome-allowed")
    assert has_element?(view, "#audit-events-#{allowed.id}", c.administrator.email)
    assert has_element?(view, "#audit-events-#{allowed.id}", grace.email)
    assert has_element?(view, "#audit-events-#{refused.id} .reason", "already_bound")
  end

  test "says nothing is recorded only when no row is", c do
    empty = "#audit-events-empty #no-audit-events"

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/installation/audit")
    assert has_element?(view, empty)

    {:ok, _agent} = Ehos.Agents.create_agent(c.admin, "month-closer")
    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/installation/audit")
    refute has_element?(view, empty)
  end

  test "a row's details are under it, closed, as indented JSON", c do
    {:ok, _agent} = Ehos.Agents.create_agent(c.admin, "month-closer")
    event = Repo.get_by!(Event, action: "agent.create")
    row = "#audit-events-#{event.id}"

    {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(~p"/installation/audit")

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

    {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/installation/audit")

    assert has_element?(view, "#audit-events-#{submitted.id}")
    refute has_element?(view, "#audit-events-#{platform.id}")
  end

  test "someone who does not read the record is sent away, and that is recorded", c do
    person = person_fixture()

    assert {:error, {:redirect, %{to: "/"}}} =
             c.conn |> log_in_person(person) |> live(~p"/installation/audit")

    assert %Event{outcome: :refused, capability: "ehos.audit.read", actor_id: actor} =
             Repo.get_by!(Event, action: "page.open")

    assert actor == person.id
  end

  describe "the filters" do
    setup c do
      office = submit_manifest!(c.administrator)
      name = "other#{System.unique_integer([:positive])}"
      other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), name))

      %{
        office: Repo.get!(Application, office.application_id),
        other: Repo.get!(Application, other.application_id),
        environment: environment_fixture()
      }
    end

    defp record!(application, environment, outcome) do
      Repo.insert!(%Event{
        occurred_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        via: :api,
        action: "role_binding.grant",
        outcome: outcome,
        reason: if(outcome == :refused, do: "missing_capability"),
        application_id: application.id,
        environment_id: environment && environment.id
      })
    end

    test "narrow to an application's refusals, kept in the address", c do
      refused = record!(c.office, nil, :refused)
      allowed = record!(c.office, nil, :allowed)
      elsewhere = record!(c.other, nil, :refused)

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/audit")

      view
      |> form("#audit-filters", %{where: "application:#{c.office.name}", outcome: "refused"})
      |> render_change()

      assert_patch(
        view,
        ~p"/installation/audit?#{[where: "application:#{c.office.name}", outcome: "refused"]}"
      )

      assert has_element?(view, "#audit-events-#{refused.id}")
      refute has_element?(view, "#audit-events-#{allowed.id}")
      refute has_element?(view, "#audit-events-#{elsewhere.id}")

      assert has_element?(
               view,
               "#audit-events-explained",
               "1 refusal in the application #{c.office.name}."
             )

      assert has_element?(view, "#where-select option[selected]", c.office.name)
      assert has_element?(view, "#outcome-select option[selected][value=refused]")
    end

    test "narrow to an environment from the address", c do
      inside = record!(c.office, c.environment, :allowed)
      outside = record!(c.office, nil, :allowed)

      {:ok, view, _html} =
        c.conn
        |> log_in_person(c.administrator)
        |> live(~p"/installation/audit?#{[where: "environment:#{c.environment.name}"]}")

      assert has_element?(view, "#audit-events-#{inside.id}")
      refute has_element?(view, "#audit-events-#{outside.id}")
    end

    test "offer only the places the reader holds, and leave out any other", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})
      mine = record!(c.office, nil, :refused)

      {:ok, view, _html} =
        c.conn
        |> log_in_person(reader)
        |> live(~p"/installation/audit?#{[where: "application:#{c.other.name}"]}")

      assert has_element?(view, "#where-select option[value='application:#{c.office.name}']")
      refute has_element?(view, "#where-select option[value='application:#{c.other.name}']")
      assert has_element?(view, "#where-select option[value=''][selected]")
      assert has_element?(view, "#audit-events-#{mine.id}")
    end

    test "say when no decision matches", c do
      {:ok, view, _html} =
        c.conn
        |> log_in_person(c.administrator)
        |> live(
          ~p"/installation/audit?#{[where: "application:#{c.other.name}", outcome: "refused"]}"
        )

      assert has_element?(view, "#audit-events-empty #no-audit-events", "No decisions match.")

      assert has_element?(
               view,
               "#audit-events-explained",
               "Refusals in the application #{c.other.name}."
             )
    end

    test "say older rows remain only when more match than the page shows", c do
      address =
        ~p"/installation/audit?#{[where: "application:#{c.office.name}", outcome: "refused"]}"

      many!(c.office, 200)

      {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(address)

      assert has_element?(
               view,
               "#audit-events-explained",
               "200 refusals in the application #{c.office.name}, newest first."
             )

      many!(c.office, 1)
      {:ok, view, _html} = c.conn |> log_in_person(c.administrator) |> live(address)

      assert has_element?(
               view,
               "#audit-events-explained",
               "The newest 200 refusals in the application #{c.office.name}. Older ones stay"
             )
    end

    test "send away a reader whose right went while the page was open", c do
      reader = person_fixture()

      binding =
        bind_role(reader, "ehos.application_administrator", {:application, c.office.id})

      {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/installation/audit")
      Repo.delete!(binding)

      view |> form("#audit-filters", %{outcome: "refused"}) |> render_change()

      assert assert_redirect(view) ==
               {~p"/", %{"error" => "This page needs ehos.audit.read, which you do not hold."}}

      assert %Event{outcome: :refused, capability: "ehos.audit.read", actor_id: actor} =
               Repo.get_by!(Event, action: "page.open")

      assert actor == reader.id
    end

    defp many!(application, count) do
      at = DateTime.add(DateTime.utc_now(), 7200, :second)

      Repo.insert_all(
        Event,
        for n <- 1..count do
          %{
            id: Ecto.UUID.generate(),
            occurred_at: DateTime.add(at, n, :microsecond),
            via: :api,
            action: "role_binding.grant",
            outcome: :refused,
            reason: "missing_capability",
            application_id: application.id,
            details: %{}
          }
        end
      )
    end
  end
end
