defmodule EhosWeb.PersonLive.SecondFactor do
  @moduledoc """
  Asks a person who gave a correct password for their second factor (D-257): the code their app
  shows, or a recovery code, and a new password too when many wrong codes came after their
  password since their last sign-in. The page posts to `EhosWeb.PersonSessionController`, which
  starts the session. The browser holds only the mark the password left, which opens nothing.
  """
  use EhosWeb, :live_view

  alias Ehos.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} log_in={false}>
      <div class="mx-auto max-w-sm space-y-4">
        <.header>
          Enter your code
          <:subtitle>
            Your account {@person.email} has a second factor. Open the app on your phone, and
            enter the 6-digit code that it shows for EHOS.
          </:subtitle>
        </.header>

        <.notice :if={@new_password} id="second-factor-new-password" class="flex gap-3">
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
          <.input
            field={@form[:code]}
            type="text"
            label="Code"
            autocomplete="one-time-code"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <p class="-mt-1 mb-4 text-sm text-fg-secondary">
            If you do not have your phone, enter one of your recovery codes. Each recovery code
            works one time.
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
      {:ok, %{person: person, new_password: new_password}} ->
        {:ok,
         assign(socket,
           person: person,
           new_password: new_password,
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
end
