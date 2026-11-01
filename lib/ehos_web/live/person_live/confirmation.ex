defmodule EhosWeb.PersonLive.Confirmation do
  use EhosWeb, :live_view

  alias Ehos.Accounts

  @impl true
  def render(assigns) do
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
          phx-mounted={JS.focus_first()}
          phx-submit="submit"
          action={~p"/people/log-in?_action=confirmed"}
          phx-trigger-action={@trigger_submit}
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <.button
            name={@form[:remember_me].name}
            value="true"
            phx-disable-with="Confirming..."
            class="btn btn-primary w-full"
          >
            Confirm and stay signed in
          </.button>
          <.button phx-disable-with="Confirming..." class="btn btn-secondary w-full mt-2">
            Confirm and sign in only this time
          </.button>
        </.form>

        <.form
          :if={@person.confirmed_at}
          for={@form}
          id="login_form"
          phx-submit="submit"
          phx-mounted={JS.focus_first()}
          action={~p"/people/log-in"}
          phx-trigger-action={@trigger_submit}
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <%= if @current_scope && !@signed_in_as do %>
            <.button phx-disable-with="Signing in..." class="btn btn-primary w-full">
              Sign in
            </.button>
          <% else %>
            <.button
              name={@form[:remember_me].name}
              value="true"
              phx-disable-with="Signing in..."
              class="btn btn-primary w-full"
            >
              Sign in and stay signed in on this device
            </.button>
            <.button phx-disable-with="Signing in..." class="btn btn-secondary w-full mt-2">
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

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    if person = Accounts.get_person_by_magic_link_token(token) do
      form = to_form(%{"token" => token}, as: "person")

      {:ok,
       assign(socket,
         person: person,
         form: form,
         trigger_submit: false,
         signed_in_as: signed_in_as(socket.assigns.current_scope, person)
       ), temporary_assigns: [form: nil]}
    else
      # A refused link redirects from the first mount, so it is recorded once.
      _ = EhosWeb.PersonAuth.refused_link(token)

      # #832: to the log-in page that says so, whoever is signed in: never their re-authentication.
      {:ok, push_navigate(socket, to: ~p"/people/log-in?link=refused")}
    end
  end

  # The address of whoever is signed in, when the link is another person's.
  defp signed_in_as(scope, person) do
    replaced = EhosWeb.PersonAuth.replaced_person(scope, person)
    replaced && replaced.email
  end

  @impl true
  def handle_event("submit", %{"person" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: "person"), trigger_submit: true)}
  end
end
