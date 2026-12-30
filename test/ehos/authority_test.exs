defmodule Ehos.AuthorityTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.Authority.RoleBinding

  describe "the platform catalogue" do
    @describetag evidence: "D-31"

    test "every capability of every platform role is in the catalogue" do
      names = MapSet.new(Authority.catalogue(), & &1.name)

      for {role, capabilities} <- Authority.roles(), capability <- capabilities do
        assert capability in names, "#{role} grants #{capability}, which is not in the catalogue"
      end
    end

    test "every capability is named under ehos. and says the stage whose action it allows" do
      for capability <- Authority.catalogue() do
        assert capability.name =~ ~r/^ehos\.[a-z_]+\.[a-z_]+$/
        assert capability.stage in 4..16
        assert capability.description != ""
      end
    end

    @tag evidence: "D-82"
    test "every capability either opens the platform's pages or is named as one that does not" do
      opens = Authority.platform_capabilities()

      # Each of these is about people, bindings, the record, the logs or an application's secrets,
      # not the platform's infrastructure (D-103 for the secrets).
      # D-131: opening the console is not running the platform. D-155: a domain is not either, and
      # D-214: nor is an AI assistant's client, D-EI: a recipient of the `ei` role, and D-257: who
      # needs a second factor.
      does_not =
        ~w(ehos.people.manage ehos.people.read ehos.role_binding.manage ehos.audit.read
           ehos.telemetry.read ehos.platform_telemetry.read ehos.security_telemetry.read ehos.secret.manage ehos.console.use
           ehos.mail.manage ehos.domain.manage ehos.data.read ehos.data.write
           ehos.assistant_client.manage ehos.license.manage ehos.ei_recipient.manage
           ehos.second_factor_requirement.manage)

      assert Enum.sort(opens ++ does_not) == Enum.sort(Enum.map(Authority.catalogue(), & &1.name))
    end

    @tag evidence: "D-82"
    test "holds_any? answers whether any of the capabilities is held at any scope" do
      viewer = Ehos.AuthorityFixtures.platform_viewer_fixture()
      reader = Ehos.AccountsFixtures.person_fixture()
      Ehos.AuthorityFixtures.bind_role(reader, "ehos.people_reader")

      assert Authority.holds_any?(viewer, Authority.platform_capabilities())
      refute Authority.holds_any?(reader, Authority.platform_capabilities())
      refute Authority.holds_any?(nil, Authority.platform_capabilities())
    end

    @tag evidence: "D-80"
    test "the people reader holds only ehos.people.read, and managing people implies reading them" do
      assert Enum.sort(Authority.roles()["ehos.people_reader"]) ==
               ["ehos.console.use", "ehos.people.read"]

      for {role, capabilities} <- Authority.roles(), "ehos.people.manage" in capabilities do
        manager = Ehos.AccountsFixtures.person_fixture()
        Ehos.AuthorityFixtures.bind_role(manager, role)
        assert Authority.allowed?(manager, "ehos.people.read", :platform)
      end

      reader = Ehos.AccountsFixtures.person_fixture()
      Ehos.AuthorityFixtures.bind_role(reader, "ehos.people_reader")
      assert Authority.allowed?(reader, "ehos.people.read", :platform)
      refute Authority.allowed?(reader, "ehos.people.manage", :platform)
    end

    test "the administrator holds every capability, and the other roles hold D-31's, D-54's, D-93's, D-102's, D-103's and D-119's" do
      roles = Authority.roles()

      assert Enum.sort(roles["ehos.administrator"]) ==
               Enum.sort(Enum.map(Authority.catalogue(), & &1.name))

      assert Enum.sort(roles["ehos.application_administrator"]) == [
               "ehos.application.deploy",
               "ehos.application.register",
               "ehos.audit.read",
               "ehos.console.use",
               "ehos.data.read",
               "ehos.role_binding.manage",
               "ehos.secret.manage",
               "ehos.telemetry.read"
             ]

      # D-116: reading an application's data, and writing its rows besides, each bound on purpose.
      assert Enum.sort(roles["ehos.data_reader"]) == ["ehos.console.use", "ehos.data.read"]

      assert Enum.sort(roles["ehos.data_writer"]) ==
               ["ehos.console.use", "ehos.data.read", "ehos.data.write"]

      # D-116: running the platform reads no application's data.
      for role <- ~w(ehos.platform_operator ehos.log_reader ehos.people_reader ehos.registrar),
          do: refute("ehos.data.read" in roles[role], role)

      assert Enum.sort(roles["ehos.platform_operator"]) == [
               "ehos.application.deploy",
               "ehos.audit.read",
               "ehos.console.use",
               "ehos.environment.manage",
               "ehos.platform_telemetry.read",
               "ehos.resource.manage"
             ]

      # D-102: an application's logs are read through a role bound for that alone.
      assert Enum.sort(roles["ehos.log_reader"]) == ["ehos.console.use", "ehos.telemetry.read"]

      # D-119: registering an application's authority without administering it.
      assert Enum.sort(roles["ehos.registrar"]) ==
               ["ehos.application.register", "ehos.console.use"]

      # D-131: an invitation's role opens the console and nothing more, and every other capability
      # implies opening it.
      assert roles["ehos.member"] == ["ehos.console.use"]

      for {role, capabilities} <- roles,
          do: assert("ehos.console.use" in capabilities, role)

      # D-103: setting an application's secrets is apart from deploying it and running the platform.
      for role <- ~w(ehos.platform_operator ehos.log_reader ehos.people_reader ehos.registrar),
          do: refute("ehos.secret.manage" in roles[role], role)
    end

    test "a role includes each other role whose every capability it grants, and each is described" do
      roles = Authority.roles()

      assert Enum.sort(Authority.included_roles("ehos.administrator")) ==
               Enum.sort(Map.keys(roles) -- ["ehos.administrator", "ehos.member"])

      assert Authority.included_roles("ehos.application_administrator") ==
               ["ehos.data_reader", "ehos.log_reader", "ehos.registrar"]

      # Every role grants the console, but the binding an invitation made is never said to add
      # nothing: it keeps the console open once the other roles are gone.
      for role <- Map.keys(roles), do: refute("ehos.member" in Authority.included_roles(role))

      assert Authority.included_roles("ehos.member") == []

      for {role, capabilities} <- roles do
        assert Authority.role_description(role) =~ ~r/\.\z/

        for other <- Authority.included_roles(role),
            do: assert(Enum.all?(roles[other], &(&1 in capabilities)))
      end
    end

    test "a capability that is not in the catalogue is refused" do
      assert Authority.capability!("ehos.people.manage") == "ehos.people.manage"

      assert_raise ArgumentError, ~r/"ehos.people.delete" is not in the platform catalogue/, fn ->
        Authority.capability!("ehos.people.delete")
      end
    end
  end

  describe "allowed?/3" do
    @describetag evidence: "D-31"

    test "nobody holds nothing" do
      refute Authority.allowed?(nil, "ehos.people.manage", :platform)
    end

    test "a person with no binding holds nothing" do
      person = person_fixture()

      for %{name: capability} <- Authority.catalogue() do
        refute Authority.allowed?(person, capability, :platform)
      end
    end

    test "a person holds what the roles bound to them grant, and nothing else" do
      person = person_fixture()
      bind_role(person, "ehos.platform_operator")

      assert Authority.allowed?(person, "ehos.environment.manage", :platform)
      assert Authority.allowed?(person, "ehos.audit.read", :platform)
      refute Authority.allowed?(person, "ehos.people.manage", :platform)
      refute Authority.allowed?(person, "ehos.role_binding.manage", :platform)
    end

    test "a binding holds for its principal only" do
      holder = person_fixture()
      other = person_fixture()
      bind_role(holder, "ehos.administrator")

      assert Authority.allowed?(holder, "ehos.people.manage", :platform)
      refute Authority.allowed?(other, "ehos.people.manage", :platform)
    end

    test "a binding at one application holds there and in its environments, and nowhere else" do
      person = person_fixture()
      office = application_row("office")
      payroll = application_row("payroll2")
      environment = environment_fixture()
      bind_role(person, "ehos.application_administrator", {:application, office.id})

      assert Authority.allowed?(person, "ehos.application.register", {:application, office.id})

      assert Authority.allowed?(
               person,
               "ehos.application.register",
               {:application, office.id, environment.id}
             )

      refute Authority.allowed?(person, "ehos.application.register", :platform)
      refute Authority.allowed?(person, "ehos.application.register", {:application, payroll.id})
    end

    test "a binding in one environment holds there only" do
      person = person_fixture()
      office = application_row("office")
      staging = environment_fixture()
      production = environment_fixture()

      bind_role(
        person,
        "ehos.application_administrator",
        {:application, office.id, staging.id}
      )

      assert Authority.allowed?(
               person,
               "ehos.application.deploy",
               {:application, office.id, staging.id}
             )

      refute Authority.allowed?(
               person,
               "ehos.application.deploy",
               {:application, office.id, production.id}
             )

      refute Authority.allowed?(person, "ehos.application.deploy", {:application, office.id})
      refute Authority.allowed?(person, "ehos.application.deploy", :platform)
    end

    test "a binding at the whole platform holds in every application and environment" do
      person = person_fixture()
      bind_role(person, "ehos.application_administrator")
      application = Ecto.UUID.generate()
      environment = environment_fixture()

      assert Authority.allowed?(person, "ehos.application.register", {:application, application})

      assert Authority.allowed?(
               person,
               "ehos.application.deploy",
               {:application, application, environment.id}
             )
    end

    @tag evidence: "D-37"
    test "a person's role bindings name the principal that shares their id" do
      person = person_fixture()
      bind_role(person, "ehos.administrator")

      assert %Principal{kind: :person} = Repo.get!(Principal, person.id)
      assert Authority.allowed?(person, "ehos.audit.read", :platform)
    end

    test "a principal's row alone is neither a person nor an agent, and is not answered" do
      person = person_fixture()
      bind_role(person, "ehos.administrator")
      principal = Repo.get!(Principal, person.id)

      assert_raise Protocol.UndefinedError, fn ->
        Authority.allowed?(principal, "ehos.audit.read", :platform)
      end

      assert_raise Protocol.UndefinedError, fn -> Authority.owner(principal) end
    end

    test "a capability outside the catalogue, or something that is not a scope, raises" do
      person = person_fixture()

      assert_raise ArgumentError, ~r/not in the platform catalogue/, fn ->
        Authority.allowed?(person, "ehos.everything", :platform)
      end

      assert_raise ArgumentError, ~r/not a scope: :environment/, fn ->
        Authority.allowed?(person, "ehos.audit.read", :environment)
      end
    end
  end

  describe "role bindings in the database" do
    @describetag evidence: "D-31"

    test "a binding in an environment names its application" do
      environment = environment_fixture()

      assert_raise Ecto.ConstraintError, ~r/environment_needs_application/, fn ->
        Repo.insert!(%RoleBinding{
          principal_id: person_fixture().id,
          role: "ehos.audit.read",
          environment_id: environment.id
        })
      end
    end

    @tag evidence: "P-6"
    test "an application's role is bound in one environment only" do
      person = person_fixture()
      office = application_row("office")

      for scope <- [:platform, {:application, office.id}] do
        assert_raise Ecto.ConstraintError, ~r/application_role_in_one_environment/, fn ->
          bind_role(person, "office.accountant", scope)
        end
      end

      assert bind_role(
               person,
               "office.accountant",
               {:application, office.id, environment_fixture().id}
             )
    end

    test "the same role is bound once per scope, the whole platform included" do
      person = person_fixture()
      office = application_row("office")
      bind_role(person, "ehos.audit.read")
      bind_role(person, "ehos.audit.read", {:application, office.id})

      assert_raise Ecto.ConstraintError, fn -> bind_role(person, "ehos.audit.read") end
    end
  end

  describe "bind_first_administrator/1" do
    @describetag evidence: "D-37"

    test "makes the first person administrator of the whole platform" do
      person = person_fixture()

      assert Authority.bind_first_administrator(person) == {:ok, :bound}

      for %{name: capability} <- Authority.catalogue() do
        assert Authority.allowed?(person, capability, :platform)
      end

      assert %RoleBinding{granted_by_id: nil} = Repo.get_by!(RoleBinding, principal_id: person.id)
    end

    test "does nothing once someone is administrator" do
      first = person_fixture()
      second = person_fixture()

      assert Authority.bind_first_administrator(first) == {:ok, :bound}
      assert Authority.bind_first_administrator(second) == {:ok, :administrator_exists}
      assert Authority.bind_first_administrator(first) == {:ok, :administrator_exists}

      refute Authority.allowed?(second, "ehos.people.manage", :platform)
      assert Repo.aggregate(RoleBinding, :count) == 1
    end

    test "an administrator of one application is not the platform's" do
      application_administrator = person_fixture()

      bind_role(
        application_administrator,
        "ehos.administrator",
        {:application, application_row("office").id}
      )

      first = person_fixture()
      assert Authority.bind_first_administrator(first) == {:ok, :bound}
      assert Authority.allowed?(first, "ehos.people.manage", :platform)
    end

    test "a binding of another role does not count as an administrator" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert Authority.bind_first_administrator(person_fixture()) == {:ok, :bound}
    end
  end

  describe "a production environment's data" do
    # D-203: only a role binding of the two data roles there, whose end has not passed, opens it.
    @describetag evidence: "D-203"

    setup do
      office = application_row("office")
      production = environment_fixture(%{type: "production"})
      %{office: office.id, at: {:application, office.id, production.id}}
    end

    test "is opened by a data role bound there, until its end", c do
      reader = person_fixture()
      writer = person_fixture()
      binding(reader, "ehos.data_reader", c.at, in_seconds(3_600))
      binding(writer, "ehos.data_writer", c.at, in_seconds(3_600))

      assert Authority.allowed_by_name?(reader, "ehos.data.read", c.at)
      refute Authority.allowed_by_name?(reader, "ehos.data.write", c.at)
      assert Authority.allowed_by_name?(writer, "ehos.data.read", c.at)
      assert Authority.allowed_by_name?(writer, "ehos.data.write", c.at)
    end

    @tag evidence: "P-6"
    test "is not opened by a role binding past its end, which grants nothing before it is removed",
         c do
      person = person_fixture()
      # An end in the current second has passed already.
      binding(person, "ehos.data_writer", c.at, in_seconds(0))

      refute Authority.allowed_by_name?(person, "ehos.data.read", c.at)
      refute Authority.allowed_by_name?(person, "ehos.data.write", c.at)
      refute Authority.allowed?(person, "ehos.data.read", c.at)
      assert Authority.scopes(person, "ehos.data.read") == []
      assert Authority.holding("ehos.data.write", c.at) == []
      assert Ehos.RoleBindings.held_roles(platform_administrator(), person.id) == []
    end

    @tag evidence: "P-6"
    test "is not opened by a data role bound there with no end", c do
      person = person_fixture()
      binding(person, "ehos.data_reader", c.at, nil)

      refute Authority.allowed_by_name?(person, "ehos.data.read", c.at)
    end

    @tag evidence: "P-6"
    test "is not opened by a wider role bound there by name, which keeps its other capabilities",
         c do
      for role <- ["ehos.administrator", "ehos.application_administrator"] do
        person = person_fixture()
        bind_role(person, role, c.at)

        refute Authority.allowed_by_name?(person, "ehos.data.read", c.at), role
        assert Authority.allowed?(person, "ehos.data.read", c.at), role
        assert Authority.allowed?(person, "ehos.telemetry.read", c.at), role
      end
    end

    test "is the only thing asked by name: another capability is refused", c do
      person = person_fixture()
      bind_role(person, "ehos.log_reader", c.at)

      assert_raise ArgumentError, ~r/not held by name in production/, fn ->
        Authority.allowed_by_name?(person, "ehos.telemetry.read", c.at)
      end
    end
  end

  defp binding(person, role, {:application, application_id, environment_id}, expires_at) do
    Repo.insert!(%RoleBinding{
      principal_id: person.id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      expires_at: expires_at,
      reason: expires_at && "Check the invoices of support ticket 4711"
    })
  end

  defp in_seconds(seconds), do: DateTime.add(DateTime.utc_now(:second), seconds)

  defp platform_administrator do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    Scope.for_person(administrator)
  end

  defp application_row(name), do: Repo.insert!(%Application{name: name})
end
