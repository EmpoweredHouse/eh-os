defmodule EhosWeb.PersonLive.Settings do
  @moduledoc """
  Changes the signed-in person's settings: their name, email address, password, the terminals
  they signed in, each of which they may sign out, and their sign-ins from AI assistants, each of
  which they may end. It opens only in sudo mode, a recent log-in.
  """
  use EhosWeb, :live_view

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}

  alias Ehos.Accounts
  alias Ehos.Mailer
  alias Ehos.SignIn.{AssistantSignIns, Client, Terminals}

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- D-131: someone who may not open the console gets their settings bare, with a way back to
    their applications and out, as on their home page. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@console?, do: @current_scope)}
      navigation={@navigation}
      log_in={@console?}
    >
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <div class="text-center">
        <.header>
          Account settings
          <:subtitle>
            Change your name, email address and password, sign out your terminals, and end the sign-ins of your AI assistants.
          </:subtitle>
        </.header>
      </div>

      <.form for={@name_form} id="name_form" phx-submit="update_name">
        <.input field={@name_form[:name]} type="text" label="Name" autocomplete="name" />
        <.button variant="primary" phx-disable-with="Saving..." id="update-name-button">
          Save name
        </.button>
      </.form>

      <div class="divider" />

      <p :if={not @mail_enabled?} id="email_change_needs_mail" class="text-sm">
        You cannot change your email address here. This installation does not send email.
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
          Change email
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
          Save password
        </.button>
      </.form>

      <div class="divider" />

      <%!-- D-89: each `ehosctl login`, until it ends; a lost laptop's is signed out here. --%>
      <.section id="terminals" title="Signed-in terminals">
        <:description>
          Each <code>ehosctl login</code> stays signed in for up to 7 days, or 3 days without use.
          If you change your password, EHOS signs out all your terminals.
        </:description>
        <.table id="terminal-list" rows={@streams.terminals} align="middle">
          <:col :let={{_id, terminal}} label="Signed in, UTC">{at(terminal.signed_in_at)}</:col>
          <:col :let={{_id, terminal}} label="Last used, UTC">{at(terminal.last_used_at)}</:col>
          <:col :let={{_id, terminal}} label="Ends by, UTC">{at(terminal.ends_at)}</:col>
          <:action :let={{_id, terminal}}>
            <.button
              id={"sign-out-#{terminal.id}"}
              phx-click="sign_out_terminal"
              phx-value-id={terminal.id}
              data-confirm="Sign out this terminal? Its commands stop within 10 minutes. You can sign in again with ehosctl login."
            >
              Sign out terminal
            </.button>
          </:action>
          <:empty>
            <span id="no-terminals">
              No terminals. A terminal shows here when you run <code>ehosctl login</code>.
            </span>
          </:empty>
        </.table>
      </.section>

      <div class="divider" />

      <%!-- D-214: each sign-in to EHOS from an AI assistant, until it ends; ended here. --%>
      <.section id="assistant-sign-ins" title="Signed-in AI assistants">
        <:description>
          An AI assistant stays signed in for up to 7 days, or up to 1 day without use.
          Each sign-in reaches one environment.
          If you change your password, EHOS also ends the sign-ins of the MCP Inspector.
        </:description>
        <.table id="assistant-sign-in-list" rows={@streams.assistant_sign_ins} align="middle">
          <:col :let={{_id, sign_in}} label="AI assistant">
            <span id={"assistant-name-#{sign_in.id}"} class="block text-fg">
              {assistant(sign_in.client_id)}
            </span>
            <span class="block font-mono text-xs text-fg-tertiary">{sign_in.client_id}</span>
          </:col>
          <:col :let={{_id, sign_in}} label="Environment">
            <%= if sign_in.environment do %>
              {sign_in.environment}
            <% else %>
              <.badge kind={:error}>removed</.badge>
            <% end %>
          </:col>
          <:col :let={{_id, sign_in}} label="May">
            <span class="whitespace-nowrap">{may(sign_in.scopes)}</span>
          </:col>
          <:col :let={{_id, sign_in}} label="Signed in, UTC">{at(sign_in.signed_in_at)}</:col>
          <:col :let={{_id, sign_in}} label="Last used, UTC">{at(sign_in.last_used_at)}</:col>
          <:col :let={{_id, sign_in}} label="Ends by, UTC">{at(sign_in.ends_at)}</:col>
          <:action :let={{_id, sign_in}}>
            <.button
              id={"end-assistant-sign-in-#{sign_in.id}"}
              phx-click="end_assistant_sign_in"
              phx-value-id={sign_in.id}
              data-confirm="End this sign-in? The AI assistant stops within 10 minutes. You can sign in again from the AI assistant."
            >
              End sign-in
            </.button>
          </:action>
          <:empty>
            <span id="no-assistant-sign-ins">
              No AI assistants. An AI assistant shows here when you sign in to EHOS from it.
            </span>
          </:empty>
        </.table>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_person_email(socket.assigns.current_scope, token) do
        {:ok, _person} ->
          put_flash(socket, :info, "You changed your email address.")

        # The link was good, but someone has taken the address since it was sent.
        {:error, %Ecto.Changeset{}} ->
          message =
            "EHOS did not change your email address. Another person uses that address now."

          put_flash(socket, :error, message)

        {:error, :invalid_link} ->
          put_flash(
            socket,
            :error,
            "EHOS did not change your email address. The link is not valid or has expired. Ask for a new link."
          )
      end

    {:ok, push_navigate(socket, to: ~p"/people/settings")}
  end

  def mount(_params, _session, socket) do
    person = socket.assigns.current_scope.person
    socket = assign(socket, :console?, Ehos.Authority.console?(person))
    email_changeset = Accounts.change_person_email(person, %{}, validate_unique: false)
    password_changeset = Accounts.change_person_password(person, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, person.email)
      |> assign(:name_form, to_form(Accounts.Person.name_changeset(person, %{})))
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:mail_enabled?, Mailer.enabled?())
      |> stream_terminals()
      |> stream_assistant_sign_ins()

    {:ok, socket}
  end

  defp stream_terminals(socket) do
    scope = socket.assigns.current_scope
    stream(socket, :terminals, Terminals.list(scope, scope.person.id), reset: true)
  end

  defp stream_assistant_sign_ins(socket) do
    scope = socket.assigns.current_scope

    stream(socket, :assistant_sign_ins, AssistantSignIns.list(scope, scope.person.id),
      reset: true
    )
  end

  # The name a person knows the assistant by: the MCP Inspector, or the host of the address that
  # names a listed client, whose whole address shows under it.
  defp assistant(client_id) do
    cond do
      client_id == Client.inspector_id() -> "MCP Inspector"
      URI.parse(client_id).host in [nil, ""] -> client_id
      true -> URI.parse(client_id).host
    end
  end

  defp may(scopes) do
    if "ehos.mcp.write" in scopes, do: "read and change", else: "read"
  end

  # In UTC, as the column's head says, on one line.
  defp at(%DateTime{} = at) do
    assigns = %{at: Calendar.strftime(at, "%Y-%m-%d %H:%M")}
    ~H|<span class="whitespace-nowrap">{@at}</span>|
  end

  @doc """
  What the settings say of a terminal's sign-out refused, which EHOS's API says too
  (`EhosWeb.MeController`, #375).
  """
  @spec terminal_refusal(:forbidden | :not_found) :: String.t()
  def terminal_refusal(:not_found), do: "That terminal is signed out already."
  def terminal_refusal(:forbidden), do: "Sign in to sign a terminal out."

  @doc """
  What the settings say of an assistant's sign-in that could not be ended, which EHOS's API says
  too (`EhosWeb.MeController`).
  """
  @spec assistant_refusal(:forbidden | :not_found) :: String.t()
  def assistant_refusal(:not_found), do: "That sign-in has ended already."
  def assistant_refusal(:forbidden), do: "Sign in to end an AI assistant's sign-in."

  @impl true
  def handle_event("sign_out_terminal", %{"id" => id}, socket) when is_binary(id) do
    scope = socket.assigns.current_scope

    case Terminals.revoke(scope, scope.person.id, id) do
      :ok ->
        {:noreply,
         socket |> stream_terminals() |> put_flash(:info, "You signed out the terminal.")}

      {:error, :not_found} ->
        {:noreply,
         socket |> stream_terminals() |> put_flash(:error, terminal_refusal(:not_found))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, terminal_refusal(:forbidden))}
    end
  end

  def handle_event("sign_out_terminal", _params, socket), do: {:noreply, socket}

  def handle_event("end_assistant_sign_in", %{"id" => id}, socket) when is_binary(id) do
    scope = socket.assigns.current_scope

    case AssistantSignIns.revoke(scope, scope.person.id, id) do
      :ok ->
        {:noreply,
         socket
         |> stream_assistant_sign_ins()
         |> put_flash(:info, "You ended the AI assistant's sign-in.")}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> stream_assistant_sign_ins()
         |> put_flash(:error, assistant_refusal(:not_found))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, assistant_refusal(:forbidden))}
    end
  end

  def handle_event("end_assistant_sign_in", _params, socket), do: {:noreply, socket}

  def handle_event("validate_email", params, socket) do
    %{"person" => person_params} = params

    email_form =
      socket.assigns.current_scope.person
      |> Accounts.change_person_email(person_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  # D-80: a person names themselves. D-39: only a string reaches the decision.
  def handle_event("update_name", params, socket) do
    name =
      case params do
        %{"person" => %{"name" => name}} when is_binary(name) -> name
        _malformed -> %{}
      end

    scope = socket.assigns.current_scope

    case Accounts.rename_person(scope, scope.person, name) do
      {:ok, person} ->
        {:noreply,
         socket
         |> assign(:name_form, to_form(Accounts.Person.name_changeset(person, %{})))
         |> put_flash(:info, "You saved your name.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :name_form, to_form(changeset, action: :update))}

      {:error, reason} when reason in [:forbidden, :disabled] ->
        {:noreply, put_flash(socket, :error, "Sign in to change your name.")}
    end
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
    do: "You cannot change your email address here. This installation does not send email."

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
        info = "EHOS sent a link to the new address. Open the link to confirm the change."
        {:noreply, socket |> put_flash(:info, info)}

      {:error, :not_mailed} ->
        {:noreply, put_flash(socket, :error, "EHOS could not send the link. Try again later.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end
end
