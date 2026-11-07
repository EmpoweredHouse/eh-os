defmodule Ehos.PrincipalsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit
  alias Ehos.Principals

  @moduletag evidence: "D-82"

  describe "labels/1" do
    test "shows a person by their email and an agent by its name and its owner, and leaves out an unknown id" do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "bot")
      unknown = Ecto.UUID.generate()

      assert Principals.labels([owner.id, agent.id, unknown, owner.id]) == %{
               owner.id => %{kind: :person, label: owner.email},
               agent.id => %{kind: :agent, label: "bot (agent of #{owner.email})"}
             }
    end
  end

  describe "list_own_events/2" do
    test "lists what a person and the agents they own did, labelled, and nobody else's" do
      owner = person_fixture()
      scope = Scope.for_person(owner)
      {:ok, agent} = Agents.create_agent(scope, "bot")
      _ = Audit.allowed!(%Scope{person: agent, via: :api}, "agent.create", [])
      _ = Audit.allowed!(Scope.for_person(person_fixture()), "agent.create", [])

      actors = Enum.map(Principals.list_own_events(scope), &{&1.event.actor_id, &1.actor})

      assert Enum.sort(actors) ==
               Enum.sort([{owner.id, owner.email}, {agent.id, "bot (agent of #{owner.email})"}])
    end

    test "is empty for a scope with no person" do
      assert Principals.list_own_events(nil) == []
      assert Principals.list_own_events(Scope.release()) == []
    end
  end
end
