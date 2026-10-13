defmodule EhosWeb.TemplatesLive do
  @moduledoc """
  The templates ephemeral environments are made from (D-98): each one's default resource for a
  kind of need, its seed profile, and which one is the installation's default.

  Whoever may see the environments may see the templates (D-82). Changing them needs
  `ehos.environment.manage` on the whole platform: the forms are shown only to its holders, and
  `Ehos.Environments.Templates` checks it again. Only resources serving non-production are offered,
  and the decision refuses any other (D-57).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Environments.{Template, Templates}
  alias Ehos.Resources
  alias EhosWeb.ResourcesLive

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Templates
        <:subtitle>
          What an ephemeral environment is made from: its default resources and its seed profile.
        </:subtitle>
      </.header>

      <.table id="templates" rows={@streams.templates} align="middle">
        <:col :let={{id, template}} label="Name">
          <span class="font-mono">{template.name}</span>
          <span :if={template.default} id={"#{id}-default"} class="ml-2 text-sm text-fg-tertiary">
            default
          </span>
        </:col>
        <:col :let={{id, template}} label="Seed profile">
          <span id={"#{id}-seed-profile"}>{template.seed_profile || "None"}</span>
        </:col>
        <:col :let={{id, template}} label="Resources">
          <ul id={"#{id}-bindings"} class="space-y-1">
            <li :for={binding <- template.bindings} id={"#{id}-binding-#{binding.kind}"}>
              {binding.kind}: <span class="font-mono">{binding.resource.name}</span>
              <.button
                :if={@manage?}
                id={"#{id}-unbind-#{binding.kind}"}
                class="btn btn-ghost btn-xs"
                phx-click="unbind"
                phx-value-template={template.name}
                phx-value-kind={binding.kind}
              >
                Remove
              </.button>
            </li>
            <li :if={template.bindings == []} class="text-fg-tertiary">None yet</li>
          </ul>
          <.form
            :if={@manage? and @bindable != []}
            for={@bind_form}
            id={"#{id}-bind"}
            phx-submit="bind"
            class="mt-2 flex items-center gap-2"
          >
            <input type="hidden" name="binding[template]" value={template.name} />
            <select
              name="binding[resource]"
              id={"#{id}-bind-resource"}
              class="select select-sm min-w-0 flex-1"
              aria-label="Resource"
            >
              {Phoenix.HTML.Form.options_for_select(Enum.map(@bindable, &{&1.name, &1.name}), nil)}
            </select>
            <.button id={"#{id}-bind-button"} class="btn btn-secondary btn-sm">Name</.button>
          </.form>
        </:col>
        <:col :let={{id, template}} :if={@manage?} label="">
          <div class="flex gap-2">
            <.button
              :if={not template.default}
              id={"#{id}-make-default"}
              class="btn btn-secondary btn-sm"
              phx-click="make_default"
              phx-value-template={template.name}
            >
              Make default
            </.button>
            <.button
              id={"#{id}-remove"}
              class="btn btn-ghost btn-sm"
              phx-click="remove"
              phx-value-template={template.name}
              data-confirm="Environments made from it keep what they were made with. Remove it?"
            >
              Remove
            </.button>
          </div>
        </:col>
        <:empty>
          <span id="no-templates">
            There are no templates yet. An ephemeral environment is made from one.
          </span>
        </:empty>
      </.table>

      <section :if={@manage?} class="space-y-3">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Create a template</h2>
        <.form for={@form} id="template-form" phx-change="validate" phx-submit="create">
          <.input
            field={@form[:name]}
            type="text"
            label={"Name, at most #{Template.max_name_length()} characters"}
            autocomplete="off"
          />
          <.input
            field={@form[:seed_profile]}
            type="text"
            label="Seed profile, handed to each application's seed (optional)"
            autocomplete="off"
          />
          <.input field={@form[:default]} type="checkbox" label="The installation's default" />
          <.button variant="primary" id="create-template" phx-disable-with="Creating...">
            Create
          </.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
     |> assign(:bind_form, to_form(%{}, as: :binding))
     |> assign(:form, to_form(Templates.change_template()))
     |> load()}
  end

  @impl true
  def handle_event("validate", %{"template" => %{} = params}, socket) do
    changeset = params |> Templates.change_template() |> Map.put(:action, :validate)
    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("create", %{"template" => %{} = params}, socket) do
    case Templates.create(socket.assigns.current_scope, params) do
      {:ok, template} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{template.name}.")
         |> assign(:form, to_form(Templates.change_template()))
         |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(Map.put(changeset, :action, :insert)))}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  # A crafted request may name anything. The capability is asked first, and a refusal recorded with
  # what was given, as the API does; then a template or resource that is not there is said so, and
  # one that is goes to the decision, which asks again (D-39).
  def handle_event("make_default", params, socket) do
    with_template(socket, "environment_template.update", params, fn template ->
      Templates.update(socket.assigns.current_scope, template, %{"default" => true})
      |> said(socket, &"#{&1.name} is the default.")
    end)
  end

  def handle_event("remove", params, socket) do
    with_template(socket, "environment_template.remove", params, fn template ->
      Templates.remove(socket.assigns.current_scope, template)
      |> said(socket, &"Removed #{&1.name}.")
    end)
  end

  def handle_event("bind", %{"binding" => %{} = params}, socket) do
    with_template(socket, "environment_template.bind", params, fn template ->
      case Resources.get_resource_by_name(text(params, "resource")) do
        nil ->
          {:noreply, put_flash(socket, :error, "That resource is not registered.")}

        resource ->
          Templates.bind(socket.assigns.current_scope, template, resource)
          |> said(socket, &"#{template.name} binds #{&1.kind} needs to #{resource.name}.")
      end
    end)
  end

  def handle_event("unbind", params, socket) do
    with_template(socket, "environment_template.unbind", params, fn template ->
      Templates.unbind(socket.assigns.current_scope, template, text(params, "kind"))
      |> said(socket, &"#{template.name} no longer names a #{&1.kind} resource.")
    end)
  end

  # Anything else a crafted request sends: answered, never a crash.
  def handle_event(_event, _params, socket),
    do: {:noreply, put_flash(socket, :error, "That request was not understood.")}

  defp with_template(socket, action, params, fun) do
    name = text(params, "template")
    scope = socket.assigns.current_scope

    with :ok <- Templates.may_manage(scope, action, given(action, name, params)),
         %Template{} = template <- Templates.get_template_by_name(name) do
      fun.(template)
    else
      nil -> {:noreply, socket |> put_flash(:error, refusal(:not_found)) |> load()}
      {:error, reason} -> {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}
    end
  end

  # What the API records for the same refusal: a template it changes or removes by `name`, one it
  # binds in by `template`.
  defp given(action, name, _params)
       when action in ["environment_template.update", "environment_template.remove"],
       do: %{"name" => name}

  defp given(_action, _name, params), do: Map.take(params, ["template", "resource", "kind"])

  defp said({:ok, value}, socket, message),
    do: {:noreply, socket |> put_flash(:info, message.(value)) |> load()}

  defp said({:error, reason}, socket, _message),
    do: {:noreply, socket |> put_flash(:error, refusal(reason)) |> load()}

  defp text(params, field) when is_map(params) do
    case params[field] do
      value when is_binary(value) -> value
      _missing_or_not_text -> ""
    end
  end

  defp text(_params, _field), do: ""

  # The resources a template may name, read with the templates so a class set meanwhile is seen.
  defp load(socket) do
    bindable =
      if socket.assigns.manage?,
        do: Resources.bindable(%Environment{type: :ephemeral}),
        else: []

    socket
    |> assign(:bindable, bindable)
    |> stream(:templates, Templates.list_templates(), reset: true)
  end

  @doc false
  @spec refusal(atom() | Ecto.Changeset.t()) :: String.t()
  def refusal(:forbidden), do: "Changing templates needs ehos.environment.manage."
  def refusal(:not_found), do: "That template no longer exists."
  def refusal(:no_binding), do: "That template names no resource of that kind."

  def refusal(:across_the_line),
    do:
      "A template names only a resource serving non-production, so no environment made from it " <>
        "reaches production's data (D-57)."

  def refusal(:not_classified), do: ResourcesLive.refusal(:not_classified)

  def refusal(:default_taken),
    do: "Another template became the default meanwhile. Try again."

  def refusal(%Ecto.Changeset{}), do: "The template changed meanwhile. Try again."
end
