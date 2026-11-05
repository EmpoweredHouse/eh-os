defmodule Ehos.SignIn.Settings do
  @moduledoc """
  The installation's sign-in settings, as `config/runtime.exs` sets them from
  `Ehos.SignIn.Client.from_env!/1`: how long a workload's sign-in lasts (D-66, D-113).

  A test that needs other limits stubs them of `Ehos.SignIn.SettingsMock`; `Ehos.DataCase` stubs
  it with `Ehos.SignIn.SettingsImpl` for the rest (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.SignIn.Settings, impl: …`.
  """

  @doc """
  A workload's sign-in limits, in seconds: `absolute` from the person's sign-in at EHOS, and
  `idle`, how long a refresh token lives unused.
  """
  @callback workload_limits() :: %{absolute: pos_integer(), idle: pos_integer()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.SignIn.SettingsImpl do
  @moduledoc "The sign-in settings `config/runtime.exs` set, from `config :ehos, Ehos.SignIn.Client`."

  @behaviour Ehos.SignIn.Settings

  @impl true
  def workload_limits,
    do: :ehos |> Application.fetch_env!(Ehos.SignIn.Client) |> Keyword.fetch!(:workload_limits)
end
