defmodule Ehos.AuthorityTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Principal
  alias Ehos.Authority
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
        assert capability.stage in 4..8
        assert capability.description != ""
      end
    end

    test "the administrator holds every capability, and the other roles hold D-31's" do
      roles = Authority.roles()

      assert Enum.sort(roles["ehos.administrator"]) ==
               Enum.sort(Enum.map(Authority.catalogue(), & &1.name))

      assert Enum.sort(roles["ehos.application_administrator"]) == [
               "ehos.application.deploy",
               "ehos.application.register",
               "ehos.audit.read",
               "ehos.role_binding.manage"
             ]

      assert Enum.sort(roles["ehos.platform_operator"]) == [
               "ehos.application.deploy",
               "ehos.audit.read",
               "ehos.environment.manage"
             ]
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
    test "a person and their principal are the same principal" do
      person = person_fixture()
      bind_role(person, "ehos.administrator")

      assert Authority.allowed?(Repo.get!(Principal, person.id), "ehos.audit.read", :platform)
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

  describe "bind_first_administrator/1" do
    @describetag evidence: "D-37"

    test "makes the first person administrator of the whole platform" do
      person = person_fixture()

      assert {:ok, :bound} = Authority.bind_first_administrator(person)

      for %{name: capability} <- Authority.catalogue() do
        assert Authority.allowed?(person, capability, :platform)
      end

      assert %RoleBinding{granted_by_id: nil} = Repo.get_by!(RoleBinding, principal_id: person.id)
    end

    test "does nothing once someone is administrator" do
      first = person_fixture()
      second = person_fixture()

      assert {:ok, :bound} = Authority.bind_first_administrator(first)
      assert {:ok, :administrator_exists} = Authority.bind_first_administrator(second)
      assert {:ok, :administrator_exists} = Authority.bind_first_administrator(first)

      refute Authority.allowed?(second, "ehos.people.manage", :platform)
      assert Repo.aggregate(RoleBinding, :count) == 1
    end

    test "a binding of another role does not count as an administrator" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert {:ok, :bound} = Authority.bind_first_administrator(person_fixture())
    end
  end
end
