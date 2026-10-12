defmodule EhosWeb.PersonLive.Login do
  use EhosWeb, :live_view

  alias Ehos.Accounts
  alias Ehos.Mailer
  alias Ehos.SignIn.Client
  alias EhosWeb.SignInController

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- Someone signing in to an application gets the page a visitor does: they came to use that
    application, not the console, and may not be anyone the console's navigation is for. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@application, do: nil, else: @current_scope)}
      navigation={if(@application, do: [], else: @navigation)}
    >
      <div class="mx-auto max-w-sm space-y-4">
        <div class="text-center">
          <.header>
            <p>Log in</p>
            <:subtitle>
              <%!-- D-35: people join by invitation, so there is no sign-up link. --%>
              <%= cond do %>
                <% @application && @current_scope && @why == "again" -> %>
                  <%!-- D-66: a sign-in past its limit, or older than the application asks. --%>
                  <span id="sign-in-again">
                    Your sign-in is too old to continue to {@application}. Sign in again to continue.
                  </span>
                <% @application && @current_scope -> %>
                  <span id="sign-in-asked">
                    Sign in again to continue to {@application}.
                  </span>
                <% @application -> %>
                  <span id="sign-in-to-application">
                    Sign in to continue to {@application}. EHOS accounts are created by invitation.
                  </span>
                <% @current_scope -> %>
                  <span id="reauthenticate">
                    You need to reauthenticate to perform sensitive actions on your account.
                  </span>
                <% true -> %>
                  EHOS accounts are created by invitation.
              <% end %>
            </:subtitle>
          </.header>
        </div>

        <%!-- D-89: the log-in page is the terminal's consent; it says which terminal asks, and
        that only the password signs it in. #410: whenever the terminal asks someone already
        signed in, after a sign-in link or with the console open, it says that being signed in
        does not count, and lets them end the terminal's sign-in and go to the console instead:
        left in the session, it would take every later log-in back to the terminal's request. --%>
        <.notice :if={@terminal_port} id="terminal-sign-in" class="flex gap-3">
          <.icon name="hero-command-line" class="size-5 shrink-0 text-fg-tertiary" />
          <div>
            <p>
              A terminal on this computer, listening on port {@terminal_port}, asks to sign in as you
              with <code>ehosctl</code>. If you did not just run <code>ehosctl login</code>, close this page.
            </p>
            <p :if={!@current_scope}>
              Only your password signs the terminal in; a link by email does not.
            </p>
            <p :if={@current_scope} id="terminal-needs-password">
              You are signed in, but the terminal needs your password typed here: a sign-in link,
              or a sign-in made before it asked, does not count for it.
            </p>
            <p :if={@current_scope}>
              Not signing a terminal in? <.link
                id="cancel-terminal-sign-in"
                href={~p"/people/log-in/sign-in"}
                method="delete"
                class="underline"
              >
                Cancel it and go to the console
              </.link>.
            </p>
          </div>
        </.notice>

        <.notice :if={local_mail_adapter?()} class="flex gap-3">
          <.icon name="hero-information-circle" class="size-5 shrink-0 text-fg-tertiary" />
          <div>
            <p>You are running the local mail adapter.</p>
            <p>
              To see sent emails, visit <.link href="/dev/mailbox" class="underline">the mailbox page</.link>.
            </p>
          </div>
        </.notice>

        <.form
          :let={f}
          for={@form}
          id="login_form_magic"
          action={~p"/people/log-in"}
          phx-submit="submit_magic"
        >
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.button class="btn btn-primary w-full">
            Log in with email <span aria-hidden="true">→</span>
          </.button>
        </.form>

        <div class="divider">or</div>

        <.form
          :let={f}
          for={@form}
          id="login_form_password"
          action={~p"/people/log-in"}
          phx-submit="submit_password"
          phx-trigger-action={@trigger_submit}
        >
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
          />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
            spellcheck="false"
          />
          <.button class="btn btn-primary w-full" name={@form[:remember_me].name} value="true">
            Log in and stay logged in <span aria-hidden="true">→</span>
          </.button>
          <.button class="btn btn-secondary w-full mt-2">
            Log in only this time
          </.button>
        </.form>

        <%!-- The bare page has no account menu: someone else's sign-in is left here instead. --%>
        <p :if={@application && @current_scope} class="text-center text-sm text-fg-secondary">
          Not {@current_scope.person.email}?
          <.link
            id="log-out"
            href={~p"/people/log-out?continue=sign-in"}
            method="delete"
            class="underline"
          >
            Log out
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:person), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "person")

    pending = SignInController.pending_sign_in(session["person_return_to"], session["sign_in"])

    {:ok,
     assign(socket,
       form: form,
       trigger_submit: false,
       application: pending && application(pending.client_id),
       why: pending && pending.why,
       terminal_port: pending && terminal_port(pending.client_id, session["person_return_to"])
     )}
  end

  # D-89: the local port the terminal's request returns to, from the request the log-in returns to.
  defp terminal_port("ehosctl", "/oauth/authorize/continue?" <> query) do
    with %{"redirect_uri" => uri} <- URI.decode_query(query),
         true <- Client.loopback?(uri) do
      URI.parse(uri).port
    else
      _other -> nil
    end
  end

  defp terminal_port(_client_id, _return_to), do: nil

  # The application a sign-in is in progress for, from its client, `<application>/<environment>`.
  # It is not looked up again: the authorization endpoint found it, and decides the request again
  # once the person has signed in, where one EHOS no longer serves is refused on its own page.
  defp application(client_id), do: String.replace(client_id, "/", " in ", global: false)

  @impl true
  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  # D-36: an installation without SMTP says it cannot mail, rather than promising a link that never
  # comes. Neither answer discloses whether the address belongs to anyone. An event can carry a map,
  # a list or nothing where the address should be, which is asked for as an address nobody has.
  def handle_event("submit_magic", params, socket) do
    email =
      case params do
        %{"person" => %{"email" => email}} -> email
        _malformed -> nil
      end

    if Mailer.enabled?() do
      _ =
        Accounts.request_login_link(
          socket.assigns.current_scope,
          email,
          &url(~p"/people/log-in/#{&1}")
        )

      info =
        "If your email is in our system, you will receive instructions for logging in shortly."

      {:noreply,
       socket
       |> put_flash(:info, info)
       |> push_navigate(to: ~p"/people/log-in")}
    else
      {:noreply, put_flash(socket, :error, no_mail_message())}
    end
  end

  defp no_mail_message,
    do: "This installation does not send email. Ask an administrator for a sign-in link."

  # Production keeps the Local adapter when SMTP is off; the hint about the development mailbox is
  # only true where mail is actually being stored there.
  defp local_mail_adapter? do
    Application.get_env(:ehos, Ehos.Mailer)[:adapter] == Swoosh.Adapters.Local and
      Mailer.enabled?()
  end
end
