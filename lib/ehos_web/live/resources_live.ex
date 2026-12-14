defmodule EhosWeb.ResourcesLive do
  @moduledoc """
  The installation's tab Resources (D-223), at `/installation/resources`. It shows the register of
  data resources (D-54) and sets a resource's class: each resource the chart lists, its kind, where
  it is, its PostgreSQL version, whether it serves production environments or non-production ones
  (D-57), and for a database outside the installation the state of its last check and when it ran
  (D-170). Each name leads to the resource's page, `EhosWeb.ResourceLive`.

  Whoever holds a platform capability at any scope may see it, as the environments, whose pages
  name the resources they bind. Setting a resource's class needs `ehos.resource.manage` on
  the whole platform: the form, at `?classify=<name>` in the head of the list, is shown only to its
  holders, and only for a resource whose class is not set, since it is set once. `Ehos.Resources.classify/3` checks both again.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.InstallationComponents
  import EhosWeb.ResourceComponents

  alias Ehos.Resources
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.Forms

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="resources" />

      <.table_card id="resources" title="Resources" count={@count}>
        <:description>
          A resource is a PostgreSQL database that the chart lists and EHOS registers: an instance
          in the installation, or a database outside it, which the operator checks every hour. An
          application that needs a database gets a schema of its own on a resource in each
          environment. A resource serves production environments or non-production environments,
          not both. Thus a candidate cannot reach the data of production.
          <.docs_link path="architecture/operation/resources-and-schemas.md">
            Resources and schemas
          </.docs_link>
        </:description>
        <:form :if={@classifying}>
          <p id="classify-explained" class="mb-3 text-sm">
            Set the class of <span class="font-mono">{@classifying.name}</span>. The class says if
            the resource serves production environments or non-production environments. You cannot
            change the class after you set it.
          </p>
          <.form for={@classify_form} id="classify-form" phx-submit="classify">
            <input type="hidden" name="resource[id]" value={@classifying.id} />
            <.input
              field={@classify_form[:serves]}
              id="classify-serves"
              type="select"
              label="Class"
              options={[
                {"Non-production environments", "non_production"},
                {"Production environments", "production"}
              ]}
            />
            <div class="flex flex-wrap gap-2">
              <.button
                variant="primary"
                id="classify-button"
                phx-disable-with="Setting..."
                data-confirm={"Set the class of #{@classifying.name}? You cannot change the class later."}
              >
                Set class
              </.button>
              <.button id="back-to-resources" patch={~p"/installation/resources"}>Cancel</.button>
            </div>
          </.form>
        </:form>
        <:empty>
          <span id="no-resources">
            No resources. EHOS registers the resources that the chart lists under
            <code>dataResources</code>
            when the installation administrator installs or upgrades EHOS.
          </span>
        </:empty>
        <.table
          id="resource-list"
          rows={@streams.resources}
          align="middle"
          row_link={
            fn {_id, resource} -> {:navigate, ~p"/installation/resources/#{resource.name}"} end
          }
          row_label={fn {_id, resource} -> resource.name end}
        >
          <:col :let={{id, resource}} label="Name">
            <span class="font-mono text-fg">{resource.name}</span>
            <span :if={not resource.listed} id={"#{id}-not-listed"} class="block text-xs">
              The chart no longer lists it.
            </span>
          </:col>
          <:col :let={{_id, resource}} label="Kind">{resource.kind}</:col>
          <:col :let={{id, resource}} label="Where">
            <span id={"#{id}-provider"}>{provider(resource)}</span>
            <span :if={address(resource)} id={"#{id}-address"} class="block font-mono text-xs">
              {address(resource)}
            </span>
          </:col>
          <:col :let={{_id, resource}} label="Version">PostgreSQL {resource.version}</:col>
          <:col :let={{id, resource}} label="Check">
            <span :if={check = @checks[resource.name]} class="flex flex-col items-start gap-1">
              <.check_badge id={"#{id}-check"} check={check} />
              <span :if={check.checked_at} id={"#{id}-checked-at"} class="eh-record">
                {Format.at(check.checked_at)}
              </span>
            </span>
          </:col>
          <:col :let={{id, resource}} label="Serves">
            <span :if={resource.serves} id={"#{id}-serves"}>{serves(resource.serves)}</span>
            <span :if={is_nil(resource.serves) and not @manage?} id={"#{id}-serves"}>
              Not set yet
            </span>
            <.button
              :if={is_nil(resource.serves) and @manage?}
              id={"#{id}-classify"}
              class="btn btn-secondary btn-sm"
              patch={~p"/installation/resources?#{[classify: resource.name]}"}
            >
              Set class
            </.button>
          </:col>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:manage?, Resources.manage?(socket.assigns.current_scope))
     |> assign(:classifying, nil)
     |> assign(:checks, %{})
     |> assign(:count, 0)
     |> stream(:resources, [])}
  end

  # `?classify=<name>` opens the form for a resource whose class is not set, in the head of the
  # list, for whoever may set it. The list is read again each time.
  @impl true
  def handle_params(params, _uri, socket) do
    classifying =
      with true <- socket.assigns.manage?,
           name when is_binary(name) <- params["classify"],
           %{serves: nil} = resource <- Resources.get_resource_by_name(name) do
        resource
      else
        _not_offered -> nil
      end

    # Opened afresh, with nothing said of an earlier resource.
    socket =
      socket
      |> assign(:classifying, classifying)
      |> assign(:classify_form, classify_form(%{"serves" => "non_production"}))

    cond do
      classifying ->
        {:noreply, load(socket)}

      # #688: a class form not offered, to this person or for this resource, is the list.
      Map.has_key?(params, "classify") ->
        {:noreply, push_patch(socket, to: ~p"/installation/resources")}

      true ->
        {:noreply, load(socket)}
    end
  end

  @impl true
  # A crafted request may lack a field or give one of another type: a resource it names is still
  # classified as a decision, which checks the capability and records a refusal (D-39).
  def handle_event("classify", params, socket) do
    case Resources.get_resource(given(params, "id")) do
      nil ->
        {:noreply,
         socket
         |> assign(:classify_form, classify_form(params["resource"]))
         |> put_flash(:error, "That resource is not registered.")}

      resource ->
        classified(socket, resource, params)
    end
  end

  defp classified(socket, resource, params) do
    case Resources.classify(socket.assigns.current_scope, resource, given(params, "serves")) do
      {:ok, classified} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "You set the class of #{classified.name}: it serves #{serves(classified.serves)}."
         )
         |> push_patch(to: ~p"/installation/resources")}

      # A class set meanwhile, or a capability gone, leaves nothing to set here: the list says
      # what it is.
      {:error, reason} when reason in [:already_set, :forbidden] ->
        {:noreply,
         socket
         |> put_flash(:error, refusal(reason))
         |> assign(:manage?, Resources.manage?(socket.assigns.current_scope))
         |> push_patch(to: ~p"/installation/resources")}

      # A class that is neither is said under the choice while the form is shown.
      {:error, :invalid} ->
        {:noreply, refused_class(socket, refusal(:invalid), params["resource"])}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:classify_form, classify_form(params["resource"]))
         |> put_flash(:error, refusal(reason))
         |> load()}
    end
  end

  defp classify_form(params, errors \\ []),
    do: Forms.form(%{serves: :string}, params, as: :resource, errors: errors)

  defp refused_class(%{assigns: %{classifying: %{}}} = socket, refusal, given),
    do: assign(socket, :classify_form, classify_form(given, serves: refusal))

  defp refused_class(socket, refusal, _given),
    do: socket |> put_flash(:error, refusal) |> load()

  defp given(%{"resource" => %{} = resource}, field) do
    case resource[field] do
      value when is_binary(value) -> value
      _missing_or_not_text -> ""
    end
  end

  defp given(_params, _field), do: ""

  defp load(socket) do
    resources = Resources.list_resources()

    socket
    |> assign(:checks, Resources.checks(resources))
    |> assign(:count, length(resources))
    |> stream(:resources, resources, reset: true)
  end

  @doc false
  @spec serves(Ehos.Resources.Resource.serves()) :: String.t()
  def serves(:production), do: "production environments"
  def serves(:non_production), do: "non-production environments"

  @doc """
  The sentence the Resources page says for a refusal, which EHOS's API answers with too.
  """
  @spec refusal(atom() | {:schema_too_long_elsewhere, [String.t()]} | Ecto.Changeset.t()) ::
          String.t()
  def refusal(:forbidden),
    do:
      "You cannot manage resources. " <>
        "Ask a person who manages role bindings for a role that grants ehos.resource.manage."

  def refusal(:already_set),
    do: "The class of that resource is already set. You cannot change it."

  def refusal(:invalid),
    do:
      "That class is not valid. " <>
        "Choose production environments or non-production environments."

  def refusal(:not_found), do: "That environment or resource no longer exists."

  def refusal(:not_classified),
    do: "The class of that resource is not set. Set it on the Resources page first."

  def refusal(:not_listed),
    do:
      "The chart no longer lists that resource, so you cannot bind it. " <>
        "The installation administrator lists it again under dataResources in the chart's values " <>
        "and upgrades EHOS. Then bind it again."

  def refusal(:gone),
    do:
      "The chart marks that database gone for good, so you cannot bind it. Choose another " <>
        "resource."

  def refusal(:across_the_line),
    do:
      "A production environment can use only a resource that serves production environments. " <>
        "Any other environment can use only a resource that serves non-production environments."

  def refusal(:used),
    do: "A deployment has used this resource binding. You cannot change or remove it."

  def refusal(:deploying),
    do:
      "A deployment of this application is in progress here. Start again without data once it " <>
        "is active or has failed."

  def refusal(:not_outside),
    do:
      "Only an application's resource binding to a database outside the installation can start " <>
        "again without data."

  def refusal(:not_its_environment),
    do:
      "That is an ephemeral environment of another application. " <>
        "It holds nothing of this application."

  def refusal(:schema_taken),
    do:
      "Another resource binding has that schema name. " <>
        "Give the application or the environment another name."

  def refusal(:schema_too_long),
    do:
      "The name of the schema, ehos_<application>_<environment>, would be longer than " <>
        "#{Resources.max_schema_length()} characters."

  def refusal(:schema_reserved),
    do: "PostgreSQL reserves that schema name for itself: pg_… or information_schema."

  def refusal(:schema_too_long_elsewhere), do: refusal({:schema_too_long_elsewhere, []})

  def refusal({:schema_too_long_elsewhere, environments}),
    do:
      "This is the first resource binding of the application. Its schema would be longer than " <>
        "#{Resources.max_schema_length()} characters in " <>
        if(environments == [],
          do: "another environment.",
          else: Resources.listed(environments) <> "."
        )

  def refusal(%Ecto.Changeset{}),
    do: "The resource binding changed while you edited it. Try again."
end
