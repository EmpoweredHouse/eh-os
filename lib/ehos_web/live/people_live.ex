defmodule EhosWeb.PeopleLive do
  @moduledoc """
  The people who can sign in to the console, invited, joined or disabled, and the invitation of
  new ones (D-35). Inviting, disabling and re-enabling all need `ehos.people.manage` (D-31).

  An invitation is mailed when the installation sends mail. When it does not (D-36), the page
  shows the sign-in link once, for the person inviting to pass on, as the release command prints
  it. Disabling someone ends their sessions at once, open pages included.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.people.manage"

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias EhosWeb.PersonAuth

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        People
        <:subtitle>Everyone who has been invited to this installation.</:subtitle>
      </.header>

      <.form for={@invite_form} id="invite-form" phx-submit="invite">
        <.input field={@invite_form[:email]} type="email" label="Invite by email" required />
        <.button variant="primary" phx-disable-with="Inviting..." id="invite-button">
          Invite
        </.button>
      </.form>

      <.notice :if={@invitation_link} id="invitation-link">
        <p>
          This installation does not send email. Give {@invitation_link.email} this link: it signs
          them in once, within 15 minutes.
        </p>
        <code class="block break-all font-mono text-xs text-fg">{@invitation_link.url}</code>
      </.notice>

      <.table id="people" rows={@streams.people}>
        <:col :let={{_id, person}} label="Email">{person.email}</:col>
        <:col :let={{_id, person}} label="State">{state(person)}</:col>
        <:action :let={{_id, person}}>
          <%= cond do %>
            <% person.id == @current_scope.person.id -> %>
            <% Person.disabled?(person) -> %>
              <.link id={"enable-#{person.id}"} phx-click="enable" phx-value-id={person.id}>
                Re-enable
              </.link>
            <% true -> %>
              <.link
                id={"disable-#{person.id}"}
                phx-click="disable"
                phx-value-id={person.id}
                data-confirm={"Disable #{person.email}? Their sessions end now."}
              >
                Disable
              </.link>
          <% end %>
        </:action>
      </.table>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only a holder of ehos.people.manage this far.
    {:ok, people} = Accounts.list_people(socket.assigns.current_scope)

    {:ok,
     socket
     |> assign(:invite_form, invite_form())
     |> assign(:invitation_link, nil)
     |> stream(:people, people)}
  end

  @impl true
  def handle_event("invite", params, socket) do
    # D-39: only a string reaches the decision. A crafted event can send anything as the address,
    # or none, which is refused, and recorded, as an address left blank.
    email =
      case params do
        %{"invitation" => %{"email" => email}} when is_binary(email) -> email
        _malformed -> ""
      end

    scope = socket.assigns.current_scope
    socket = assign(socket, :invitation_link, nil)

    case Accounts.invite_person(scope, email, &url(~p"/people/log-in/#{&1}")) do
      {:ok, person, :mailed} ->
        {:noreply,
         socket
         |> invited(person)
         |> put_flash(:info, "Invited #{person.email}. A sign-in link is on its way to them.")}

      {:ok, person, {:link, url}} ->
        {:noreply,
         socket
         |> invited(person)
         |> assign(:invitation_link, %{email: person.email, url: url})}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :invite_form, invite_form(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason, email))}
    end
  end

  def handle_event("disable", %{"id" => id}, socket) do
    with %Person{} = person <- Accounts.get_person(id),
         {:ok, {person, tokens}} <- Accounts.disable_person(socket.assigns.current_scope, person) do
      :ok = PersonAuth.disconnect_sessions(tokens)

      {:noreply,
       socket
       |> stream_insert(:people, person)
       |> put_flash(:info, "#{person.email} is disabled.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  def handle_event("enable", %{"id" => id}, socket) do
    with %Person{} = person <- Accounts.get_person(id),
         {:ok, person} <- Accounts.enable_person(socket.assigns.current_scope, person) do
      {:noreply,
       socket
       |> stream_insert(:people, person)
       |> put_flash(:info, "#{person.email} can sign in again.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  defp invited(socket, person) do
    socket
    |> stream_insert(:people, person)
    |> assign(:invite_form, invite_form())
  end

  defp invite_form, do: to_form(%{"email" => ""}, as: :invitation)

  defp invite_form(changeset),
    do: to_form(%{changeset | action: :insert}, as: :invitation)

  defp state(person) do
    cond do
      Person.disabled?(person) -> "disabled"
      person.confirmed_at -> "joined"
      true -> "invited"
    end
  end

  # Step 5 records the refusals.
  defp refusal(:forbidden, _email), do: "Inviting and disabling people needs ehos.people.manage."

  defp refusal(:joined, email),
    do: "#{email} has already joined. They can ask the login page for a sign-in link."

  defp refusal(:beyond_inviter, email),
    do:
      "#{email} holds roles you could not bind yourself. Without mail their sign-in link would " <>
        "let you act as them, so an administrator, the release command, or mail has to invite them."

  defp refusal(:disabled, email),
    do: "#{email} is disabled. Re-enable them, then invite them again."

  defp refusal(:not_mailed, email),
    do: "#{email} is invited, but the mail could not be sent. Invite them again to retry."

  defp refusal(:self, _email), do: "You cannot disable yourself."

  defp refusal(:last_administrator, _email),
    do:
      "That is the last administrator of the platform. Make someone else ehos.administrator first."
end
