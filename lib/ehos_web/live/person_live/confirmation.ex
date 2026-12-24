defmodule EhosWeb.PersonLive.Confirmation do
  @moduledoc """
  Shows the page a sign-in link, an invitation link or a reset link opens: it confirms the log-in,
  or sets the person's password in the same submission, which signs them in (D-163).
  """
  use EhosWeb, :live_view

  alias Ehos.Accounts

  @impl true
  def render(%{password_page: %{}} = assigns) do
    ~H"""
    <%!-- D-163: the page of an invitation link or a reset link, bare: the person sets a password
    in one submission, which signs them in, and opening the page uses nothing. --%>
    <Layouts.app flash={@flash} log_in={false}>
      <div class="mx-auto max-w-sm">
        <.header>
          {@password_page.heading}
          <:subtitle>{@password_page.subtitle}</:subtitle>
        </.header>

        <.notice :if={@signed_in_as} id="signs-out" class="mb-4 flex gap-3">
          <.icon name="hero-arrows-right-left" class="size-5 shrink-0 text-fg-tertiary" />
          <p>
            You are signed in as {@signed_in_as}. If you continue as {@person.email}, EHOS signs {@signed_in_as} out of EHOS and of all applications on this browser that use EHOS to
            sign in.
          </p>
        </.notice>

        <.form
          for={@form}
          id="invitation_form"
          method="post"
          phx-change="validate"
          phx-submit="join"
          action={@password_page.action}
          phx-trigger-action={@trigger_submit}
        >
          <input type="hidden" name="person[token]" value={@token} />
          <.input
            name="person[email]"
            id="invitation_email"
            type="email"
            label="Email address"
            value={@person.email}
            readonly
            autocomplete="username"
          />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="new-password"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password_confirmation]}
            type="password"
            label="Enter the password again"
            autocomplete="new-password"
            required
          />
          <%!-- D-257: a person who has a second factor gives it with the link, which is used only
          once the code is accepted. --%>
          <.second_factor_code :if={@second_factor} id="invitation_code" passkey={@passkey} />
          <.input
            name="person[remember_me]"
            id="invitation_remember_me"
            type="checkbox"
            label="Stay signed in on this device"
            checked={@remember_me}
          />
          <.button phx-disable-with="Saving..." class="btn btn-primary w-full">
            {@password_page.button}
          </.button>
        </.form>

        <%!-- D-163: a form of its own, never a link a mail scanner could follow. Only for someone who
        may open the console: a person brought in through an application sets a password. --%>
        <.form
          :if={@may_skip && !@second_factor}
          for={@skip_form}
          id="without_password_form"
          action={~p"/people/log-in?_action=joined_without_password"}
          class="mt-2"
        >
          <input type="hidden" name={@skip_form[:token].name} value={@skip_form[:token].value} />
          <%!-- The choice the person made beside the password, kept for this form too. --%>
          <input
            type="hidden"
            name={@skip_form[:remember_me].name}
            value={to_string(@remember_me)}
          />
          <.button class="btn btn-secondary w-full">
            Continue without a password
          </.button>
        </.form>

        <p class="mt-8 rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] text-fg-secondary">
          Next time, sign in with your email address and this password.
        </p>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <%!-- #832: the page a visitor gets, as the log-in page is: the link may be someone else's than
    whoever the browser is signed in as. --%>
    <Layouts.app flash={@flash} log_in={false}>
      <div class="mx-auto max-w-sm">
        <div class="text-center">
          <.header>Welcome, {@person.email}</.header>
        </div>

        <%!-- #832: logging in with someone else's link ends the session it replaces, with what that
        signed in to through EHOS (D-64), as a log-out does; nothing is spent until the click. --%>
        <.notice :if={@signed_in_as} id="signs-out" class="mb-4 flex gap-3">
          <.icon name="hero-arrows-right-left" class="size-5 shrink-0 text-fg-tertiary" />
          <p>
            You are signed in as {@signed_in_as}. If you sign in as {@person.email}, EHOS signs {@signed_in_as} out of EHOS and of all applications on this browser that use EHOS to
            sign in.
          </p>
        </.notice>

        <.form
          :if={!@person.confirmed_at}
          for={@form}
          id="confirmation_form"
          phx-mounted={JS.focus_first()}
          phx-submit="submit"
          action={~p"/people/log-in?_action=confirmed"}
          phx-trigger-action={@trigger_submit}
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <.button
            name={@form[:remember_me].name}
            value="true"
            phx-disable-with="Confirming..."
            class="btn btn-primary w-full"
          >
            Confirm and stay signed in
          </.button>
          <.button phx-disable-with="Confirming..." class="btn btn-secondary w-full mt-2">
            Confirm and sign in only this time
          </.button>
        </.form>

        <.form
          :if={@person.confirmed_at}
          for={@form}
          id="login_form"
          phx-submit="submit"
          phx-mounted={JS.focus_first()}
          action={~p"/people/log-in"}
          phx-trigger-action={@trigger_submit}
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <%!-- D-257: a person who has a second factor gives it with the link, which is used only
          once the code is accepted. --%>
          <.second_factor_code :if={@second_factor} id="login_code" passkey={@passkey} />
          <%= if @current_scope && !@signed_in_as do %>
            <.button phx-disable-with="Signing in..." class="btn btn-primary w-full">
              Sign in
            </.button>
          <% else %>
            <.button
              name={@form[:remember_me].name}
              value="true"
              phx-disable-with="Signing in..."
              class="btn btn-primary w-full"
            >
              Sign in and stay signed in on this device
            </.button>
            <.button phx-disable-with="Signing in..." class="btn btn-secondary w-full mt-2">
              Sign in only this time
            </.button>
          <% end %>
        </.form>

        <p
          :if={!@person.confirmed_at}
          class="mt-8 rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] text-fg-secondary"
        >
          To sign in with a password, set a password in your account settings.
        </p>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :passkey, :boolean, required: true

  # The code from an app, or a recovery code: Ehos.Accounts tells them apart. The page renders the
  # form again on each change and submission, which would empty a field it does not hold, so the
  # field is left to the browser. D-257: a passkey stands for the code, which it then does not
  # require, and posts the form with the link.
  defp second_factor_code(assigns) do
    ~H"""
    <div :if={@passkey} class="mb-4">
      <p class="mb-2 text-sm text-fg-secondary">
        Your account has a second factor. Use your passkey, or enter a code.
      </p>
      <EhosWeb.Passkeys.passkey_button id={"#{@id}-passkey"}>
        Use your passkey
      </EhosWeb.Passkeys.passkey_button>
    </div>
    <div id={"#{@id}-field"} phx-update="ignore">
      <.input
        name="person[code]"
        id={@id}
        type="text"
        label="Code from your app"
        value=""
        autocomplete="one-time-code"
        spellcheck="false"
        required
        data-passkey-optional
      />
      <p class="-mt-1 mb-4 text-sm text-fg-secondary">
        <%= if @passkey do %>
          Or enter the 6-digit code that your app shows, or one of your recovery codes.
        <% else %>
          Your account has a second factor. Enter the 6-digit code that your app shows, or one of
          your recovery codes.
        <% end %>
      </p>
    </div>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    case Accounts.get_invitation(token) do
      {person, target} -> {:ok, invitation(socket, token, person, target)}
      nil -> mount_reset(token, socket)
    end
  end

  # D-163: the first visit of someone a mailed invitation brought in.
  defp invitation(socket, token, person, target) do
    page = %{
      heading: "Create your account",
      subtitle: "#{invited(target)} Set a password to create your account.",
      action: ~p"/people/log-in?_action=joined",
      button: "Create account"
    }

    password_page(socket, page, token, person, Ehos.Authority.console?(person))
  end

  # D-163: a link that resets a forgotten password.
  defp mount_reset(token, socket) do
    case Accounts.get_password_reset(token) do
      %Ehos.Accounts.Person{} = person ->
        page = %{
          heading: "Set a new password",
          subtitle: "Set a new password for #{person.email}. Your old password works until then.",
          action: ~p"/people/log-in?_action=reset",
          button: "Set password"
        }

        {:ok, password_page(socket, page, token, person, false)}

      nil ->
        mount_sign_in(token, socket)
    end
  end

  defp password_page(socket, page, token, person, may_skip) do
    assign(socket,
      password_page: page,
      person: person,
      token: token,
      form: password_form(person, %{}, nil),
      remember_me: true,
      may_skip: may_skip,
      second_factor: Accounts.second_factor?(person),
      passkey: Accounts.passkey?(person),
      skip_form: to_form(%{"token" => token}, as: "person"),
      trigger_submit: false,
      signed_in_as: signed_in_as(socket.assigns.current_scope, person)
    )
  end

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
    |> to_form(as: "person")
  end

  defp mount_sign_in(token, socket) do
    if person = Accounts.get_person_by_magic_link_token(token) do
      form = to_form(%{"token" => token}, as: "person")

      {:ok,
       assign(socket,
         person: person,
         form: form,
         second_factor: Accounts.second_factor?(person),
         passkey: Accounts.passkey?(person),
         trigger_submit: false,
         signed_in_as: signed_in_as(socket.assigns.current_scope, person)
       ), temporary_assigns: [form: nil]}
    else
      # A refused link redirects from the first mount, so it is recorded once.
      _ = EhosWeb.PersonAuth.refused_link(token)

      # #832: to the log-in page that says so, whoever is signed in: never their re-authentication.
      {:ok, push_navigate(socket, to: ~p"/people/log-in?link=refused")}
    end
  end

  # The address of whoever is signed in, when the link is another person's.
  defp signed_in_as(scope, person) do
    replaced = EhosWeb.PersonAuth.replaced_person(scope, person)
    replaced && replaced.email
  end

  @impl true
  def handle_event("validate", %{"person" => params}, socket) do
    {:noreply,
     assign(socket,
       form: password_form(socket.assigns.person, params, :validate),
       remember_me: params["remember_me"] == "true"
     )}
  end

  # Posted only once the password is accepted here: the controller checks it again.
  def handle_event("join", %{"person" => params}, socket) do
    form = password_form(socket.assigns.person, params, :insert)

    {:noreply,
     assign(socket,
       form: form,
       remember_me: params["remember_me"] == "true",
       trigger_submit: form.source.valid?
     )}
  end

  def handle_event("passkey_options", _params, socket),
    do:
      {:reply,
       %{
         options:
           Accounts.passkey_options(socket.assigns.person, EhosWeb.Passkeys.relying_party())
       }, socket}

  def handle_event("passkey_failed", %{"name" => name}, socket),
    do: {:noreply, put_flash(socket, :error, EhosWeb.Passkeys.failed(name))}

  def handle_event("submit", %{"person" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: "person"), trigger_submit: true)}
  end
end
