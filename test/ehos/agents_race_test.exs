defmodule Ehos.AgentsRaceTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 3, commit: 1, hold: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Agents.Agent
  alias Ehos.Authority.Principal
  alias Ehos.Unboxed

  @moduletag evidence: "#344"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    {:ok, owner} =
      Unboxed.run(fn ->
        Accounts.register_person(%{email: "agent-race-#{System.unique_integer()}@x.com"})
      end)

    on_exit(fn ->
      agents =
        Unboxed.run(fn ->
          agents = Repo.all(from a in Agent, where: a.owner_id == ^owner.id, select: a.id)
          Repo.delete_all(from a in Agent, where: a.owner_id == ^owner.id)
          agents
        end)

      # The rows naming the agents go with their principals, then the owner with theirs.
      remove_people(agents)
      remove_people([owner.id])
    end)

    %{owner: owner}
  end

  test "two creations at once, one short of the cap, make one agent", %{owner: owner} do
    Unboxed.run(fn -> fill_agents!(owner, Agents.max_agents() - 1) end)
    scope = Scope.for_person(owner)

    holder = hold(fn -> {:ok, _agent} = Agents.create_agent(scope, "first") end)
    {second, backend} = Unboxed.async(fn -> Agents.create_agent(scope, "second") end)

    # The second waits for the first's lock on the owner's row before it counts.
    await_waiting_on_lock(second, backend, "transactionid")
    commit(holder)

    assert Task.await(second) == {:error, :too_many_agents}

    assert Unboxed.run(fn ->
             Repo.aggregate(from(a in Agent, where: a.owner_id == ^owner.id), :count)
           end) ==
             Agents.max_agents()
  end

  defp fill_agents!(owner, count) do
    now = DateTime.utc_now(:second)
    ids = for _ <- 1..count, do: Ecto.UUID.generate()
    Repo.insert_all(Principal, Enum.map(ids, &%{id: &1, kind: :agent, inserted_at: now}))

    Repo.insert_all(
      Agent,
      ids
      |> Enum.with_index()
      |> Enum.map(fn {id, n} ->
        %{id: id, owner_id: owner.id, name: "agent-#{n}", inserted_at: now}
      end)
    )
  end
end
