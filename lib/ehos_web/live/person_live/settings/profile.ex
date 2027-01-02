defmodule EhosWeb.PersonLive.Settings.Profile do
  @moduledoc """
  Shows the Profile tab of a person's account (`EhosWeb.PersonLive.Settings`, D-223): one card
  with a row for the name, the email address, the password, the GitHub accounts linked to the
  person (for the console's people, D-222) and the theme of the console in this browser.
  `EhosWeb.PersonLive.Settings` handles the forms' events; `EhosWeb.GitHubAccountsLive` links and
  removes the GitHub accounts.
  """

  use EhosWeb, :html

  attr :name_form, :any, required: true
  attr :email_form, :any, required: true
  attr :password_form, :any, required: true
  attr :password?, :boolean, required: true
  attr :current_email, :string, required: true
  attr :email_change, :map, default: nil
  attr :code_form, :any, required: true
  attr :mail_enabled?, :boolean, required: true
  attr :trigger_submit, :boolean, required: true
  attr :console?, :boolean, required: true

  @doc "The card of the profile, each of its rows with its form."
  @spec profile(map()) :: Phoenix.LiveView.Rendered.t()
  def profile(assigns) do
    ~H"""
    <section
      id="profile"
      aria-labelledby="profile-title"
      class="rounded-lg border border-line-faint bg-surface-1"
    >
      <div class="eh-card-head">
        <div class="eh-card-head-text">
          <h2 id="profile-title" class="text-base font-medium tracking-[-0.012em] text-fg">
            Profile
          </h2>
          <p class="mt-0.5 text-sm text-fg-secondary">
            This card holds your name, your email address, your password and the colours of the console on this device.
          </p>
        </div>
      </div>

      <.row title="Name" about="The console shows this name for you.">
        <.form for={@name_form} id="name_form" phx-submit="update_name">
          <.input field={@name_form[:name]} type="text" label="Name" autocomplete="name" />
          <.button variant="primary" phx-disable-with="Saving..." id="update-name-button">
            Save name
          </.button>
        </.form>
      </.row>

      <.row
        title="Email"
        about="EHOS sends a link to your present address and a link to the new address. The address changes when you confirm both."
      >
        <div :if={@email_change} id="email-change-waiting" class="mb-4 text-sm">
          <p>
            You asked to change your address to <strong>{@email_change.new_email}</strong>. {waiting_for(
              @email_change
            )}
          </p>
          <.form
            :if={not @email_change.old_confirmed?}
            for={@code_form}
            id="email_code_form"
            phx-submit="confirm_email_code"
            class="mt-3"
          >
            <%!-- The code confirms the change shown here, not one asked for since. --%>
            <input type="hidden" name="change_id" value={@email_change.id} />
            <.input
              field={@code_form[:code]}
              type="text"
              label="Code from a people manager"
              autocomplete="off"
              spellcheck="false"
            />
            <p class="-mt-1 mb-2 text-xs text-fg-tertiary">
              If you cannot open {@email_change.old_email}, ask a people manager for a code. The code works once, within 1 hour.
            </p>
            <.button phx-disable-with="Checking..." id="confirm-email-code-button">
              Confirm with code
            </.button>
          </.form>
        </div>
        <p :if={not @mail_enabled?} id="email_change_needs_mail" class="mb-2 text-sm">
          You cannot change your email address here. This installation does not send email.
        </p>
        <.form
          for={@email_form}
          id="email_form"
          phx-submit="update_email"
          phx-change="validate_email"
        >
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
      </.row>

      <.row
        title="Password"
        about={password_about(@mail_enabled?)}
      >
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
          <%!-- #2965: a session that a forwarded sign-in link opened does not know the password,
          and so does not change it. A person who has none sets a first one without it. --%>
          <.input
            :if={@password?}
            field={@password_form[:current_password]}
            type="password"
            label="Current password"
            autocomplete="current-password"
            spellcheck="false"
            required
          />
          <p :if={@password? and @mail_enabled?} class="mb-3 text-sm text-fg-secondary">
            If you do not know your current password, set a new one with a link that EHOS mails to you:
            <.link id="password-reset" href={~p"/people/reset-password"} class="underline">
              Forgot your password?
            </.link>
          </p>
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
      </.row>

      <.row
        :if={@console?}
        id="github-accounts-row"
        title="GitHub"
        about="A run of GitHub Actions in a trusted repository deploys for the person whose GitHub account starts it."
      >
        <.link
          id="github-accounts-link"
          navigate={~p"/account/profile/github"}
          class="text-sm underline"
        >
          Your GitHub accounts
        </.link>
      </.row>

      <.row
        title="Theme"
        about="The colours apply on this device only. If you choose your system, the console follows it."
      >
        <div id="theme"><Layouts.theme_toggle /></div>
      </.row>
    </section>
    """
  end

  attr :change, :map, required: true
  attr :mailbox, :atom, values: [:old, :new], required: true

  @doc """
  The card that a link of a change of address opens (D-257): the change, and the button that
  confirms it from the mailbox the link was mailed to. Opening the link changes nothing.
  """
  @spec confirm_email_change(map()) :: Phoenix.LiveView.Rendered.t()
  def confirm_email_change(assigns) do
    ~H"""
    <section
      id="confirm-email-change"
      aria-labelledby="confirm-email-change-title"
      class="mb-6 rounded-lg border border-line-faint bg-surface-1 px-4 py-4"
    >
      <h2 id="confirm-email-change-title" class="text-base font-medium text-fg">
        Confirm the change of your email address
      </h2>
      <p class="mt-2 text-sm">
        Someone who signed in as you asked to change your address from
        <strong>{@change.old_email}</strong>
        to <strong>{@change.new_email}</strong>. You opened the link that EHOS sent to {if(
          @mailbox == :old,
          do: "your present address",
          else: "the new address"
        )}.
      </p>
      <p class="mt-2 text-sm">
        The address changes when you confirm from both addresses. If you did not ask for this change, do not confirm it, and change your password.
      </p>
      <.button
        variant="primary"
        id="confirm-email-change-button"
        phx-click="confirm_email"
        phx-disable-with="Confirming..."
        class="mt-3"
      >
        Confirm the change
      </.button>
    </section>
    """
  end

  defp waiting_for(%{old_confirmed?: false, new_confirmed?: false}),
    do: "Open the link that EHOS sent to each address."

  defp waiting_for(%{old_confirmed?: false}),
    do: "Open the link that EHOS sent to your present address."

  defp waiting_for(%{new_confirmed?: false}),
    do: "Open the link that EHOS sent to the new address."

  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :about, :string, required: true
  slot :inner_block, required: true

  # One row of the card: what it holds at the left, its form at the right; on a phone, one above
  # the other.
  defp row(assigns) do
    ~H"""
    <div
      id={@id}
      class="grid gap-3 border-t border-line-faint px-4 py-4 sm:grid-cols-[13rem_1fr] sm:gap-6"
    >
      <div>
        <h3 class="text-[13.5px] font-medium text-fg">{@title}</h3>
        <p class="mt-0.5 text-xs text-fg-tertiary">{@about}</p>
      </div>
      <div class="min-w-0 max-w-md">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  # Without mail, EHOS tells nobody of a new password.
  defp password_about(true = _mail_enabled?),
    do:
      "If you change your password, EHOS signs out your terminals and your AI assistants, and " <>
        "mails you a notice."

  defp password_about(false = _mail_enabled?),
    do: "If you change your password, EHOS signs out your terminals and your AI assistants."
end
