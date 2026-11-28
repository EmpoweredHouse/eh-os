defmodule Ehos.Operator.Settings do
  @moduledoc """
  Gives the operator's settings, as `config/runtime.exs` sets them in its role from
  `Ehos.Operator.Environment.from_env/1`: what it makes for every environment (D-55), or `nil`
  where it was given none, as when it runs by hand in development, which reports each environment
  `NotConfigured`.

  A test that needs other settings stubs this behaviour's Hammox mock, and the test support's
  `real/0` stub gives it the chart's defaults for the rest (D-160). The implementation is chosen
  at compile time with `config :ehos, Ehos.Operator.Settings, impl: …`.
  """

  @doc "What the operator makes for every environment, or `nil` where it was given nothing."
  @callback environment() :: Ehos.Operator.Environment.t() | nil

  @doc """
  Where NATS is and the limits of its accounts (D-206), or `nil` where the installation runs no
  events.
  """
  @callback nats() :: Ehos.Operator.Nats.Settings.t() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Operator.SettingsImpl do
  @moduledoc """
  Reads the operator's settings `config/runtime.exs` set, from `config :ehos, Ehos.Operator`.
  """

  @behaviour Ehos.Operator.Settings

  @impl true
  def environment,
    do: :ehos |> Application.fetch_env!(Ehos.Operator) |> Keyword.fetch!(:environment)

  @impl true
  def nats, do: :ehos |> Application.fetch_env!(Ehos.Operator) |> Keyword.get(:nats)
end
