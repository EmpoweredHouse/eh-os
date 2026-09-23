defmodule Ehos.Health do
  @moduledoc """
  Whether this node can do its work, as the cluster's readiness probe asks it.

  Readiness is deliberately narrow: the governance plane is ready when its own database answers.
  It does not check other services, because a probe that fails whenever a dependency does takes
  every replica out of service at once.
  """

  @doc "Returns `:ok` when the node is ready to serve, or the reason it is not."
  @callback ready() :: :ok | {:error, String.t()}

  @doc "Asks the configured implementation, `Ehos.Health.Database` unless configured otherwise."
  @spec ready() :: :ok | {:error, String.t()}
  def ready, do: impl().ready()

  defp impl, do: Application.get_env(:ehos, :health, Ehos.Health.Database)
end
