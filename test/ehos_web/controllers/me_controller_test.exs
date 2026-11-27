defmodule EhosWeb.MeControllerTest do
  # Stage 7, step 5 (#328): what a person's terminal reads of itself, through EHOS's API, as the
  # console shows it.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Repo

  @moduletag evidence: "D-89"

  @accountant "office.accountant"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    {:ok, _} = put_in_force(admin, version, staging)

    %{admin: admin, administrator: administrator, app: version.application_id, staging: staging}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  defp refusals(action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == :refused,
        select: %{reason: e.reason, via: e.via, subject_id: e.subject_id}
    )
  end

  describe "GET /api/v1/me/roles" do
    test "lists the caller's roles and their agents', as My roles does, unrecorded", c do
      person = person_fixture()
      bind_role(person, @accountant, {:application, c.app, c.staging.id})
      bind_role(person, "ehos.people_reader")
      {:ok, agent} = Agents.create_agent(Scope.for_person(person), "helper")
      bind_role(agent, @accountant, {:application, c.app, c.staging.id})
      conn = as(c.conn, person)
      before = Repo.aggregate(Event, :count)

      roles = conn |> get(~p"/api/v1/me/roles") |> json_response(200)

      assert %{
               "role" => @accountant,
               "held_by" => %{"kind" => "person", "name" => person.email},
               "application" => "office",
               "environment" => c.staging.name,
               "gone" => false,
               "beyond_owner" => false,
               # Bound by a fixture, not a grant; a grant's is GrantAPITest's (#798).
               "grant" => nil,
               "from_template" => nil,
               "expires_at" => nil
             } in roles["roles"]

      assert %{"role" => "ehos.people_reader", "application" => nil, "environment" => nil} =
               Enum.find(roles["roles"], &(&1["role"] == "ehos.people_reader"))

      assert %{"held_by" => %{"kind" => "agent", "name" => "helper (agent of " <> _}} =
               Enum.find(roles["roles"], &(&1["held_by"]["kind"] == "agent"))

      # And ehos.member, which let them in (D-131).
      assert length(roles["roles"]) == 4
      # An allowed read is not recorded.
      assert Repo.aggregate(Event, :count) == before
    end

    @tag evidence: "D-203"
    test "says when a data role's role binding in production ends, and not why", c do
      person = person_fixture()

      live =
        environment_fixture(%{
          name: "live-#{System.unique_integer([:positive])}",
          type: "production"
        })

      ends = DateTime.add(DateTime.utc_now(:second), 3_600)

      Repo.insert!(%RoleBinding{
        principal_id: person.id,
        role: "ehos.data_reader",
        application_id: c.app,
        environment_id: live.id,
        expires_at: ends,
        reason: "Check the invoices of support ticket 4711"
      })

      roles = c.conn |> as(person) |> get(~p"/api/v1/me/roles") |> json_response(200)
      reader = Enum.find(roles["roles"], &(&1["role"] == "ehos.data_reader"))

      assert reader["expires_at"] == DateTime.to_iso8601(ends)
      refute Map.has_key?(reader, "reason")
    end

    test "marks a role the version in force no longer has", c do
      person = person_fixture()
      bind_role(person, "office.ghost", {:application, c.app, c.staging.id})

      %{"roles" => roles} =
        c.conn |> as(person) |> get(~p"/api/v1/me/roles") |> json_response(200)

      assert %{"gone" => true} = Enum.find(roles, &(&1["role"] == "office.ghost"))
    end

    test "answers someone invited and bound nothing more with ehos.member alone (D-131)", c do
      assert %{"roles" => [%{"role" => "ehos.member"}]} =
               c.conn |> as(person_fixture()) |> get(~p"/api/v1/me/roles") |> json_response(200)
    end
  end

  describe "GET /api/v1/me/applications" do
    test "lists each application × environment with its address and what the roles grant", c do
      person = person_fixture()
      bind_role(person, @accountant, {:application, c.app, c.staging.id})

      assert %{"applications" => [entry]} =
               c.conn |> as(person) |> get(~p"/api/v1/me/applications") |> json_response(200)

      granted = Applications.in_force_authority(c.app, c.staging.id) |> Applications.roles()

      assert entry["application"] == "office"
      assert entry["environment"] == c.staging.name
      assert entry["audience"] == "office/#{c.staging.name}"
      # The address the terminal names as `resource` at a renewal (D-89, D-68).
      assert entry["address"] == Deployments.web_address("office", c.staging.name)
      assert entry["roles"] == [@accountant]

      assert Enum.map(entry["capabilities"], & &1["name"]) == Enum.sort(granted[@accountant])

      assert Enum.all?(
               entry["capabilities"],
               &(&1["kind"] == "command" and is_binary(&1["label"]))
             )

      # The same capabilities a credential for it carries.
      {:ok, issued} =
        Credentials.issue(Scope.for_person(person), {:application, c.app, c.staging.id})

      assert issued.capabilities == Enum.map(entry["capabilities"], & &1["name"])
    end

    test "lists a role that grants nothing, with no capabilities, as the Credentials page does",
         c do
      person = person_fixture()
      bind_role(person, "office.ghost", {:application, c.app, c.staging.id})
      # No version is in force in this one.
      fresh = environment_fixture()
      bind_role(person, @accountant, {:application, c.app, fresh.id})

      assert %{"applications" => applications} =
               c.conn |> as(person) |> get(~p"/api/v1/me/applications") |> json_response(200)

      assert [%{"capabilities" => []}, %{"capabilities" => []}] = applications
      assert Enum.map(applications, & &1["audience"]) == Credentials.bound_audiences(person)
    end

    test "lists in the order a renewal and the Credentials page do, the database's", c do
      person = person_fixture()
      n = System.unique_integer([:positive])

      # Byte order puts "a-d" first; a collation that ignores the hyphen (glibc's en_US) puts
      # "ac" first. Under C, or macOS' libc, both agree, and this passes either way.
      for name <- ["ac-#{n}", "a-d-#{n}"] do
        bind_role(
          person,
          @accountant,
          {:application, c.app, environment_fixture(%{name: name}).id}
        )
      end

      assert %{"applications" => applications} =
               c.conn |> as(person) |> get(~p"/api/v1/me/applications") |> json_response(200)

      assert Enum.map(applications, & &1["audience"]) == Credentials.bound_audiences(person)
    end

    test "leaves out a removed environment, a platform role and an agent's roles", c do
      person = person_fixture()
      bind_role(person, "ehos.people_reader")
      {:ok, agent} = Agents.create_agent(Scope.for_person(person), "helper")
      bind_role(agent, @accountant, {:application, c.app, c.staging.id})
      removed = environment_fixture()
      bind_role(person, @accountant, {:application, c.app, removed.id})

      Repo.update_all(from(e in Environments.Environment, where: e.id == ^removed.id),
        set: [removed_at: DateTime.utc_now()]
      )

      assert c.conn |> as(person) |> get(~p"/api/v1/me/applications") |> json_response(200) == %{
               "applications" => []
             }
    end
  end

  describe "refusals, in docs/refusals.md's words" do
    test "a call without a credential is challenged and recorded nowhere", c do
      conn = get(c.conn, ~p"/api/v1/me/applications")

      assert json_response(conn, 401) == %{
               "error" => "missing",
               "message" => "You are not signed in. Run `ehosctl login`."
             }

      assert get_resp_header(conn, "www-authenticate") == [~s(Bearer realm="ehos")]
      assert refusals("api.call") == []
    end

    test "a credential for another audience is not accepted", c do
      person = person_fixture()
      _ = Ehos.Authority.bind_member(person)
      bind_role(person, @accountant, {:application, c.app, c.staging.id})

      {:ok, %{token: token}} =
        Credentials.issue(Scope.for_person(person), {:application, c.app, c.staging.id})

      conn =
        c.conn |> put_req_header("authorization", "Bearer #{token}") |> get(~p"/api/v1/me/roles")

      assert %{"error" => "wrong_audience", "message" => "Your credential is for another " <> _} =
               json_response(conn, 401)
    end

    test "a person disabled after the credential was issued is refused, and recorded", c do
      person = person_fixture()
      conn = as(c.conn, person)
      {:ok, _} = Accounts.disable_person(c.admin, person)

      assert %{"error" => "disabled", "message" => "Your account is disabled." <> _} =
               conn |> get(~p"/api/v1/me/roles") |> json_response(401)

      assert [%{reason: "disabled", via: :api, subject_id: person.id}] == refusals("api.call")
    end
  end
end
