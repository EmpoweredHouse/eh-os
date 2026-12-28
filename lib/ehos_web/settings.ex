defmodule EhosWeb.Settings do
  @moduledoc """
  Reads the web layer's settings, as `config/runtime.exs` sets them: whether the release ends the
  console's TLS itself (D-117), and so redirects plain HTTP (`EhosWeb.Plugs.ForceSSL`) and knows
  each request's client. It does when the chart gives `EHOS_TLS_DIR` and the console's address is
  HTTPS; development and tests do not.

  A test that needs it on stubs `EhosWeb.SettingsMock`; `Ehos.SettingsStubs.real/0` stubs it with
  `EhosWeb.SettingsImpl` for the rest (D-160). The implementation is chosen at compile time with
  `config :ehos, EhosWeb.Settings, impl: …`.
  """

  @doc "Whether the console redirects plain HTTP to HTTPS and sends HSTS."
  @callback force_ssl?() :: boolean()

  @doc """
  Whether a request's `remote_ip` is its client's: the release ends the console's TLS itself, so
  `EhosWeb.TLSTransport` reads the client from the ingress controller's PROXY header. Where TLS
  ends at a proxy in front, every request comes from that proxy's address.
  """
  @callback client_addresses?() :: boolean()

  @doc """
  The addresses whose requests `EhosWeb.AnonymousCalls` does not count, as the installation lists
  them in `governance.ingress.uncountedAddresses`.
  """
  @callback uncounted_addresses() :: [EhosWeb.AddressRanges.range()]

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

  # `config/runtime.exs` configures the certificate only when the chart gives `EHOS_TLS_DIR`.
  @impl true
  def client_addresses?,
    do: Keyword.has_key?(Application.get_env(:ehos, EhosWeb.TLSCertificate, []), :directory)

  @impl true
  def uncounted_addresses,
    do: :ehos |> Application.get_env(EhosWeb.AnonymousCalls, []) |> Keyword.get(:uncounted, [])
end
