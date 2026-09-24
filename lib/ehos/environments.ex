defmodule Ehos.Environments do
  @moduledoc """
  The environments EHOS knows about.

  In Stage 4 an environment is a row that bindings and credentials name, created with the release
  command `Ehos.Release.create_environment/2`. Writing it to the cluster as an `EhosEnvironment`,
  and creating one in the console with `ehos.environment.manage`, come in Stage 5.
  """

  import Ecto.Query, warn: false

  alias Ehos.Environments.Environment
  alias Ehos.Repo

  @doc """
  Creates an environment from its `name` and `type`.
  """
  @spec create_environment(map()) :: {:ok, Environment.t()} | {:error, Ecto.Changeset.t()}
  def create_environment(attrs) do
    %Environment{}
    |> Environment.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc "Lists every environment in the order of its name."
  @spec list_environments() :: [Environment.t()]
  def list_environments do
    Repo.all(from e in Environment, order_by: e.name)
  end

  @doc "Gets the environment with this id, or nil, also when the id is not a UUID."
  @spec get_environment(String.t()) :: Environment.t() | nil
  def get_environment(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(Environment, id)
      :error -> nil
    end
  end

  @doc "Gets the environment with this name, or nil."
  @spec get_environment_by_name(String.t()) :: Environment.t() | nil
  def get_environment_by_name(name) when is_binary(name) do
    Repo.get_by(Environment, name: name)
  end
end
