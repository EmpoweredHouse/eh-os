defmodule Ehos.SignIn.Clients do
  @moduledoc """
  Where the clients of sign-in come from (D-64): exactly the workloads EHOS deploys that serve
  pages, one per workload × environment, never registered by hand or dynamically.

  The implementation is chosen at compile time (`config :ehos, Ehos.SignIn, clients: module`), so
  `config/runtime.exs` cannot point a release at another: a release derives them from the
  deployments EHOS has made (`Ehos.SignIn.Clients.Deployments`), and tests supply theirs.
  """

  alias Ehos.SignIn.Client

  @doc "The client with `client_id`, if there is one."
  @callback fetch(client_id :: String.t()) :: {:ok, Client.t()} | :error

  # A release's, when its configuration names none.
  @default Ehos.SignIn.Clients.Deployments

  @implementation Application.compile_env(:ehos, [Ehos.SignIn, :clients], @default)

  @doc "The implementation a build is compiled with when its configuration names none."
  @spec default() :: module()
  def default, do: @default

  @doc "The client with `client_id`, from the implementation this build was compiled with."
  @spec fetch(term()) :: {:ok, Client.t()} | :error
  def fetch(client_id) when is_binary(client_id), do: @implementation.fetch(client_id)
  def fetch(_client_id), do: :error

  @doc "The implementation this build was compiled with."
  @spec implementation() :: module()
  def implementation, do: @implementation
end
