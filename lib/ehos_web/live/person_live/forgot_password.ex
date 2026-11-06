defmodule EhosWeb.PersonLive.ForgotPassword do
  @moduledoc """
  "Forgot your password?" (D-163): a person gives their email address, and EHOS mails a link that
  sets a new password to it, when the address is someone's. The page answers the same for any
  address, and asks EHOS for the link in a task of its own (`EhosWeb.LinkRequests`), so neither its
  words nor its time say whether the address is someone's.
  """
  use EhosWeb, :live_view

  alias Ehos.Accounts
  alias Ehos.Mailer

  @impl true
  def render(assigns) do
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

        <.form :if={@mail} for={@form} id="reset_request_form" phx-submit="submit">
          <.input
            field={@form[:email]}
            type="email"
            label="Email address"
            autocomplete="username"
            required
            phx-mounted={JS.focus()}
          />
          <.button phx-disable-with="Sending..." class="btn btn-primary w-full">
            Send the link
          </.button>
        </.form>

        <p :if={!@mail} id="reset-no-mail" class="text-fg-secondary">
          This installation does not send email. Ask the installation administrator for a sign-in
          link, then set a new password in your settings.
        </p>

        <p class="mt-6 text-center text-sm text-fg-secondary">
          <.link id="back-to-log-in" navigate={~p"/people/log-in"} class="underline">
            Back to sign-in
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       form: to_form(%{"email" => ""}, as: "person"),
       mail: Mailer.enabled?(),
       minutes: Accounts.reset_validity_in_minutes()
     )}
  end

  @impl true
  # An event can carry a map, a list or nothing where the address should be, which is asked for as
  # an address nobody has.
  def handle_event("submit", params, %{assigns: %{mail: true}} = socket) do
    email =
      case params do
        %{"person" => %{"email" => email}} -> email
        _malformed -> nil
      end

    scope = socket.assigns.current_scope
    url = &url(~p"/people/log-in/#{&1}")

    # D-163: the answer does not wait for the lookup, the token, the record or the mail, which run
    # apart from this page's process, so neither its time nor that of the next answer tells.
    _ =
      Task.Supervisor.start_child(EhosWeb.LinkRequests, fn ->
        Accounts.request_password_reset(scope, email, url)
      end)

    {:noreply,
     socket
     |> assign(form: to_form(%{"email" => ""}, as: "person"))
     |> put_flash(:info, "If EHOS knows this email address, it sends the link to it now.")}
  end

  # The form is not shown without mail; an event sent anyway asks for nothing.
  def handle_event("submit", _params, socket), do: {:noreply, socket}
end
