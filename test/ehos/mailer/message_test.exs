defmodule Ehos.Mailer.MessageTest do
  # D-122: a message is mailed in ehos_design's layout, whose own tests check the layout; what each
  # message says is in Ehos.Accounts.PersonNotifierTest.
  use ExUnit.Case, async: true

  alias Ehos.Accounts.{Person, PersonNotifier}
  alias Ehos.Mailer.Message

  @moduletag evidence: "D-122"

  setup do
    mock_mail()
    :ok
  end

  @url "https://console.example.test/people/log-in/SFMyNTY.abc-def_123?a=1&b=2"

  @message %{
    lang: "en",
    brand: "EHOS",
    context: "office",
    subject: "Your sign-in link for office",
    preview: "It works once, within 15 minutes.",
    label: "Sign-in link",
    heading: "Sign in to office",
    body: [
      {:paragraph, "Someone asked to sign in."},
      {:action,
       %{label: "Sign in", url: @url, hint: "If the button does not work, open this link:"}},
      {:notice, ["This link works once, within 15 minutes. Do not forward it."]}
    ],
    footer: ["Sent by EHOS for office, https://console.example.test."]
  }

  test "an email has the subject, and the layout's HTML and text parts of the same words" do
    email = Message.email("jan@example.com", {"EHOS", "no-reply@example.com"}, @message)

    assert email.subject == @message.subject
    assert email.to == [{"", "jan@example.com"}]
    assert email.from == {"EHOS", "no-reply@example.com"}
    assert email.html_body == EhosDesign.Mail.html(@message)
    assert email.text_body == EhosDesign.Mail.text(@message)
    assert email.html_body =~ ~s(href="#{String.replace(@url, "&", "&amp;")}")
    assert email.text_body =~ "Sign in:\n#{@url}\n"
    assert email.text_body =~ ~r/\AEHOS · office\n/
  end

  # The package holds its layout to this on its own fixtures; here, on EHOS's own messages.
  test "each of EHOS's messages links only to its own link, and fetches nothing when opened" do
    person = %Person{email: "jan@example.com", confirmed_at: DateTime.utc_now()}
    url = "https://console.example.test/people/log-in/SFMyNTY.abc"

    for deliver <- [
          &PersonNotifier.deliver_invitation(&1, url, nil),
          &PersonNotifier.deliver_invitation(&1, url, %Person{
            email: "anna@example.com",
            name: "Anna"
          }),
          &PersonNotifier.deliver_login_instructions(&1, url),
          &PersonNotifier.deliver_update_email_instructions(&1, url)
        ] do
      {:ok, email} = deliver.(person)

      assert ~r/\shref="([^"]*)"/
             |> Regex.scan(email.html_body, capture: :all_but_first)
             |> Enum.uniq() ==
               [[url]]

      refute email.html_body =~
               ~r/<(img|link|script|iframe|object|embed|svg|video|audio|source|picture|meta\s+http-equiv|form)\b|\s(src|srcset|background|poster|action|xlink:href|data)=|url\(|image-set\(|@import/i
    end
  end

  # The installation's sender and name, and a relay that takes each message.
  defp mock_mail do
    Hammox.stub_with(Ehos.Mailer.SettingsMock, Ehos.Mailer.SettingsImpl)
    Hammox.stub_with(Ehos.Mailer.DeliveryMock, Ehos.Mailer.DeliveryImpl)
    Hammox.stub_with(Ehos.Installation.SettingsMock, Ehos.Installation.SettingsImpl)
  end
end
