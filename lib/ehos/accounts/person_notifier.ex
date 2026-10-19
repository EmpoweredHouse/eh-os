defmodule Ehos.Accounts.PersonNotifier do
  @moduledoc """
  The emails sign-in sends (D-24): an invitation, a sign-in link, and a link that confirms a new
  address. Each is rendered in `Ehos.Mailer.Message`'s layout, as HTML and as plain text (D-122).

  The words of each message are in one function here, as whole sentences that read the same
  under a button and in plain text, so that a translation can take them over: which language a
  message is in is open on #663.
  """

  require Logger

  alias Ehos.Accounts.{Person, PersonToken}
  alias Ehos.Mailer
  alias Ehos.Mailer.Message

  # The console's page that sends a new sign-in link; a test holds it to the router.
  @log_in_path "/people/log-in"

  defp deliver(recipient, message) do
    with {:ok, email} <- render(recipient, message),
         {:ok, _metadata} <- send_email(email, message) do
      {:ok, email}
    end
  end

  # D-36: the pages that send this discard the result, as generated, so a message that cannot be
  # rendered, or a relay that refuses or cannot be reached, would otherwise leave no trace. The
  # recipient is not logged.
  defp render(recipient, message) do
    with {:error, reason} = error <- Message.email(recipient, Mailer.from(), message) do
      Logger.error("could not render #{inspect(message.subject)}: #{inspect(reason, limit: 5)}")
      error
    end
  end

  defp send_email(email, message) do
    with {:error, reason} = error <- Mailer.deliver(email) do
      Logger.error("could not send #{inspect(message.subject)}: #{inspect(reason, limit: 5)}")
      error
    end
  end

  @doc """
  Mails `person` an invitation whose link, `url`, signs them in for the first time. It names
  `inviter`, the person who invited them, when there is one.
  """
  @spec deliver_invitation(Person.t(), String.t(), Person.t() | nil) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_invitation(%Person{} = person, url, inviter) do
    deliver(person.email, invitation(person, url, inviter))
  end

  @doc """
  Mails `person` a link, `url`, that signs them in: an invitation, naming nobody, while they have
  never signed in, and a sign-in link after.
  """
  @spec deliver_login_instructions(Person.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_login_instructions(%Person{} = person, url) do
    case person do
      %Person{confirmed_at: nil} -> deliver_invitation(person, url, nil)
      _ -> deliver(person.email, sign_in(person, url))
    end
  end

  @doc """
  Mails `person`, who holds the address they asked for, the link `url` that makes it theirs.
  """
  @spec deliver_update_email_instructions(Person.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_update_email_instructions(%Person{} = person, url) do
    deliver(person.email, address_change(person, url))
  end

  @spec invitation(Person.t(), String.t(), Person.t() | nil) :: Message.t()
  defp invitation(person, url, inviter) do
    {%{installation: installation} = base, console} = base(url)
    minutes = PersonToken.magic_link_validity_in_minutes()

    invited =
      case inviter do
        %Person{} -> "#{who(inviter)} invited you to #{installation}, an installation of EHOS."
        nil -> "You are invited to #{installation}, an installation of EHOS."
      end

    Map.merge(base, %{
      subject: "Your invitation to #{installation}",
      preview: "Accept it within #{minutes} minutes, with the link inside.",
      label: "Invitation",
      heading: "You are invited to #{installation}",
      paragraphs: [
        invited,
        "Open the link below to confirm your address, #{person.email}, and sign in."
      ],
      action: "Accept and sign in",
      notice: [
        login_link_notice(minutes),
        "If it has expired, ask for a new one on the sign-in page: #{console}#{@log_in_path}",
        "If you did not expect this invitation, ignore this message."
      ]
    })
  end

  @spec sign_in(Person.t(), String.t()) :: Message.t()
  defp sign_in(person, url) do
    {%{installation: installation} = base, _console} = base(url)
    minutes = PersonToken.magic_link_validity_in_minutes()

    Map.merge(base, %{
      subject: "Your sign-in link for #{installation}",
      preview: "It works once, within #{minutes} minutes.",
      label: "Sign-in link",
      heading: "Sign in to #{installation}",
      paragraphs: [
        "Someone asked to sign in to #{installation} as #{person.email}. If it was you, open the link below."
      ],
      action: "Sign in",
      notice: [
        login_link_notice(minutes),
        "If you did not ask for it, ignore this message: nobody can sign in without the link."
      ]
    })
  end

  # Sent to the address asked for, which may be a stranger's when it was mistyped.
  @spec address_change(Person.t(), String.t()) :: Message.t()
  defp address_change(person, url) do
    {%{installation: installation} = base, _console} = base(url)
    days = PersonToken.change_email_validity_in_days()

    Map.merge(base, %{
      subject: "Confirm your new address for #{installation}",
      preview: "Nothing changes until it is confirmed.",
      label: "Address change",
      heading: "Confirm your new address",
      paragraphs: [
        "Someone who signs in to #{installation} asked to sign in as #{person.email} from now on.",
        "If it was you, open the link below while signed in to #{installation}. Nothing changes until you do."
      ],
      action: "Confirm my new address",
      notice: [
        "This link works once, within #{days} days. Do not forward it.",
        "If you did not ask for this change, ignore this message: no account changes."
      ]
    })
  end

  # What every message has: the installation, the link, and who sent it; and the console's address.
  defp base(url) do
    %{name: name, console: console} = Ehos.Installation.description()
    # The name the installer gave the installation, or its console's host when it was given none.
    installation = if is_binary(name), do: name, else: URI.parse(console).host

    {%{
       installation: installation,
       url: url,
       link_hint: "If the button does not work, open this link:",
       footer: ["Sent by EHOS for #{installation}, #{console}."]
     }, console}
  end

  defp login_link_notice(minutes) do
    "This link works once, within #{minutes} minutes. Do not forward it: " <>
      "whoever opens it signs in as you."
  end

  defp who(%Person{name: name, email: email}) when is_binary(name) and name != "",
    do: "#{name} (#{email})"

  defp who(%Person{email: email}), do: email
end
