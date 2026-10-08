defmodule EhosWeb.PeopleLive do
  @moduledoc """
  The people who can sign in, invited, joined or disabled, and the invitation of new ones (D-35).
  Seeing them needs `ehos.people.read`, which `ehos.people.manage` implies (D-80); inviting,
  renaming, disabling and re-enabling need `ehos.people.manage` (D-31), and are shown only to its
  holders.

  An invitation is mailed when the installation sends mail. When it does not (D-36), the page
  shows the sign-in link once, for the person inviting to pass on, as the release command prints
  it. Disabling someone ends their sessions at once, open pages included.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.people.read"

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Authority
  alias EhosWeb.PersonAuth

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        People
        <:subtitle>Everyone who has been invited to this installation.</:subtitle>
      </.header>

      <.form :if={@manager?} for={@invite_form} id="invite-form" phx-submit="invite">
        <.input field={@invite_form[:email]} type="email" label="Invite by email" required />
        <.input field={@invite_form[:name]} type="text" label="Name (optional)" />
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
        <:col :let={{_id, person}} label="Name">
          <%= if @editing == person.id do %>
            <.form
              for={@name_form}
              id={"name-form-#{person.id}"}
              phx-submit="rename"
              phx-value-id={person.id}
            >
              <.input field={@name_form[:name]} type="text" label="Name" />
              <.button variant="primary" id={"save-name-#{person.id}"}>Save</.button>
            </.form>
          <% else %>
            {person.name}
          <% end %>
        </:col>
        <:col :let={{_id, person}} label="Email">{person.email}</:col>
        <:col :let={{_id, person}} label="State">{state(person)}</:col>
        <:action :let={{_id, person}}>
          <.link
            :if={@manager? and @editing != person.id}
            id={"rename-#{person.id}"}
            phx-click="edit_name"
            phx-value-id={person.id}
          >
            Rename
          </.link>
        </:action>
        <:action :let={{_id, person}}>
          <%= cond do %>
            <% not @manager? -> %>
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
    # EhosWeb.Authorize has let only a holder of ehos.people.read this far.
    scope = socket.assigns.current_scope
    {:ok, people} = Accounts.list_people(scope)

    {:ok,
     socket
     # Only what is shown follows it: every action asks again.
     |> assign(:manager?, Authority.allowed?(scope.person, "ehos.people.manage", :platform))
     |> assign(:editing, nil)
     |> assign(:name_form, to_form(%{"name" => ""}, as: :person))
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

    name =
      case params do
        %{"invitation" => %{"name" => name}} when is_binary(name) -> name
        _none -> nil
      end

    scope = socket.assigns.current_scope
    socket = assign(socket, :invitation_link, nil)

    case Accounts.invite_person(scope, email, &url(~p"/people/log-in/#{&1}"), name: name) do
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

  # Only a manager opens the form; saving it asks again.
  def handle_event("edit_name", %{"id" => id}, %{assigns: %{manager?: true}} = socket) do
    case Accounts.get_person(id) do
      %Person{} = person ->
        {:noreply,
         socket
         |> close_name_form()
         |> assign(:editing, person.id)
         |> assign(:name_form, to_form(%{"name" => person.name || ""}, as: :person))
         |> stream_insert(:people, person)}

      nil ->
        {:noreply, put_flash(socket, :error, "That person no longer exists.")}
    end
  end

  def handle_event("rename", %{"id" => id} = params, socket) do
    # D-39: only a string reaches the decision; anything else is refused as an invalid name.
    name =
      case params do
        %{"person" => %{"name" => name}} when is_binary(name) -> name
        _malformed -> %{}
      end

    with %Person{} = person <- Accounts.get_person(id),
         {:ok, person} <- Accounts.rename_person(socket.assigns.current_scope, person, name) do
      {:noreply,
       socket
       |> assign(:editing, nil)
       |> stream_insert(:people, person)
       |> put_flash(:info, "#{person.email} is renamed.")}
    else
      nil ->
        {:noreply, put_flash(socket, :error, "That person no longer exists.")}

      {:error, :disabled} ->
        {:noreply, put_flash(socket, :error, "You are disabled, so your name cannot change.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:name_form, to_form(%{changeset | action: :update}, as: :person))
         |> stream_insert(:people, changeset.data)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason, nil))}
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

  # D-39: an event without an id, as a crafted one can be, changes nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The row whose form was open is drawn again without it, so only one is ever open.
  defp close_name_form(%{assigns: %{editing: nil}} = socket), do: socket

  defp close_name_form(%{assigns: %{editing: id}} = socket) do
    socket = assign(socket, :editing, nil)

    case Accounts.get_person(id) do
      %Person{} = person -> stream_insert(socket, :people, person)
      nil -> socket
    end
  end

  defp invited(socket, person) do
    socket
    |> stream_insert(:people, person)
    |> assign(:invite_form, invite_form())
  end

  defp invite_form, do: to_form(%{"email" => "", "name" => ""}, as: :invitation)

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
  defp refusal(:forbidden, _email),
    do: "Inviting, renaming and disabling people needs ehos.people.manage."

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
