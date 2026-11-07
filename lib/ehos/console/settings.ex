defmodule Ehos.Console.Settings do
  @moduledoc """
  What the installation's chart says of EHOS itself: its public URL, as `config/runtime.exs` sets
  it for the credentials' issuer (D-33), and what the installer said the installation is, from
  `Ehos.Console.from_env!/1` (D-90).

  A test that needs another URL or description stubs `Ehos.Console.SettingsMock`; `Ehos.DataCase`
  stubs it with `Ehos.Console.SettingsImpl` for the rest (D-160). The implementation is chosen at
  compile time with `config :ehos, Ehos.Console.Settings, impl: …`.
  """

  @typedoc "What the installer said: each field a line of text, or `nil` where it said nothing."
  @type said :: %{
          name: String.t() | nil,
          provider: String.t() | nil,
          region: String.t() | nil,
          size: String.t() | nil
        }

  @doc "EHOS's public URL, the console's address."
  @callback url() :: String.t()

  @doc "What the installer said the installation is, `EHOS_INSTALLATION`."
  @callback description() :: said()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Console.SettingsImpl do
  @moduledoc """
  What the configuration set: the URL is `config :ehos, Ehos.Credentials, issuer:`, where the
  chart writes it and `Ehos.Application`'s start checks it (D-33, #118); the description is
  `config :ehos, Ehos.Console`.
  """

  @behaviour Ehos.Console.Settings

  @impl true
  def url, do: :ehos |> Application.fetch_env!(Ehos.Credentials) |> Keyword.fetch!(:issuer)

  @impl true
  def description,
    do: :ehos |> Application.fetch_env!(Ehos.Console) |> Keyword.fetch!(:description)
end
