defmodule Ehos.Environments.Settings do
  @moduledoc """
  The installation's settings for environments, as `config/runtime.exs` sets them: those of
  ephemeral environments (D-98, `Ehos.Environments.Ephemeral.from_env!/1`) and production's quota,
  limits and ceiling (D-143, `Ehos.Environments.Quotas.from_env!/1`), each with the chart's
  defaults filled in there.

  A test that needs other values expects them of `Ehos.Environments.SettingsMock`;
  `Ehos.DataCase` stubs it with `Ehos.Environments.SettingsImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Environments.Settings,
  impl: …`.
  """

  alias Ehos.Environments.{Ephemeral, Quotas}

  @doc "How long ephemeral environments live, how many there may be, and their resources."
  @callback ephemeral() :: Ephemeral.t()

  @doc "Production's quota and limits, and the ceiling an environment's own quota is held to."
  @callback quotas() :: Quotas.settings()

  @doc """
  How the governance plane reaches the Kubernetes API, `config :ehos, Ehos.Environments.Cluster,
  conn: …`: its service account in a release, a kubeconfig's context in development, or `nil`
  where it reaches none.
  """
  @callback cluster_conn() :: Ehos.Cluster.connection() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Environments.SettingsImpl do
  @moduledoc "The environments' settings `config/runtime.exs` set."

  @behaviour Ehos.Environments.Settings

  @impl true
  def ephemeral, do: fetch!(Ehos.Environments.Ephemeral)

  @impl true
  def quotas, do: fetch!(Ehos.Environments.Quotas)

  @impl true
  def cluster_conn,
    do: :ehos |> Application.fetch_env!(Ehos.Environments.Cluster) |> Keyword.fetch!(:conn)

  defp fetch!(module), do: :ehos |> Application.fetch_env!(module) |> Keyword.fetch!(:settings)
end
