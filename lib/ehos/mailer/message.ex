defmodule Ehos.Mailer.Message do
  @moduledoc """
  A message EHOS mails, as a Swoosh email (D-122): its subject, and the HTML and plain-text parts
  `ehos_design`'s mail layout renders from its words (`EhosDesign.Mail`, D-72). The layout, its
  tokens and its tests are the package's; what each message says is `Ehos.Accounts.PersonNotifier`'s.
  """

  import Swoosh.Email

  @typedoc "A message's words and blocks, as `EhosDesign.Mail` takes them."
  @type t :: EhosDesign.Mail.t()

  @doc """
  The message `message` as an email to `recipient` from `from`: its subject, an HTML part and a
  text part.
  """
  @spec email(Swoosh.Email.Recipient.t(), Swoosh.Email.Recipient.t(), t()) :: Swoosh.Email.t()
  def email(recipient, from, message) do
    new()
    |> to(recipient)
    |> from(from)
    |> subject(message.subject)
    |> html_body(EhosDesign.Mail.html(message))
    |> text_body(EhosDesign.Mail.text(message))
  end
end
