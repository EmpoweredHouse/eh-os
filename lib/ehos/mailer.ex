defmodule Ehos.Mailer do
  @moduledoc """
  Sends EHOS's mail. Which server it uses, and whether it sends at all, is configured in
  `config/runtime.exs` from `Ehos.Mailer.SMTP` (D-36).
  """

  use Boundary,
    exports: [Message]

  use Swoosh.Mailer, otp_app: :ehos

  @doc """
  Whether this installation sends mail. In production it does only when SMTP is configured; the
  places that would mail say so instead of promising mail that never comes.
  """
  @spec enabled?() :: boolean()
  def enabled?, do: Application.fetch_env!(:ehos, :mail)[:enabled]

  @doc "The sender of every message: `{name, address}`."
  @spec from() :: {String.t(), String.t()}
  def from, do: {"EHOS", Application.fetch_env!(:ehos, :mail)[:from]}
end
