defmodule EhosWeb.PasswordResetHTML do
  @moduledoc """
  Draws "Forgot your password?" for `EhosWeb.PasswordResetController`. The page opens no live
  connection (D-261).
  """
  use EhosWeb, :html

  @doc "The page that asks for the address, or says that the installation sends no mail."
  @spec page(map()) :: Phoenix.LiveView.Rendered.t()
  def page(assigns) do
    ~H"""
    <%!-- A page of the log-in, bare as it is: the person may not be able to open the console. --%>
    <Layouts.app flash={@flash} log_in={false}>
      <div class="mx-auto max-w-sm">
        <.header>
          Set a new password
          <:subtitle>
            Enter your email address. If EHOS knows it, EHOS sends a link to it. The link sets a
            new password, and works for {@minutes} minutes.
          </:subtitle>
        </.header>

        <.form
          :if={@mail}
          for={@form}
          id="reset_request_form"
          action={~p"/people/reset-password"}
          method="post"
          data-submit-once
        >
          <.input
            field={@form[:email]}
            type="email"
            label="Email address"
            autocomplete="username"
            required
            autofocus
          />
          <.button class="btn btn-primary w-full">
            Send the link
          </.button>
        </.form>

        <p :if={!@mail} id="reset-no-mail" class="text-fg-secondary">
          This installation does not send email. Ask the installation administrator for a sign-in
          link, then set a new password in your settings.
        </p>

        <p class="mt-6 text-center text-sm text-fg-secondary">
          <.link id="back-to-log-in" href={~p"/people/log-in"} class="underline">
            Back to sign-in
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end
end
