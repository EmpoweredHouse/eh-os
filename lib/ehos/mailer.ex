defmodule Ehos.Mailer do
  @moduledoc """
  Sends EHOS's mail. Which server it uses, and whether it sends at all, is configured in
  `config/runtime.exs` from `Ehos.Mailer.Settings.from_env!/2` (D-36). Callers hand a message to
  `Ehos.Mailer.Delivery`, which a test can replace.
  """

  use Swoosh.Mailer, otp_app: :ehos

  alias Ehos.Mailer.Settings

  @doc """
  Whether this installation sends mail. In production it does only when SMTP is configured; the
  places that would mail say so instead of promising mail that never comes.
  """
  @spec enabled?() :: boolean()
  def enabled?, do: Settings.current().enabled?()

  @doc "The sender of every message: `{name, address}`."
  @spec from() :: {String.t(), String.t()}
  def from, do: {"EHOS", Settings.current().from()}
end
