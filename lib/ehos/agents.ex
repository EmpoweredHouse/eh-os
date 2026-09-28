defmodule Ehos.Agents do
  @moduledoc """
  Agents, owned by people (D-37, FM-18).

  Anyone signed in may create an agent of their own: it holds nothing until it is bound a role,
  and a binding never gives it more than its owner holds. Agents have no credentials in Stage 4.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Principal, Scope}
  alias Ehos.Agents.Agent
  alias Ehos.Audit
  alias Ehos.Repo

  @doc """
  Creates an agent named `name`, owned by the signed-in person, with its principal (D-37).
  """
  @spec create_agent(Scope.t() | nil, String.t()) ::
          {:ok, Agent.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def create_agent(%Scope{person: %Person{id: owner_id}} = scope, name) when is_binary(name) do
    changeset = Agent.changeset(%Agent{owner_id: owner_id}, %{name: name})

    # A refused name returns an error, which rolls the principal back with it. Its row keeps the
    # name only as far as Audit.given/1 cuts it; an agent's row keeps its name whole.
    Audit.decide(scope, "agent.create", [details: %{"name" => Audit.given(name)}], fn ->
      principal = Repo.insert!(%Principal{kind: :agent})

      with {:ok, agent} <-
             changeset |> Ecto.Changeset.put_change(:id, principal.id) |> Repo.insert() do
        {:ok, agent, subject_id: agent.id, details: %{"name" => agent.name}}
      end
    end)
  end

  def create_agent(scope, name) do
    _ = Audit.refused(scope, "agent.create", :forbidden, details: %{"name" => Audit.given(name)})
    {:error, :forbidden}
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
end
