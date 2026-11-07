defmodule Ehos.Agents do
  @moduledoc """
  Agents, owned by people (D-37, FM-18).

  Anyone signed in may create an agent of their own: it holds nothing until it is bound a role,
  and a binding never gives it more than its owner holds. Agents have no credentials in Stage 4.

  A person has at most 200 agents (#344, the user's choice): a person's activity is read a page
  per agent, and creating them is a call of EHOS's API a script can repeat.
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Authority, Ehos.Repo],
    exports: [Agent]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents.Agent
  alias Ehos.Audit
  alias Ehos.Authority.Principal
  alias Ehos.Repo

  @max_agents 200

  @doc "The most agents a person may have."
  @spec max_agents() :: pos_integer()
  def max_agents, do: @max_agents

  @doc """
  Creates an agent named `name`, owned by the signed-in person, with its principal (D-37).
  """
  @spec create_agent(Scope.t() | nil, String.t()) ::
          {:ok, Agent.t()} | {:error, :forbidden | :too_many_agents | Ecto.Changeset.t()}
  def create_agent(%Scope{person: %Person{id: owner_id}} = scope, name) when is_binary(name) do
    changeset = Agent.changeset(%Agent{owner_id: owner_id}, %{name: name})

    # A refused name returns an error, which rolls the principal back with it. Its row keeps the
    # name only as far as Audit.given/1 cuts it; an agent's row keeps its name whole.
    Audit.decide(scope, "agent.create", [details: %{"name" => Audit.given(name)}], fn ->
      # A name that does not fit is refused as such, before the owner's row is locked.
      cond do
        not changeset.valid? -> {:error, changeset}
        within_cap?(owner_id) -> insert(changeset)
        true -> {:error, :too_many_agents}
      end
    end)
  end

  def create_agent(scope, name) do
    _ = Audit.refused(scope, "agent.create", :forbidden, details: %{"name" => Audit.given(name)})
    {:error, :forbidden}
  end

  # The owner's row is locked before their agents are counted, so two creations at once cannot
  # both pass the cap. `FOR NO KEY UPDATE` lets the agent's foreign key to it be checked meanwhile.
  defp within_cap?(owner_id) do
    %Person{} = Repo.one!(from p in Person, where: p.id == ^owner_id, lock: "FOR NO KEY UPDATE")
    Repo.aggregate(from(a in Agent, where: a.owner_id == ^owner_id), :count) < @max_agents
  end

  defp insert(changeset) do
    principal = Repo.insert!(%Principal{kind: :agent})

    with {:ok, agent} <-
           changeset |> Ecto.Changeset.put_change(:id, principal.id) |> Repo.insert() do
      {:ok, agent, subject_id: agent.id, details: %{"name" => agent.name}}
    end
  end

  @doc "A changeset for the form that names a new agent."
  @spec change_agent(map()) :: Ecto.Changeset.t()
  def change_agent(attrs \\ %{}), do: Agent.changeset(%Agent{}, attrs)

  @doc "The signed-in person's agents, by name."
  @spec list_agents(Scope.t() | nil) :: [Agent.t()]
  def list_agents(%Scope{person: %Person{id: owner_id}}) do
    Repo.all(from a in Agent, where: a.owner_id == ^owner_id, order_by: a.name)
  end

  def list_agents(_scope), do: []

  @doc "The ids of the agents `person_id` owns (D-37)."
  @spec owned_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def owned_ids(person_id),
    do: Repo.all(from a in Agent, where: a.owner_id == ^person_id, select: a.id)

  @doc """
  How each agent among `ids` is shown, by id: by its name and its owner's email. An id that names
  no agent is left out; `Ehos.Principals.labels/1` labels every kind of principal.
  """
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => %{kind: :agent, label: String.t()}}
  def labels(ids) do
    for {id, name, owner} <-
          Repo.all(
            from a in Agent,
              join: o in assoc(a, :owner),
              where: a.id in ^Enum.uniq(ids),
              select: {a.id, a.name, o.email}
          ),
        into: %{},
        do: {id, %{kind: :agent, label: "#{name} (agent of #{owner})"}}
  end
end
