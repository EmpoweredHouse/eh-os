defmodule Ehos.AgentsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Principal, Scope}
  alias Ehos.Agents

  @moduletag evidence: "D-37"

  test "an agent shares its principal's id, and belongs to the person who created it" do
    owner = person_fixture()

    assert {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "  month-closer ")

    assert agent.name == "month-closer"
    assert agent.owner_id == owner.id
    assert %Principal{kind: :agent} = Repo.get!(Principal, agent.id)
    assert Agents.get_agent(agent.id).id == agent.id
  end

  test "a refused name leaves no principal behind" do
    owner = person_fixture()
    principals = Repo.aggregate(Principal, :count)

    assert {:error, changeset} = Agents.create_agent(Scope.for_person(owner), "  ")
    assert %{name: [_]} = errors_on(changeset)
    assert Repo.aggregate(Principal, :count) == principals
  end

  test "a person sees only their own agents, and nobody may create one" do
    owner = person_fixture()
    {:ok, _} = Agents.create_agent(Scope.for_person(owner), "one")
    {:ok, _} = Agents.create_agent(Scope.for_person(person_fixture()), "other")

    assert [%{name: "one"}] = Agents.list_agents(Scope.for_person(owner))
    assert Agents.list_agents(nil) == []
    assert Agents.create_agent(nil, "x") == {:error, :forbidden}
  end
end
