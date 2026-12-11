defmodule Ehos.DeploymentIdentities.GitHubApp do
  @moduledoc """
  The installation's GitHub App, through which a person links their GitHub account by signing in
  with GitHub (D-222): its client id and client secret, or `:none` where the installation has no
  app. `config/runtime.exs` reads it once from `GITHUB_APP_CLIENT_ID` and
  `GITHUB_APP_CLIENT_SECRET` (`from_env!/1`).

  A setting a test replaces (D-160): a test expects `Ehos.DeploymentIdentities.GitHubAppMock`'s
  `app/0`. The implementation is chosen at compile time with
  `config :ehos, Ehos.DeploymentIdentities.GitHubApp, impl: …`.
  """

  @derive {Inspect, only: [:client_id]}
  @enforce_keys [:client_id, :client_secret]
  defstruct [:client_id, :client_secret]

  @typedoc "A GitHub App's client id and client secret. `inspect/1` leaves the secret out."
  @type t :: %__MODULE__{client_id: String.t(), client_secret: String.t()}

  @doc "The installation's GitHub App, or `:none` where it has none."
  @callback app() :: t() | :none

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `app:`, the GitHub App the two variables name, or `:none` when
  `GITHUB_APP_CLIENT_ID` is unset or empty. Raises `ArgumentError` when the client id is not one,
  or has no secret, without either value, so the node does not start with half an app.

      iex> Ehos.DeploymentIdentities.GitHubApp.from_env!(%{})
      [app: :none]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [app: t() | :none]
  def from_env!(env),
    do: [app: app!(env["GITHUB_APP_CLIENT_ID"], env["GITHUB_APP_CLIENT_SECRET"])]

  defp app!(id, _secret) when id in [nil, ""], do: :none

  defp app!(id, secret) do
    cond do
      not Regex.match?(~r/\A[A-Za-z0-9.]{1,64}\z/, id) ->
        raise ArgumentError,
              "GITHUB_APP_CLIENT_ID must be a GitHub App's client id: letters, digits and dots"

      secret in [nil, ""] ->
        raise ArgumentError, "GITHUB_APP_CLIENT_SECRET must be set when GITHUB_APP_CLIENT_ID is"

      true ->
        %__MODULE__{client_id: id, client_secret: secret}
    end
  end
end

defmodule Ehos.DeploymentIdentities.GitHubAppImpl do
  @moduledoc "The GitHub App `config/runtime.exs` read, from `config :ehos, Ehos.DeploymentIdentities.GitHubApp`."

  @behaviour Ehos.DeploymentIdentities.GitHubApp

  @impl true
  def app do
    :ehos
    |> Application.fetch_env!(Ehos.DeploymentIdentities.GitHubApp)
    |> Keyword.fetch!(:app)
  end
end
