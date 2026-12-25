defmodule EhosWeb.MailedLinkController do
  @moduledoc """
  Shows the page that a sign-in link, an invitation link or a reset link opens (D-163): it confirms
  the sign-in, or sets the person's password in the same submission, which signs them in. Opening
  the page uses nothing; `EhosWeb.PersonSessionController` uses the link its form posts.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias EhosWeb.{MailedLinks, PersonAuth}

  @doc "`GET /people/log-in/:token`: the page of the link."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"token" => token}) do
    case MailedLinks.find(token) do
      nil ->
        _ = PersonAuth.refused_link(token)
        # #832: to the log-in page that says so, whoever is signed in: never their
        # re-authentication.
        redirect(conn, to: ~p"/people/log-in?link=refused")

      {:sign_in, person} ->
        sign_in_page(conn, token, person)

      link ->
        password_page(conn, token, link, password_form(person(link), %{}, nil), true)
    end
  end

  @doc """
  Answers the form of an invitation or a reset link again, 422, with why its password is refused
  beside each field (D-261). `params` are the fields it posted; the link is still unused. A link
  that ended since the password was refused is refused itself, recorded as `method`.
  """
  @spec refused_password(Plug.Conn.t(), String.t(), map(), String.t()) :: Plug.Conn.t()
  def refused_password(conn, token, params, method) do
    case MailedLinks.find(token) do
      {:invitation, _person, _target} = link ->
        password_refused(conn, token, link, params)

      {:reset, _person} = link ->
        password_refused(conn, token, link, params)

      _gone ->
        _ = PersonAuth.refused_link(token, method)
        conn |> clear_flash() |> redirect(to: ~p"/people/log-in?link=refused")
    end
  end

  defp password_refused(conn, token, link, params) do
    form = password_form(person(link), params, :insert)

    conn
    |> put_status(:unprocessable_entity)
    |> password_page(token, link, form, params["remember_me"] == "true")
  end

  defp person({:invitation, person, _target}), do: person
  defp person({:reset, person}), do: person

  defp password_page(conn, token, link, form, remember_me) do
    person = person(link)

    conn
    |> put_view(html: EhosWeb.MailedLinkHTML)
    |> render(:password,
      password_page: words(link),
      person: person,
      token: token,
      form: form,
      remember_me: remember_me,
      may_skip: may_skip?(link),
      second_factor: Accounts.second_factor?(person),
      passkey: Accounts.passkey?(person),
      signed_in_as: signed_in_as(conn.assigns.current_scope, person)
    )
  end

  # D-163: the first visit of someone a mailed invitation brought in.
  defp words({:invitation, _person, target}),
    do: %{
      heading: "Create your account",
      subtitle: "#{invited(target)} Set a password to create your account.",
      action: ~p"/people/log-in?_action=joined",
      button: "Create account"
    }

  # D-163: a link that resets a forgotten password.
  defp words({:reset, person}),
    do: %{
      heading: "Set a new password",
      subtitle: "Set a new password for #{person.email}. Your old password works until then.",
      action: ~p"/people/log-in?_action=reset",
      button: "Set password"
    }

  defp may_skip?({:invitation, person, _target}), do: Ehos.Authority.console?(person)
  defp may_skip?({:reset, _person}), do: false

  # The application an invitation through an application names; one removed since, or an
  # invitation into the installation, names the installation.
  defp invited({application_id, _environment_id}) do
    case Ehos.Resources.get_application(application_id) do
      %{name: name} -> "You are invited to #{name}."
      nil -> invited(nil)
    end
  end

  defp invited(nil), do: "You are invited to #{Ehos.Installation.display_name()}."

  defp password_form(person, params, action) do
    person
    |> Accounts.change_person_password(params, hash_password: false)
    |> Map.put(:action, action)
    |> Phoenix.Component.to_form(as: "person")
  end

  defp sign_in_page(conn, token, person) do
    conn
    |> put_view(html: EhosWeb.MailedLinkHTML)
    |> render(:sign_in,
      person: person,
      form: Phoenix.Component.to_form(%{"token" => token}, as: "person"),
      second_factor: Accounts.second_factor?(person),
      passkey: Accounts.passkey?(person),
      signed_in_as: signed_in_as(conn.assigns.current_scope, person)
    )
  end

  # The address of whoever is signed in, when the link is another person's.
  defp signed_in_as(scope, person) do
    replaced = EhosWeb.PersonAuth.replaced_person(scope, person)
    replaced && replaced.email
  end
end
