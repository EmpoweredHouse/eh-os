defmodule Ehos.Mailer.Settings do
  @moduledoc """
  Whether this installation sends mail, the address it sends from and the relay it sends through
  (D-36, D-141), under `config :ehos, :mail`: in a release, as `config/runtime.exs` sets them from
  `from_env!/2`; in development and tests, `config/config.exs`'s, which send to the local mailbox
  and to Swoosh's test adapter.

  A test that needs other values expects them of `Ehos.Mailer.SettingsMock`; `Ehos.DataCase` stubs
  it with `Ehos.Mailer.SettingsImpl` for the rest (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.Mailer.Settings, impl: …`.
  """

  alias Ehos.Mailer.SMTP

  @doc """
  Whether this installation sends mail. In production it does only when SMTP is configured; the
  places that would mail say so instead of promising mail that never comes.
  """
  @callback enabled?() :: boolean()

  @doc "The address every message comes from."
  @callback from() :: String.t()

  @doc "The host of the SMTP relay mail goes through, or `nil` where mail does not go over SMTP."
  @callback relay() :: String.t() | nil

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The mailer's configuration and the settings of `config :ehos, :mail`, from the environment, for
  `config/runtime.exs`. `host` is the console's public host.

  With `SMTP_HOST` set, the mailer is `Ehos.Mailer.SMTP`'s, mail is sent from `MAIL_FROM` through
  that host. Without it, there is no mailer configuration, no mail is sent, and the address is
  `ehos@<host>`, which no message uses. Raises when the SMTP settings are incomplete or unknown.

      iex> Ehos.Mailer.Settings.from_env!(%{}, "ehos.example.com")
      {nil, [enabled: false, from: "ehos@ehos.example.com", relay: nil]}
  """
  @spec from_env!(%{optional(String.t()) => String.t()}, String.t()) ::
          {keyword() | nil, keyword()}
  def from_env!(env, host) do
    case SMTP.from_env(env) do
      {:ok, mailer, from} ->
        {mailer, [enabled: true, from: from, relay: mailer[:relay]]}

      :disabled ->
        {nil, [enabled: false, from: "ehos@#{host}", relay: nil]}

      {:error, reason} ->
        raise ArgumentError, reason
    end
  end
end

defmodule Ehos.Mailer.SettingsImpl do
  @moduledoc "The mail settings `config/runtime.exs` set, from `config :ehos, :mail`."

  @behaviour Ehos.Mailer.Settings

  @impl true
  def enabled?, do: fetch!(:enabled)

  @impl true
  def from, do: fetch!(:from)

  @impl true
  def relay, do: fetch!(:relay)

  defp fetch!(key), do: :ehos |> Application.fetch_env!(:mail) |> Keyword.fetch!(key)
end
