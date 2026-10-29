defmodule EhosWeb.PeopleLive do
  @moduledoc """
  The installation's people, invited or joined, and disabled for a people manager, and, in the
  list's place, the invitation of new ones at `?new` (D-35) and one person's name, terminals and
  sign-in at `?edit=<id>`.
  Seeing them needs `ehos.people.read`, which `ehos.people.manage` implies (D-80); inviting,
  renaming, disabling and re-enabling need `ehos.people.manage` (D-31), and are shown only to its
  holders.

  An invitation is mailed when the installation sends mail. When it does not (D-36), the page
  shows the sign-in link once, for the person inviting to pass on, as the release command prints
  it. Disabling someone ends their sessions at once, open pages included.

  A manager also sees the applications that ask to read the people, per environment, and agrees
  or withdraws there (D-81), and, when people claimed GitHub accounts that wait for a people
  manager, how many and where they confirm them (D-110, #1094).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.people.read"

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Authority
  alias Ehos.DeploymentIdentities.GitHubAccounts
  alias Ehos.People.Agreements
  alias Ehos.SignIn.Terminals
  alias EhosWeb.PersonAuth

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header :if={not @inviting? and is_nil(@editing)}>
        People
        <:subtitle>
          The people of this installation: who has been invited and who has joined, and for a
          people manager who is disabled. Someone joins by an invitation, whose link signs them in
          once; what they may do comes from the roles bound to them, on the Bindings page. An application reads this list only where a
          people manager agrees.
          <.docs_link path="architecture/authority/people-directory.md">
            The people directory
          </.docs_link>
        </:subtitle>
        <:actions>
          <.button :if={@manager?} variant="primary" id="invite-person" patch={~p"/people?new"}>
            Invite someone
          </.button>
        </:actions>
      </.header>

      <.header :if={@inviting?}>
        Invite someone
        <:subtitle>
          They sign in with the link the invitation gives them.
          <.link id="back-to-people" patch={~p"/people"} class="underline">
            Back to the people
          </.link>
        </:subtitle>
      </.header>

      <.notice :if={not @inviting? and is_nil(@editing) and @claims > 0} id="github-claims">
        <p>
          {claims_waiting(@claims)}
          <.link id="review-github-claims" navigate={~p"/github-accounts#waiting"} class="underline">
            Confirm or refuse them
          </.link>
        </p>
      </.notice>

      <.form :if={@inviting?} for={@invite_form} id="invite-form" phx-submit="invite">
        <.input field={@invite_form[:email]} type="email" label="Invite by email" required />
        <.input field={@invite_form[:name]} type="text" label="Name (optional)" />
        <.button variant="primary" phx-disable-with="Inviting..." id="invite-button">
          Invite
        </.button>
      </.form>

      <.notice :if={@inviting? and @invitation_link} id="invitation-link">
        <p>
          This installation does not send email. Give {@invitation_link.email} this link: it signs
          them in once, within 15 minutes.
        </p>
        <code class="block break-all font-mono text-xs text-fg">{@invitation_link.url}</code>
      </.notice>

      <.edit_person
        :if={@editing}
        person={@editing}
        name_form={@name_form}
        self?={@editing.id == @current_scope.person.id}
      />

      <.table :if={not @inviting? and is_nil(@editing)} id="people" rows={@streams.people}>
        <:col :let={{_id, person}} label="Email">{person.email}</:col>
        <:col :let={{_id, person}} label="Name">{person.name}</:col>
        <:col :let={{_id, person}} label="State">{state(person)}</:col>
        <:action :let={{_id, person}}>
          <.link :if={@manager?} id={"edit-#{person.id}"} patch={~p"/people?edit=#{person.id}"}>
            Edit
          </.link>
        </:action>
        <:empty>No one is listed within your scope.</:empty>
      </.table>

      <.reading_requests
        :if={not @inviting? and is_nil(@editing) and @manager? and @reading != []}
        requests={@reading}
      />
    </Layouts.app>
    """
  end

  attr :person, Person, required: true
  attr :name_form, Phoenix.HTML.Form, required: true
  attr :self?, :boolean, required: true

  # One person, for a people manager: their name, then their terminals and their sign-in. One's own
  # sign-in is not offered: disabling oneself is refused.
  defp edit_person(assigns) do
    ~H"""
    <.header>
      {@person.email}
      <:subtitle>
        {String.capitalize(state(@person))}.
        <.link id="back-to-people" patch={~p"/people"} class="underline">Back to the people</.link>
      </:subtitle>
    </.header>

    <.form
      for={@name_form}
      id={"name-form-#{@person.id}"}
      phx-submit="rename"
      phx-value-id={@person.id}
      class="max-w-md"
    >
      <.input field={@name_form[:name]} type="text" label="Name" />
      <.button variant="primary" phx-disable-with="Saving..." id={"save-name-#{@person.id}"}>
        Save
      </.button>
    </.form>

    <.section :if={not @self?} id="sign-in" title="Sign-in">
      <:description>
        Signing out their terminals stops their commands within ten minutes, and they can sign in
        again. Disabling them ends every session at once, open pages included, until a people
        manager re-enables them.
      </:description>
      <div class="flex flex-wrap gap-3">
        <%= if Person.disabled?(@person) do %>
          <.button id={"enable-#{@person.id}"} phx-click="enable" phx-value-id={@person.id}>
            Re-enable
          </.button>
        <% else %>
          <%!-- D-89: a person's terminals signed out, without disabling them. --%>
          <.button
            id={"sign-out-terminals-#{@person.id}"}
            phx-click="sign_out_terminals"
            phx-value-id={@person.id}
            data-confirm={"Sign out every terminal of #{@person.email}? Their commands stop within ten minutes."}
          >
            Sign out terminals
          </.button>
          <.button
            variant="danger"
            id={"disable-#{@person.id}"}
            phx-click="disable"
            phx-value-id={@person.id}
            data-confirm={"Disable #{@person.email}? Their sessions end now."}
          >
            Disable
          </.button>
        <% end %>
      </div>
    </.section>
    """
  end

  attr :requests, :list, required: true

  # D-81: an agreement is given only to an application that asks, and listed until it is withdrawn.
  defp reading_requests(assigns) do
    ~H"""
    <.section id="reading-requests" title="Applications reading people">
      <:description>
        These applications ask to read the people listed above, in one environment each. One reads them only once a people manager agrees, and only while its deployment there still asks.
      </:description>

      <.table id="reading" rows={@requests} row_id={&"reading-#{key(&1)}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application.name}</span>
        </:col>
        <:col :let={request} label="Environment">{request.environment.name}</:col>
        <:col :let={request} label="Agreement">
          <%= cond do %>
            <% request.agreement && request.asks -> %>
              <.badge kind={:accent}>agreed</.badge>
            <% request.agreement -> %>
              <.badge kind={:neutral}>agreed, no longer asked</.badge>
            <% true -> %>
              <.badge kind={:neutral}>asks</.badge>
          <% end %>
          <span :if={request.by} class="mt-1 block text-fg-tertiary">by {request.by}</span>
        </:col>
        <:col :let={request} label="">
          <.button
            :if={is_nil(request.agreement)}
            id={"agree-#{key(request)}"}
            phx-click="agree"
            phx-value-application={request.application.id}
            phx-value-environment={request.environment.id}
          >
            Agree
          </.button>
          <.button
            :if={request.agreement}
            id={"withdraw-#{key(request)}"}
            phx-click="withdraw"
            phx-value-application={request.application.id}
            phx-value-environment={request.environment.id}
          >
            Withdraw
          </.button>
        </:col>
      </.table>
    </.section>
    """
  end

  # By ids: names joined with a hyphen can be the same for two pairs.
  defp key(request), do: "#{request.application.id}-#{request.environment.id}"

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only a holder of ehos.people.read this far; whether they manage
    # people is asked on every patch (handle_params/3).
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:name_form, to_form(%{"name" => ""}, as: :person))
     |> assign(:invite_form, invite_form())
     |> assign(:invitation_link, nil)
     |> assign(:inviting?, false)
     |> assign(:claims, 0)
     # Defined empty, so an event for the list sent while the form is open finds it.
     |> stream(:people, [])}
  end

  # `?new` opens the invitation, and `?edit=<id>` one person, in place of the list, for a people
  # manager. The list is read whenever it is shown: what was streamed to it while a form stood in
  # its place is gone.
  @impl true
  def handle_params(params, _uri, socket) do
    # Asked again on every patch, not only at mount: a role taken while the page is open no longer
    # opens a person, whose state a reader is not shown.
    person = socket.assigns.current_scope.person
    manager? = Authority.allowed?(person, "ehos.people.manage", :platform)
    socket = assign(socket, inviting?: false, editing: nil, manager?: manager?)

    case view(params, manager?) do
      :inviting ->
        {:noreply,
         socket
         |> assign(inviting?: true, page_title: "Invite someone", invitation_link: nil)
         |> assign(:invite_form, invite_form())}

      {:editing, %Person{} = person} ->
        {:noreply,
         socket
         |> assign(editing: person, page_title: person.email)
         |> assign(:name_form, name_form(person))}

      {:editing, nil} ->
        {:noreply,
         socket
         |> put_flash(:error, "That person no longer exists.")
         |> push_patch(to: ~p"/people")}

      # #688: a form's address, for someone it is not offered to, is the list's.
      :refused ->
        {:noreply, push_patch(socket, to: ~p"/people")}

      :list ->
        {:ok, people} = Accounts.list_people(socket.assigns.current_scope)

        # The link was shown once, on the form: it is not kept for the list.
        {:noreply,
         socket
         |> assign(page_title: "People", invitation_link: nil)
         |> assign_reading()
         |> assign_claims()
         |> stream(:people, people, reset: true)}
    end
  end

  defp view(%{"new" => _}, true), do: :inviting
  defp view(%{"edit" => id}, true), do: {:editing, Accounts.get_person(id)}
  defp view(%{"new" => _}, false), do: :refused
  defp view(%{"edit" => _}, false), do: :refused
  defp view(_params, _manager?), do: :list

  # Only a manager is shown the requests; agreeing asks again.
  defp assign_reading(socket) do
    case Agreements.requests(socket.assigns.current_scope) do
      {:ok, requests} -> assign(socket, :reading, requests)
      {:error, :forbidden} -> assign(socket, :reading, [])
    end
  end

  # D-110, #1094: the claims a people manager may confirm, their own only when no one else may
  # (D-152), so disabling or enabling a people manager changes it; the page that confirms them
  # asks again.
  defp assign_claims(socket) do
    case GitHubAccounts.confirmable(socket.assigns.current_scope) do
      {:ok, count} -> assign(socket, :claims, count)
      {:error, :forbidden} -> assign(socket, :claims, 0)
    end
  end

  defp claims_waiting(1),
    do:
      "A GitHub account someone claimed waits for a people manager to confirm it. " <>
        "Until then, the pipelines it runs deploy nothing."

  defp claims_waiting(count),
    do:
      "#{count} GitHub accounts people claimed wait for a people manager to confirm them. " <>
        "Until then, the pipelines they run deploy nothing."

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
         |> put_flash(:info, "Invited #{person.email}. A sign-in link is on its way to them.")
         |> push_patch(to: ~p"/people")}

      # The link is shown once, on the form, for the person inviting to pass on.
      {:ok, person, {:link, url}} ->
        {:noreply,
         socket
         |> assign(:invite_form, invite_form())
         |> assign(:invitation_link, %{email: person.email, url: url})}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :invite_form, invite_form(changeset))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason, email))}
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
       |> put_flash(:info, "#{person.email} is renamed.")
       |> push_patch(to: ~p"/people")}
    else
      nil ->
        {:noreply, put_flash(socket, :error, "That person no longer exists.")}

      {:error, :disabled} ->
        {:noreply, put_flash(socket, :error, "You are disabled, so your name cannot change.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         assign(socket, :name_form, to_form(%{changeset | action: :update}, as: :person))}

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
       |> show_person(person)
       |> assign_claims()
       |> put_flash(:info, "#{person.email} is disabled.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  def handle_event("sign_out_terminals", %{"id" => id}, socket) do
    with %Person{} = person <- Accounts.get_person(id),
         {:ok, _count} <- Terminals.revoke_all(socket.assigns.current_scope, person.id) do
      {:noreply, put_flash(socket, :info, "Every terminal of #{person.email} is signed out.")}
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
       |> show_person(person)
       |> assign_claims()
       |> put_flash(:info, "#{person.email} can sign in again.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  def handle_event(event, %{"application" => application, "environment" => environment}, socket)
      when event in ["agree", "withdraw"] do
    scope = socket.assigns.current_scope

    result =
      case event do
        "agree" -> Agreements.agree(scope, application, environment)
        "withdraw" -> Agreements.withdraw(scope, application, environment)
      end

    socket = assign_reading(socket)

    case result do
      {:ok, _agreement} ->
        {:noreply, put_flash(socket, :info, reading_done(event))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, reading_refusal(reason))}
    end
  end

  # D-39: an event without an id, as a crafted one can be, changes nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The person changed: on their own view if it is theirs that is open, and in the list only while
  # it is shown, since it is read again on the way back to it.
  defp show_person(%{assigns: %{editing: %Person{id: id}}} = socket, %Person{id: id} = person),
    do: assign(socket, :editing, person)

  defp show_person(%{assigns: %{editing: nil, inviting?: false}} = socket, person),
    do: stream_insert(socket, :people, person)

  defp show_person(socket, _person), do: socket

  defp name_form(person), do: to_form(%{"name" => person.name || ""}, as: :person)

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

  defp reading_done("agree"), do: "Agreed. The application may now read the people there."
  defp reading_done("withdraw"), do: "Withdrawn. The application's next reading is refused."

  @doc """
  What the people page says of a refused agreement to read the people, or its withdrawal (D-81),
  which the API says too (`EhosWeb.AgreementController`).
  """
  @spec reading_refusal(atom()) :: String.t()
  def reading_refusal(:forbidden),
    do: "Agreeing that an application may read the people needs ehos.people.manage."

  def reading_refusal(:not_found),
    do: "That application, environment or agreement no longer exists."

  def reading_refusal(:not_requested),
    do: "That application no longer asks to read the people there."

  # Step 5 records the refusals.
  @doc """
  What the people page says to someone without `ehos.people.manage`, which the people API says too
  (`EhosWeb.PeopleController`).
  """
  @spec manage_refusal() :: String.t()
  def manage_refusal,
    do:
      "Inviting, renaming, disabling and enabling people, and signing out their terminals, " <>
        "needs ehos.people.manage."

  defp refusal(:forbidden, _email), do: manage_refusal()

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
  defp refusal(:not_found, _email), do: "That person no longer exists."

  defp refusal(:last_administrator, _email),
    do:
      "That is the last administrator of the platform. Make someone else ehos.administrator first."
end
