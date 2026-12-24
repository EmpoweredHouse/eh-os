defmodule EhosWeb.PeopleLive do
  @moduledoc """
  Lists the installation's people, invited or joined, and disabled for a people manager, as a
  table card with a search past 8 rows (D-223). Under the head of the card it invites new ones at
  `?new` (D-35), and the page of one person, at `?edit=<id>`, changes their name, terminals and
  sign-in; that page's roles are at `/bindings/<id>`, `EhosWeb.BindingsLive`, which keeps its own
  capability.
  Seeing them needs `ehos.people.read`, which `ehos.people.manage` implies (D-80); inviting,
  renaming, disabling and re-enabling need `ehos.people.manage`, and are shown only to its
  holders. Whoever manages role bindings somewhere also sees, in the column "Roles in", where each
  person holds a role among the places they manage.

  An invitation is mailed when the installation sends mail. When it does not, the page
  shows the sign-in link once, for the person inviting to pass on, as the release command prints
  it. Disabling someone ends their sessions at once, open pages included.

  A manager also sees, on a person's page, the GitHub accounts the person linked (D-222), and the
  applications that ask to read the people, per environment, and agrees there to each part of
  what they ask, or to less (D-259), or withdraws.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.people.read"

  import EhosWeb.GitHubAccountComponents, only: [person_github: 1, person_accounts: 2]
  import EhosWeb.PeopleParts, only: [agree_items: 1, learnt: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Authority
  alias Ehos.People
  alias Ehos.People.{Agreements, Parts}
  alias Ehos.RoleBindings
  alias Ehos.SignIn.Terminals
  alias EhosWeb.BindingComponents
  alias EhosWeb.Forms
  alias EhosWeb.PeopleParts
  alias EhosWeb.PersonAuth

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header :if={is_nil(@editing)} title="People" />

      <.table_card
        :if={is_nil(@editing)}
        id="people"
        title="People"
        count={@count}
        search="search"
        query={@query}
      >
        <:description>
          The people of this installation, invited or joined. A people manager also sees the
          disabled people.
          <.docs_link path="architecture/authority/people-directory.md">
            The people directory
          </.docs_link>
        </:description>
        <:actions>
          <.button :if={@manager?} variant="primary" id="invite-person" patch={~p"/people?new"}>
            Invite a person
          </.button>
        </:actions>
        <:notice>
          <p id="people-notice" class="text-sm text-fg-secondary">
            A person joins with the sign-in link of their invitation. The role bindings of a person
            give them what they can do. An application reads this list only where a people manager
            agrees.
          </p>
        </:notice>
        <:form :if={@inviting?}>
          <.invite
            invite_form={@invite_form}
            confirming={@confirming}
            invitation_link={@invitation_link}
            mail?={@mail?}
          />
        </:form>
        <:empty>
          <%= if @query == "" do %>
            No people. A person shows here when a people manager or the installation administrator
            invites them.
          <% else %>
            No person has a name or an email that holds "{@query}".
          <% end %>
        </:empty>
        <.table
          id="people-table"
          rows={@streams.people}
          row_link={&person_link(&1, @manager?, @binder?)}
          row_label={fn {_id, person} -> person.name || person.email end}
        >
          <:col :let={{id, person}} label="Person">
            <%!-- Two lines for every person, so that each row has the same height. --%>
            <span class={if(person.name, do: "text-fg", else: "text-fg-tertiary")}>
              {person.name || "No name yet"}
            </span>
            <span id={"#{id}-email"} class="block text-[12.5px] text-fg-tertiary">
              {person.email}
            </span>
          </:col>
          <:col :let={{_id, person}} label="State">
            <EhosDesign.Components.badge variant={state_variant(person)} inline>
              {state(person)}
            </EhosDesign.Components.badge>
          </:col>
          <%!-- D-257: whether a person has a second factor, never which. --%>
          <:col :let={{id, person}} label="Second factor">
            <span id={"#{id}-second-factor"} class="text-fg-secondary">
              {if MapSet.member?(@with_factor, person.id), do: "Yes", else: "No"}
            </span>
          </:col>
          <%!-- Only the places where the reader manages role bindings, as their page lists them. --%>
          <:col :let={{id, person}} :if={@binder?} label="Roles in">
            <span id={"#{id}-roles"} class="text-fg-secondary">
              {BindingComponents.places_said(Map.get(@places, person.id, []))}
            </span>
          </:col>
        </.table>
      </.table_card>

      <.edit_person
        :if={@editing}
        person={@editing}
        name_form={@name_form}
        self?={@editing.id == @current_scope.person.id}
        mail?={@mail?}
        resendable?={@resendable?}
        binder?={@binder?}
        mailbox_code={@mailbox_code}
        second_factor?={@second_factor?}
      />

      <%!-- D-222: the accounts the person linked, for a people manager, whom alone this page opens. --%>
      <.person_github :if={@editing && @github_accounts} accounts={@github_accounts} />

      <.reading_requests
        :if={is_nil(@editing) and @manager? and @reading != []}
        requests={@reading}
      />
    </Layouts.app>
    """
  end

  attr :invite_form, Phoenix.HTML.Form, required: true
  attr :confirming, :map, default: nil
  attr :invitation_link, :map, default: nil
  attr :mail?, :boolean, required: true

  # The invitation, under the head of the card: the form, then what it asks or shows once sent.
  defp invite(assigns) do
    ~H"""
    <.form for={@invite_form} id="invite-form" phx-submit="invite" class="max-w-md">
      <p class="mb-2 text-sm text-fg-secondary">
        The invitation gives the person a link that signs them in one time.
      </p>
      <.input field={@invite_form[:email]} type="email" label="Email" required />
      <.input field={@invite_form[:name]} type="text" label="Name (optional)" />
      <div class="flex flex-wrap gap-2">
        <.button variant="primary" phx-disable-with="Inviting..." id="invite-button">
          Invite person
        </.button>
        <.button id="cancel-invite" patch={~p"/people"}>Cancel</.button>
      </div>
    </.form>

    <%!-- D-207: the invitation of a person an application brought in waits until it is confirmed. --%>
    <.notice :if={@confirming} id="invite-confirmation" class="mt-3">
      <p>{invite_confirmation(@confirming.email)}</p>
      <div class="mt-3 flex flex-wrap gap-3">
        <.button variant="primary" id="confirm-invite" phx-click="confirm_invite">
          Invite into the installation
        </.button>
        <.button
          :if={@mail?}
          id="resend-instead"
          phx-click="resend_invitation"
        >
          Send the invitation of the application again
        </.button>
      </div>
    </.notice>

    <.notice :if={@invitation_link} id="invitation-link" class="mt-3">
      <p>
        This installation does not send email. Give this link to {@invitation_link.email}. The
        link signs them in one time, and expires after 15 minutes.
      </p>
      <code class="block break-all font-mono text-xs text-fg">{@invitation_link.url}</code>
    </.notice>
    """
  end

  attr :person, Person, required: true
  attr :name_form, Phoenix.HTML.Form, required: true
  attr :self?, :boolean, required: true
  attr :mail?, :boolean, required: true
  attr :resendable?, :boolean, required: true
  attr :binder?, :boolean, required: true
  attr :mailbox_code, :map, default: nil
  attr :second_factor?, :boolean, required: true

  # The page of one person, for a people manager: their name, then their terminals and their
  # sign-in. One's own sign-in is not offered: disabling oneself is refused. Their roles are on
  # `/bindings/<id>`, the same page's card for whoever manages role bindings (D-223).
  defp edit_person(assigns) do
    ~H"""
    <.object_header title={@person.name || @person.email} path={[{"People", ~p"/people"}]}>
      <:actions>
        <.button :if={@binder?} id="person-roles" navigate={~p"/bindings/#{@person.id}"}>
          Roles
        </.button>
      </:actions>
    </.object_header>
    <p class="-mt-3 flex items-center gap-2 text-sm text-fg-secondary">
      <span :if={@person.name}>{@person.email}</span>
      <EhosDesign.Components.badge id="person-state" variant={state_variant(@person)} inline>
        {state(@person)}
      </EhosDesign.Components.badge>
    </p>

    <.form
      for={@name_form}
      id={"name-form-#{@person.id}"}
      phx-submit="rename"
      phx-value-id={@person.id}
      class="max-w-md"
    >
      <.input field={@name_form[:name]} type="text" label="Name" />
      <.button variant="primary" phx-disable-with="Saving..." id={"save-name-#{@person.id}"}>
        Save name
      </.button>
    </.form>

    <.section :if={not @self?} id="sign-in" title="Sign-in">
      <:description>
        <%!-- What the buttons below do, for the buttons a person who is not disabled is shown. --%>
        <%= if @mail? and not Person.disabled?(@person) do %>
          <%= cond do %>
            <% joined?(@person) -> %>
              If you reset the password of this person, EHOS sends them a link that sets a new
              one. Their password works until they use the link.
            <% @resendable? -> %>
              An application invited this person. If you send the invitation again, EHOS sends
              them a new link to that application. Their roles do not change.
            <% true -> %>
              This person has not joined yet. If you send the invitation again, EHOS sends them a
              new link that works for {Accounts.invitation_validity_in_days()} days. The link they
              have works until it expires.
          <% end %>
        <% end %>
        <%= if @mail? and joined?(@person) and not Person.disabled?(@person) do %>
          If this person cannot open the mailbox of their present address, give them a code. With
          the code, they confirm a change of their email address in place of that mailbox.
        <% end %>
        If you sign out the terminals of this person, their commands stop within 10 minutes. They
        can sign in again. If you disable this person, EHOS ends all their sessions now, open pages
        included. They cannot sign in until a people manager enables them again.
      </:description>
      <div class="flex flex-wrap gap-3">
        <%= if Person.disabled?(@person) do %>
          <.button id={"enable-#{@person.id}"} phx-click="enable" phx-value-id={@person.id}>
            Enable person
          </.button>
        <% else %>
          <%!-- D-163: the link goes to the person only; their password works until they use it.
          Someone who has not joined is mailed an invitation link instead (#2519), which the
          button says; a person an application invited has the button below instead (D-207). --%>
          <.button
            :if={@mail? and (joined?(@person) or not @resendable?)}
            id={"reset-password-#{@person.id}"}
            phx-click="reset_password"
            phx-value-id={@person.id}
            data-confirm={reset_confirmation(@person)}
          >
            {if joined?(@person), do: "Reset password", else: "Send invitation again"}
          </.button>
          <%!-- D-207: the application's link again, which binds nothing and ends no link. --%>
          <.button
            :if={@mail? and @resendable?}
            id={"resend-invitation-#{@person.id}"}
            phx-click="resend_invitation"
            phx-value-id={@person.id}
          >
            Send invitation again
          </.button>
          <%!-- D-257: a code in place of a mailbox the person lost, for a change of address, which
          needs mail for the new one. --%>
          <.button
            :if={@mail? and joined?(@person)}
            id={"give-mailbox-code-#{@person.id}"}
            phx-click="give_mailbox_code"
            phx-value-id={@person.id}
            data-confirm={"Give a code to #{@person.email}? With it, they change their email address without their present mailbox. Make sure that it is them before you tell them the code."}
          >
            Give code
          </.button>
          <%!-- D-89: a person's terminals signed out, without disabling them; D-214: and their
          sign-ins to the MCP Inspector. --%>
          <.button
            id={"sign-out-terminals-#{@person.id}"}
            phx-click="sign_out_terminals"
            phx-value-id={@person.id}
            data-confirm={"Sign out all terminals of #{@person.email}? Their commands, and their sign-ins to the MCP Inspector, stop within 10 minutes. They can sign in again."}
          >
            Sign out terminals
          </.button>
          <.button
            variant="danger"
            id={"disable-#{@person.id}"}
            phx-click="disable"
            phx-value-id={@person.id}
            data-confirm={"Disable #{@person.email}? EHOS ends all their sessions now. A people manager can enable them again."}
          >
            Disable person
          </.button>
        <% end %>
      </div>
      <.notice
        :if={@mailbox_code && @mailbox_code.purpose == :email_change}
        id="mailbox-code"
        class="mt-3"
      >
        <p>
          Tell this code to {@person.email} yourself, for example by telephone. It works one time,
          until {Calendar.strftime(@mailbox_code.expires_at, "%H:%M")} UTC. EHOS does not show it again.
        </p>
        <code class="block font-mono text-base text-fg">{@mailbox_code.code}</code>
      </.notice>
    </.section>

    <.second_factor
      :if={not @self? and not Person.disabled?(@person) and joined?(@person)}
      person={@person}
      mail?={@mail?}
      second_factor?={@second_factor?}
      mailbox_code={@mailbox_code}
    />
    """
  end

  attr :person, Person, required: true
  attr :mail?, :boolean, required: true
  attr :second_factor?, :boolean, required: true
  attr :mailbox_code, :map, default: nil

  # D-257: after a lost phone, a people manager removes the person's factors, or starts their
  # count of wrong codes again; where EHOS sends no mail, the person needs a code from them for a
  # new password and a first factor.
  defp second_factor(assigns) do
    ~H"""
    <.section id="second-factor" title="Second factor">
      <:description>
        <%= if @second_factor? do %>
          This person signs in with a second factor. If they lost it, remove their second
          factors. EHOS then signs them out everywhere, and they must set a new password before
          they sign in again. If they entered too many wrong codes, let them enter codes again.
        <% else %>
          This person has no second factor.
        <% end %>
        <%= if not @mail? do %>
          This installation does not send email. To set a new password after a removal, or to add
          a first second factor, this person needs a code from you.
        <% end %>
      </:description>
      <div class="flex flex-wrap gap-3">
        <.button
          :if={@second_factor?}
          variant="danger"
          id={"remove-second-factors-#{@person.id}"}
          phx-click="remove_second_factors"
          phx-value-id={@person.id}
          data-confirm={"Remove the second factors of #{@person.email}? EHOS signs them out everywhere, and they must set a new password and add a second factor again. You cannot undo this."}
        >
          Remove second factors
        </.button>
        <.button
          :if={@second_factor?}
          id={"count-again-#{@person.id}"}
          phx-click="count_again"
          phx-value-id={@person.id}
          data-confirm={"Let #{@person.email} enter codes again? Make sure that it is them who asks."}
        >
          Allow codes again
        </.button>
        <.button
          :if={not @mail? and not @second_factor?}
          id={"give-second-factor-code-#{@person.id}"}
          phx-click="give_second_factor_code"
          phx-value-id={@person.id}
          data-confirm={"Give a code to #{@person.email}? With it, they set a new password if needed, and add a second factor. Make sure that it is them before you tell them the code."}
        >
          Give code
        </.button>
      </div>
      <.notice
        :if={@mailbox_code && @mailbox_code.purpose == :second_factor}
        id="second-factor-code"
        class="mt-3"
      >
        <p>
          Tell this code to {@person.email} yourself, for example by telephone. It works until {Calendar.strftime(
            @mailbox_code.expires_at,
            "%H:%M"
          )} UTC, for a new password and for
          their first second factor. EHOS does not show it again.
        </p>
        <code class="block font-mono text-base text-fg">{@mailbox_code.code}</code>
      </.notice>
    </.section>
    """
  end

  attr :requests, :list, required: true

  # D-81: an agreement is given only to an application that asks, and listed until it is withdrawn.
  # D-259: to each of its two parts, no wider than asked.
  defp reading_requests(assigns) do
    ~H"""
    <.section id="reading-requests" title="Applications that read the people">
      <:description>
        These applications ask to read the people listed above, each in one environment. An
        application reads the people only as far as a people manager agrees, and only while its
        deployment there asks. You can agree to less than an application asks. <.learnt />
      </:description>

      <.table id="reading" rows={@requests} row_id={&"reading-#{key(&1)}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application.name}</span>
        </:col>
        <:col :let={request} label="Environment">{request.environment.name}</:col>
        <:col :let={request} label="Asks to">
          <span id={"asked-#{key(request)}"}>
            {if request.asked, do: PeopleParts.said(request.asked), else: "No longer asks"}
          </span>
        </:col>
        <:col :let={request} label="People agreement">
          <%= cond do %>
            <% request.agreement && request.asks -> %>
              <.badge kind={:accent}>agreed</.badge>
            <% request.agreement -> %>
              <.badge kind={:neutral}>agreed, not in use</.badge>
            <% true -> %>
              <.badge kind={:neutral}>asks, not agreed</.badge>
          <% end %>
          <span :if={request.agreement} id={"agreed-#{key(request)}"} class="mt-1 block">
            It may {PeopleParts.said(Parts.of(request.agreement))}.
          </span>
          <span :if={request.by} class="mt-1 block text-fg-tertiary">by {request.by}</span>
          <span
            :if={request.from_template}
            id={"from-template-#{key(request)}"}
            class="mt-1 block text-fg-tertiary"
          >
            From the environment template {request.from_template}. While a deployment by a pipeline is pending, activating or active there, or one failed after the active deployment, the application cannot read the people through it.
          </span>
        </:col>
        <:col :let={request} label="">
          <.reading_actions request={request} />
        </:col>
      </.table>
    </.section>
    """
  end

  attr :request, :map, required: true

  # Only what changes the agreement from what it is now, and is no wider than what is asked.
  defp reading_actions(assigns) do
    ~H"""
    <.actions_menu id={"reading-actions-#{key(@request)}"}>
      <.agree_items
        :if={@request.asked}
        id={"agree-#{key(@request)}"}
        menu={"reading-actions-#{key(@request)}"}
        event="agree"
        bound={@request.asked}
        agreed={@request.agreement && Parts.of(@request.agreement)}
        confirm={"Agree only to the people with a role in #{@request.application.name}? EHOS cannot give this list yet. From its next request, #{@request.application.name} reads nobody in #{@request.environment.name}. While it asks for everyone, you can agree to everyone again."}
        values={[
          "phx-value-application": @request.application.id,
          "phx-value-environment": @request.environment.id
        ]}
      />
      <button
        :if={@request.agreement}
        type="button"
        id={"withdraw-#{key(@request)}"}
        popovertarget={"reading-actions-#{key(@request)}-menu"}
        popovertargetaction="hide"
        phx-click="withdraw"
        phx-value-application={@request.application.id}
        phx-value-environment={@request.environment.id}
        class={[menu_item_class(), "text-error-ink! hover:bg-error-soft!"]}
      >
        <.icon name="hero-x-circle" class="size-4" /> Withdraw people agreement
      </button>
    </.actions_menu>
    """
  end

  defp joined?(%Person{confirmed_at: confirmed_at}), do: not is_nil(confirmed_at)

  # What the reset asks first: a new password for someone who has joined, and a new invitation link,
  # which leaves the one they have working, for someone who has not (D-163).
  defp reset_confirmation(%Person{confirmed_at: nil} = person),
    do:
      "Send #{person.email} a new invitation link? It works for " <>
        "#{Accounts.invitation_validity_in_days()} days. The link they have works until it expires."

  defp reset_confirmation(%Person{} = person),
    do:
      "Send #{person.email} a link that sets a new password? Their password works until they " <>
        "set a new one."

  # By ids: names joined with a hyphen can be the same for two pairs.
  defp key(request), do: "#{request.application.id}-#{request.environment.id}"

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only a holder of ehos.people.read this far; whether they manage
    # people is asked on every patch (handle_params/3).
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:name_form, name_form(%Person{}))
     |> assign(:invite_form, invite_form())
     |> assign(:invitation_link, nil)
     |> assign(:confirming, nil)
     |> assign(:resendable?, false)
     |> assign(:mailbox_code, nil)
     |> assign(:github_accounts, nil)
     |> assign(:inviting?, false)
     |> assign(query: "", count: 0, reading: [], places: %{}, with_factor: MapSet.new())
     |> assign(:second_factor?, false)
     # D-163: a password reset is mailed only, so it is offered only with mail.
     |> assign(:mail?, Ehos.Mailer.enabled?())
     # Defined empty, so an event for the list sent while the form is open finds it.
     |> stream(:people, [])}
  end

  # `?new` opens the invitation under the head of the card, above the list, and `?edit=<id>` the
  # page of one person, for a people manager. The list is read again whenever it is shown.
  @impl true
  def handle_params(params, _uri, socket) do
    # Asked again on every patch, not only at mount: a role taken while the page is open no longer
    # opens a person, whose state a reader is not shown.
    person = socket.assigns.current_scope.person
    manager? = Authority.allowed?(person, "ehos.people.manage", :platform)
    # D-223: a person's roles are their page's card on /bindings/<id>, for whoever may open it,
    # asked again here too rather than from what the mount cached.
    binder? =
      person
      |> Authority.held()
      |> EhosWeb.Authorize.permits?(EhosWeb.BindingsLive.__authorize__())

    # A code is shown once: a patch away from the page forgets it.
    socket =
      assign(socket,
        inviting?: false,
        editing: nil,
        manager?: manager?,
        binder?: binder?,
        mailbox_code: nil
      )

    case view(params, manager?) do
      :inviting ->
        {:noreply,
         socket
         |> assign(
           inviting?: true,
           page_title: "Invite a person",
           invitation_link: nil,
           confirming: nil
         )
         |> assign(:invite_form, invite_form())
         |> assign_reading()
         |> listed(socket.assigns.query)}

      {:editing, %Person{} = person} ->
        {:noreply,
         socket
         |> assign(editing: person, page_title: person.name || person.email)
         |> assign(:github_accounts, person_accounts(socket.assigns.current_scope, person.id))
         |> assign(:resendable?, Accounts.invited_through_application?(person))
         |> assign(:second_factor?, Accounts.second_factor?(person))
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
        # The link was shown once, on the form: it is not kept for the list.
        {:noreply,
         socket
         |> assign(page_title: "People", invitation_link: nil)
         |> assign_reading()
         |> listed(socket.assigns.query)}
    end
  end

  # The people whose name or email holds `query`, any case; all of them for an empty one.
  defp listed(socket, query) do
    {:ok, people} = Accounts.list_people(socket.assigns.current_scope)
    needle = query |> String.trim() |> String.downcase()

    shown =
      Enum.filter(people, fn person ->
        String.contains?(String.downcase(person.email), needle) or
          String.contains?(String.downcase(person.name || ""), needle)
      end)

    # One query for the whole list (#2367), only for whoever the column is shown to.
    places =
      if socket.assigns.binder?,
        do: RoleBindings.places_held(socket.assigns.current_scope, Enum.map(shown, & &1.id)),
        else: %{}

    socket
    |> assign(query: query, count: length(shown), places: places)
    |> assign(:with_factor, Accounts.with_second_factor(Enum.map(shown, & &1.id)))
    |> stream(:people, shown, reset: true)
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

  @impl true
  # D-39: only text narrows the list; anything else shows it whole.
  def handle_event("search", %{"query" => query}, socket) when is_binary(query),
    do: {:noreply, listed(socket, query)}

  def handle_event("search", _params, socket), do: {:noreply, listed(socket, "")}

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

    invite(socket, email, name, false)
  end

  # D-207: confirmed only for the address the warning named.
  def handle_event("confirm_invite", _params, %{assigns: %{confirming: %{} = given}} = socket),
    do: invite(socket, given.email, given.name, true)

  def handle_event("resend_invitation", params, socket) do
    scope = socket.assigns.current_scope

    with {:ok, id} <- person_id(params, socket.assigns.confirming),
         {:ok, person} <- Accounts.person_to_manage(scope, "person.invitation_resend", id),
         {:ok, person} <-
           People.resend_invitation(scope, person, &url(~p"/people/log-in/#{&1}")) do
      {:noreply,
       socket
       |> assign(:confirming, nil)
       |> put_flash(:info, resend_sent(person))
       |> push_patch(to: ~p"/people")}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, resend_refusal(reason))}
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
       |> put_flash(:info, "You renamed #{person.email}.")
       |> push_patch(to: ~p"/people")}
    else
      nil ->
        {:noreply, put_flash(socket, :error, "That person no longer exists.")}

      {:error, :disabled} ->
        {:noreply,
         put_flash(socket, :error, "You cannot change the name. Your account is disabled.")}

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
       # The disabling ended the code shown, and enabling them again does not bring it back.
       |> assign(:mailbox_code, nil)
       |> put_flash(:info, "You disabled #{person.email}. EHOS ended their sessions.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  def handle_event("sign_out_terminals", %{"id" => id}, socket) do
    with %Person{} = person <- Accounts.get_person(id),
         {:ok, _count} <- Terminals.revoke_all(socket.assigns.current_scope, person.id) do
      {:noreply, put_flash(socket, :info, "You signed out all terminals of #{person.email}.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  # D-80: whether the caller manages people is asked before the decision takes D-47's lock.
  def handle_event("reset_password", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Accounts.person_to_manage(scope, "person.password_reset", id) do
      {:ok, person} -> reset(socket, person)
      {:error, reason} -> {:noreply, put_flash(socket, :error, reset_refusal(reason))}
    end
  end

  # D-257: shown once, to the people manager who gives it; EHOS keeps only its hash.
  def handle_event("give_mailbox_code", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.mailbox_code", id),
         {:ok, {code, expires_at}} <- Accounts.give_mailbox_code(scope, person, :email_change) do
      {:noreply,
       assign(socket, :mailbox_code, %{
         code: code,
         expires_at: expires_at,
         purpose: :email_change
       })}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, mailbox_code_refusal(reason))}
    end
  end

  # D-257: shown once, as the code for a change of address is.
  def handle_event("give_second_factor_code", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.mailbox_code", id),
         {:ok, {code, expires_at}} <- Accounts.give_mailbox_code(scope, person, :second_factor) do
      {:noreply,
       assign(socket, :mailbox_code, %{
         code: code,
         expires_at: expires_at,
         purpose: :second_factor
       })}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, mailbox_code_refusal(reason))}
    end
  end

  def handle_event("remove_second_factors", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.second_factors_remove", id),
         {:ok, tokens} <- Accounts.remove_second_factors(scope, person) do
      :ok = PersonAuth.disconnect_sessions(tokens)

      {:noreply,
       socket
       |> assign(:second_factor?, false)
       |> put_flash(
         :info,
         "You removed the second factors of #{person.email}. EHOS signed them out everywhere."
       )}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, second_factor_refusal(reason))}
    end
  end

  def handle_event("count_again", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.second_factor_count", id),
         {:ok, person} <- Accounts.start_second_factor_count_again(scope, person) do
      {:noreply, put_flash(socket, :info, "#{person.email} can enter codes again.")}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, second_factor_refusal(reason))}
    end
  end

  def handle_event("enable", %{"id" => id}, socket) do
    with %Person{} = person <- Accounts.get_person(id),
         {:ok, person} <- Accounts.enable_person(socket.assigns.current_scope, person) do
      {:noreply,
       socket
       |> show_person(person)
       |> put_flash(:info, "You enabled #{person.email}. They can sign in again.")}
    else
      nil -> {:noreply, put_flash(socket, :error, "That person no longer exists.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, refusal(reason, nil))}
    end
  end

  def handle_event(
        event,
        %{"application" => application, "environment" => environment} = params,
        socket
      )
      when event in ["agree", "withdraw"] do
    scope = socket.assigns.current_scope
    named = Map.take(params, ["list", "capabilities"])

    result =
      case event do
        "agree" -> Agreements.agree(scope, application, environment, named)
        "withdraw" -> Agreements.withdraw(scope, application, environment)
      end

    socket = assign_reading(socket)

    case result do
      {:ok, agreement} ->
        {:noreply, put_flash(socket, :info, reading_done(event, Parts.of(agreement)))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, reading_refusal(reason))}
    end
  end

  # D-39: an event without an id, as a crafted one can be, changes nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp invite(socket, email, name, confirm) do
    scope = socket.assigns.current_scope
    socket = assign(socket, invitation_link: nil, confirming: nil)
    opts = [name: name, confirm: confirm]

    case People.invite_person(scope, email, &url(~p"/people/log-in/#{&1}"), opts) do
      {:ok, person, :mailed} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "You invited #{person.email}. EHOS sent them a sign-in link by email."
         )
         |> push_patch(to: ~p"/people")}

      # The link is shown once, on the form, for the person inviting to pass on.
      {:ok, person, {:link, url}} ->
        {:noreply,
         socket
         |> assign(:invite_form, invite_form())
         |> assign(:invitation_link, %{email: person.email, url: url})
         # The list stays under the form, so it shows the person invited.
         |> listed(socket.assigns.query)}

      # D-207: the form keeps what was typed, and the warning asks beside it.
      {:error, :confirmation_required} ->
        {:noreply,
         socket
         |> assign(:invite_form, invite_form(%{"email" => email, "name" => name}))
         |> assign(:confirming, %{email: email, name: name})}

      {:error, reason} ->
        {:noreply, invite_refused(socket, reason, %{"email" => email, "name" => name})}
    end
  end

  # The refusal names what the button said, a new password or the invitation again (#2519); the page
  # shows the person as the reset read them, so a person who joined meanwhile gets the joined button.
  defp reset(socket, person) do
    scope = socket.assigns.current_scope

    case Accounts.reset_person_password(scope, person, &url(~p"/people/log-in/#{&1}")) do
      {:ok, person} ->
        {:noreply, socket |> show_person(person) |> put_flash(:info, reset_sent(person))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, reset_refusal(reason, person))}
    end
  end

  # From a person's view by id, or from the warning by the address it named, which only a people
  # manager's refused invitation sets: an address an event sends would tell a reader who exists,
  # the disabled included, before the capability is asked (D-80).
  defp person_id(%{"id" => id}, _confirming) when is_binary(id), do: {:ok, id}

  defp person_id(_params, %{email: email}) do
    case Accounts.get_person_by_email(email) do
      %Person{id: id} -> {:ok, id}
      nil -> {:error, :not_found}
    end
  end

  defp person_id(_malformed, nil), do: {:error, :not_found}

  # The person changed: on their own page if it is theirs that is open, and in the list while it is
  # shown, since it is read again on the way back to it.
  defp show_person(%{assigns: %{editing: %Person{id: id}}} = socket, %Person{id: id} = person),
    do: assign(socket, :editing, person)

  defp show_person(%{assigns: %{editing: nil}} = socket, person),
    do: stream_insert(socket, :people, person)

  defp show_person(socket, _person), do: socket

  defp name_form(person), do: Forms.form(%{name: :string}, %{"name" => person.name}, as: :person)

  # The decision's changeset, or a reason about the address given, said under the address with
  # what was typed kept; any other reason in the flash.
  defp invite_refused(
         %{assigns: %{inviting?: true}} = socket,
         %Ecto.Changeset{} = changeset,
         _given
       ),
       do: assign(socket, :invite_form, refused_invite_form(changeset))

  defp invite_refused(socket, %Ecto.Changeset{errors: [{_field, error} | _]}, _given),
    do:
      put_flash(socket, :error, "EHOS did not invite them: the address #{Forms.message(error)}.")

  defp invite_refused(
         %{assigns: %{inviting?: true}} = socket,
         reason,
         %{"email" => email} = given
       )
       when reason in [:joined, :disabled, :beyond_inviter],
       do: assign(socket, :invite_form, invite_form(given, email: refusal(reason, email)))

  defp invite_refused(socket, reason, %{"email" => email}),
    do: put_flash(socket, :error, refusal(reason, email))

  defp invite_form(params \\ %{}, errors \\ []),
    do: Forms.form(%{email: :string, name: :string}, params, as: :invitation, errors: errors)

  # The decision's own changeset, with the address it refused and why.
  defp refused_invite_form(changeset),
    do: to_form(%{changeset | action: :insert}, as: :invitation)

  # A manager opens a person's sheet; a person who only gives roles opens their role bindings.
  defp person_link({_id, person}, true = _manager?, _binder?),
    do: {:patch, ~p"/people?edit=#{person.id}"}

  defp person_link({_id, person}, false, true = _binder?),
    do: {:navigate, ~p"/bindings/#{person.id}"}

  defp person_link(_row, _manager?, _binder?), do: nil

  defp state_variant(person) do
    case state(person) do
      "joined" -> :live
      "disabled" -> :error
      "invited" -> :neutral
    end
  end

  defp state(person) do
    cond do
      Person.disabled?(person) -> "disabled"
      person.confirmed_at -> "joined"
      true -> "invited"
    end
  end

  # D-259: what EHOS answers of it so far, so a narrower agreement is not read as a list it gives.
  defp reading_done("agree", %Parts{list: :company} = parts),
    do:
      "You gave the people agreement: the application may #{PeopleParts.said(parts)}. For now, " <>
        "EHOS answers it only if it asks with people: read."

  defp reading_done("agree", %Parts{list: :application} = parts),
    do:
      "You gave the people agreement: the application may #{PeopleParts.said(parts)}. EHOS " <>
        "cannot give this list yet, so the application reads nobody for now."

  defp reading_done("withdraw", _parts),
    do:
      "You withdrew the people agreement. EHOS refuses the next request of the application to read the people."

  @doc """
  What the people page says of a refused agreement to read the people, or its withdrawal (D-81),
  which the API says too (`EhosWeb.AgreementController`).
  """
  @spec reading_refusal(atom()) :: String.t()
  def reading_refusal(:forbidden),
    do:
      "You cannot give or withdraw a people agreement. " <>
        "Ask a person who manages role bindings for a role that grants ehos.people.manage."

  def reading_refusal(:not_found),
    do: "That application, environment or people agreement no longer exists."

  def reading_refusal(:not_requested),
    do:
      "No pending, activating or active deployment of that application asks for the people " <>
        "there. Deploy a version whose ehos.yaml has needs.people, then agree."

  def reading_refusal(:wider_than_asked),
    do:
      "That application asks for less than that there. Agree to what it asks, or to less. To " <>
        "agree to more, first deploy a version that asks for it. To agree to less, use the " <>
        "console, or an ehosctl that can name the parts."

  def reading_refusal(:invalid),
    do:
      "A people agreement says whose people the application may list: company or application. " <>
        "It can also say capabilities: check. Agree in the console, or use an ehosctl that can " <>
        "name these parts."

  # Step 5 records the refusals.
  @doc """
  What the people page says to someone without `ehos.people.manage`, which the people API says too
  (`EhosWeb.PeopleController`).
  """
  @spec manage_refusal() :: String.t()
  def manage_refusal,
    do:
      "You cannot invite, rename, disable or enable people, reset their passwords, give them " <>
        "codes, or sign out their terminals. " <>
        "Ask a person who manages role bindings for a role that grants ehos.people.manage."

  @doc """
  What the console and the API say when a people manager's code in place of a person's mailbox is
  refused (D-257).
  """
  @spec mailbox_code_refusal(atom()) :: String.t()
  def mailbox_code_refusal(:forbidden), do: manage_refusal()

  def mailbox_code_refusal(:self),
    do: "You cannot give yourself a code. Ask another person who manages people."

  def mailbox_code_refusal(:platform_administrator),
    do:
      "You cannot give a code to an administrator of the platform. Ask another administrator " <>
        "of the platform."

  def mailbox_code_refusal(:mail_required),
    do:
      "EHOS did not give a code. This installation does not send email, so the person cannot " <>
        "change their email address."

  def mailbox_code_refusal(:disabled),
    do: "EHOS did not give a code. The person is disabled. Enable them first."

  def mailbox_code_refusal(:no_change),
    do:
      "EHOS did not give a code. The person has no change of email address that waits for " <>
        "their present mailbox. Ask them to ask for the change first."

  def mailbox_code_refusal(:mail_enabled),
    do:
      "EHOS did not give a code. This installation sends email, so EHOS mails the person a " <>
        "link when they add their first second factor."

  def mailbox_code_refusal(:has_second_factor),
    do:
      "EHOS did not give a code. The person has a second factor already. If they lost it, " <>
        "remove their second factors first."

  def mailbox_code_refusal(:not_found), do: "That person no longer exists."

  @doc """
  What the console and the API say when a people manager's change to another person's second
  factors is refused (D-257).
  """
  @spec second_factor_refusal(atom()) :: String.t()
  def second_factor_refusal(:forbidden), do: manage_refusal()

  def second_factor_refusal(:self),
    do:
      "You cannot change your own second factors here. Use your account page, or ask another " <>
        "person who manages people."

  def second_factor_refusal(:platform_administrator),
    do:
      "You cannot change the second factors of an administrator of the platform. Ask another " <>
        "administrator of the platform."

  def second_factor_refusal(:no_second_factor),
    do: "EHOS changed nothing. The person has no second factor."

  def second_factor_refusal(:not_found), do: "That person no longer exists."

  @doc """
  What the console and the API say when a people manager's reset of a password is refused (D-163).
  """
  @spec reset_refusal(atom()) :: String.t()
  def reset_refusal(:forbidden), do: manage_refusal()

  def reset_refusal(:mail_required),
    do:
      "EHOS did not reset the password. This installation does not send email, and the link " <>
        "goes only to the person."

  def reset_refusal(:disabled),
    do: "EHOS did not reset the password. The person is disabled. Enable them first."

  def reset_refusal(:too_many_links),
    do:
      "EHOS did not reset the password. People managers reset this password 3 times in the " <>
        "last hour. Try again later."

  def reset_refusal(:not_mailed),
    do: "EHOS did not send the link. The email server did not take it. Reset the password again."

  def reset_refusal(:not_found), do: "That person no longer exists."

  @doc """
  What the console says when a people manager's reset of `person` is refused: for someone who has
  not joined, whose button sends the invitation again (#2519), a refusal the page can meet names
  the invitation; otherwise as `reset_refusal/1`. Without mail the page offers no button.
  """
  @spec reset_refusal(atom(), Person.t()) :: String.t()
  def reset_refusal(:too_many_links, %Person{confirmed_at: nil}),
    do:
      "EHOS did not send the invitation again. People managers sent it 3 times in the last " <>
        "hour. Try again later."

  def reset_refusal(:disabled, %Person{confirmed_at: nil}),
    do: "EHOS did not send the invitation again. The person is disabled. Enable them first."

  def reset_refusal(:not_mailed, %Person{confirmed_at: nil}),
    do: "EHOS did not send the link. The email server did not take it. Send the invitation again."

  def reset_refusal(reason, %Person{}), do: reset_refusal(reason)

  @doc """
  What the console says once EHOS sent the person their link (D-163). The API answers the person,
  whose `state` says the same.
  """
  @spec reset_sent(Person.t()) :: String.t()
  def reset_sent(%Person{confirmed_at: nil} = person),
    do: "EHOS sent #{person.email} a new invitation link. They have not joined yet."

  def reset_sent(%Person{} = person),
    do: "EHOS sent #{person.email} a link that sets a new password."

  @doc """
  What the console and the API say when an invitation of a person an application brought in waits
  to be confirmed (D-207), naming the person when the caller gave their address.
  """
  @spec invite_confirmation(String.t() | nil) :: String.t()
  def invite_confirmation(email) do
    who = email || "this person"

    "An application invited #{who}. If you invite them into the installation, they can open " <>
      "the EHOS console. The link from the application stops working, and their new link opens " <>
      "the console. To keep the link to the application, send the invitation of the " <>
      "application again."
  end

  @doc """
  What the console and the API say when a people manager's resend of an invitation is refused
  (D-207).
  """
  @spec resend_refusal(atom()) :: String.t()
  def resend_refusal(:forbidden), do: manage_refusal()

  def resend_refusal(:mail_required),
    do:
      "EHOS did not send the invitation again. This installation does not send email, and the " <>
        "link goes only to the person."

  def resend_refusal(:disabled),
    do: "EHOS did not send the invitation again. The person is disabled. Enable them first."

  def resend_refusal(:joined),
    do:
      "EHOS did not send the invitation again. The person has joined already. They can ask " <>
        "for a sign-in link on the sign-in page."

  def resend_refusal(:no_application_invitation),
    do:
      "EHOS did not send the invitation again. No application invited this person, or a later " <>
        "invitation ended its link. Invite the person, or ask the application to give them " <>
        "their role again."

  def resend_refusal(:too_many_links),
    do:
      "EHOS did not send the invitation again. People managers sent it 3 times in the last " <>
        "hour. Try again later."

  def resend_refusal(:not_mailed),
    do: "EHOS did not send the link. The email server did not take it. Send the invitation again."

  def resend_refusal(:not_found), do: "That person no longer exists."

  @doc "What the console says once EHOS sent the person their application's link again (D-207)."
  @spec resend_sent(Person.t()) :: String.t()
  def resend_sent(%Person{} = person),
    do: "EHOS sent #{person.email} the invitation link of their application again."

  defp refusal(:forbidden, _email), do: manage_refusal()

  defp refusal(:joined, email),
    do: "#{email} has joined already. They can ask for a sign-in link on the sign-in page."

  defp refusal(:beyond_inviter, email),
    do:
      "You cannot invite #{email} without email. They hold roles that you do not hold, " <>
        "and their sign-in link would let you act as them. " <>
        "Ask a people manager who holds those roles, or the installation administrator, to invite them."

  defp refusal(:disabled, email),
    do: "#{email} is disabled. Enable them, then invite them again."

  defp refusal(:not_mailed, email),
    do: "EHOS invited #{email}, but could not send the email. Invite them again."

  defp refusal(:self, _email), do: "You cannot disable yourself."
  defp refusal(:not_found, _email), do: "That person no longer exists."

  defp refusal(:last_administrator, _email),
    do:
      "That is the last administrator of the platform. " <>
        "Bind ehos.administrator to another person first."
end
