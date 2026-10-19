defmodule Ehos.Mailer.Message do
  @moduledoc """
  The one layout every message EHOS mails is rendered in (D-122): an HTML part written in MJML and
  rendered by mrml, styled from `ehos_design`'s tokens (`Ehos.Mailer.Theme`), and a plain-text part
  with the same words and the same link.

  A message is its words (`t:t/0`), each a plain string: the layout escapes every one, so a name or
  an address cannot change the markup. Nothing in the HTML names another origin but the link
  itself: no image, font or stylesheet is fetched when the message is opened.
  """

  import Swoosh.Email

  alias Ehos.Mailer.Theme

  @typedoc """
  A message's words, each a line of plain text:

    * `:installation` — the installation's name, in the header and the footer
    * `:subject` — the subject, which the HTML's title repeats
    * `:preview` — the line a mail program shows beside the subject
    * `:label` — the small uppercase label above the heading
    * `:heading`, `:paragraphs` — what the message says
    * `:action`, `:url` — the button and where it leads, the link written out under it too
    * `:link_hint` — the line above the written-out link, in the HTML part only
    * `:notice` — what the reader must know of the link: how long it works, not to forward it
    * `:footer` — who sent the message, and why
  """
  @type t :: %{
          installation: String.t(),
          subject: String.t(),
          preview: String.t(),
          label: String.t(),
          heading: String.t(),
          paragraphs: [String.t()],
          action: String.t(),
          url: String.t(),
          link_hint: String.t(),
          notice: [String.t()],
          footer: [String.t()]
        }

  require EEx

  EEx.function_from_file(:defp, :render_mjml, Path.join(__DIR__, "message.mjml.eex"), [:assigns])
  EEx.function_from_file(:defp, :render_text, Path.join(__DIR__, "message.text.eex"), [:assigns])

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
    |> html_body(html(message))
    |> text_body(text(message))
  end

  @doc "The message's HTML part."
  @spec html(t()) :: String.t()
  def html(message) do
    # D-122: no default fonts, so mrml adds no stylesheet from another origin.
    {:ok, html} =
      [message: message, t: Theme.tokens()]
      |> render_mjml()
      |> Mjml.to_html(fonts: %{}, keep_comments: false)

    html
  end

  @doc "The message's plain-text part."
  @spec text(t()) :: String.t()
  def text(message), do: render_text(message: message)

  # Escapes a value for MJML, which is markup like HTML: text and attribute values alike.
  defp e(value), do: value |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
