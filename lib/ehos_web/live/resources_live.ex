defmodule EhosWeb.ResourcesLive do
  @moduledoc """
  The register of data resources (D-54): each resource the chart installs, its kind, provider and
  PostgreSQL version, and whether it serves production environments or non-production ones
  (D-57).

  Whoever holds a platform capability at any scope may see it, as the environments, whose pages
  name the resources they bind (D-82). Setting a
  resource's class needs `ehos.resource.manage` on the whole platform: the form is shown only to
  its holders, and only for a resource whose class is not set, since it is set once.
  `Ehos.Resources.classify/3` checks both again.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Resources

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Resources
        <:subtitle>
          What satisfies an application's needs. The chart installs each one, and EHOS registers it.
        </:subtitle>
      </.header>

      <.table id="resources" rows={@streams.resources}>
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
          <.form
            :if={is_nil(resource.serves) and @manage?}
            for={@classify_form}
            id={"#{id}-classify"}
            phx-submit="classify"
            class="flex items-end gap-2"
          >
            <input type="hidden" name="resource[id]" value={resource.id} />
            <.input
              name="resource[serves]"
              id={"#{id}-serves-select"}
              type="select"
              value="non_production"
              label="Serves"
              options={[
                {"Non-production environments", "non_production"},
                {"Production environments", "production"}
              ]}
            />
            <.button
              id={"#{id}-classify-button"}
              phx-disable-with="Setting..."
              data-confirm="A resource's class is set once and never changes. Set it?"
            >
              Set
            </.button>
          </.form>
        </:col>
      </.table>

      <p :if={@count == 0} id="no-resources" class="text-sm">
        No resource is registered. The chart's list, under <code>dataResources</code>, is
        registered when EHOS is installed or upgraded.
      </p>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:manage?, Resources.manage?(socket.assigns.current_scope))
     |> assign(:classify_form, to_form(%{}, as: :resource))
     |> load()}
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
             |> load()}

          {:error, reason} ->
            {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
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
    |> assign(:count, length(resources))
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
