defmodule Ehos.Agents do
  @moduledoc """
  Agents, owned by people (D-37, FM-18).

  Anyone signed in may create an agent of their own: it holds nothing until it is bound a role,
  and a binding never gives it more than its owner holds. Agents have no credentials in Stage 4.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Principal, Scope}
  alias Ehos.Agents.Agent
  alias Ehos.Repo

  @doc """
  Creates an agent named `name`, owned by the signed-in person, with its principal (D-37).
  """
  @spec create_agent(Scope.t() | nil, String.t()) ::
          {:ok, Agent.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def create_agent(%Scope{person: %Person{id: owner_id}}, name) when is_binary(name) do
    changeset = Agent.changeset(%Agent{owner_id: owner_id}, %{name: name})

    # A refused name returns an error, which rolls the principal back with it.
    Repo.transact(fn ->
      principal = Repo.insert!(%Principal{kind: :agent})

      changeset
      |> Ecto.Changeset.put_change(:id, principal.id)
      |> Repo.insert()
    end)
  end

  def create_agent(_scope, _name), do: {:error, :forbidden}

  @doc "A changeset for the form that names a new agent."
  @spec change_agent(map()) :: Ecto.Changeset.t()
  def change_agent(attrs \\ %{}), do: Agent.changeset(%Agent{}, attrs)

  @doc "The signed-in person's agents, by name."
  @spec list_agents(Scope.t() | nil) :: [Agent.t()]
  def list_agents(%Scope{person: %Person{id: owner_id}}) do
    Repo.all(from a in Agent, where: a.owner_id == ^owner_id, order_by: a.name)
  end

  def list_agents(_scope), do: []

  @doc "Gets an agent by its id, which is its principal's, or nil."
  @spec get_agent(Ecto.UUID.t()) :: Agent.t() | nil
  def get_agent(id), do: Repo.get(Agent, id)
end
