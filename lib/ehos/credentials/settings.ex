defmodule Ehos.Credentials.Settings do
  @moduledoc """
  The credentials' settings: the issuer every credential names, EHOS's public URL (D-33), and the
  longest credential `/.well-known/ehos-issuer` publishes (D-44). `config/runtime.exs` sets the
  issuer in a release from the console's address; `config/dev.exs`, `config/test.exs` and
  `config/conformance.exs` set their own, and `config/config.exs` sets the maximum. No environment
  variable sets either, so the configuration is the one place of each.

  A test that needs another issuer or maximum stubs `Ehos.Credentials.SettingsMock`;
  `Ehos.DataCase` stubs it with `Ehos.Credentials.SettingsImpl` for the rest (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Credentials.Settings,
  impl: …`.
  """

  @doc "The issuer every credential names, EHOS's public URL."
  @callback issuer() :: String.t()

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
  def issuer, do: fetch!(:issuer)

  @impl true
  def max_lifetime, do: fetch!(:max_lifetime)

  defp fetch!(key), do: :ehos |> Application.fetch_env!(Ehos.Credentials) |> Keyword.fetch!(key)
end
