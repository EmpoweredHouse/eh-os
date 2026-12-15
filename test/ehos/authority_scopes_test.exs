defmodule Ehos.AuthorityScopesTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Authority

  @moduletag evidence: "D-31"

  test "a principal holds a capability at the scope of each binding that grants it" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application_id = submit_manifest!(administrator).application_id
    environment_id = environment_fixture().id
    person = person_fixture()
    bind_role(person, "ehos.application_administrator", {:application, application_id})

    bind_role(
      person,
      "ehos.application_administrator",
      {:application, application_id, environment_id}
    )

    bind_role(person, "ehos.platform_operator")

    assert Enum.sort(Authority.scopes(person, "ehos.role_binding.manage")) ==
             Enum.sort([
               {:application, application_id},
               {:application, application_id, environment_id}
             ])

    assert Authority.scopes(person, "ehos.environment.manage") == [:platform]
    assert Authority.scopes(person, "ehos.people.manage") == []
    assert Authority.scopes(nil, "ehos.people.manage") == []

    {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)
    assert Authority.scopes(person, "ehos.environment.manage") == []
  end

  test "held/1 gives the scopes of each capability as scopes/2 does, in one query for a person" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application_id = submit_manifest!(administrator).application_id
    environment_id = environment_fixture().id
    person = person_fixture()
    bind_role(person, "ehos.application_administrator", {:application, application_id})

    bind_role(
      person,
      "ehos.application_administrator",
      {:application, application_id, environment_id}
    )

    bind_role(person, "ehos.platform_operator")
    production = environment_fixture(%{type: "production"})

    # D-203: a role binding past its end grants nothing.
    Repo.insert!(%Ehos.Authority.RoleBinding{
      principal_id: person.id,
      role: "ehos.data_reader",
      application_id: application_id,
      environment_id: production.id,
      expires_at: DateTime.add(DateTime.utc_now(:second), -60),
      reason: "Check the invoices of support ticket 4711"
    })

    {held, sources} = Ehos.Queries.made(fn -> Authority.held(person) end)

    assert sources == ["role_bindings"]
    assert sorted(held) == scopes_one_by_one(person)
    refute {:application, application_id, production.id} in held["ehos.data.read"]

    {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(person), "month-closer")
    bind_role(agent, "ehos.platform_operator")
    bind_role(agent, "ehos.application_administrator")

    assert sorted(Authority.held(agent)) == scopes_one_by_one(agent)

    assert Authority.held(agent)["ehos.role_binding.manage"] |> Enum.sort() ==
             Enum.sort([
               {:application, application_id},
               {:application, application_id, environment_id}
             ])

    identity = %Ehos.DeploymentIdentities.DeploymentIdentity{
      application_id: application_id,
      on_behalf_of: person
    }

    assert sorted(Authority.held(identity)) == scopes_one_by_one(identity)

    assert Authority.held(nil) == %{}
    {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)
    assert Authority.held(person) == %{}
  end

  defp sorted(held),
    do: Map.new(held, fn {capability, scopes} -> {capability, Enum.sort(scopes)} end)

  defp scopes_one_by_one(principal) do
    for %{name: capability} <- Authority.catalogue(),
        scopes <- [Authority.scopes(principal, capability)],
        scopes != [],
        into: %{},
        do: {capability, Enum.sort(scopes)}
  end

  test "a scope contains itself and what is inside it, and nothing else" do
    a = Ecto.UUID.generate()
    e = Ecto.UUID.generate()

    assert Authority.contains?(:platform, {:application, a, e})
    assert Authority.contains?({:application, a}, {:application, a})
    assert Authority.contains?({:application, a}, {:application, a, e})
    assert Authority.contains?({:application, a, e}, {:application, a, e})
    refute Authority.contains?({:application, a}, :platform)
    refute Authority.contains?({:application, a, e}, {:application, a})
    refute Authority.contains?({:application, a}, {:application, Ecto.UUID.generate()})
    refute Authority.contains?({:application, a, e}, {:application, a, Ecto.UUID.generate()})
  end

  test "an unknown capability is refused even for nobody" do
    assert_raise ArgumentError, fn -> Authority.scopes(nil, "ehos.nothing") end
    assert_raise ArgumentError, fn -> Authority.allowed?(nil, "ehos.nothing", :platform) end
  end
end
