defmodule Ehos.Telemetry.Settings do
  @moduledoc """
  The telemetry's settings: the log store this governance plane reads (#464), as
  `config/runtime.exs` sets it from `Ehos.Telemetry.from_env!/1`, and the constants a test changes:
  how long a live tail lasts and how often it asks again whether it may (D-97), and how often the
  API's tail sends a heartbeat.

  A test that needs other values stubs `Ehos.Telemetry.SettingsMock`; `Ehos.DataCase` stubs it with
  `Ehos.Telemetry.SettingsImpl` for the rest (D-160). `Ehos.Telemetry.follow/4` reads the tail's
  timings on its caller's process and gives them to the follower as it starts. The implementation
  is chosen at compile time with `config :ehos, Ehos.Telemetry.Settings, impl: …`.
  """

  @typedoc "The log store's address and the file holding its password."
  @type store :: %{url: String.t(), password_file: String.t()}

  @typedoc """
  A tail's timings, in milliseconds: how long it lasts, how often it asks again whether it may,
  and how long the store has to begin its answer.
  """
  @type timings :: %{
          lasts: pos_integer(),
          check_every: pos_integer(),
          answer_within: pos_integer()
        }

  @doc "The log store, or `nil` where the installation keeps no logs."
  @callback store() :: store() | nil

  @doc "A live tail's timings."
  @callback timings() :: timings()

  @doc "How often, in milliseconds, the API's tail sends a heartbeat while no line comes."
  @callback heartbeat() :: pos_integer()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Telemetry.SettingsImpl do
  @moduledoc """
  The log store `config/runtime.exs` set, from `config :ehos, Ehos.Telemetry`; a tail lasts an
  hour, asks again every 15 seconds whether it may and gives the store 10 seconds to begin its
  answer; the API's tail sends a heartbeat every 15 seconds while no line comes.
  """

  @behaviour Ehos.Telemetry.Settings

  @impl true
  def store, do: :ehos |> Application.fetch_env!(Ehos.Telemetry) |> Keyword.fetch!(:store)

  @impl true
  def timings,
    do: %{
      lasts: :timer.hours(1),
      check_every: :timer.seconds(15),
      answer_within: :timer.seconds(10)
    }

  @impl true
  def heartbeat, do: :timer.seconds(15)
end
