defmodule Ehos.AgentsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Authority.Principal

  import Ecto.Query

  @moduletag evidence: "D-37"

  test "an agent shares its principal's id, and belongs to the person who created it" do
    owner = person_fixture()

    assert {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "  month-closer ")

    assert agent.name == "month-closer"
    assert agent.owner_id == owner.id
    assert %Principal{kind: :agent} = Repo.get!(Principal, agent.id)
  end

  test "a refused name leaves no principal behind" do
    owner = person_fixture()
    principals = Repo.aggregate(Principal, :count)

    assert {:error, changeset} = Agents.create_agent(Scope.for_person(owner), "  ")
    assert %{name: [_]} = errors_on(changeset)
    assert Repo.aggregate(Principal, :count) == principals
  end

  @tag evidence: "#344"
  test "a person has at most the cap of agents, and one more is refused and recorded" do
    owner = person_fixture()
    fill_agents!(owner, Agents.max_agents())

    assert Agents.create_agent(Scope.for_person(owner), "one more") == {:error, :too_many_agents}
    # A name that does not fit is said so even then.
    assert {:error, %Ecto.Changeset{}} = Agents.create_agent(Scope.for_person(owner), "  ")
    assert length(Agents.list_agents(Scope.for_person(owner))) == Agents.max_agents()

    assert [
             %Ehos.Audit.Event{reason: "too_many_agents", details: %{"name" => "one more"}},
             _blank
           ] =
             Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "agent.create" and e.outcome == :refused,
                 order_by: e.occurred_at
             )

    # Another person's agents do not count toward it.
    assert {:ok, _} = Agents.create_agent(Scope.for_person(person_fixture()), "theirs")
  end

  test "a person sees only their own agents, and nobody may create one" do
    owner = person_fixture()
    {:ok, _} = Agents.create_agent(Scope.for_person(owner), "one")
    {:ok, _} = Agents.create_agent(Scope.for_person(person_fixture()), "other")

    assert [%{name: "one"}] = Agents.list_agents(Scope.for_person(owner))
    assert Agents.list_agents(nil) == []
    assert Agents.create_agent(nil, "x") == {:error, :forbidden}
  end

  # `count` agents of `owner`'s, written at once rather than decided one by one.
  defp fill_agents!(owner, count) do
    now = DateTime.utc_now(:second)
    ids = for _ <- 1..count, do: Ecto.UUID.generate()

    Repo.insert_all(Principal, Enum.map(ids, &%{id: &1, kind: :agent, inserted_at: now}))

    Repo.insert_all(
      Ehos.Agents.Agent,
      ids
      |> Enum.with_index()
      |> Enum.map(fn {id, n} ->
        %{id: id, owner_id: owner.id, name: "agent-#{n}", inserted_at: now}
      end)
    )
  end
end
