defmodule Ehos.Licensing.Server do
  @moduledoc """
  The address of the license server, such as `https://get-license.empowered.house` (D-212), or
  `nil` where the chart sets none and the installation makes no call to it.
  `config/runtime.exs` reads it once from `EHOS_LICENSE_SERVER` (`from_env!/1`). The address is
  each request's `aud` and the base of each call.

  A setting a test replaces (D-160): a test stubs `Ehos.Licensing.ServerMock`'s `address/0`, and
  `Ehos.SettingsStubs` stubs it with `Ehos.Licensing.ServerImpl` for the rest. The implementation
  is chosen at compile time with `config :ehos, Ehos.Licensing.Server, impl: …`.
  """

  @doc "The license server's address, or `nil` when the call is off."
  @callback address() :: String.t() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `address:`, the `https` URL `EHOS_LICENSE_SERVER` names, or `nil`
  when it is unset or empty. Raises `ArgumentError`, without the value, on an address that is not
  an `https` URL with a host name on port 443, no query and no trailing slash, as the chart refuses it:
  the address is `aud` as it is, and each call appends its path to it.

      iex> Ehos.Licensing.Server.from_env!(%{})
      [address: nil]
      iex> Ehos.Licensing.Server.from_env!(%{"EHOS_LICENSE_SERVER" => "https://get-license.empowered.house"})
      [address: "https://get-license.empowered.house"]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [address: String.t() | nil]
  def from_env!(env), do: [address: address!(env["EHOS_LICENSE_SERVER"])]

  defp address!(address) when address in [nil, ""], do: nil

  defp address!(address) do
    if Regex.match?(~r{\Ahttps://[a-z0-9.-]+(:443)?(/[^?#]*[^/?#])?\z}i, address),
      do: address,
      else:
        raise(
          ArgumentError,
          "EHOS_LICENSE_SERVER must be an https URL with a host name, on port 443, with no trailing slash, or empty"
        )
  end
end

defmodule Ehos.Licensing.ServerImpl do
  @moduledoc "The address `config/runtime.exs` read, from `config :ehos, Ehos.Licensing.Server`."

  @behaviour Ehos.Licensing.Server

  @impl true
  def address,
    do: :ehos |> Application.fetch_env!(Ehos.Licensing.Server) |> Keyword.fetch!(:address)
end
