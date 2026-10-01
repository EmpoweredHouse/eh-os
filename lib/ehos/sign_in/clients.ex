defmodule Ehos.SignIn.Clients do
  @moduledoc """
  Where the clients of sign-in come from (D-64): exactly the workloads EHOS deploys that serve
  pages, one per workload × environment, never registered by hand or dynamically.

  The implementation is chosen at compile time (`config :ehos, Ehos.SignIn, clients: module`), so
  `config/runtime.exs` cannot point a release at another. Until Stage 9's step 2 derives clients
  from deployments, a release knows none (`Ehos.SignIn.Clients.None`) and tests supply theirs.
  """

  alias Ehos.SignIn.Client

  @doc "The client with `client_id`, if there is one."
  @callback fetch(client_id :: String.t()) :: {:ok, Client.t()} | :error

  @implementation Application.compile_env(
                    :ehos,
                    [Ehos.SignIn, :clients],
                    Ehos.SignIn.Clients.None
                  )

  @doc "The client with `client_id`, from the implementation this build was compiled with."
  @spec fetch(term()) :: {:ok, Client.t()} | :error
  def fetch(client_id) when is_binary(client_id), do: @implementation.fetch(client_id)
  def fetch(_client_id), do: :error

  @doc "The implementation this build was compiled with."
  @spec implementation() :: module()
  def implementation, do: @implementation
end
