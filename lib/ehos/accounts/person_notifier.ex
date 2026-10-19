defmodule Ehos.Accounts.PersonNotifier do
  @moduledoc """
  The emails sign-in sends (D-24): an invitation, a sign-in link, and a link that confirms a new
  address. Each is rendered in `Ehos.Mailer.Message`'s layout, as HTML and as plain text (D-122).

  The words of each message are in one function here, as whole sentences, so that a translation
  can take them over: which language a message is in is open on #663.
  """

  require Logger

  alias Ehos.Accounts.Person
  alias Ehos.Mailer
  alias Ehos.Mailer.Message

  # The lifetimes `Ehos.Accounts.PersonToken` gives the links, as the messages state them.
  @login_link_minutes 15
  @change_link_days 7

  defp deliver(recipient, message) do
    email = Message.email(recipient, Mailer.from(), message)

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      # D-36: the pages that send this discard the result, as generated, so a relay that refuses
      # or cannot be reached would otherwise leave no trace. The recipient is not logged.
      {:error, reason} = error ->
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
    installation = installation()

    invited =
      case inviter do
        %Person{} -> "#{who(inviter)} invited you to #{installation}, an installation of EHOS."
        nil -> "You are invited to #{installation}, an installation of EHOS."
      end

    %{
      installation: installation,
      subject: "Your invitation to #{installation}",
      preview: "Accept it within #{@login_link_minutes} minutes, with the link inside.",
      label: "Invitation",
      heading: "You are invited to #{installation}",
      paragraphs: [
        invited,
        "The button below confirms your address, #{person.email}, and signs you in."
      ],
      action: "Accept and sign in",
      url: url,
      link_hint: "If the button does not work, open this link:",
      notice: [
        login_link_notice(),
        "If it has expired, ask for a new one on the sign-in page: #{log_in_url()}",
        "If you did not expect this invitation, ignore this message."
      ],
      footer: footer(installation)
    }
  end

  @spec sign_in(Person.t(), String.t()) :: Message.t()
  defp sign_in(person, url) do
    installation = installation()

    %{
      installation: installation,
      subject: "Your sign-in link for #{installation}",
      preview: "It works once, within #{@login_link_minutes} minutes.",
      label: "Sign-in link",
      heading: "Sign in to #{installation}",
      paragraphs: [
        "Someone asked to sign in to #{installation} as #{person.email}. If it was you, use the button below."
      ],
      action: "Sign in",
      url: url,
      link_hint: "If the button does not work, open this link:",
      notice: [
        login_link_notice(),
        "If you did not ask for it, ignore this message: nobody can sign in without the link."
      ],
      footer: footer(installation)
    }
  end

  @spec address_change(Person.t(), String.t()) :: Message.t()
  defp address_change(person, url) do
    installation = installation()

    %{
      installation: installation,
      subject: "Confirm your new address for #{installation}",
      preview: "Your address changes once you confirm it.",
      label: "Address change",
      heading: "Confirm your new address",
      paragraphs: [
        "You asked to sign in to #{installation} as #{person.email} from now on.",
        "Your address changes once you confirm it with the button below, signed in to #{installation}."
      ],
      action: "Confirm my new address",
      url: url,
      link_hint: "If the button does not work, open this link:",
      notice: [
        "This link works once, within #{@change_link_days} days. Do not forward it.",
        "If you did not ask for this change, ignore this message: your address stays as it is."
      ],
      footer: footer(installation)
    }
  end

  defp login_link_notice do
    "This link works once, within #{@login_link_minutes} minutes. Do not forward it: " <>
      "whoever opens it signs in as you."
  end

  defp footer(installation) do
    ["Sent by EHOS for #{installation}, #{console()}."]
  end

  defp who(%Person{name: name, email: email}) when is_binary(name) and name != "",
    do: "#{name} (#{email})"

  defp who(%Person{email: email}), do: email

  # The name the installer gave the installation, or its console's host when it was given none.
  defp installation do
    case Ehos.Installation.description() do
      %{name: name} when is_binary(name) -> name
      %{console: console} -> URI.parse(console).host
    end
  end

  defp console, do: Ehos.Installation.description().console

  defp log_in_url, do: console() <> "/people/log-in"
end
