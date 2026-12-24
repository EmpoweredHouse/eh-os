defmodule EhosWeb.PersonLive.SecondFactor do
  @moduledoc """
  Asks a person who gave a correct password for their second factor (D-257): their passkey, the
  code their app shows, or a recovery code, and a new password too when many wrong codes came after their
  password since a correct one. After a person who manages people removed their factors, where
  the installation sends no mail, it asks for that person's code and a new password instead. The
  page posts to `EhosWeb.PersonSessionController`, which starts the session. The browser holds
  only the mark the password left, which opens nothing.
  """
  use EhosWeb, :live_view

  alias Ehos.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} log_in={false}>
      <div class="mx-auto max-w-sm space-y-4">
        <.header :if={@ask == :second_factor}>
          {if(@phone, do: "Enter your code", else: "Use your passkey")}
          <:subtitle>
            <%= cond do %>
              <% @passkey and @phone -> %>
                Your account {@person.email} has a second factor. Use your passkey, or enter the
                6-digit code that the app on your phone shows for EHOS.
              <% @passkey -> %>
                Your account {@person.email} has a passkey as its second factor. Use it, or enter
                one of your recovery codes.
              <% true -> %>
                Your account {@person.email} has a second factor. Open the app on your phone, and
                enter the 6-digit code that it shows for EHOS.
            <% end %>
          </:subtitle>
        </.header>

        <div :if={@ask == :mailbox_code} id="second-factor-removed">
          <.header>
            Set a new password
            <:subtitle>
              The second factors of your account {@person.email} were removed, and your old
              password alone does not sign you in. Enter the code that you got from a person who
              manages people or from the installation administrator, and a new password.
            </:subtitle>
          </.header>
        </div>

        <.notice
          :if={@new_password and @ask == :second_factor}
          id="second-factor-new-password"
          class="flex gap-3"
        >
          <.icon name="hero-exclamation-triangle" class="size-5 shrink-0 text-fg-tertiary" />
          <p>
            Someone entered many wrong codes after your password. Set a new password now: someone
            else may know the old one.
          </p>
        </.notice>

        <.form
          for={@form}
          id="second_factor_form"
          action={~p"/people/log-in?_action=second_factor"}
          method="post"
        >
          <%!-- D-257: a passkey stands for the code; the code is then not required. --%>
          <div :if={@passkey} class="mb-4">
            <EhosWeb.Passkeys.passkey_button id="passkey-second-factor" class="btn btn-primary w-full">
              Use your passkey
            </EhosWeb.Passkeys.passkey_button>
            <div class="divider">or enter a code</div>
          </div>
          <.input
            field={@form[:code]}
            type="text"
            label={if(@ask == :mailbox_code, do: "Code you got for the removal", else: "Code")}
            autocomplete={if(@ask == :mailbox_code, do: "off", else: "one-time-code")}
            spellcheck="false"
            required
            data-passkey-optional
            phx-mounted={!@passkey && JS.focus()}
          />
          <p :if={@ask == :second_factor} class="-mt-1 mb-4 text-sm text-fg-secondary">
            If you do not have your phone, enter one of your recovery codes. Each recovery code
            works one time.
          </p>
          <p :if={@ask == :mailbox_code} class="-mt-1 mb-4 text-sm text-fg-secondary">
            The code has 10 letters and digits. After you sign in, add a new second factor with
            the same code, within the hour that the code works.
          </p>
          <%= if @new_password do %>
            <.input
              field={@form[:password]}
              type="password"
              label="New password"
              autocomplete="new-password"
              required
            />
            <.input
              field={@form[:password_confirmation]}
              type="password"
              label="Enter the new password again"
              autocomplete="new-password"
              required
            />
          <% end %>
          <.button class="btn btn-primary w-full">
            Sign in <span aria-hidden="true">→</span>
          </.button>
        </.form>

        <p class="text-center text-sm text-fg-secondary">
          <.link id="second-factor-start-again" navigate={~p"/people/log-in"} class="underline">
            Sign in as another person
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    mark = get_in(session, ["second_factor", "mark"])

    case Accounts.second_factor_question(mark) do
      {:ok, %{person: person, ask: ask, new_password: new_password}} ->
        kinds = Accounts.second_factor_kinds(person)

        {:ok,
         assign(socket,
           person: person,
           ask: ask,
           new_password: new_password,
           passkey: ask == :second_factor and :passkey in kinds,
           phone: :totp in kinds,
           form: to_form(%{}, as: "person")
         )}

      {:error, :expired} ->
        {:ok,
         socket
         |> put_flash(
           :error,
           "The time to enter a code ended, or your account changed. Sign in again."
         )
         |> push_navigate(to: ~p"/people/log-in")}
    end
  end

  @impl true
  def handle_event("passkey_options", _params, socket),
    do:
      {:reply,
       %{
         options:
           Accounts.passkey_options(socket.assigns.person, EhosWeb.Passkeys.relying_party())
       }, socket}

  def handle_event("passkey_failed", %{"name" => name}, socket),
    do: {:noreply, put_flash(socket, :error, EhosWeb.Passkeys.failed(name))}
end
