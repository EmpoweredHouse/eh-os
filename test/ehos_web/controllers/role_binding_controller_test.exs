defmodule EhosWeb.RoleBindingControllerTest do
  # Stage 7, step 9 (#340): role bindings through EHOS's API, with the Bindings page's checks,
  # records and sentences.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @moduletag evidence: "D-31"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture()

    {:ok, _in_force} =
      put_in_force(Scope.for_person(administrator), version, staging)

    %{
      administrator: administrator,
      application: Applications.get_application_by_name("office"),
      staging: staging,
      ada: person_fixture(),
      nobody: person_fixture()
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp rows(action, outcome) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  defp bind(conn, person, body), do: conn |> as(person) |> post(~p"/api/v1/role-bindings", body)

  describe "reading" do
    test "lists the bindings, each with its id and its holder's, to a binder", c do
      binding =
        bind_role(c.ada, "office.accountant", {:application, c.application.id, c.staging.id})

      assert %{"role_bindings" => listed} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/role-bindings")
               |> json_response(200)

      assert %{
               "id" => binding.id,
               "role" => "office.accountant",
               "held_by" => %{"id" => c.ada.id, "kind" => "person", "name" => c.ada.email},
               "application" => "office",
               "environment" => c.staging.name,
               "gone" => false,
               "beyond_owner" => false,
               "included_by" => nil,
               # A fixture's binding, made by no one; one a grant made is GrantAPITest's (#798).
               "granted_by" => nil,
               "rule" => nil,
               "through" => nil,
               "from_template" => nil,
               "expires_at" => nil,
               "reason" => nil
             } in listed
    end

    test "says which role binding a binding adds nothing beside, as the page does", c do
      wide = bind_role(c.ada, "ehos.application_administrator", {:application, c.application.id})
      narrow = bind_role(c.ada, "ehos.log_reader", {:application, c.application.id, c.staging.id})

      assert %{"role_bindings" => listed} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/role-bindings")
               |> json_response(200)

      by_id = Map.new(listed, &{&1["id"], &1})

      assert by_id[narrow.id]["included_by"] == %{
               "id" => wide.id,
               "role" => "ehos.application_administrator",
               "application" => "office",
               "environment" => nil
             }

      assert by_id[wide.id]["included_by"] == nil
    end

    test "lists the platform roles as the page describes them, to anyone signed in", c do
      assert %{"roles" => roles} =
               c.conn
               |> as(c.nobody)
               |> get(~p"/api/v1/role-bindings/roles")
               |> json_response(200)

      assert Enum.map(roles, & &1["name"]) == Enum.sort(Map.keys(Ehos.Authority.roles()))
      administrator = Enum.find(roles, &(&1["name"] == "ehos.administrator"))

      assert administrator["description"] ==
               Ehos.Authority.role_description("ehos.administrator")

      assert "ehos.log_reader" in administrator["includes"]
      refute "ehos.member" in administrator["includes"]

      assert %{"name" => "ehos.role_binding.manage", "description" => "" <> _} =
               Enum.find(
                 administrator["capabilities"],
                 &(&1["name"] == "ehos.role_binding.manage")
               )

      assert %{"platform_only" => true, "production_only" => false} =
               Enum.find(roles, &(&1["name"] == "ehos.people_reader"))

      assert %{"platform_only" => false, "production_only" => true} =
               Enum.find(roles, &(&1["name"] == "ehos.process_owner"))
    end

    test "lists whom a binding may name: people who are not disabled, then agents", c do
      {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(c.ada), "month-closer")

      assert %{"principals" => principals} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/role-bindings/principals")
               |> json_response(200)

      # As the page's form shows them: a person by email alone (#340).
      assert %{"id" => c.ada.id, "kind" => "person", "email" => c.ada.email} in principals

      assert %{
               "id" => agent.id,
               "kind" => "agent",
               "name" => "month-closer",
               "owner" => c.ada.email
             } in principals

      assert List.last(principals)["kind"] == "agent"
    end

    # #726: nor an agent whose owner is disabled, and binding it is refused as naming no one.
    test "lists no agent of a disabled owner, and binding one names no one", c do
      {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(c.ada), "month-closer")
      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), c.ada)

      assert %{"principals" => principals} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/role-bindings/principals")
               |> json_response(200)

      refute Enum.any?(principals, &(&1["id"] in [c.ada.id, agent.id]))

      body = %{principal: agent.id, role: "ehos.people_reader"}

      assert c.conn |> bind(c.administrator, body) |> json_response(404) == %{
               "error" => "not_found",
               "message" => "No person or agent has that id."
             }

      refute Repo.get_by(RoleBinding, principal_id: agent.id)
    end

    test "refuses someone who manages no binding, recorded, as the page does", c do
      for path <- [~p"/api/v1/role-bindings", ~p"/api/v1/role-bindings/principals"] do
        assert %{"error" => "forbidden", "message" => message} =
                 c.conn |> as(c.nobody) |> get(path) |> json_response(403)

        assert message =~ "ehos.role_binding.manage"
      end

      assert [%{reason: "missing_capability", via: :api}, %{via: :api}] =
               rows("role_binding.read", :refused)
    end
  end

  describe "binding" do
    test "binds an application's role by the names of its application and environment", c do
      body = %{
        principal: c.ada.id,
        role: "office.accountant",
        application: "office",
        environment: c.staging.name
      }

      assert %{"role_binding" => made} =
               c.conn |> bind(c.administrator, body) |> json_response(201)

      assert %{"role" => "office.accountant", "principal" => principal, "id" => id} = made
      assert principal == c.ada.id
      assert %RoleBinding{environment_id: environment_id} = Repo.get!(RoleBinding, id)
      assert environment_id == c.staging.id

      assert [%Event{via: :api, subject_id: subject_id}] = rows("role_binding.bind", :allowed)
      assert subject_id == c.ada.id
    end

    test "binds a platform role at the whole platform when no application is named", c do
      body = %{principal: c.ada.id, role: "ehos.people_reader"}

      assert %{"role_binding" => %{"id" => id}} =
               c.conn |> bind(c.administrator, body) |> json_response(201)

      assert %RoleBinding{application_id: nil, environment_id: nil} = Repo.get!(RoleBinding, id)
    end

    # D-203: a role binding to a production environment's data, with its duration and reason.
    @tag evidence: "D-203"
    test "binds a data role in production for the duration and the reason given, and lists both",
         c do
      production = environment_fixture(%{type: "production"})
      before = DateTime.utc_now() |> DateTime.truncate(:second)

      body = %{
        principal: c.ada.id,
        role: "ehos.data_reader",
        application: "office",
        environment: production.name,
        duration: 4 * 3_600,
        reason: "Check the invoices of support ticket 4711"
      }

      assert %{"role_binding" => made} =
               c.conn |> bind(c.administrator, body) |> json_response(201)

      assert %{"reason" => "Check the invoices of support ticket 4711", "expires_at" => ends} =
               made

      {:ok, ends, 0} = DateTime.from_iso8601(ends)
      assert DateTime.diff(ends, before) in 14_400..14_402

      assert %{"role_bindings" => listed} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/role-bindings")
               |> json_response(200)

      assert [
               %{
                 "reason" => "Check the invoices of support ticket 4711",
                 "expires_at" => listed_end
               }
             ] =
               Enum.filter(listed, &(&1["id"] == made["id"]))

      assert listed_end == made["expires_at"]
    end

    @tag evidence: "D-203"
    test "refuses a data role in production without a reason or past the maximum, and terms elsewhere",
         c do
      production = environment_fixture(%{type: "production"})
      at = %{principal: c.ada.id, application: "office", environment: production.name}

      for {body, code} <- [
            {Map.put(at, :role, "ehos.data_reader"), "reason_required"},
            {Map.merge(at, %{role: "ehos.data_reader", reason: "Too short"}), "invalid_reason"},
            {Map.merge(at, %{
               role: "ehos.data_reader",
               reason: "Check ticket 4711",
               duration: 8 * 86_400
             }), "invalid_duration"},
            {Map.merge(at, %{
               role: "ehos.data_reader",
               reason: "Check ticket 4711",
               duration: "4h"
             }), "invalid_duration"},
            {%{principal: c.ada.id, role: "ehos.people_reader", reason: "Check ticket 4711"},
             "not_expiring"}
          ] do
        assert %{"error" => ^code, "message" => message} =
                 c.conn |> bind(c.administrator, body) |> json_response(422)

        assert is_binary(message)
      end

      # In the API's own unit: the page offers hours, the API takes seconds.
      body = Map.merge(at, %{role: "ehos.data_reader", reason: "Check ticket 4711", duration: 24})

      assert c.conn |> bind(c.administrator, body) |> json_response(422) == %{
               "error" => "invalid_duration",
               "message" =>
                 "The duration is not valid. Give a whole number of seconds from 3600 (1 hour) " <>
                   "to 604800, the longest time the installation allows."
             }
    end

    # #714
    test "refuses a disabled person as one it does not know", c do
      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), c.ada)

      conn = bind(c.conn, c.administrator, %{principal: c.ada.id, role: "ehos.people_reader"})

      # As for an id no one has, with no refusal of its own.
      assert json_response(conn, 404) == %{
               "error" => "not_found",
               "message" => "No person or agent has that id."
             }

      refute Repo.get_by(RoleBinding, principal_id: c.ada.id)
    end

    test "refuses a binder what D-31 refuses on the page, in the page's words", c do
      application_administrator = person_fixture()

      bind_role(
        application_administrator,
        "ehos.application_administrator",
        {:application, c.application.id}
      )

      body = %{principal: c.ada.id, role: "ehos.administrator", application: "office"}

      assert %{"error" => "escalation", "message" => message} =
               c.conn |> bind(application_administrator, body) |> json_response(403)

      assert message == EhosWeb.BindingsLive.refusal(:escalation, "ehos.administrator")

      for {body, status, code} <- [
            {%{principal: c.ada.id, role: "office.accountant"}, 422, "needs_environment"},
            {%{principal: c.ada.id, role: "ehos.people_reader", application: "office"}, 422,
             "platform_only"},
            {%{
               principal: c.ada.id,
               role: "ehos.process_owner",
               application: "office",
               environment: c.staging.name
             }, 422, "production_only"},
            {%{principal: c.ada.id, role: "ehos.nonsense"}, 422, "unknown_role"}
          ] do
        assert %{"error" => ^code} =
                 c.conn |> bind(c.administrator, body) |> json_response(status)
      end

      elsewhere = environment_fixture()

      body = %{
        principal: c.ada.id,
        role: "office.accountant",
        application: "office",
        environment: elsewhere.name
      }

      assert c.conn |> bind(c.administrator, body) |> json_response(409) == %{
               "error" => "not_in_force",
               "message" => "office.accountant is not a role of the version in force there."
             }

      assert [%Event{reason: "escalation", via: :api} | _] = rows("role_binding.bind", :refused)
    end

    test "asks someone who manages no binding before any name, and records what they gave", c do
      for application <- ["office", "no-such-application"] do
        body = %{principal: c.ada.id, role: "office.accountant", application: application}

        assert c.conn |> bind(c.nobody, body) |> json_response(403) == %{
                 "error" => "forbidden",
                 "message" =>
                   "You cannot manage role bindings there. None of your roles grants ehos.role_binding.manage at that place."
               }
      end

      assert [first, second] = rows("role_binding.bind", :refused)
      assert first.details["application"] == "office"
      assert second.details["application"] == "no-such-application"
      assert first.reason == "forbidden" and second.reason == "forbidden"
    end

    test "tells an unknown application only to someone who manages bindings everywhere", c do
      body = %{principal: c.ada.id, role: "office.accountant", application: "nothing-here"}

      assert c.conn |> bind(c.administrator, body) |> json_response(404) == %{
               "error" => "unknown_scope",
               "message" => "That application or environment no longer exists."
             }

      # D-46: what the caller gave is kept cut, as every other refusal keeps it.
      long = %{body | role: String.duplicate("x", 500)}

      assert c.conn |> bind(c.administrator, long) |> json_response(404) == %{
               "error" => "unknown_scope",
               "message" => "That application or environment no longer exists."
             }

      assert %Event{details: %{"role" => role}} =
               "role_binding.bind" |> rows(:refused) |> List.last()

      assert role == String.duplicate("x", 64)

      binder = person_fixture()
      bind_role(binder, "ehos.application_administrator", {:application, c.application.id})

      assert c.conn |> bind(binder, body) |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot manage role bindings there. None of your roles grants ehos.role_binding.manage at that place."
             }
    end

    test "answers a principal that names nobody as not found, not as a credential's code", c do
      body = %{principal: Ecto.UUID.generate(), role: "ehos.people_reader"}

      assert %{"error" => "not_found", "message" => message} =
               c.conn |> bind(c.administrator, body) |> json_response(404)

      assert message =~ "person or agent"
    end

    test "refuses a request whose fields do not fit, before any decision", c do
      for body <- [
            %{role: "ehos.people_reader"},
            %{principal: c.ada.id},
            %{principal: c.ada.id, role: 7},
            %{principal: c.ada.id, role: "office.accountant", environment: "staging"}
          ] do
        assert %{"error" => "invalid"} =
                 c.conn |> bind(c.administrator, body) |> json_response(422)
      end

      assert rows("role_binding.bind", :refused) == []
    end
  end

  describe "unbinding" do
    test "removes a binding by its id, recorded", c do
      binding = bind_role(c.ada, "ehos.people_reader")

      assert %{"role_binding" => %{"id" => id}} =
               c.conn
               |> as(c.administrator)
               |> delete(~p"/api/v1/role-bindings/#{binding.id}")
               |> json_response(200)

      assert id == binding.id
      refute Repo.get(RoleBinding, binding.id)
      assert [%Event{via: :api}] = rows("role_binding.unbind", :allowed)
    end

    test "keeps the last administrator of the platform", c do
      binding =
        Repo.get_by!(RoleBinding, principal_id: c.administrator.id, role: "ehos.administrator")

      assert c.conn
             |> as(c.administrator)
             |> delete(~p"/api/v1/role-bindings/#{binding.id}")
             |> json_response(409) == %{
               "error" => "last_administrator",
               "message" =>
                 "That is the last administrator of the platform. Bind ehos.administrator to another person first."
             }
    end

    test "answers an id that names no binding as not found", c do
      for id <- [Ecto.UUID.generate(), "not-an-id"] do
        assert c.conn
               |> as(c.administrator)
               |> delete(~p"/api/v1/role-bindings/#{id}")
               |> json_response(404) == %{
                 "error" => "not_found",
                 "message" => "That role binding no longer exists."
               }
      end
    end

    test "refuses someone who manages no binding before the id is looked up", c do
      binding = bind_role(c.ada, "ehos.people_reader")

      for id <- [binding.id, Ecto.UUID.generate()] do
        assert c.conn
               |> as(c.nobody)
               |> delete(~p"/api/v1/role-bindings/#{id}")
               |> json_response(403) == %{
                 "error" => "forbidden",
                 "message" =>
                   "You cannot manage role bindings there. None of your roles grants ehos.role_binding.manage at that place."
               }
      end

      assert Repo.get(RoleBinding, binding.id)

      assert [%Event{reason: "forbidden", via: :api}, %Event{reason: "forbidden", via: :api}] =
               rows("role_binding.unbind", :refused)
    end
  end
end
