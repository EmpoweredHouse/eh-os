defmodule Ehos.Mailer.Message do
  @moduledoc """
  The one layout every message EHOS mails is rendered in (D-122): an HTML part written in HEEx as
  tables, styled from `ehos_design`'s tokens (`Ehos.Mailer.Theme`) through a stylesheet that
  `premailex` moves into each element's `style`, and a plain-text part with the same words and the
  same link.

  A message is its words (`t:t/0`), each a plain string. HEEx escapes them, and Floki, which reads
  the HTML for `premailex` and writes it out again, keeps them escaped, so a name or an address
  cannot change the markup. Nothing in the HTML names another origin but the link itself: no
  image, font or stylesheet is fetched when the message is opened.
  """

  use Phoenix.Component

  import Swoosh.Email

  alias Ehos.Mailer.Theme
  alias Phoenix.HTML.Safe

  @typedoc """
  A message's words, each a line of plain text:

    * `:installation` — the installation's name, in the header and the footer
    * `:subject` — the subject, which the HTML's title repeats
    * `:preview` — the line a mail program shows beside the subject, in the HTML part only
    * `:label` — the small uppercase label above the heading, in the HTML part only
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

  EEx.function_from_file(:defp, :render_text, Path.join(__DIR__, "message.text.eex"), [:assigns])

  @t Theme.tokens()

  # The layout's stylesheet, made from the tokens when EHOS compiles. premailex writes each rule
  # into the elements it selects; mail programs that keep <style> also get the narrow screen's.
  # The panel's table keeps its borders separate: a collapsed border is drawn square around a
  # rounded background.
  @css """
  body { margin: 0; padding: 0; background-color: #{@t.canvas}; -webkit-text-size-adjust: 100%; }
  table { border-collapse: collapse; }
  .canvas { width: 100%; background-color: #{@t.canvas}; }
  .outer { padding: 40px 12px; }
  .container { width: 100%; max-width: 560px; border-collapse: separate; border-spacing: 0; }
  .wordmark { padding: 0 12px 20px; font-family: #{@t.sans}; font-size: 17px; font-weight: 500; letter-spacing: -0.012em; line-height: 1.3; color: #{@t.text_primary}; }
  .installation { font-family: #{@t.mono}; font-size: #{@t.eyebrow_size}; font-weight: 400; letter-spacing: #{@t.eyebrow_track}; text-transform: uppercase; color: #{@t.text_tertiary}; }
  .panel { padding: 36px 32px 32px; background-color: #{@t.surface}; border: 1px solid #{@t.border}; border-radius: #{@t.radius_lg}; }
  .label { margin: 0 0 12px; font-family: #{@t.mono}; font-size: #{@t.eyebrow_size}; font-weight: 400; letter-spacing: #{@t.eyebrow_track}; line-height: 1.5; text-transform: uppercase; color: #{@t.text_tertiary}; }
  .heading { margin: 0 0 16px; font-family: #{@t.sans}; font-size: #{@t.h3_size}; font-weight: 500; letter-spacing: #{@t.h3_track}; line-height: #{@t.h3_lh}; color: #{@t.text_primary}; }
  .text { margin: 0 0 14px; font-family: #{@t.sans}; font-size: #{@t.body_size}; font-weight: 400; letter-spacing: #{@t.body_track}; line-height: #{@t.body_lh}; color: #{@t.text_secondary}; }
  .action { padding: 10px 0 24px; }
  .button-cell { border-radius: #{@t.radius_sm}; background-color: #{@t.lime}; mso-padding-alt: 12px 22px; }
  .button { display: inline-block; padding: 12px 22px; font-family: #{@t.sans}; font-size: 15px; font-weight: 500; line-height: 1.2; color: #{@t.on_accent}; text-decoration: none; border-radius: #{@t.radius_sm}; }
  .hint { margin: 0 0 4px; font-family: #{@t.sans}; font-size: #{@t.caption_size}; line-height: #{@t.caption_lh}; color: #{@t.text_tertiary}; }
  .link { margin: 0 0 24px; font-family: #{@t.mono}; font-size: #{@t.record_size}; line-height: 1.6; word-break: break-all; }
  .link-anchor { color: #{@t.accent_ink}; text-decoration: underline; }
  .divider { padding: 0 0 20px; }
  .rule { height: 1px; line-height: 1px; font-size: 1px; background-color: #{@t.divider}; }
  .notice { margin: 0 0 8px; font-family: #{@t.sans}; font-size: #{@t.caption_size}; line-height: #{@t.caption_lh}; color: #{@t.text_secondary}; }
  .footer { padding: 20px 12px 0; }
  .footer-line { margin: 0 0 6px; font-family: #{@t.sans}; font-size: #{@t.caption_size}; line-height: #{@t.caption_lh}; color: #{@t.text_tertiary}; }
  .preview { display: none; mso-hide: all; max-height: 0; overflow: hidden; opacity: 0; font-size: 1px; line-height: 1px; color: #{@t.canvas}; }
  @media only screen and (max-width: 600px) {
    .outer { padding: 24px 8px !important; }
    .panel { padding: 28px 20px 24px !important; }
  }
  """

  # premailex reads only <style>, never a <link> it would fetch, and parses with Floki, not with
  # whichever parser is loaded: LazyHTML too in the tests, so they would test another parser.
  @premailex [html_parser: Premailex.HTMLParser.Floki, css_selector: "style"]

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

  @doc "The message's HTML part, every rule of its stylesheet written into the elements it styles."
  @spec html(t()) :: String.t()
  def html(message) do
    html =
      %{message: message, css: @css, t: @t}
      |> layout()
      |> Safe.to_iodata()
      |> IO.iodata_to_binary()

    "<!DOCTYPE html>\n" <> Premailex.to_inline_css(html, @premailex)
  end

  @doc "The message's plain-text part."
  @spec text(t()) :: String.t()
  def text(message), do: render_text(message: message)

  # Tables, `bgcolor` beside `background-color`, and Outlook's own fixed width, since Outlook for
  # Windows lays out with Word's engine and ignores `max-width`.
  defp layout(assigns) do
    ~H"""
    <html lang="en" xmlns="http://www.w3.org/1999/xhtml">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="x-apple-disable-message-reformatting" />
        <meta name="color-scheme" content="light" />
        <meta name="supported-color-schemes" content="light" />
        <title>{@message.subject}</title>
        <%!-- The tokens are the design system's, read when EHOS compiled: no person's words. --%>
        <style>
          <%= Phoenix.HTML.raw(@css) %>
        </style>
      </head>
      <body>
        <div class="preview">{@message.preview}</div>
        <table
          class="canvas"
          role="presentation"
          width="100%"
          cellpadding="0"
          cellspacing="0"
          border="0"
          bgcolor={@t.canvas}
        >
          <tr>
            <td class="outer" align="center">
              <!--[if mso]><table role="presentation" width="560" cellpadding="0" cellspacing="0" border="0"><tr><td><![endif]-->
              <table class="container" role="presentation" cellpadding="0" cellspacing="0" border="0">
                <tr>
                  <%!-- The console's lockup, as text: whether the marks may be in this repository is open (D-42). --%>
                  <td class="wordmark">
                    EHOS&nbsp;&nbsp;<span class="installation">{@message.installation}</span>
                  </td>
                </tr>
                <tr>
                  <td class="panel" bgcolor={@t.surface}>
                    <p class="label">{@message.label}</p>
                    <h1 class="heading">{@message.heading}</h1>
                    <p :for={paragraph <- @message.paragraphs} class="text">{paragraph}</p>
                    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
                      <tr>
                        <td class="action">
                          <table role="presentation" cellpadding="0" cellspacing="0" border="0">
                            <tr>
                              <td class="button-cell" bgcolor={@t.lime}>
                                <a class="button" href={@message.url} target="_blank">
                                  {@message.action}
                                </a>
                              </td>
                            </tr>
                          </table>
                        </td>
                      </tr>
                    </table>
                    <p class="hint">{@message.link_hint}</p>
                    <p class="link">
                      <a class="link-anchor" href={@message.url} target="_blank">{@message.url}</a>
                    </p>
                    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
                      <tr>
                        <td class="divider">
                          <table
                            role="presentation"
                            width="100%"
                            cellpadding="0"
                            cellspacing="0"
                            border="0"
                          >
                            <tr>
                              <td class="rule" bgcolor={@t.divider}>&nbsp;</td>
                            </tr>
                          </table>
                        </td>
                      </tr>
                    </table>
                    <p :for={line <- @message.notice} class="notice">{line}</p>
                  </td>
                </tr>
                <tr>
                  <td class="footer">
                    <p :for={line <- @message.footer} class="footer-line">{line}</p>
                  </td>
                </tr>
              </table>
              <!--[if mso]></td></tr></table><![endif]-->
            </td>
          </tr>
        </table>
      </body>
    </html>
    """
  end
end
