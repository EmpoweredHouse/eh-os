defmodule EhosWeb.ResourcesLive do
  @moduledoc """
  The register of data resources (D-54): each resource the chart installs, its kind, provider and
  PostgreSQL version, and whether it serves production environments or non-production ones
  (D-57).

  Whoever holds a platform capability at any scope may see it, as the environments, whose pages
  name the resources they bind (D-82). Setting a resource's class needs `ehos.resource.manage` on
  the whole platform: the form, at `?classify=<name>` in the list's place, is shown only to its
  holders, and only for a resource whose class is not set, since it is set once. `Ehos.Resources.classify/3` checks both again.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Resources

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header :if={@classifying}>
        Set <span class="font-mono">{@classifying.name}</span>'s class
        <:subtitle>
          Whether it serves production environments or non-production ones. It is set once and
          never changes (D-57).
          <.link id="back-to-resources" patch={~p"/resources"} class="underline">
            Back to the resources
          </.link>
        </:subtitle>
      </.header>

      <.form
        :if={@classifying}
        for={@classify_form}
        id="classify-form"
        phx-submit="classify"
      >
        <input type="hidden" name="resource[id]" value={@classifying.id} />
        <.input
          name="resource[serves]"
          id="classify-serves"
          type="select"
          label="It serves"
          value="non_production"
          options={[
            {"Non-production environments", "non_production"},
            {"Production environments", "production"}
          ]}
        />
        <.button
          variant="primary"
          id="classify-button"
          phx-disable-with="Setting..."
          data-confirm="A resource's class is set once and never changes. Set it?"
        >
          Set
        </.button>
      </.form>

      <.header :if={is_nil(@classifying)}>
        Resources
        <:subtitle>
          What satisfies an application's needs: the PostgreSQL instances the chart installs and
          EHOS registers, on which an application that asks for a database gets a schema of its own
          in each environment.
          A resource serves production environments or non-production ones, never both, so a
          candidate never reaches production's data.
          <.docs_link path="architecture/operation/resources-and-schemas.md">
            Resources and schemas
          </.docs_link>
        </:subtitle>
      </.header>

      <.table
        :if={is_nil(@classifying)}
        id="resources"
        rows={@streams.resources}
        align="middle"
      >
        <:col :let={{_id, resource}} label="Name">
          <span class="font-mono">{resource.name}</span>
        </:col>
        <:col :let={{_id, resource}} label="Kind">{resource.kind}</:col>
        <:col :let={{_id, resource}} label="Provider">{resource.provider}</:col>
        <:col :let={{_id, resource}} label="Version">PostgreSQL {resource.version}</:col>
        <:col :let={{id, resource}} label="Serves">
          <span :if={resource.serves} id={"#{id}-serves"}>{serves(resource.serves)}</span>
          <span :if={is_nil(resource.serves) and not @manage?} id={"#{id}-serves"}>
            Not set yet
          </span>
          <.button
            :if={is_nil(resource.serves) and @manage?}
            id={"#{id}-classify"}
            class="btn btn-secondary btn-sm"
            patch={~p"/resources?#{[classify: resource.name]}"}
          >
            Set its class
          </.button>
        </:col>
        <:empty>
          <span id="no-resources">
            No resource is registered. The chart's list, under <code>dataResources</code>, is
            registered when EHOS is installed or upgraded.
          </span>
        </:empty>
      </.table>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:manage?, Resources.manage?(socket.assigns.current_scope))
     |> assign(:classify_form, to_form(%{}, as: :resource))
     |> assign(:classifying, nil)
     |> stream(:resources, [])}
  end

  # `?classify=<name>` opens the form for a resource whose class is not set, in place of the list,
  # for whoever may set it. The list is read whenever it is shown: what was streamed to it while the
  # form stood in its place is gone.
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

    socket = assign(socket, :classifying, classifying)

    cond do
      classifying -> {:noreply, socket}
      # #688: a class form not offered, to this person or for this resource, is the list.
      Map.has_key?(params, "classify") -> {:noreply, push_patch(socket, to: ~p"/resources")}
      true -> {:noreply, load(socket)}
    end
  end

  @impl true
  # A crafted request may lack a field or give one of another type: a resource it names is still
  # classified as a decision, which checks the capability and records a refusal (D-39).
  def handle_event("classify", params, socket) do
    case Resources.get_resource(given(params, "id")) do
      nil ->
        {:noreply, put_flash(socket, :error, "That resource is not registered.")}

      resource ->
        case Resources.classify(socket.assigns.current_scope, resource, given(params, "serves")) do
          {:ok, classified} ->
            {:noreply,
             socket
             |> put_flash(:info, "#{classified.name} serves #{serves(classified.serves)}.")
             |> push_patch(to: ~p"/resources")}

          # A class set meanwhile, or a capability gone, leaves nothing to set here: the list says
          # what it is.
          {:error, reason} when reason in [:already_set, :forbidden] ->
            {:noreply,
             socket
             |> put_flash(:error, refusal(reason))
             |> assign(:manage?, Resources.manage?(socket.assigns.current_scope))
             |> push_patch(to: ~p"/resources")}

          {:error, reason} ->
            {:noreply,
             socket
             |> put_flash(:error, refusal(reason))
             |> then(&if(&1.assigns.classifying, do: &1, else: load(&1)))}
        end
    end
  end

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
    |> stream(:resources, resources, reset: true)
  end

  @doc false
  @spec serves(Ehos.Resources.Resource.serves()) :: String.t()
  def serves(:production), do: "production environments"
  def serves(:non_production), do: "non-production environments"

  @doc false
  @spec refusal(atom() | {:schema_too_long_elsewhere, [String.t()]} | Ecto.Changeset.t()) ::
          String.t()
  def refusal(:forbidden), do: "Classifying and binding resources needs ehos.resource.manage."
  def refusal(:already_set), do: "That resource's class is set already, and never changes."
  def refusal(:invalid), do: "A resource serves production environments or non-production ones."
  def refusal(:not_found), do: "That environment or resource no longer exists."

  def refusal(:not_classified),
    do: "That resource's class is not set yet: set it on the Resources page first."

  def refusal(:across_the_line),
    do:
      "A production environment binds only a resource serving production, and any other only " <>
        "one serving non-production (D-57)."

  def refusal(:used), do: "A deployment has used this binding, so it does not move."

  def refusal(:not_its_environment),
    do:
      "That is an ephemeral environment of another application, which holds nothing of this one."

  def refusal(:schema_taken),
    do: "Another binding has that schema's name. Name the application or environment otherwise."

  def refusal(:schema_too_long),
    do:
      "The schema's name, ehos_<application>_<environment>, would be longer than " <>
        "#{Resources.max_schema_length()} characters."

  def refusal(:schema_reserved),
    do:
      "The schema's name would be one PostgreSQL reserves for itself: pg_… or information_schema."

  def refusal(:schema_too_long_elsewhere), do: refusal({:schema_too_long_elsewhere, []})

  def refusal({:schema_too_long_elsewhere, environments}),
    do:
      "This is the application's first binding, and its schema would be longer than " <>
        "#{Resources.max_schema_length()} characters in " <>
        if(environments == [],
          do: "another environment.",
          else: Resources.listed(environments) <> "."
        )

  def refusal(%Ecto.Changeset{}), do: "The binding changed meanwhile. Try again."
end
