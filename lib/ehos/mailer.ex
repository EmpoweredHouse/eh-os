defmodule Ehos.Mailer do
  @moduledoc """
  Sends EHOS's mail. Which server it uses, and whether it sends at all, is configured in
  `config/runtime.exs` from `Ehos.Mailer.Settings.from_env!/2` (D-36). Callers hand a message to
  `Ehos.Mailer.Delivery`, which a test can replace. `Ehos.Mailer.Relay` tells whether a host an
  application names is the relay EHOS sends through (D-141), resolving names through `Ehos.DNS`.
  """

  use Boundary,
    deps: [Ehos.DNS],
    exports: [Delivery, Message, Relay, Settings]

  use Swoosh.Mailer, otp_app: :ehos

  alias Ehos.Mailer.Settings

  @doc "Whether this installation sends mail, as `c:Ehos.Mailer.Settings.enabled?/0` says."
  @spec enabled?() :: boolean()
  def enabled?, do: Settings.current().enabled?()

  @doc "The sender of every message: `{name, address}`."
  @spec from() :: {String.t(), String.t()}
  def from, do: {"EHOS", Settings.current().from()}
end
