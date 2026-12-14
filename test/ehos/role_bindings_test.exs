defmodule Ehos.RoleBindingsTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.Environment
  alias Ehos.RoleBindings

  @moduletag evidence: "D-31"

  @accountant "office.accountant"
  @viewer "office.viewer"

  # office with a second, narrower role: the viewer opens a month, the accountant also
  # retriggers a verification.
  defp with_viewer do
    viewer = %{
      "name" => @viewer,
      "label" => "Viewer",
      "capabilities" => ["office.open_month"]
    }

    update_in(manifest_fixture(), ["roles"], &[viewer | &1])
  end

  defp without_accountant,
    do:
      update_in(with_viewer(), ["roles"], fn roles ->
        Enum.reject(roles, &(&1["name"] == @accountant))
      end)

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    version = submit_manifest!(administrator, with_viewer())
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    {:ok, _} = put_in_force(admin, version, staging)
    {:ok, _} = put_in_force(admin, version, production)

    %{
      administrator: administrator,
      admin: admin,
      app: version.application_id,
      staging: staging.id,
      production: production.id
    }
  end

  # The queries this process makes while `run` runs, from `source` when one is given.
  defp queries(run, source \\ nil) do
    test = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test and source in [nil, metadata.source], do: send(test, {ref, :query})
        end,
        nil
      )

    try do
      run.()
    after
      :telemetry.detach(handler)
    end

    count(ref, 0)
  end

  defp count(ref, counted) do
    receive do
      {^ref, :query} -> count(ref, counted + 1)
    after
      0 -> counted
    end
  end

  # Another environment, where `version` is in force too.
  defp in_force_environment(c, version) do
    environment = environment_fixture()
    {:ok, _} = put_in_force(c.admin, version, environment)
    environment.id
  end

  defp app_administrator(scope) do
    person = person_fixture()
    bind_role(person, "ehos.application_administrator", scope)
    {person, Scope.for_person(person)}
  end

  describe "binding" do
    test "an administrator binds an application role in one environment", c do
      grace = person_fixture()

      assert {:ok, binding} =
               RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.staging})

      assert binding.granted_by_id == c.administrator.id

      assert RoleBindings.holds?(
               grace,
               "office.retrigger_verification",
               {:application, c.app, c.staging}
             )
    end

    @tag evidence: "P-6"
    test "a binding in one environment holds nothing in another", c do
      grace = person_fixture()

      {:ok, _} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.staging})

      refute RoleBindings.holds?(
               grace,
               "office.open_month",
               {:application, c.app, c.production}
             )

      refute RoleBindings.holds?(grace, "office.open_month", {:application, c.app})
      assert RoleBindings.application_capabilities(grace, c.app, c.production) == MapSet.new()
    end

    @tag evidence: "D-48"
    test "the longest role a manifest may declare, in the longest application, is bound", c do
      application = String.duplicate("t", 63)
      role = "#{application}.#{String.duplicate("a", 63)}"

      document =
        manifest_fixture()
        |> rename_manifest(application)
        |> put_in(["roles", Access.at(0), "name"], role)

      version = submit_manifest!(c.administrator, document)
      {:ok, _} = put_in_force(c.admin, version, Repo.get!(Environment, c.staging))
      grace = person_fixture()

      assert {:ok, %RoleBinding{role: ^role}} =
               RoleBindings.bind(
                 c.admin,
                 grace.id,
                 role,
                 {:application, version.application_id, c.staging}
               )
    end

    @tag evidence: "D-48"
    test "a role longer than a manifest may declare is refused, even from a version stored before",
         c do
      # A version stored before D-48 was not refused for them, and is not validated again. One is
      # just over the limit, and the other would not fit role_bindings.role.
      roles = for length <- [64, 300], do: "office." <> String.duplicate("a", length)
      [template | _] = manifest_fixture()["roles"]

      canonical =
        manifest_fixture()
        |> Map.put("roles", for(name <- roles, do: %{template | "name" => name}))
        |> Jason.encode!()

      version =
        Repo.insert!(%ManifestVersion{
          application_id: c.app,
          digest: "sha256:" <> String.duplicate("0", 64),
          authority_digest: "sha256:" <> String.duplicate("1", 64),
          canonical: canonical,
          submitted_by_id: c.administrator.id
        })

      {:ok, _} = put_in_force(c.admin, version, Repo.get!(Environment, c.staging))

      for role <- roles do
        grace = person_fixture()

        assert RoleBindings.bind(c.admin, grace.id, role, {:application, c.app, c.staging}) ==
                 {:error, :unknown_role}

        assert %Event{outcome: :refused, reason: "unknown_role"} =
                 Repo.one!(
                   from e in Event,
                     where: e.action == "role_binding.bind" and e.subject_id == ^grace.id
                 )
      end
    end

    @tag evidence: "D-80"
    test "the people reader is bound only at the whole platform", c do
      grace = person_fixture()

      for scope <- [{:application, c.app}, {:application, c.app, c.staging}] do
        assert RoleBindings.bind(c.admin, grace.id, "ehos.people_reader", scope) ==
                 {:error, :platform_only}
      end

      assert {:ok, _binding} =
               RoleBindings.bind(c.admin, grace.id, "ehos.people_reader", :platform)
    end

    @tag evidence: "D-105"
    test "the process owner is bound in an environment only when it is a production one", c do
      grace = person_fixture()
      live = environment_fixture(%{type: "production"})

      # #554: in staging it would approve nothing, since a promotion only reaches production.
      assert RoleBindings.bind(
               c.admin,
               grace.id,
               "ehos.process_owner",
               {:application, c.app, c.staging}
             ) ==
               {:error, :production_only}

      assert %Event{reason: "production_only", details: %{"role" => "ehos.process_owner"}} =
               Repo.one!(
                 from e in Event,
                   where: e.action == "role_binding.bind" and e.subject_id == ^grace.id
               )

      for scope <- [{:application, c.app, live.id}, {:application, c.app}, :platform] do
        assert {:ok, _binding} = RoleBindings.bind(c.admin, grace.id, "ehos.process_owner", scope)
      end
    end

    test "the same binding twice is refused", c do
      grace = person_fixture()
      scope = {:application, c.app, c.staging}
      {:ok, _} = RoleBindings.bind(c.admin, grace.id, @accountant, scope)

      assert RoleBindings.bind(c.admin, grace.id, @accountant, scope) == {:error, :already_bound}
    end

    test "an application role is refused anywhere but one environment of its own application",
         c do
      grace = person_fixture()

      other =
        submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "payroll3"))

      assert RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app}) ==
               {:error, :needs_environment}

      assert RoleBindings.bind(c.admin, grace.id, @accountant, :platform) ==
               {:error, :needs_environment}

      # The database cannot check this: the role's namespace is office, the binding payroll's.
      assert RoleBindings.bind(
               c.admin,
               grace.id,
               @accountant,
               {:application, other.application_id, c.staging}
             ) == {:error, :wrong_application}
    end

    test "a role the version in force does not have is refused", c do
      grace = person_fixture()
      no_version = environment_fixture()

      assert RoleBindings.bind(
               c.admin,
               grace.id,
               "office.auditor",
               {:application, c.app, c.staging}
             ) ==
               {:error, :not_in_force}

      assert RoleBindings.bind(
               c.admin,
               grace.id,
               @accountant,
               {:application, c.app, no_version.id}
             ) ==
               {:error, :not_in_force}

      assert RoleBindings.bind(c.admin, grace.id, "ehos.superuser", :platform) ==
               {:error, :unknown_role}

      assert RoleBindings.bind(c.admin, grace.id, "accountant", {:application, c.app, c.staging}) ==
               {:error, :unknown_role}
    end

    # #714: their roles would come back with them when someone enables them again.
    test "a disabled person is refused as no one, and nothing is bound", c do
      grace = person_fixture()
      {:ok, _} = Accounts.disable_person(c.admin, grace)

      assert RoleBindings.bind(c.admin, grace.id, "ehos.platform_operator", :platform) ==
               {:error, :unknown_principal}

      refute Repo.get_by(RoleBinding, principal_id: grace.id)

      assert %Event{outcome: :refused, reason: "unknown_principal"} =
               Repo.one!(
                 from e in Event,
                   where: e.action == "role_binding.bind" and e.subject_id == ^grace.id
               )
    end

    test "a principal or a scope that does not exist is refused", c do
      assert RoleBindings.bind(c.admin, Ecto.UUID.generate(), "ehos.platform_operator", :platform) ==
               {:error, :unknown_principal}

      assert RoleBindings.bind(c.admin, "not-an-id", "ehos.platform_operator", :platform) ==
               {:error, :unknown_principal}

      assert RoleBindings.bind(
               c.admin,
               person_fixture().id,
               "ehos.application_administrator",
               {:application, Ecto.UUID.generate()}
             ) == {:error, :unknown_scope}

      assert RoleBindings.bind(c.admin, person_fixture().id, "ehos.platform_operator", {:bogus}) ==
               {:error, :forbidden}
    end
  end

  describe "binding by name" do
    # #1689: an application of the name that exists, or none, reads the same in the binder's own
    # record, where they may not open it.
    test "a refusal reads the same in the binder's own record whether the application is one or not",
         c do
      other =
        submit_manifest!(
          c.administrator,
          rename_manifest(manifest_fixture(), "ledger#{System.unique_integer([:positive])}")
        )

      binder = person_fixture()
      bind_role(binder, "ehos.application_administrator", {:application, other.application_id})
      scope = Scope.for_person(binder)
      missing = "office#{System.unique_integer([:positive])}"

      for name <- ["office", missing] do
        assert RoleBindings.bind_named(scope, binder.id, @viewer, name, nil) ==
                 {:error, :forbidden}
      end

      read =
        for %{event: event, subject: subject} <- Ehos.Principals.list_own_events(scope) do
          {event.application_id, event.environment_id, subject,
           Map.delete(event.details, "application")}
        end

      given = %{"principal" => binder.id, "role" => @viewer}
      assert read == [{nil, nil, binder.email, given}, {nil, nil, binder.email, given}]
    end
  end

  describe "included_by/3" do
    test "names the nearest role binding whose role includes the role there, or nil", c do
      environment = {:application, c.app, c.staging}
      other = {:application, Ecto.UUID.generate()}

      held = [
        {:platform, "ehos.administrator"},
        {{:application, c.app}, "ehos.application_administrator"},
        {other, "ehos.administrator"}
      ]

      assert RoleBindings.included_by(held, environment, "ehos.log_reader") ==
               {{:application, c.app}, "ehos.application_administrator"}

      assert RoleBindings.included_by(held, :platform, "ehos.log_reader") ==
               {:platform, "ehos.administrator"}

      refute RoleBindings.included_by(held, :platform, "ehos.administrator")

      # The same role at a place that contains this one includes it too.
      reader = [{{:application, c.app}, "ehos.log_reader"}, {environment, "ehos.log_reader"}]

      assert RoleBindings.included_by(reader, environment, "ehos.log_reader") ==
               {{:application, c.app}, "ehos.log_reader"}

      refute RoleBindings.included_by(reader, {:application, c.app}, "ehos.log_reader")
      refute RoleBindings.included_by(held, environment, "ehos.member")
      refute RoleBindings.included_by(held, environment, "office.viewer")

      refute RoleBindings.included_by(
               tl(held),
               {:application, c.app},
               "ehos.application_administrator"
             )
    end

    test "is given with each listed binding that adds nothing", c do
      grace = person_fixture()

      {:ok, wide} =
        RoleBindings.bind(
          c.admin,
          grace.id,
          "ehos.application_administrator",
          {:application, c.app}
        )

      {:ok, narrow} =
        RoleBindings.bind(c.admin, grace.id, "ehos.log_reader", {:application, c.app, c.staging})

      {:ok, listed} = RoleBindings.list_bindings(c.admin, grace.id)
      by_id = Map.new(listed, &{&1.binding.id, &1})

      assert by_id[narrow.id].included_by.id == wide.id
      assert by_id[wide.id].included_by == nil
    end

    # An agent holds each capability where its binding and its owner both hold it (D-47), so a
    # binding beyond its owner still grants what the narrower one would.
    test "is given beside an agent's binding beyond its owner", c do
      owner = person_fixture()
      bind_role(owner, "ehos.registrar", {:application, c.app})
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "month-closer")

      beyond = bind_role(agent, "ehos.application_administrator")
      registrar = bind_role(agent, "ehos.registrar", {:application, c.app})

      {:ok, listed} = RoleBindings.list_bindings(c.admin, agent.id)
      by_id = Map.new(listed, &{&1.binding.id, &1})

      assert by_id[beyond.id].beyond_owner?
      assert by_id[registrar.id].included_by.id == beyond.id
      assert Authority.allowed?(agent, "ehos.application.register", {:application, c.app})
      Repo.delete!(registrar)
      assert Authority.allowed?(agent, "ehos.application.register", {:application, c.app})
    end
  end

  # #295: where the bindings page offers each platform role, by what the binder holds there.
  describe "within_binder/1" do
    test "is true where the binder holds everything a platform role grants, and nowhere else",
         c do
      {person, _scope} = app_administrator({:application, c.app})
      within = RoleBindings.within_binder(person)

      assert within.("ehos.application_administrator", {:application, c.app})
      assert within.("ehos.application_administrator", {:application, c.app, c.staging})
      refute within.("ehos.application_administrator", :platform)
      refute within.("ehos.administrator", {:application, c.app})
      refute within.("not.a_role", {:application, c.app})
      refute RoleBindings.within_binder(nil).("ehos.people_reader", :platform)
    end

    test "says what binding decides about escalation", c do
      {person, binder} = app_administrator({:application, c.app})
      within = RoleBindings.within_binder(person)
      grace = person_fixture()

      for role <- [
            "ehos.administrator",
            "ehos.application_administrator",
            "ehos.platform_operator"
          ] do
        allowed? = within.(role, {:application, c.app})
        result = RoleBindings.bind(binder, grace.id, role, {:application, c.app})
        assert match?({:ok, _}, result) == allowed?, role
      end
    end
  end

  describe "escalation is refused" do
    test "for a binding outside the binder's scope", c do
      {_person, staging_admin} = app_administrator({:application, c.app, c.staging})
      grace = person_fixture()

      assert RoleBindings.bind(
               staging_admin,
               grace.id,
               @accountant,
               {:application, c.app, c.production}
             ) ==
               {:error, :forbidden}

      assert {:ok, _} =
               RoleBindings.bind(
                 staging_admin,
                 grace.id,
                 @accountant,
                 {:application, c.app, c.staging}
               )
    end

    test "for an application administrator binding ehos.administrator at their application", c do
      {person, app_admin} = app_administrator({:application, c.app})

      assert RoleBindings.bind(app_admin, person.id, "ehos.administrator", {:application, c.app}) ==
               {:error, :escalation}

      refute Authority.allowed?(person, "ehos.people.manage", {:application, c.app})
    end

    test "for a platform role whose capabilities the binder lacks, and not for one they hold",
         c do
      {_person, app_admin} = app_administrator({:application, c.app})
      grace = person_fixture()

      # The operator's ehos.environment.manage is not the application administrator's.
      assert RoleBindings.bind(
               app_admin,
               grace.id,
               "ehos.platform_operator",
               {:application, c.app}
             ) ==
               {:error, :escalation}

      assert {:ok, _} =
               RoleBindings.bind(
                 app_admin,
                 grace.id,
                 "ehos.application_administrator",
                 {:application, c.app, c.staging}
               )
    end

    test "for someone who manages no bindings at all", c do
      grace = person_fixture()

      assert RoleBindings.bind(
               Scope.for_person(grace),
               grace.id,
               @accountant,
               {:application, c.app, c.staging}
             ) ==
               {:error, :forbidden}

      assert RoleBindings.bind(nil, grace.id, @accountant, {:application, c.app, c.staging}) ==
               {:error, :forbidden}
    end
  end

  describe "an agent" do
    @describetag evidence: "FM-18"

    test "is bound what its owner holds, and refused what the owner does not", c do
      owner = person_fixture()
      {:ok, _} = RoleBindings.bind(c.admin, owner.id, @viewer, {:application, c.app, c.staging})
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "month-closer")
      staging = {:application, c.app, c.staging}

      assert {:ok, _} = RoleBindings.bind(c.admin, agent.id, @viewer, staging)
      # The accountant also retriggers a verification, which the owner cannot.
      assert RoleBindings.bind(c.admin, agent.id, @accountant, staging) == {:error, :beyond_owner}

      assert RoleBindings.bind(c.admin, agent.id, @viewer, {:application, c.app, c.production}) ==
               {:error, :beyond_owner}
    end

    test "is bound a role of fifty capabilities with as many queries as a role of one", c do
      staging = Repo.get!(Environment, c.staging)

      [one, fifty] =
        for size <- [1, 50] do
          application = "wide#{size}"
          role = "#{application}.all"

          capabilities =
            for i <- 1..size,
                do: %{
                  "name" => "#{application}.c#{i}",
                  "command" => "c#{i}",
                  "label" => "C",
                  "principals" => ["human"]
                }

          document = %{
            "schema" => "ehos.manifest/v1",
            "application" => application,
            "capabilities" => capabilities,
            "roles" => [
              %{
                "name" => role,
                "label" => "All",
                "capabilities" => Enum.map(capabilities, & &1["name"])
              }
            ]
          }

          version = submit_manifest!(c.administrator, document)
          {:ok, _} = put_in_force(c.admin, version, staging)
          scope = {:application, version.application_id, c.staging}
          owner = person_fixture()
          {:ok, _} = RoleBindings.bind(c.admin, owner.id, role, scope)
          {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "wide")

          queries(fn -> {:ok, _} = RoleBindings.bind(c.admin, agent.id, role, scope) end)
        end

      assert fifty == one
    end

    test "is bound reading the version in force once for an application role, never for a platform one",
         c do
      owner = person_fixture()
      staging = {:application, c.app, c.staging}
      {:ok, _} = RoleBindings.bind(c.admin, owner.id, @viewer, staging)
      bind_role(owner, "ehos.application_administrator", {:application, c.app})
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "reader")
      reads = &queries(&1, "versions_in_force")

      assert reads.(fn -> {:ok, _} = RoleBindings.bind(c.admin, agent.id, @viewer, staging) end) ==
               1

      for scope <- [staging, {:application, c.app}] do
        bind = fn ->
          {:ok, _} = RoleBindings.bind(c.admin, agent.id, "ehos.application_administrator", scope)
        end

        assert reads.(bind) == 0
      end
    end

    test "is refused a platform role its owner does not hold, even by an administrator", c do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "operator")

      assert RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform) ==
               {:error, :beyond_owner}

      bind_role(owner, "ehos.platform_operator")
      assert {:ok, _} = RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform)
    end

    # #726: as its owner, it holds nothing, and is refused as no one.
    test "of a disabled owner is refused as no one, and nothing is bound", c do
      owner = person_fixture()
      bind_role(owner, "ehos.platform_operator")
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "operator")
      {:ok, _} = Accounts.disable_person(c.admin, owner)

      assert RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform) ==
               {:error, :unknown_principal}

      refute Repo.get_by(RoleBinding, principal_id: agent.id)

      assert %Event{outcome: :refused, reason: "unknown_principal"} =
               Repo.one!(
                 from e in Event,
                   where: e.action == "role_binding.bind" and e.subject_id == ^agent.id
               )
    end

    test "of a disabled owner is bound no application role either", c do
      owner = person_fixture()
      staging = {:application, c.app, c.staging}
      {:ok, _} = RoleBindings.bind(c.admin, owner.id, @viewer, staging)
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "month-closer")
      {:ok, _} = Accounts.disable_person(c.admin, owner)

      assert RoleBindings.bind(c.admin, agent.id, @viewer, staging) ==
               {:error, :unknown_principal}
    end

    test "is bound a platform role in one environment only where its owner holds it", c do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "administrator")
      staging = {:application, c.app, c.staging}
      role = "ehos.application_administrator"

      assert RoleBindings.bind(c.admin, agent.id, role, staging) == {:error, :beyond_owner}

      bind_role(owner, role, staging)
      assert {:ok, _} = RoleBindings.bind(c.admin, agent.id, role, staging)
    end

    @tag evidence: "D-47"
    test "holds a platform capability only while its owner does", c do
      owner = person_fixture()
      bind_role(owner, "ehos.platform_operator")
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "operator")
      {:ok, _} = RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform)
      assert Authority.allowed?(agent, "ehos.environment.manage", :platform)

      [owners] = Repo.all(from b in RoleBinding, where: b.principal_id == ^owner.id)
      {:ok, _} = RoleBindings.unbind(c.admin, owners.id)

      # The agent's binding stays, and holds nothing its owner no longer holds.
      refute Authority.allowed?(agent, "ehos.environment.manage", :platform)
      assert Authority.scopes(agent, "ehos.environment.manage") == []

      bind_role(owner, "ehos.platform_operator")
      assert Authority.allowed?(agent, "ehos.environment.manage", :platform)
    end

    @tag evidence: "D-47"
    test "holds nothing once its owner is disabled", c do
      owner = person_fixture()
      bind_role(owner, "ehos.platform_operator")
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "operator")
      {:ok, _} = RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform)
      {:ok, _} = Accounts.disable_person(c.admin, owner)

      refute Authority.allowed?(agent, "ehos.environment.manage", :platform)
      refute Authority.allowed?(agent, "ehos.audit.read", :platform)
    end

    @tag evidence: "D-47"
    test "holds an application's capability only while its owner does", c do
      owner = person_fixture()
      staging = {:application, c.app, c.staging}
      {:ok, owners} = RoleBindings.bind(c.admin, owner.id, @viewer, staging)
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "month-closer")
      {:ok, _} = RoleBindings.bind(c.admin, agent.id, @viewer, staging)
      assert RoleBindings.holds?(agent, "office.open_month", staging)

      {:ok, _} = RoleBindings.unbind(c.admin, owners.id)
      refute RoleBindings.holds?(agent, "office.open_month", staging)
    end

    @tag evidence: "D-47"
    test "whose platform binding is wider than its owner's holds only inside the owner's", c do
      owner = person_fixture()
      application = {:application, c.app}

      {:ok, platform} =
        RoleBindings.bind(c.admin, owner.id, "ehos.application_administrator", :platform)

      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "deployer")
      {:ok, _} = RoleBindings.bind(c.admin, agent.id, "ehos.application_administrator", :platform)

      # The owner is narrowed to one application; the agent's platform binding stays.
      {:ok, _} =
        RoleBindings.bind(c.admin, owner.id, "ehos.application_administrator", application)

      {:ok, _} = RoleBindings.unbind(c.admin, platform.id)

      assert Authority.scopes(agent, "ehos.role_binding.manage") == [application]
      assert Authority.allowed?(agent, "ehos.role_binding.manage", application)
      refute Authority.allowed?(agent, "ehos.role_binding.manage", :platform)
    end
  end

  describe "covering another's bindings" do
    @describetag evidence: "D-47"

    test "an administrator could have bound anything", c do
      invitee = person_fixture()
      bind_role(invitee, "ehos.platform_operator")
      {:ok, _} = RoleBindings.bind(c.admin, invitee.id, @viewer, {:application, c.app, c.staging})

      assert RoleBindings.covers?(c.administrator, invitee)
    end

    test "an application administrator covers its application's roles, and no platform role", c do
      {holder, _scope} = app_administrator({:application, c.app})
      invitee = person_fixture()
      {:ok, _} = RoleBindings.bind(c.admin, invitee.id, @viewer, {:application, c.app, c.staging})
      assert RoleBindings.covers?(holder, invitee)

      bind_role(invitee, "ehos.platform_operator")
      refute RoleBindings.covers?(holder, invitee)
    end

    test "holding a platform role's capabilities is not enough without managing bindings", _c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      invitee = person_fixture()
      bind_role(invitee, "ehos.platform_operator")

      refute RoleBindings.covers?(operator, invitee)
    end

    test "nobody covers a role, and anybody covers one whose role is gone", c do
      nobody = person_fixture()
      invitee = person_fixture()
      staging = {:application, c.app, c.staging}
      {:ok, _} = RoleBindings.bind(c.admin, invitee.id, @accountant, staging)
      refute RoleBindings.covers?(nobody, invitee)

      version = submit_manifest!(c.administrator, without_accountant())
      {:ok, _} = put_in_force(c.admin, version, Repo.get!(Environment, c.staging))
      assert RoleBindings.covers?(nobody, invitee)
    end
  end

  describe "unbinding" do
    test "removes a binding inside the binder's scope, and refuses one outside it", c do
      grace = person_fixture()

      {:ok, staging} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.staging})

      {:ok, production} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.production})

      {_person, staging_admin} = app_administrator({:application, c.app, c.staging})

      assert RoleBindings.unbind(staging_admin, production.id) == {:error, :forbidden}
      assert {:ok, _} = RoleBindings.unbind(staging_admin, staging.id)
      refute Repo.get(RoleBinding, staging.id)
      assert Repo.get(RoleBinding, production.id)
    end

    test "keeps the last administrator of the platform", c do
      [binding] = Repo.all_by(RoleBinding, principal_id: c.administrator.id)

      assert RoleBindings.unbind(c.admin, binding.id) == {:error, :last_administrator}

      second = person_fixture()
      {:ok, _} = RoleBindings.bind(c.admin, second.id, "ehos.administrator", :platform)
      assert {:ok, _} = RoleBindings.unbind(c.admin, binding.id)
      refute Authority.allowed?(c.administrator, "ehos.people.manage", :platform)
    end

    test "says so when there is no such binding", c do
      assert RoleBindings.unbind(c.admin, Ecto.UUID.generate()) == {:error, :not_found}
      assert RoleBindings.unbind(c.admin, "nope") == {:error, :not_found}
    end
  end

  # #715: the Bindings page's view of one principal.
  describe "one principal" do
    test "lists only their bindings, and only where the caller manages bindings", c do
      grace = person_fixture()
      in_staging = bind_role(grace, @accountant, {:application, c.app, c.staging})
      in_production = bind_role(grace, @accountant, {:application, c.app, c.production})
      bind_role(person_fixture(), @accountant, {:application, c.app, c.staging})

      staging_admin = person_fixture()
      bind_role(staging_admin, "ehos.application_administrator", {:application, c.app, c.staging})

      assert {:ok, listed} = RoleBindings.list_bindings(c.admin, grace.id)

      assert Enum.map(listed, & &1.binding.id) |> Enum.sort() ==
               Enum.sort([in_staging.id, in_production.id])

      assert {:ok, [only]} = RoleBindings.list_bindings(Scope.for_person(staging_admin), grace.id)
      assert only.binding.id == in_staging.id

      assert RoleBindings.list_bindings(Scope.for_person(person_fixture()), grace.id) ==
               {:error, :forbidden}
    end

    test "says which roles they hold and where, within the caller's scopes", c do
      grace = person_fixture()
      bind_role(grace, @accountant, {:application, c.app, c.staging})
      bind_role(grace, "ehos.people_reader")
      bind_role(grace, "ehos.log_reader", {:application, c.app})

      assert Enum.sort(RoleBindings.held_roles(c.admin, grace.id)) ==
               Enum.sort([
                 {{:application, c.app, c.staging}, @accountant},
                 {{:application, c.app}, "ehos.log_reader"},
                 {:platform, "ehos.people_reader"}
               ])

      staging_admin = person_fixture()
      bind_role(staging_admin, "ehos.application_administrator", {:application, c.app, c.staging})

      assert RoleBindings.held_roles(Scope.for_person(staging_admin), grace.id) ==
               [{{:application, c.app, c.staging}, @accountant}]

      assert RoleBindings.held_roles(Scope.for_person(person_fixture()), grace.id) == []
    end

    # #2367: the column "Roles in" of the list of people.
    test "says where each of a list of people holds a role, in one query", c do
      office = manifest_fixture()["application"]
      staging = Repo.get!(Environment, c.staging).name
      production = Repo.get!(Environment, c.production).name
      grace = person_fixture()
      bind_role(grace, @accountant, {:application, c.app, c.staging})
      bind_role(grace, @viewer, {:application, c.app, c.staging})
      bind_role(grace, @accountant, {:application, c.app, c.production})
      bind_role(grace, "ehos.people_reader")
      ada = person_fixture()
      bind_role(ada, "ehos.log_reader", {:application, c.app})
      nobody = person_fixture()
      ids = [grace.id, ada.id, nobody.id]

      # As many for the whole list as for one person.
      assert queries(fn -> RoleBindings.places_held(c.admin, ids) end) ==
               queries(fn -> RoleBindings.places_held(c.admin, [grace.id]) end)

      assert RoleBindings.places_held(c.admin, ids) == %{
               grace.id => [{nil, nil}, {office, production}, {office, staging}],
               ada.id => [{office, nil}]
             }

      {_person, staging_admin} = app_administrator({:application, c.app, c.staging})

      assert RoleBindings.places_held(staging_admin, ids) == %{grace.id => [{office, staging}]}
      assert RoleBindings.places_held(Scope.for_person(nobody), ids) == %{}
    end

    test "leaves out where a role binding has ended", c do
      grace = person_fixture()

      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: "ehos.people_reader",
        expires_at: DateTime.add(DateTime.utc_now(:second), -60),
        reason: "Ended"
      })

      assert RoleBindings.places_held(c.admin, [grace.id]) == %{}
    end

    test "offers a person not disabled or their agent as a principal, and no one else", c do
      grace = person_fixture()

      assert %{id: id, kind: :person, label: label} =
               RoleBindings.principal_option(c.admin, grace.id)

      assert {id, label} == {grace.id, grace.email}

      {:ok, agent} = Agents.create_agent(Scope.for_person(grace), "closer")

      assert %{kind: :agent, label: "closer (agent of " <> _} =
               RoleBindings.principal_option(c.admin, agent.id)

      {:ok, _} = Accounts.disable_person(c.admin, grace)
      assert RoleBindings.principal_option(c.admin, grace.id) == nil
      # #726: nor their agent, which holds only what they hold.
      assert RoleBindings.principal_option(c.admin, agent.id) == nil
      assert RoleBindings.principal_option(c.admin, Ecto.UUID.generate()) == nil

      # Someone who manages no binding is offered no one.
      assert RoleBindings.principal_option(Scope.for_person(person_fixture()), agent.id) == nil
    end
  end

  describe "listing" do
    test "shows each binding once, within the scopes the viewer manages", c do
      grace = person_fixture()

      {:ok, staging} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.staging})

      {:ok, production} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.production})

      {_person, staging_admin} = app_administrator({:application, c.app, c.staging})

      {:ok, everything} = RoleBindings.list_bindings(c.admin)
      ids = Enum.map(everything, & &1.binding.id)
      assert staging.id in ids and production.id in ids

      {:ok, listed} = RoleBindings.list_bindings(staging_admin)
      ids = Enum.map(listed, & &1.binding.id)
      assert staging.id in ids
      refute production.id in ids

      assert RoleBindings.list_bindings(Scope.for_person(grace)) == {:error, :forbidden}
    end

    # #329: what My roles and the bindings page read, whatever the number of pairs and agents.
    test "reads the versions in force and the agents' owners' roles once, whatever their number",
         c do
      grace = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(grace), "helper")

      %{manifest_version_id: version_id} =
        Repo.get_by!(Ehos.Applications.VersionInForce,
          application_id: c.app,
          environment_id: c.staging
        )

      version = Repo.get!(Ehos.Applications.ManifestVersion, version_id)
      more = for _ <- 1..3, do: in_force_environment(c, version)

      for environment_id <- [c.staging, c.production | more],
          do: bind_role(agent, @accountant, {:application, c.app, environment_id})

      # The owner holds the role everywhere but in production, where the agent then holds nothing.
      for environment_id <- [c.staging | more],
          do: bind_role(grace, @accountant, {:application, c.app, environment_id})

      scope = Scope.for_person(grace)
      list = fn -> assert length(RoleBindings.list_own_bindings(scope)) == 9 end

      beyond =
        for %{kind: :agent, beyond_owner?: true, binding: binding} <-
              RoleBindings.list_own_bindings(scope),
            do: binding.environment_id

      assert beyond == [c.production]

      assert queries(list, "versions_in_force") == 1
      assert queries(list, "manifest_versions") == 1
      # The bindings listed, and the owners' roles where their agents hold one.
      assert queries(list, "role_bindings") == 2
    end

    test "marks every application role of a disabled owner's agent as beyond its owner", c do
      grace = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(grace), "helper")
      bind_role(grace, @accountant, {:application, c.app, c.staging})
      bind_role(agent, @accountant, {:application, c.app, c.staging})
      listed = fn -> c.admin |> RoleBindings.list_bindings() |> elem(1) end
      agents = fn -> Enum.find(listed.(), &(&1.binding.principal_id == agent.id)) end

      refute agents.().beyond_owner?
      {:ok, _} = Ehos.Accounts.disable_person(c.admin, grace)
      assert agents.().beyond_owner?
    end

    test "lists a binding where no version is in force as gone", c do
      grace = person_fixture()
      bind_role(grace, @accountant, {:application, c.app, environment_fixture().id})

      assert [%{gone?: true}] = RoleBindings.list_own_bindings(Scope.for_person(grace))
    end

    @tag evidence: "D-32"
    test "marks a binding whose role the version now in force no longer has", c do
      grace = person_fixture()

      {:ok, binding} =
        RoleBindings.bind(c.admin, grace.id, @accountant, {:application, c.app, c.staging})

      narrower = submit_manifest!(c.administrator, without_accountant())

      {:ok, _} =
        put_in_force(
          c.admin,
          narrower,
          Repo.get!(Ehos.Environments.Environment, c.staging)
        )

      [listed] = RoleBindings.list_own_bindings(Scope.for_person(grace))
      assert listed.binding.id == binding.id
      assert listed.gone?
      refute RoleBindings.holds?(grace, "office.open_month", {:application, c.app, c.staging})
    end

    @tag evidence: "D-47"
    test "marks an agent's binding that grants what its owner no longer holds", c do
      owner = person_fixture()
      staging = {:application, c.app, c.staging}
      {:ok, owners} = RoleBindings.bind(c.admin, owner.id, @viewer, staging)
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "month-closer")
      {:ok, agents} = RoleBindings.bind(c.admin, agent.id, @viewer, staging)

      listed = fn ->
        {:ok, all} = RoleBindings.list_bindings(c.admin)
        Enum.find(all, &(&1.binding.id == agents.id))
      end

      refute listed.().beyond_owner?
      {:ok, _} = RoleBindings.unbind(c.admin, owners.id)
      assert listed.().beyond_owner?
    end

    @tag evidence: "D-47"
    test "marks an agent's platform binding its owner no longer covers", c do
      owner = person_fixture()
      {:ok, owners} = RoleBindings.bind(c.admin, owner.id, "ehos.platform_operator", :platform)
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "operator")
      {:ok, agents} = RoleBindings.bind(c.admin, agent.id, "ehos.platform_operator", :platform)
      {:ok, _} = RoleBindings.unbind(c.admin, owners.id)

      {:ok, all} = RoleBindings.list_bindings(c.admin)
      assert Enum.find(all, &(&1.binding.id == agents.id)).beyond_owner?
      # Nobody owns nobody, and nobody holds nothing.
      assert Authority.owner(nil) == nil
      refute RoleBindings.holds?(nil, "office.open_month", {:application, c.app, c.staging})
    end

    test "shows a person their own bindings and their agents'", c do
      grace = person_fixture()
      {:ok, _} = RoleBindings.bind(c.admin, grace.id, @viewer, {:application, c.app, c.staging})
      {:ok, agent} = Agents.create_agent(Scope.for_person(grace), "reader")
      {:ok, _} = RoleBindings.bind(c.admin, agent.id, @viewer, {:application, c.app, c.staging})

      listed = RoleBindings.list_own_bindings(Scope.for_person(grace))

      assert Enum.sort(Enum.map(listed, & &1.kind)) == [:agent, :person]
      assert Enum.any?(listed, &(&1.principal =~ "reader (agent of #{grace.email})"))
      refute Enum.any?(listed, & &1.gone?)
    end

    test "offers the scopes a binder manages, and only those", c do
      {_person, staging_admin} = app_administrator({:application, c.app, c.staging})

      assert [{_label, {:application, app, staging}}] = RoleBindings.scope_options(staging_admin)
      assert {app, staging} == {c.app, c.staging}
      assert {"the whole platform", :platform} in RoleBindings.scope_options(c.admin)
      assert RoleBindings.principal_options(Scope.for_person(person_fixture())) == []
    end

    # #726: an agent of a disabled owner is offered as its owner is: not at all.
    test "offers no agent of a disabled owner, nor the owner", c do
      grace = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(grace), "closer")
      offered = fn -> Enum.map(RoleBindings.principal_options(c.admin), &elem(&1, 1)) end

      assert grace.id in offered.() and agent.id in offered.()

      {:ok, _} = Accounts.disable_person(c.admin, grace)
      refute grace.id in offered.() or agent.id in offered.()

      {:ok, principals} = RoleBindings.principals(c.admin)
      refute Enum.any?(principals, &(&1.id in [grace.id, agent.id]))
    end
  end
end
