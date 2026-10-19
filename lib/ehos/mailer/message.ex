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
  text part. `{:error, {:render, reason}}` when mrml cannot render it, as with a control character
  in one of its words.
  """
  @spec email(Swoosh.Email.Recipient.t(), Swoosh.Email.Recipient.t(), t()) ::
          {:ok, Swoosh.Email.t()} | {:error, {:render, String.t()}}
  def email(recipient, from, message) do
    with {:ok, html} <- html(message) do
      {:ok,
       new()
       |> to(recipient)
       |> from(from)
       |> subject(message.subject)
       |> html_body(html)
       |> text_body(text(message))}
    end
  end

  @doc "The message's HTML part, or why mrml could not render it."
  @spec html(t()) :: {:ok, String.t()} | {:error, {:render, String.t()}}
  def html(message) do
    # The tokens are the design system's, read when EHOS compiled, and escaped like everything else.
    tokens = Map.new(Theme.tokens(), fn {key, value} -> {key, e(value)} end)

    # D-122: no default fonts, so mrml adds no stylesheet from another origin.
    case [message: message, t: tokens]
         |> render_mjml()
         |> Mjml.to_html(fonts: %{}, keep_comments: false) do
      {:ok, html} -> {:ok, html}
      {:error, reason} -> {:error, {:render, reason}}
    end
  end

  @doc "The message's plain-text part."
  @spec text(t()) :: String.t()
  def text(message), do: render_text(message: message)

  # Escapes a value for MJML, which is markup like HTML: text and attribute values alike.
  defp e(value), do: value |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
