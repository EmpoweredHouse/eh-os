defmodule Ehos.Installation.Settings do
  @moduledoc """
  What the installation's chart says, as `config/runtime.exs` sets it from
  `Ehos.Installation.from_env!/1`: what the installer said the installation is (D-90).

  A test that needs another description stubs `Ehos.Installation.SettingsMock`;
  `Ehos.DataCase` stubs it with `Ehos.Installation.SettingsImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Installation.Settings,
  impl: …`.
  """

  @typedoc "What the installer said: each field a line of text, or `nil` where it said nothing."
  @type said :: %{
          name: String.t() | nil,
          provider: String.t() | nil,
          region: String.t() | nil,
          size: String.t() | nil
        }

  @doc "What the installer said the installation is, `EHOS_INSTALLATION`."
  @callback description() :: said()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Installation.SettingsImpl do
  @moduledoc "What `config/runtime.exs` set, from `config :ehos, Ehos.Installation`."

  @behaviour Ehos.Installation.Settings

  @impl true
  def description,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:description)
end
