defmodule Ehos.Accounts.PersonNotifier do
  @moduledoc """
  The emails sign-in sends: magic links, confirmation and address changes, as `mix
  phx.gen.auth` generates them (D-24).
  """

  import Swoosh.Email

  require Logger

  alias Ehos.Accounts.Person
  alias Ehos.Mailer

  # Delivers the email using the application mailer.
  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from(Mailer.from())
      |> subject(subject)
      |> text_body(body)

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      # D-36: the pages that send this discard the result, as generated, so a relay that refuses
      # or cannot be reached would otherwise leave no trace. The recipient is not logged.
      {:error, reason} = error ->
        Logger.error("could not send #{inspect(subject)}: #{inspect(reason, limit: 5)}")
        error
    end
  end

  @doc """
  Deliver instructions to update a person email.
  """
  def deliver_update_email_instructions(person, url) do
    deliver(person.email, "Update email instructions", """

    ==============================

    Hi #{person.email},

    You can change your email by visiting the URL below:

    #{url}

    If you didn't request this change, please ignore this.

    ==============================
    """)
  end

  @doc """
  Deliver instructions to log in with a magic link.
  """
  def deliver_login_instructions(person, url) do
    case person do
      %Person{confirmed_at: nil} -> deliver_confirmation_instructions(person, url)
      _ -> deliver_magic_link_instructions(person, url)
    end
  end

  defp deliver_magic_link_instructions(person, url) do
    deliver(person.email, "Log in instructions", """

    ==============================

    Hi #{person.email},

    You can log into your account by visiting the URL below:

    #{url}

    If you didn't request this email, please ignore this.

    ==============================
    """)
  end

  defp deliver_confirmation_instructions(person, url) do
    deliver(person.email, "Confirmation instructions", """

    ==============================

    Hi #{person.email},

    You can confirm your account by visiting the URL below:

    #{url}

    If you didn't create an account with us, please ignore this.

    ==============================
    """)
  end
end
