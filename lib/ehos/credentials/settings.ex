defmodule Ehos.Credentials.Settings do
  @moduledoc """
  The credentials' settings: the longest credential `/.well-known/ehos-issuer` publishes (D-44),
  which `config/config.exs` sets and no environment variable changes. The issuer every credential
  names, EHOS's public URL (D-33), is `Ehos.Console.Settings`' `url/0`, though it is still written
  as `config :ehos, Ehos.Credentials, issuer:`, where the start checks it.

  A test that needs another maximum stubs `Ehos.Credentials.SettingsMock`, and another issuer
  `Ehos.Console.SettingsMock`;
  `Ehos.DataCase` stubs it with `Ehos.Credentials.SettingsImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Credentials.Settings,
  impl: …`.
  """

  @doc "The longest credential EHOS says it issues, in seconds."
  @callback max_lifetime() :: pos_integer()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Credentials.SettingsImpl do
  @moduledoc "The credentials' settings the configuration set, from `config :ehos, Ehos.Credentials`."

  @behaviour Ehos.Credentials.Settings

  @impl true
  def max_lifetime, do: fetch!(:max_lifetime)

  defp fetch!(key), do: :ehos |> Application.fetch_env!(Ehos.Credentials) |> Keyword.fetch!(key)
end
