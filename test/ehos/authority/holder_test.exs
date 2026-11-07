defmodule Ehos.Authority.HolderTest do
  # What each context answers `Ehos.Authority` about its holders of role bindings: a person's
  # count only while they are not disabled; an agent's all count, and its owner narrows them.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents
  alias Ehos.Authority.Holder
  alias Ehos.Authority.RoleBinding

  @moduletag evidence: "D-47"

  describe "a person" do
    test "is their principal, and nobody owns them" do
      person = person_fixture()

      assert Holder.id(person) == person.id
      assert Holder.owner(person) == nil
    end

    test "has their role bindings count until they are disabled" do
      person = person_fixture()
      binding = bind_role(person, "ehos.platform_operator")

      assert counting(person) == [binding.id]

      disable!(person)

      assert counting(person) == []
    end
  end

  describe "an agent" do
    test "is its principal, and is owned by its owner, by id" do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "closer")

      assert Holder.id(agent) == agent.id
      assert Holder.owner(agent) == %Person{id: owner.id}
    end

    test "has each of its role bindings count, also once its owner is disabled" do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "closer")
      binding = bind_role(agent, "ehos.platform_operator")

      assert counting(agent) == [binding.id]

      disable!(owner)

      assert counting(agent) == [binding.id]
    end
  end

  defp counting(holder) do
    id = Holder.id(holder)

    holder
    |> Holder.counting(from(b in RoleBinding, where: b.principal_id == ^id))
    |> select([b], b.id)
    |> Repo.all()
  end

  defp disable!(person) do
    {1, _} =
      Repo.update_all(from(p in Person, where: p.id == ^person.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )
  end
end
