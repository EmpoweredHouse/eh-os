defmodule EhosWeb.EnvironmentsLive do
  @moduledoc """
  The installation's tab Environments (D-223), at `/environments`. It lists every environment, with
  its type and what the operator reported about it, and, at `?new` in the head of the list,
  creates one (D-55, D-58), with its default resource for a database.

  Whoever holds a platform capability at any scope may see the environments, since their
  bindings, credentials and deployments name them; nobody else does. Creating a production
  environment needs `ehos.environment.manage` on the whole platform; an ephemeral one belongs to an
  application, is made from a template and expires, and needs `ehos.application.deploy` on that
  application, and is made with the role bindings and people agreement its template holds for the
  application unless the form's box is cleared (D-161, rule 8). The form offers each to those who
  may make it, and `Ehos.Environments` checks again. What the operator reported is read from the
  cluster once the page is connected and every few seconds while it is open, in a task, so a slow
  cluster never holds the page up.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.EnvironmentComponents
  import EhosWeb.InstallationComponents

  alias Ehos.Applications
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Ephemeral, Templates}
  alias Ehos.Resources
  alias EhosWeb.EnvironmentRemoval
  alias EhosWeb.ResourcesLive

  # How often the operator's reports are read again while the page is open.
  @refresh_ms 5_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="environments" />

      <.table_card id="environments" title="Environments" count={@count}>
        <:description>
          An environment is a place where applications run. Each environment has its own data,
          credentials and policies. In an ephemeral environment, people try a change before it goes
          to production.
          <.docs_link path="architecture/operation/environments.md">Environments</.docs_link>
          <.docs_link path="architecture/operation/ephemeral-environments.md">
            Ephemeral environments
          </.docs_link>
        </:description>
        <:actions :if={@types != []}>
          <.button variant="primary" id="new-environment" patch={~p"/environments?new"}>
            New environment
          </.button>
        </:actions>
        <:notice :if={@unknown?}>
          <span id="cluster-unknown" class="text-sm text-fg-tertiary">
            EHOS cannot read the state of the environments from the cluster now. EHOS tries again
            in 5 seconds.
          </span>
        </:notice>
        <:form :if={@creating?}>
          <p id="environment-form-explained" class="mb-3 text-sm">
            Create a production environment, or an ephemeral environment for one application.
          </p>
          <.form for={@form} id="environment-form" phx-change="validate" phx-submit="create">
            <.input
              field={@form[:name]}
              type="text"
              label="Name"
              autocomplete="off"
            />
            <p id="environment-name-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
              The operator makes a namespace for the environment in the cluster: ehos-env-&lt;name&gt;.
              Format: at most {Environment.max_name_length()} characters.
            </p>
            <.input field={@form[:type]} type="select" label="Type" options={@types} />
            <%= if @type == :ephemeral do %>
              <.input
                name="environment[application]"
                id="environment-application"
                type="select"
                value={@chosen["application"]}
                label="Application"
                options={Enum.map(@ephemeral_applications, &{&1.name, &1.name})}
              />
              <.input
                name="environment[template]"
                id="environment-template"
                type="select"
                value={@chosen["template"]}
                label="Environment template"
                options={Enum.map(@templates, &{&1.name, &1.name})}
                prompt={if(@templates == [], do: "No environment templates yet")}
              />
              <.input
                name="environment[hours]"
                id="environment-hours"
                type="number"
                min="1"
                max={@settings.max_hours}
                value={@chosen["hours"] || @settings.default_hours}
                label="Hours until it expires"
              />
              <p id="environment-hours-help" class="-mt-1 mb-3 text-[13px] text-fg-tertiary">
                EHOS removes the environment when it expires.
                Format: whole hours, from 1 to {@settings.max_hours}.
              </p>
              <.input
                name="environment[template_entries]"
                id="environment-template-entries"
                type="checkbox"
                value={@chosen["template_entries"] || "true"}
                label="Give the role bindings and the people agreement of the environment template"
              />
              <p
                id="environment-template-entries-help"
                class="-mt-1 mb-3 text-[13px] text-fg-tertiary"
              >
                If you clear this, the environment never gets the role bindings or the people
                agreement that the environment template holds for the application. You cannot change
                this later.
              </p>
            <% end %>
            <.input
              :if={@manage_resources? and @type == :production}
              name="environment[resource]"
              id="environment-resource"
              type="select"
              value={@resource}
              label="Default resource"
              options={Enum.map(@bindable, &{&1.name, &1.id})}
              prompt="None"
            />
            <p
              :if={@manage_resources? and @type == :production}
              id="environment-resource-help"
              class="-mt-1 mb-3 text-[13px] text-fg-tertiary"
            >
              An application that needs a database gets a schema on this resource. The list shows
              only resources that serve {EhosWeb.ResourcesLive.serves(@serves)}.
            </p>
            <div class="flex flex-wrap gap-2">
              <.button variant="primary" id="create-environment" phx-disable-with="Creating...">
                Create environment
              </.button>
              <.button id="back-to-environments" patch={~p"/environments"}>Cancel</.button>
            </div>
          </.form>
        </:form>
        <:empty>
          <span id="no-environments">
            No environments. An environment shows here when a person or a pipeline creates it.
          </span>
        </:empty>
        <.table
          id="environment-list"
          rows={@streams.environments}
          align="middle"
          row_link={fn {_id, row} -> {:navigate, ~p"/environments/#{row.environment.name}"} end}
          row_label={fn {_id, row} -> row.environment.name end}
        >
          <:col :let={{id, row}} label="Name">
            <span class="whitespace-nowrap">{row.environment.name}</span>
            <.remove_button
              :if={row.removable?}
              id={"#{id}-remove-narrow"}
              name={row.environment.name}
              environment_id={row.environment.id}
              class="mt-2 flex w-fit sm:hidden"
            />
            <.remove_on_own_page
              :if={row.on_own_page?}
              id={"#{id}-remove-narrow"}
              name={row.environment.name}
              class="mt-2 flex w-fit sm:hidden"
            />
          </:col>
          <:col :let={{_id, row}} label="Type">{row.environment.type}</:col>
          <:col :let={{id, row}} label="Belongs to">
            <span id={"#{id}-application"}>
              {row.environment.application && row.environment.application.name}
            </span>
          </:col>
          <:col :let={{id, row}} label="Expires">
            <span
              :if={row.environment.expires_at}
              id={"#{id}-expires"}
              class="eh-record whitespace-nowrap"
            >
              {Calendar.strftime(row.environment.expires_at, "%Y-%m-%d %H:%M UTC")}
            </span>
          </:col>
          <:col :let={{id, row}} label="State">
            <.status_badge id={"#{id}-state"} state={row.state} />
          </:col>
          <%!-- D-156: an ephemeral environment is freed here, by its name, as on its own page; Remove
             opens the typed confirmation under the list, not in the row (#1210). --%>
          <:action :let={{id, row}}>
            <.remove_button
              :if={row.removable?}
              id={"#{id}-remove"}
              name={row.environment.name}
              environment_id={row.environment.id}
              class="hidden sm:inline-flex"
            />
            <.remove_on_own_page
              :if={row.on_own_page?}
              id={"#{id}-remove"}
              name={row.environment.name}
              class="hidden sm:inline-flex"
            />
          </:action>
        </.table>
      </.table_card>

      <.at_count :if={@creating? and @at_count} id="at-count" at_count={@at_count} />

      <.removal
        :if={@removing && not @creating?}
        id="removing"
        name={@removing}
        refused={refused_name(@removal_refused, @removing)}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:templates, [])
     |> assign(removing: nil, removing_id: nil)
     |> assign(:settings, Ephemeral.settings())
     |> assign(:initial, %{"template" => nil})
     |> assign(:manage_resources?, Resources.manage?(scope))
     |> assign(:statuses, :pending)
     |> assign(:creating?, false)
     |> assign(:count, 0)
     |> assign(:unknown?, false)
     |> assign(:at_count, nil)
     |> assign(:removal_refused, nil)
     |> ask()}
  end

  # `?new` opens the form in the head of the list, for someone offered a type to create.
  @impl true
  def handle_params(params, _uri, socket) do
    socket = offered_unless_read(socket)
    creating? = Map.has_key?(params, "new") and socket.assigns.types != []
    title = if creating?, do: "New environment", else: "Environments"
    socket = assign(socket, creating?: creating?, page_title: title)

    cond do
      creating? ->
        {:noreply, socket |> fresh_form() |> load()}

      # #688: the form's address, for someone offered no type, is the list's.
      Map.has_key?(params, "new") ->
        {:noreply, to_list_as_offered(socket)}

      true ->
        {:noreply, socket |> assign(removable: nil, removing: nil, removing_id: nil) |> load()}
    end
  end

  # D-98: each type offered to those who may make it, with the applications an ephemeral one may be
  # made for, read together so that they agree, each time the list or the form is shown, for rights
  # gained or lost since (#699).
  defp offered(socket) do
    scope = socket.assigns.current_scope
    manage? = Environments.manage?(scope)
    ephemeral_applications = Applications.ephemeral_applications(scope)

    types =
      if(manage?, do: [Production: "production"], else: []) ++
        if(ephemeral_applications != [], do: [Ephemeral: "ephemeral"], else: [])

    socket
    |> assign(:types, types)
    |> assign(:first_type, if(manage?, do: :production, else: :ephemeral))
    |> assign(:ephemeral_applications, ephemeral_applications)
  end

  # Back to the list with what is offered just read, which the patch, in the same message, does not
  # read again.
  defp to_list_as_offered(socket),
    do: socket |> assign(:offered_read?, true) |> push_patch(to: ~p"/environments")

  defp offered_unless_read(%{assigns: %{offered_read?: true}} = socket),
    do: assign(socket, :offered_read?, false)

  defp offered_unless_read(socket), do: offered(socket)

  # The form as it first opens, each time it is opened: the templates, and which is the default,
  # read again, for one made or made the default since it was last opened.
  defp fresh_form(socket) do
    first = socket.assigns.first_type
    templates = Templates.list_templates()
    default = Enum.find(templates, & &1.default)
    initial = %{"template" => default && default.name}

    socket
    |> assign(:templates, templates)
    |> assign(:initial, initial)
    |> assign(:at_count, nil)
    |> assign(:form, to_form(Environments.change_environment(%{type: Atom.to_string(first)})))
    |> assign(:resource, "")
    |> assign(:type, first)
    |> assign(:chosen, initial)
    # Its resources read again, for a class set since it was last opened.
    |> assign(:serves, nil)
    |> choosing(first)
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, ask(socket)}

  @impl true
  def handle_async(:statuses, {:ok, statuses}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, socket |> assign(:statuses, statuses) |> load()}
  end

  # The task itself failed: shown as a cluster that could not be asked, and asked again.
  def handle_async(:statuses, {:exit, reason}, socket) do
    _timer = Process.send_after(self(), :refresh, @refresh_ms)
    {:noreply, socket |> assign(:statuses, {:error, reason}) |> load()}
  end

  # A new environment shows as being checked until the next refresh reads it: asking at once would
  # start a second refresh loop beside the one already waiting on its timer.
  defp checking(socket, name) do
    case socket.assigns.statuses do
      {:ok, statuses} -> assign(socket, :statuses, {:ok, Map.put(statuses, name, :pending)})
      _pending_or_unknown -> socket
    end
  end

  # Asks the cluster in a task once the page is connected; the first render shows `:pending`.
  defp ask(socket) do
    if connected?(socket),
      do: start_async(socket, :statuses, fn -> Environments.statuses() end),
      else: socket
  end

  @impl true
  def handle_event("validate", %{"environment" => params}, socket) do
    changeset = params |> Environments.change_environment() |> Map.put(:action, :validate)

    type = Ecto.Changeset.get_field(changeset, :type) || socket.assigns.first_type

    {:noreply,
     socket
     |> assign(:form, to_form(changeset))
     |> assign(:resource, chosen(params))
     |> assign(:type, type)
     |> assign(:chosen, chosen_ephemeral(socket, params))
     # What held a count is shown for the request it refused, not for a changed form.
     |> assign(:at_count, nil)
     |> choosing(type)}
  end

  def handle_event("create", %{"environment" => params}, socket) do
    socket = assign(socket, :at_count, nil)

    case create(socket.assigns.current_scope, params) do
      {:ok, environment} ->
        {:noreply,
         socket
         |> put_flash(:info, created(socket, environment, chosen(params)))
         |> checking(environment.name)
         |> push_patch(to: ~p"/environments")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(Map.put(changeset, :action, :insert)))}

      # D-63: says which schemas, read again for the name refused.
      {:error, :schema_too_long} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           refusal({:schema_too_long, Resources.too_long_in(params["name"])})
         )}

      # #699: a right to make it gone meanwhile: the form opens again, afresh, with what is offered
      # now, or the list once nothing is.
      {:error, :forbidden} ->
        {:noreply,
         socket
         |> put_flash(:error, refusal(:forbidden))
         |> push_patch(to: ~p"/environments?new")}

      # D-156: what holds the count, listed under the form.
      {:error, {code, at_count} = reason}
      when code in [:too_many_for_application, :too_many_ephemeral] ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> assign(:at_count, at_count)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  # #1210: the typed confirmation, for an environment the person may remove, under the list.
  # The row says which environment it showed; one made since under its name is not offered.
  def handle_event("choose_removal", %{"name" => name, "id" => id}, socket)
      when is_binary(name) and is_binary(id) do
    shown =
      case Environments.get_environment_by_name(name) do
        %Environment{id: ^id} = environment ->
          if offered?(socket.assigns.current_scope, environment), do: id

        _other ->
          nil
      end

    {:noreply, EnvironmentRemoval.choose(socket, name, shown)}
  end

  # A crafted event, with no name or one that is not text, opens nothing.
  def handle_event(action, _params, socket) when action in ["choose_removal", "cancel_removal"],
    do: {:noreply, EnvironmentRemoval.cancel(socket)}

  def handle_event("remove_environment", params, socket) do
    scope = socket.assigns.current_scope

    # Who may remove what is asked again in each case, for a right lost since the list was read.
    shown = EnvironmentRemoval.shown(socket, params)

    case EnvironmentRemoval.remove(scope, params, &offered?(scope, &1), shown) do
      {:removed, removed} ->
        {:noreply,
         socket
         |> put_flash(:info, removed(removed))
         |> assign(removable: nil, removing: nil, removing_id: nil, removal_refused: nil)
         |> load()}

      # The name typed is said wrong under its field, in the list read again.
      {:confirm, name, said} ->
        {:noreply, socket |> assign(removable: nil, removal_refused: {name, said}) |> load()}

      # In the flash for an environment the list offers no Remove for, as only a crafted event
      # names, and for any other refusal.
      {:refused, said} ->
        {:noreply,
         socket
         |> put_flash(:error, said)
         |> assign(removable: nil, removal_refused: nil)
         |> load()}
    end
  end

  @doc """
  Why the name typed to remove the environment `name` was refused, from a page's
  `removal_refused`, or nil when it was not.
  """
  @spec refused_name({String.t(), String.t()} | nil, String.t()) :: String.t() | nil
  def refused_name({name, said}, name), do: said
  def refused_name(_refused, _name), do: nil

  @doc """
  Removes the environment `params` names as `name`, once `remove[confirm]` is its name (D-100),
  for a page that lists environments with their Remove: the removed environment, or the sentence
  for its refusal, as `{:confirm, environment, sentence}` when it is the name typed that was
  wrong. The decision asks who may.
  `shown` is the id of the environment a page showed under that name: it removes that one alone,
  and none when `shown` is nil.
  """
  @spec remove_named(Ehos.Accounts.Scope.t(), map(), Ecto.UUID.t() | nil) ::
          {:ok, Environment.t()}
          | {:error, String.t() | {:confirm, Environment.t(), String.t()}}
  def remove_named(scope, %{"name" => name} = params, shown) when is_binary(name) do
    with :ok <- Environments.may_read(scope, "environment.remove"),
         %Environment{} = environment <- Environments.visible_named(scope, name),
         %Environment{} <- the_one_shown(environment, shown) do
      removed_named(scope, environment, params)
    else
      nil -> {:error, refusal(:not_found)}
      {:error, reason} -> {:error, refusal(reason)}
    end
  end

  def remove_named(_scope, _params, _shown), do: {:error, refusal(:not_found)}

  # #1255: a name is free again once its environment is removed, so the environment of that name
  # now is removed only when it is the one the page showed; another made since, or a removal that
  # names none, no longer exists as far as the page is concerned.
  defp the_one_shown(%Environment{id: id} = environment, id), do: environment
  defp the_one_shown(_environment, _shown), do: nil

  defp removed_named(scope, environment, params) do
    case EnvironmentLifecycle.remove(scope, environment, confirmed(params)) do
      {:ok, removed} ->
        {:ok, removed}

      {:error, :confirmation_required} ->
        {:error, {:confirm, environment, refusal(:confirmation_required)}}

      {:error, reason} ->
        {:error, refusal(reason)}
    end
  end

  # D-100: only text is the name typed; anything else a crafted request sends is refused as none.
  defp confirmed(%{"remove" => %{"confirm" => confirm}}) when is_binary(confirm), do: confirm
  defp confirmed(_params), do: nil

  @doc """
  The ids of `environments` that this page offers to remove: the ephemeral ones of an application
  that `scope` may remove (D-100). One of no application is removed on its own page, which says
  whose deployments go with it (D-133).
  """
  @spec removable(Ehos.Accounts.Scope.t(), [Environment.t()]) :: MapSet.t(Ecto.UUID.t())
  def removable(scope, environments) do
    for %Environment{type: :ephemeral, application_id: application} = environment <- environments,
        application != nil,
        Environments.remove?(scope, environment),
        into: MapSet.new(),
        do: environment.id
  end

  @doc """
  The ids of `environments` that `scope` may remove on their own page alone: the ephemeral ones of
  no application, whose page says whose deployments go with them (D-133). A list links to that
  page where `removable/2` offers no Remove (D-156).
  """
  @spec removable_on_own_page(Ehos.Accounts.Scope.t(), [Environment.t()]) ::
          MapSet.t(Ecto.UUID.t())
  def removable_on_own_page(scope, environments) do
    case for %Environment{type: :ephemeral, application_id: nil} = e <- environments, do: e do
      [] -> MapSet.new()
      # Who may remove one of no application may remove each (D-133): asked once.
      [first | _] = own -> if Environments.remove?(scope, first), do: ids(own), else: MapSet.new()
    end
  end

  defp ids(environments), do: MapSet.new(environments, & &1.id)

  @doc "What a page says once it removed `environment`."
  @spec removed(Environment.t()) :: String.t()
  def removed(%Environment{name: name}),
    do: "You removed the environment #{name}. The operator now deletes its namespace."

  # D-98: an ephemeral environment from its application, template and hours; any other as before.
  defp create(scope, %{"type" => "ephemeral"} = params) do
    EnvironmentLifecycle.create_ephemeral(scope, %{
      "name" => params["name"],
      "application" => params["application"],
      "template" => params["template"],
      "expires_in" => Ephemeral.seconds_from_hours(params["hours"]),
      "template_entries" => params["template_entries"] != "false"
    })
  end

  defp create(scope, params), do: EnvironmentLifecycle.create(scope, params)

  # What the form chose for an ephemeral environment, over what it offers first (the default
  # template), keeping only text: a crafted request may send anything.
  defp chosen_ephemeral(socket, params) do
    given =
      for {key, value} <-
            Map.take(params, ["application", "template", "hours", "template_entries"]),
          is_binary(value),
          into: %{},
          do: {key, value}

    Map.merge(socket.assigns.initial, given)
  end

  # The resources an environment of `type` may take as its default (D-57), read again only when
  # the type changes, and only for someone who is offered them.
  defp choosing(socket, type) do
    environment = %Environment{type: type}
    serves = Resources.serves(environment)

    cond do
      socket.assigns[:serves] == serves ->
        socket

      socket.assigns.manage_resources? ->
        assign(socket, serves: serves, bindable: Resources.bindable(environment))

      true ->
        assign(socket, serves: serves, bindable: [])
    end
  end

  # D-54: the default is chosen with the environment, and bound as a decision of its own once the
  # environment exists. A refused binding leaves the environment without one, which its page can
  # bind.
  # The resource the form chose, as text: a crafted request may send anything there.
  defp chosen(%{"resource" => id}) when is_binary(id), do: id
  defp chosen(_params), do: ""

  defp created(socket, environment, id) do
    made =
      "You created the environment #{environment.name}. The operator now makes its namespace."

    case Resources.bind_chosen_default(socket.assigns.current_scope, environment, id) do
      :none ->
        made

      {:ok, _binding, resource} ->
        made <> " Its default resource is #{resource.name}."

      {:error, reason} ->
        made <> " EHOS did not set its default resource. " <> ResourcesLive.refusal(reason)
    end
  end

  defp offered?(scope, environment),
    do: MapSet.member?(removable(scope, [environment]), environment.id)

  defp load(socket) do
    environments = Environments.list_environments_with_applications()
    statuses = socket.assigns.statuses
    {socket, removable, on_own_page} = removable_cached(socket, environments)

    rows =
      for environment <- environments do
        %{
          id: environment.id,
          environment: environment,
          state: state(statuses, environment.name),
          removable?: MapSet.member?(removable, environment.id),
          on_own_page?: MapSet.member?(on_own_page, environment.id)
        }
      end

    socket
    |> assign(:unknown?, match?({:error, _}, statuses))
    |> assign(:count, length(rows))
    |> stream(:environments, rows, reset: true)
    # Its typed removal goes with an environment removed, made again under its name (#1255), or no
    # longer the person's to remove.
    |> still_removable(rows)
  end

  defp still_removable(%{assigns: %{removing_id: id}} = socket, rows) do
    if id != nil and Enum.any?(rows, &(&1.removable? and &1.environment.id == id)),
      do: socket,
      else: EnvironmentRemoval.cancel(socket)
  end

  # Who may remove what is asked again only when the environments listed change, not on each
  # refresh of their states; the decision asks again in any case.
  defp removable_cached(socket, environments) do
    ids = MapSet.new(environments, & &1.id)

    case socket.assigns[:removable] do
      {^ids, removable, on_own_page} ->
        {socket, removable, on_own_page}

      _other ->
        scope = socket.assigns.current_scope
        removable = removable(scope, environments)
        on_own_page = removable_on_own_page(scope, environments)
        {assign(socket, :removable, {ids, removable, on_own_page}), removable, on_own_page}
    end
  end

  @doc """
  The sentence the Environments and environment pages say for a refusal, which EHOS's API answers
  with too.
  """
  @spec refusal(
          atom()
          | {:schema_too_long, [String.t()]}
          | {:too_many_for_application | :too_many_ephemeral, EnvironmentLifecycle.at_count()}
        ) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot make this change to the environment. A production environment needs " <>
        "ehos.environment.manage on the whole platform, and " <>
        "ehos.environment.remove_production there to remove it. An ephemeral environment " <>
        "needs ehos.application.deploy on its application, or ehos.environment.manage on the " <>
        "whole platform if it belongs to no application. Ask a person who manages role " <>
        "bindings for a role that grants the capability that you need."

  def refusal(:application_required),
    do: "An ephemeral environment belongs to one application. Name the application."

  def refusal(:no_application), do: "No application has that name."

  def refusal(:no_template),
    do:
      "No environment template has that name, or the installation has no default " <>
        "environment template. Add one on the Environment templates page."

  def refusal(:name_not_its_own),
    do:
      "A pipeline can create only environments named <application>-<anything>, such as " <>
        "ledger-pr-12. The pipeline run of a pull request can create only " <>
        "<application>-pr-<number>."

  def refusal(:not_ephemeral),
    do: "Only an ephemeral environment expires. You cannot extend this environment."

  def refusal(:ephemeral),
    do:
      "An ephemeral environment gets its quota and limits from its environment template. " <>
        "Change them on the Environment templates page."

  def refusal(:expiry_too_long),
    do:
      "An ephemeral environment lives at most #{Ephemeral.settings().max_hours} " <>
        "hours at a time. Extend it again later."

  def refusal(:invalid_expiry),
    do:
      "The expiry is not a whole number in range. In the console, give hours from 1. " <>
        "In the API, give expires_in in seconds from 60."

  def refusal({:too_many_for_application, %{cap: cap}}),
    do:
      "This application has the maximum number of ephemeral environments: #{cap}. " <>
        "Remove one, then try again."

  def refusal({:too_many_ephemeral, %{cap: cap}}),
    do:
      "The installation has the maximum number of ephemeral environments: #{cap}. " <>
        "Remove one, then try again."

  def refusal(:template_above_ceiling),
    do:
      "The quota or limits of the environment template are more than the installation now " <>
        "allows. Change the environment template first."

  def refusal(:confirmation_required), do: "Type the environment's name to remove it."

  def refusal(:being_removed),
    do: "The cluster still removes an environment of that name. Try again later."

  def refusal(:in_use),
    do:
      "Other records still use this environment. Remove its deployments, role bindings, " <>
        "versions, resource bindings, secrets and mapped domains first."

  def refusal(:not_found), do: "That environment no longer exists."

  def refusal(:cluster_refused),
    do:
      "EHOS changed nothing. The cluster refused the change, or EHOS could not reach it. " <>
        "Try again later."

  def refusal({:schema_too_long, schemas}),
    do:
      "That name makes the database schema of an application too long" <>
        if(schemas == [],
          do: "",
          else:
            ": #{Resources.listed(schemas)} would be longer than " <>
              "#{Resources.max_schema_length()} characters"
        ) <>
        ". Give the environment a name of at most " <>
        "#{Resources.longest_environment_name()} characters."
end
