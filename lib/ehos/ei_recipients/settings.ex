defmodule Ehos.EiRecipients.Settings do
  @moduledoc """
  Where the installation serves the `ei` role (D-EI): its address, `https://ei.<host>/`, as the
  chart gives it in `EHOS_EI_ADDRESS`, or nil while the role is off. The token endpoint accepts it
  as a recipient's `resource` and issues a recipient's credential for it; a key file names it; the
  governance plane accepts a recipient's credential only for it.

  A test that needs the role on stubs `address/0` of `Ehos.EiRecipients.SettingsMock`;
  `Ehos.DataCase` stubs the mock with `Ehos.EiRecipients.SettingsImpl` for the rest, which reads
  the test configuration (D-160). The implementation is chosen at compile time with
  `config :ehos, Ehos.EiRecipients.Settings, impl: …`.
  """

  @doc "The `ei` role's address with its trailing slash, or nil while the installation runs none."
  @callback address() :: String.t() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The settings `EHOS_EI_ADDRESS` gives: `[address: nil]` when it is unset or empty, else the
  address, which must be `https://<host>/` exactly, with no port, path, query or fragment. Raises
  `ArgumentError` on any other value, so the governance plane does not start on it.

      iex> Ehos.EiRecipients.Settings.from_env!(%{})
      [address: nil]
      iex> Ehos.EiRecipients.Settings.from_env!(%{"EHOS_EI_ADDRESS" => "https://ei.ehos.localhost/"})
      [address: "https://ei.ehos.localhost/"]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [address: String.t() | nil]
  def from_env!(env) do
    case env["EHOS_EI_ADDRESS"] do
      value when value in [nil, ""] -> [address: nil]
      value -> [address: address!(value)]
    end
  end

  defp address!(value) do
    case URI.new(value) do
      {:ok,
       %URI{
         scheme: "https",
         host: host,
         port: 443,
         path: "/",
         query: nil,
         fragment: nil,
         userinfo: nil
       }}
      when is_binary(host) and host != "" ->
        if value == "https://#{host}/", do: value, else: refuse!()

      _other ->
        refuse!()
    end
  end

  @spec refuse!() :: no_return()
  defp refuse!,
    do: raise(ArgumentError, "EHOS_EI_ADDRESS must be the ei role's address, https://<host>/")
end

defmodule Ehos.EiRecipients.SettingsImpl do
  @moduledoc "The `ei` role's address as `config/runtime.exs` set it, from `config :ehos, Ehos.EiRecipients`."

  @behaviour Ehos.EiRecipients.Settings

  @impl true
  def address, do: :ehos |> Application.fetch_env!(Ehos.EiRecipients) |> Keyword.fetch!(:address)
end
