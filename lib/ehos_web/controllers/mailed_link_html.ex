defmodule EhosWeb.MailedLinkHTML do
  @moduledoc """
  Draws the page of a link that EHOS mailed, for `EhosWeb.MailedLinkController` (D-163). Each page
  is a form that posts the link, and opens no live connection (D-261).
  """
  use EhosWeb, :html

  @doc "The page of an invitation link or a reset link: the person sets their password."
  @spec password(map()) :: Phoenix.LiveView.Rendered.t()
  def password(assigns) do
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
          action={@password_page.action}
          data-submit-once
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
            value=""
            label="Password"
            autocomplete="new-password"
            required
            autofocus
          />
          <.input
            field={@form[:password_confirmation]}
            type="password"
            value=""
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
          <.button class="btn btn-primary w-full">
            {@password_page.button}
          </.button>
          <%!-- D-163: a button that posts, never a link a mail scanner could follow. Only for
          someone who may open the console: a person brought in through an application sets a
          password. --%>
          <.button
            :if={@may_skip && !@second_factor}
            id="without_password"
            formaction={~p"/people/log-in?_action=joined_without_password"}
            formnovalidate
            data-leaves-out={"#{@form[:password].name} #{@form[:password_confirmation].name}"}
            class="btn btn-secondary mt-2 w-full"
          >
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

  @doc "The page of a sign-in link: the person confirms the sign-in."
  @spec sign_in(map()) :: Phoenix.LiveView.Rendered.t()
  def sign_in(assigns) do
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
          method="post"
          action={~p"/people/log-in?_action=confirmed"}
          data-submit-once
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <.button
            name={@form[:remember_me].name}
            value="true"
            class="btn btn-primary w-full"
          >
            Confirm and stay signed in
          </.button>
          <.button class="btn btn-secondary w-full mt-2">
            Confirm and sign in only this time
          </.button>
        </.form>

        <.form
          :if={@person.confirmed_at}
          for={@form}
          id="login_form"
          method="post"
          action={~p"/people/log-in"}
          data-submit-once
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <%!-- D-257: a person who has a second factor gives it with the link, which is used only
          once the code is accepted. --%>
          <.second_factor_code :if={@second_factor} id="login_code" passkey={@passkey} />
          <%= if @current_scope && !@signed_in_as do %>
            <.button class="btn btn-primary w-full">
              Sign in
            </.button>
          <% else %>
            <.button
              name={@form[:remember_me].name}
              value="true"
              class="btn btn-primary w-full"
            >
              Sign in and stay signed in on this device
            </.button>
            <.button class="btn btn-secondary w-full mt-2">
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

  # The code from an app, or a recovery code: Ehos.Accounts tells them apart. D-257: a passkey stands
  # for the code, which it then does not require, and posts the form with the link.
  defp second_factor_code(assigns) do
    ~H"""
    <div :if={@passkey} class="mb-4">
      <p class="mb-2 text-sm text-fg-secondary">
        Your account has a second factor. Use your passkey, or enter a code.
      </p>
      <EhosWeb.Passkeys.passkey_button id={"#{@id}-passkey"} for={:second_factor}>
        Use your passkey
      </EhosWeb.Passkeys.passkey_button>
    </div>
    <div>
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
end
