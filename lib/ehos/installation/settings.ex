defmodule Ehos.Installation.Settings do
  @moduledoc """
  What the installation's chart says, as `config/runtime.exs` sets it from
  `Ehos.Installation.from_env!/1`: what the installer said the installation is (D-90), the values
  of the company's DNS records (D-162), and whether four eyes holds on promotions (D-128).

  A test that needs another value stubs `Ehos.Installation.SettingsMock`; `Ehos.DataCase` stubs it
  with `Ehos.Installation.SettingsImpl` for the rest, and four eyes on, since the tests of
  promotion prove it on (D-160). The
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

  @doc """
  The values of the company's DNS records that only the installer knows, `EHOS_DOMAIN_RECORDS`
  (D-162): `:off` without public certificates, `:unknown` with them but no values, or the values.
  """
  @callback domain_records() :: Ehos.Installation.Domain.said()

  @doc """
  Whether four eyes holds on the installation's promotions, `EHOS_PROMOTION_FOUR_EYES` (D-105,
  D-128): whether a promotion waits for someone other than its requester to approve it.
  """
  @callback four_eyes?() :: boolean()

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

  @impl true
  def domain_records,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:domain_records)

  @impl true
  def four_eyes?,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:four_eyes)
end
