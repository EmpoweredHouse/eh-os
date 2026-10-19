defmodule Ehos.Mailer.MessageTest do
  # D-122: the layout every message is rendered in. What each message says is in
  # Ehos.Accounts.PersonNotifierTest.
  use ExUnit.Case, async: true

  alias Ehos.Mailer.{Message, Theme}

  @moduletag evidence: "D-122"

  @url "https://console.example.test/people/log-in/SFMyNTY.abc-def_123?a=1&b=2"

  defp message(overrides \\ %{}) do
    Map.merge(
      %{
        installation: "taxvision",
        subject: "Your sign-in link for taxvision",
        preview: "It works once, within 15 minutes.",
        label: "Sign-in link",
        heading: "Sign in to taxvision",
        paragraphs: ["Someone asked to sign in.", "If it was you, use the button below."],
        action: "Sign in",
        url: @url,
        link_hint: "If the button does not work, open this link:",
        notice: ["This link works once, within 15 minutes. Do not forward it."],
        footer: ["Sent by EHOS for taxvision, https://console.example.test."]
      },
      overrides
    )
  end

  # The values of every `attr="…"` in `html`.
  defp attribute(html, name) do
    ~r/\s#{name}="([^"]*)"/
    |> Regex.scan(html, capture: :all_but_first)
    |> List.flatten()
  end

  test "an email has the subject, an HTML part and a text part, each with every line and the link" do
    message = message()
    email = Message.email("jan@example.com", {"EHOS", "no-reply@example.com"}, message)

    assert email.subject == message.subject
    assert email.to == [{"", "jan@example.com"}]
    assert email.from == {"EHOS", "no-reply@example.com"}

    escaped_url = String.replace(@url, "&", "&amp;")
    assert email.html_body =~ ~s(href="#{escaped_url}")
    assert email.text_body =~ "\n#{@url}\n"

    lines =
      [message.installation, message.heading, message.action] ++
        message.paragraphs ++ message.notice ++ message.footer

    for line <- lines do
      assert email.text_body =~ line
      assert email.html_body =~ Phoenix.HTML.html_escape(line) |> Phoenix.HTML.safe_to_string()
    end

    # Under a button the HTML offers the link written out; the text part has only the link.
    assert email.html_body =~ message.link_hint
    refute email.text_body =~ message.link_hint
  end

  test "the HTML links nowhere but the message's link, and fetches nothing when it is opened" do
    html = Message.html(message())

    assert attribute(html, "href") |> Enum.uniq() == [String.replace(@url, "&", "&amp;")]
    assert attribute(html, "src") == []
    refute html =~ ~r/<(img|link|script|iframe|object)\b/i
    refute html =~ ~r/url\(/i
    refute html =~ ~r/@import/i
  end

  test "the HTML is styled with the light theme's tokens, inline, and no custom property" do
    html = Message.html(message())
    tokens = Theme.tokens()

    for key <- [
          :canvas,
          :surface,
          :border,
          :divider,
          :text_primary,
          :text_secondary,
          :lime,
          :on_accent
        ] do
      assert html =~ tokens[key], "the HTML does not use #{key}, #{tokens[key]}"
    end

    refute html =~ "var(--"
    assert html =~ ~s(lang="en")
  end

  test "a value with markup in it is shown as text, in every part" do
    html =
      Message.html(
        message(%{
          installation: ~s(<b>"x"</b>),
          paragraphs: ["<script>alert(1)</script> invited you."],
          url: ~s(https://example.test/"><img src=x>)
        })
      )

    refute html =~ "<script"
    refute html =~ "<b>"
    refute html =~ "<img"
    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt; invited you."
    assert html =~ "&lt;b&gt;&quot;x&quot;&lt;/b&gt;"
  end

  test "the stylesheet is written into each element, and the narrow screen's rules stay in the head" do
    html = Message.html(message())
    tokens = Theme.tokens()
    [button] = Regex.run(~r/<a[^>]*class="button"[^>]*>/, html)

    assert button =~ ~s(style=")

    assert html =~
             ~r/<td[^>]*class="button-cell"[^>]*bgcolor="#{tokens.lime}"[^>]*style="[^"]*background-color: #{tokens.lime}/

    assert button =~ "color: #{tokens.on_accent}"
    assert html =~ ~r/<td[^>]*class="panel"[^>]*style="[^"]*border: 1px solid #{tokens.border}/
    assert html =~ ~r/<style[^>]*>.*@media only screen and \(max-width: 600px\)/s
    assert html =~ ~r/^<!DOCTYPE html>/

    # A collapsed border is drawn square around the panel's rounded background.
    assert html =~ ~r/<table[^>]*class="container"[^>]*style="[^"]*border-collapse: separate/
  end

  # premailex keeps a comment only when it starts exactly so; without them Outlook for Windows,
  # which ignores max-width, stretches the panel across the window.
  test "Outlook's fixed width survives premailex" do
    html = Message.html(message())

    assert html =~ ~s(<!--[if mso]><table role="presentation" width="560")
    assert html =~ "<!--[if mso]></td></tr></table><![endif]-->"
    assert html =~ ~r/<div[^>]*class="preview"[^>]*style="[^"]*mso-hide: all/
  end
end
