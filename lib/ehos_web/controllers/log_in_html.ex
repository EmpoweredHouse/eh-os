defmodule EhosWeb.LogInHTML do
  @moduledoc """
  Draws the log-in page for `EhosWeb.LogInController`: a person signs in with their password or a
  passkey, or asks for a sign-in link by mail. Each form posts, and the page opens no live
  connection (D-261).
  """
  use EhosWeb, :html

  alias Ehos.Mailer
  alias Ehos.SignIn.Client

  @doc "The log-in page, or the page that asks a signed-in person to sign in again."
  @spec page(map()) :: Phoenix.LiveView.Rendered.t()
  def page(assigns) do
    ~H"""
    <%!-- #832: the log-in page is the page a visitor gets, whoever the browser is signed in as:
    whoever logs in here may be someone else, or have come to use an application, not the console.
    Only the re-authentication a console page asks for keeps the console around it. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@reauthenticate, do: @current_scope)}
      navigation={if(@reauthenticate, do: @navigation, else: [])}
      log_in={false}
    >
      <div class="mx-auto max-w-sm space-y-4">
        <div class="text-center">
          <.header>
            <%!-- The installation is named where a person reads before they type a password: with
            several installations, the corner alone left them unsure where they signed in. --%>
            <span id="sign-in-title">
              Sign in to <span class="font-mono break-words">{Ehos.Installation.display_name()}</span>
            </span>
            <:subtitle>
              <%!-- D-35: people join by invitation, so there is no sign-up link. --%>
              <%= cond do %>
                <% @link_refused -> %>
                  <%!-- #832: whose link it was is not said: a spent link's token is gone, and
                  the address is not for whoever holds the link to learn. --%>
                  <span id="link-refused">
                    You cannot use this link. It was used already, has expired, or is not
                    valid. A sign-in link works one time, for {@link_minutes} minutes. An invitation
                    link works one time, for {@invitation_days} days.
                    <%!-- D-36: an installation without mail promises no link. --%>
                    {if(@mail,
                      do: "Enter your email to get a new one.",
                      else: "Ask the installation administrator for a new one."
                    )}
                  </span>
                <% @application && @current_scope && @why == "again" -> %>
                  <%!-- D-66: a sign-in past its limit, or older than the application asks. --%>
                  <span id="sign-in-again">
                    Your sign-in is too old to continue to {@application}. Sign in again, and
                    then you continue.
                  </span>
                <% @application && @current_scope -> %>
                  <span id="sign-in-asked">
                    Sign in again, and then you continue to {@application}.
                  </span>
                <% @application -> %>
                  <span id="sign-in-to-application">
                    After you sign in, you continue to {@application}. You need an invitation to
                    get an EHOS account.
                  </span>
                <% @reauthenticate -> %>
                  <span id="reauthenticate">
                    Sign in again to change your account.
                  </span>
                <% @current_scope -> %>
                  <span id="signed-in-as">
                    You are signed in as {@current_scope.person.email}. If you sign in as another
                    person, EHOS signs you out.
                  </span>
                <% true -> %>
                  You need an invitation to get an EHOS account.
              <% end %>
            </:subtitle>
          </.header>
        </div>

        <%!-- D-89: the log-in page is the terminal's consent; it says which terminal asks, and
        that only the password signs it in. #410: whenever the terminal asks someone already
        signed in, after a sign-in link or with the console open, it says that being signed in
        does not count, and lets them end the terminal's sign-in and go to the console instead:
        left in the session, it would take every later log-in back to the terminal's request. --%>
        <%!-- D-214: the MCP Inspector, a program on this computer too, is told the same. --%>
        <.notice :if={@terminal_port} id="terminal-sign-in" class="flex gap-3">
          <.icon name="hero-command-line" class="size-5 shrink-0 text-fg-tertiary" />
          <div>
            <p :if={terminal?(@program)}>
              A terminal on this computer asks to sign in as you with <code>ehosctl</code>. It
              listens on port {@terminal_port}. If you did not run <code>ehosctl login</code>, close
              this page.
            </p>
            <p :if={!terminal?(@program)} id="inspector-sign-in">
              A program on this computer asks to sign in as you with <code>{@program}</code>, the
              client of the MCP Inspector. It listens on port {@terminal_port}. If you did not start
              the MCP Inspector, close this page.
            </p>
            <p :if={!@current_scope}>
              Only your password or a passkey on this page signs in {program_name(@program)}. A
              sign-in link by email does not.
            </p>
            <p :if={@current_scope} id="terminal-needs-password">
              You are signed in, but {program_name(@program)} needs your password or a passkey on
              this page. A sign-in link, or an earlier sign-in, does not sign in {program_name(
                @program
              )}.
            </p>
            <p :if={@current_scope}>
              If you do not want to sign in {program_name(@program)}, <.link
                id="cancel-terminal-sign-in"
                href={~p"/people/log-in/sign-in"}
                method="delete"
                class="underline"
              >
                cancel its sign-in and go to the console
              </.link>.
            </p>
          </div>
        </.notice>

        <%!-- D-214: a listed AI assistant's client signs in with the password alone too. --%>
        <.notice :if={@assistant} id="assistant-sign-in" class="flex gap-3">
          <.icon name="hero-sparkles" class="size-5 shrink-0 text-fg-tertiary" />
          <div>
            <p>
              An AI assistant asks to sign in as you. Its client is <code id="assistant-sign-in-client">{@assistant}</code>. If you did not add EHOS to
              an AI assistant, close this page.
            </p>
            <p>
              Only your password or a passkey on this page signs in the assistant. A sign-in link
              by email does not.
            </p>
            <p :if={@current_scope}>
              If you do not want to sign in the assistant, <.link
                id="cancel-assistant-sign-in"
                href={~p"/people/log-in/sign-in"}
                method="delete"
                class="underline"
              >
                cancel its sign-in and go to the console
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
          action={~p"/people/log-in/link"}
          method="post"
          data-submit-once
        >
          <%!-- The answer comes back to the page that asked. --%>
          <input :if={@reauthenticate} type="hidden" name="from" value="reauthenticate" />
          <.input
            readonly={@own_email}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            spellcheck="false"
            required
            autofocus
          />
          <.button class="btn btn-primary w-full">
            Sign in with email <span aria-hidden="true">→</span>
          </.button>
        </.form>

        <div class="divider">or</div>

        <.form
          :let={f}
          for={@form}
          id="login_form_password"
          action={~p"/people/log-in"}
          method="post"
          data-submit-once
        >
          <%!-- A wrong password brings the person back here, not to the log-in page. --%>
          <input :if={@reauthenticate} type="hidden" name="from" value="reauthenticate" />
          <.input
            readonly={@own_email}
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
          <%!-- #3084: the primary button stays signed in, the default, and says only what it is,
          as the passkey's does. --%>
          <.button class="btn btn-primary w-full" name={@form[:remember_me].name} value="true">
            Sign in <span aria-hidden="true">→</span>
          </.button>
          <.button class="btn btn-secondary w-full mt-2">
            Sign in only this time
          </.button>
        </.form>

        <%!-- D-257: a passkey alone is both factors. The browser offers the passkeys it holds for
        this console, so the page asks for no address. --%>
        <div class="divider">or</div>
        <.form
          for={@form}
          id="login_form_passkey"
          action={~p"/people/log-in?_action=passkey"}
          method="post"
        >
          <input :if={@reauthenticate} type="hidden" name="from" value="reauthenticate" />
          <%!-- #2904, #3084: the person chooses with the button, as with a password, whether the
          session outlives the browser. A checkbox apart from the button read as a choice for the
          whole page. The primary button stays signed in, the default, and says only what it is:
          its whole choice made the label too long. --%>
          <EhosWeb.Passkeys.passkey_button
            id="passkey-sign-in"
            for={:sign_in}
            class="btn btn-primary w-full"
          >
            Sign in with a passkey <span aria-hidden="true">→</span>
            <:once label="Sign in only this time with a passkey">Sign in only this time</:once>
          </EhosWeb.Passkeys.passkey_button>
        </.form>

        <%!-- D-163: a forgotten password is set again from a link mailed to the address. --%>
        <p :if={!@current_scope} class="text-center text-sm text-fg-secondary">
          <.link id="forgot-password" href={~p"/people/reset-password"} class="underline">
            Forgot your password?
          </.link>
        </p>

        <%!-- The bare page has no account menu: someone else's sign-in is left here instead. --%>
        <p :if={@current_scope && !@reauthenticate} class="text-center text-sm text-fg-secondary">
          Not {@current_scope.person.email}?
          <.link
            id="log-out"
            href={
              if(@application || @assistant,
                do: ~p"/people/log-out?continue=sign-in",
                else: ~p"/people/log-out"
              )
            }
            method="delete"
            class="underline"
          >
            Sign out
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  defp terminal?(client_id), do: client_id == Client.terminal_id()

  defp program_name(client_id),
    do: if(terminal?(client_id), do: "the terminal", else: "the MCP Inspector")

  # Production keeps the Local adapter when SMTP is off; the hint about the development mailbox is
  # only true where mail is actually being stored there.
  defp local_mail_adapter? do
    Application.get_env(:ehos, Ehos.Mailer)[:adapter] == Swoosh.Adapters.Local and
      Mailer.enabled?()
  end
end
