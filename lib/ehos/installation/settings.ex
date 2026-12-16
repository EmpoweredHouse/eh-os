defmodule Ehos.Installation.Settings do
  @moduledoc """
  What the installation's chart says, as `config/runtime.exs` sets it from
  `Ehos.Installation.from_env!/1`: the values of the company's DNS records, the domains a person
  may map, the prefixes an environment runs images from, and whether four eyes holds on
  promotions; and the channel binding the governance plane's Repo was started with. The
  installer's description of the installation is in `Ehos.Console.Settings`.

  A test that needs another value stubs `Ehos.Installation.SettingsMock`; `Ehos.DataCase` stubs it
  with `Ehos.Installation.SettingsImpl` for the rest, and four eyes on, since the tests of
  promotion prove it on (D-160). The
  implementation is chosen at compile time with `config :ehos, Ehos.Installation.Settings,
  impl: …`.
  """

  @doc """
  The values of the company's DNS records that only the installer knows, `EHOS_DOMAIN_RECORDS`
  (D-162): `:off` without public certificates, `:unknown` with them but no values, or the values.
  """
  @callback domain_records() :: Ehos.Installation.Domain.said()

  @doc """
  The company's domains a person may map an application's entry to, `EHOS_DOMAINS_ALLOWED`
  (D-155, the chart's `environments.domains.allowed`): lowercase A-labels, each of at least two
  labels; empty without public certificates, and by default.
  """
  @callback allowed_domains() :: [String.t()]

  @doc """
  Whether four eyes holds on the installation's promotions, `EHOS_PROMOTION_FOUR_EYES` (D-105,
  D-128): whether a promotion waits for someone other than its requester to approve it.
  """
  @callback four_eyes?() :: boolean()

  @doc """
  The registry prefixes an environment runs images from, `EHOS_IMAGES_ALLOWED` (D-237, the chart's
  `environments.allowedImagePrefixes`), which the image policy `ehos-environment-images` is made
  from; `nil` when the variable is unset, and no prefix is checked.
  """
  @callback allowed_image_prefixes() :: [String.t(), ...] | nil

  @doc """
  The channel binding of the governance plane's login to its own database, as `config/runtime.exs`
  started `Ehos.Repo` with it (D-240): `:require` unless the chart's
  `governance.database.channelBinding` lowered it to `:prefer` or `:disable`.
  """
  @callback database_channel_binding() :: :require | :prefer | :disable

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Installation.SettingsImpl do
  @moduledoc """
  What `config/runtime.exs` set, from `config :ehos, Ehos.Installation`, and the channel binding
  from `config :ehos, Ehos.Repo`, which the Repo connects with.
  """

  @behaviour Ehos.Installation.Settings

  @impl true
  def domain_records,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:domain_records)

  @impl true
  def allowed_domains,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:allowed_domains)

  @impl true
  def allowed_image_prefixes,
    do:
      :ehos
      |> Application.fetch_env!(Ehos.Installation)
      |> Keyword.fetch!(:allowed_image_prefixes)

  @impl true
  def database_channel_binding,
    do: :ehos |> Application.fetch_env!(Ehos.Repo) |> Keyword.fetch!(:channel_binding)

  @impl true
  def four_eyes?,
    do: :ehos |> Application.fetch_env!(Ehos.Installation) |> Keyword.fetch!(:four_eyes)
end
