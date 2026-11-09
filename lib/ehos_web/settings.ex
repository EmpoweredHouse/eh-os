defmodule EhosWeb.Settings do
  @moduledoc """
  Reads the web layer's settings, as `config/runtime.exs` sets them: whether the release ends the
  console's TLS itself (D-117), and so redirects plain HTTP (`EhosWeb.Plugs.ForceSSL`). It does
  when the chart gives `EHOS_TLS_DIR` and the console's address is HTTPS; development and tests
  do not.

  A test that needs it on stubs `EhosWeb.SettingsMock`; `Ehos.SettingsStubs.real/0` stubs it with
  `EhosWeb.SettingsImpl` for the rest (D-160). The implementation is chosen at compile time with
  `config :ehos, EhosWeb.Settings, impl: …`.
  """

  @doc "Whether the console redirects plain HTTP to HTTPS and sends HSTS."
  @callback force_ssl?() :: boolean()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule EhosWeb.SettingsImpl do
  @moduledoc "Reads the web layer's settings from the configuration."

  @behaviour EhosWeb.Settings

  @impl true
  def force_ssl?,
    do: :ehos |> Application.fetch_env!(EhosWeb.Plugs.ForceSSL) |> Keyword.fetch!(:enabled)
end
