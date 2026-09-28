defmodule EhosWeb.PersonLive.Login do
  use EhosWeb, :live_view

  alias Ehos.Accounts
  alias Ehos.Mailer

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <div class="mx-auto max-w-sm space-y-4">
        <div class="text-center">
          <.header>
            <p>Log in</p>
            <:subtitle>
              <%!-- D-35: people join by invitation, so there is no sign-up link. --%>
              <%= if @current_scope do %>
                You need to reauthenticate to perform sensitive actions on your account.
              <% else %>
                EHOS accounts are created by invitation.
              <% end %>
            </:subtitle>
          </.header>
        </div>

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
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:person), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "person")

    {:ok, assign(socket, form: form, trigger_submit: false)}
  end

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
