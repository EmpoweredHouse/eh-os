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
  attr :current_email, :string, required: true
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

      <.row title="Email" about="EHOS sends a link to the new address to confirm it.">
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
        about="If you change your password, EHOS signs out your terminals and your AI assistants."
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
end
