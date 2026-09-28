defmodule EhosWeb.PersonLive.Settings do
  use EhosWeb, :live_view

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}

  alias Ehos.Accounts
  alias Ehos.Mailer

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <div class="text-center">
        <.header>
          Account Settings
          <:subtitle>Manage your account email address and password settings</:subtitle>
        </.header>
      </div>

      <p :if={not @mail_enabled?} id="email_change_needs_mail" class="text-sm">
        This installation does not send email, so the address cannot be changed here.
      </p>

      <.form for={@email_form} id="email_form" phx-submit="update_email" phx-change="validate_email">
        <.input
          field={@email_form[:email]}
          type="email"
          label="Email"
          autocomplete="username"
          spellcheck="false"
          required
        />
        <.button variant="primary" phx-disable-with="Changing..." disabled={not @mail_enabled?}>
          Change Email
        </.button>
      </.form>

      <div class="divider" />

      <.form
        for={@password_form}
        id="password_form"
        action={~p"/people/update-password"}
        method="post"
        phx-change="validate_password"
        phx-submit="update_password"
        phx-trigger-action={@trigger_submit}
      >
        <input
          name={@password_form[:email].name}
          type="hidden"
          id="hidden_person_email"
          spellcheck="false"
          value={@current_email}
        />
        <.input
          field={@password_form[:password]}
          type="password"
          label="New password"
          autocomplete="new-password"
          spellcheck="false"
          required
        />
        <.input
          field={@password_form[:password_confirmation]}
          type="password"
          label="Confirm new password"
          autocomplete="new-password"
          spellcheck="false"
        />
        <.button variant="primary" phx-disable-with="Saving...">
          Save Password
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_person_email(socket.assigns.current_scope, token) do
        {:ok, _person} ->
          put_flash(socket, :info, "Email changed successfully.")

        # The link was good, but someone has taken the address since it was sent.
        {:error, %Ecto.Changeset{}} ->
          message = "That address is someone else's now, so the email was not changed."
          put_flash(socket, :error, message)

        {:error, :invalid_link} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/people/settings")}
  end

  def mount(_params, _session, socket) do
    person = socket.assigns.current_scope.person
    email_changeset = Accounts.change_person_email(person, %{}, validate_unique: false)
    password_changeset = Accounts.change_person_password(person, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, person.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:mail_enabled?, Mailer.enabled?())

    {:ok, socket}
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"person" => person_params} = params

    email_form =
      socket.assigns.current_scope.person
      |> Accounts.change_person_email(person_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  # D-36: an email change is confirmed by mail, so without mail it cannot be made.
  def handle_event("update_email", params, socket) do
    if Mailer.enabled?(),
      do: update_email(params, socket),
      else: {:noreply, put_flash(socket, :error, no_mail_message())}
  end

  def handle_event("validate_password", params, socket) do
    %{"person" => person_params} = params

    password_form =
      socket.assigns.current_scope.person
      |> Accounts.change_person_password(person_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"person" => person_params} = params
    person = socket.assigns.current_scope.person
    true = Accounts.sudo_mode?(person)

    case Accounts.change_person_password(person, person_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  defp no_mail_message,
    do: "This installation does not send email, so the address cannot be changed here."

  defp update_email(params, socket) do
    %{"person" => person_params} = params
    scope = socket.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)

    case Accounts.request_email_change(
           scope,
           person_params,
           &url(~p"/people/settings/confirm-email/#{&1}")
         ) do
      {:ok, _person} ->
        info = "A link to confirm your email change has been sent to the new address."
        {:noreply, socket |> put_flash(:info, info)}

      {:error, :not_mailed} ->
        {:noreply, put_flash(socket, :error, "The link could not be sent. Try again later.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end
end
