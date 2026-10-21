defmodule EhosWeb.TemplatesLive do
  @moduledoc """
  The templates ephemeral environments are made from (D-98): each one's default resource for a
  kind of need, its seed profile, its quota and limits over the installation's, and which one is
  the installation's default. `/templates` lists them, `/templates/new` creates one, and
  `/templates/:name/edit` changes one's quota, limits and resources.

  Whoever may see the environments may see the templates (D-82). Changing them needs
  `ehos.environment.manage` on the whole platform: the list's actions are shown only to its
  holders, the other two pages send anyone else back to the list, and
  `Ehos.Environments.Templates` checks it again. Only resources serving non-production are offered,
  and the decision refuses any other (D-57).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  alias Ehos.Cluster.Quota
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Environments.{Ephemeral, Template, Templates}
  alias Ehos.Resources
  alias EhosWeb.ResourcesLive

  @impl true
  def render(%{live_action: :new} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        New template
        <:subtitle>
          An ephemeral environment made from it gets its quota, limits and seed profile.
          <.link navigate={~p"/templates"} class="underline">Back to the templates</.link>
        </:subtitle>
      </.header>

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
        <.quota_inputs
          prefix="template"
          id="template-quota"
          keys={@quota_keys}
          defaults={@default_quota}
          quota={if is_map(@form[:quota].value), do: @form[:quota].value, else: %{}}
          errors={@form[:quota].errors}
        />
        <.input
          field={@form[:limits]}
          type="textarea"
          value={limits_text(@form[:limits].value)}
          label="Limits, as a LimitRange's limits in JSON (empty: the installation's)"
        />
        <.button variant="primary" id="create-template" phx-disable-with="Creating...">
          Create
        </.button>
      </.form>
    </Layouts.app>
    """
  end

  def render(%{live_action: :edit} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        <span class="font-mono">{@template.name}</span>
        <:subtitle>
          Its quota, limits and resources, for the ephemeral environments made from it from now on.
          <.link navigate={~p"/templates"} class="underline">Back to the templates</.link>
        </:subtitle>
      </.header>

      <.section id="template-limits" title="Quota and limits">
        <:description>
          How much an ephemeral environment made from it from now on may request, at most the
          installation's ceiling, and the limits its containers get; what is left empty is the
          installation's.
        </:description>
        <.form for={@resources_form} id="template-resources-form" phx-submit="resources">
          <input type="hidden" name="resources[template]" value={@template.name} />
          <.quota_inputs
            prefix="resources"
            id="template-resources-quota"
            keys={@quota_keys}
            defaults={@default_quota}
            quota={@template.quota || %{}}
          />
          <.input
            name="resources[limits]"
            id="template-limits-input"
            type="textarea"
            label="Limits, as a LimitRange's limits in JSON (empty: the installation's)"
            value={limits_text(@template.limits)}
          />
          <.button variant="primary" id="template-resources-button">Save</.button>
        </.form>
      </.section>

      <.section id="template-resource-bindings" title="Resources">
        <:description>
          The resource an environment made from it gets for each kind of need. Only resources
          serving non-production are offered.
        </:description>
        <.table id="template-bindings" rows={@template.bindings} align="middle">
          <:col :let={binding} label="Kind">{binding.kind}</:col>
          <:col :let={binding} label="Resource">
            <span id={"template-binding-#{binding.kind}"} class="font-mono">
              {binding.resource.name}
            </span>
          </:col>
          <:col :let={binding} label="">
            <div class="flex justify-end">
              <.button
                id={"template-unbind-#{binding.kind}"}
                class="btn btn-ghost btn-sm"
                phx-click="unbind"
                phx-value-template={@template.name}
                phx-value-kind={binding.kind}
              >
                Remove
              </.button>
            </div>
          </:col>
          <:empty>It names no resource yet.</:empty>
        </.table>
        <.form
          :if={@bindable != []}
          for={@bind_form}
          id="template-bind"
          phx-submit="bind"
          class="form-row"
        >
          <input type="hidden" name="binding[template]" value={@template.name} />
          <div class="w-64">
            <.input
              name="binding[resource]"
              id="template-bind-resource"
              type="select"
              label="Resource"
              value={nil}
              options={Enum.map(@bindable, &{&1.name, &1.name})}
            />
          </div>
          <.button id="template-bind-button">Name it</.button>
        </.form>
      </.section>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Templates
        <:subtitle>
          What an ephemeral environment is made from: the resource it gets for each kind of need,
          the seed profile its applications fill their data with, and its quota and limits within
          the installation's. The installation's default is the template an environment is made
          from when none is named.
          <.docs_link path="architecture/operation/ephemeral-environments.md">
            Ephemeral environments and templates
          </.docs_link>
        </:subtitle>
        <:actions>
          <.button :if={@manage?} variant="primary" id="new-template" navigate={~p"/templates/new"}>
            New template
          </.button>
        </:actions>
      </.header>

      <.table id="templates" rows={@streams.templates} align="middle">
        <:col :let={{id, template}} label="Name">
          <span class="whitespace-nowrap font-mono">{template.name}</span>
          <span :if={template.default} id={"#{id}-default"} class="ml-2 text-sm text-fg-tertiary">
            default
          </span>
        </:col>
        <:col :let={{id, template}} label="Seed profile">
          <span id={"#{id}-seed-profile"}>{template.seed_profile || "None"}</span>
        </:col>
        <:col :let={{id, template}} label="Quota">
          <span id={"#{id}-quota"}>{quota_text(template.quota)}</span>
          <span :if={template.limits} id={"#{id}-limits"} class="block text-sm text-fg-tertiary">
            Limits of its own
          </span>
        </:col>
        <:col :let={{id, template}} label="Resources">
          <ul id={"#{id}-bindings"} class="space-y-1">
            <li :for={binding <- template.bindings} id={"#{id}-binding-#{binding.kind}"}>
              {binding.kind}: <span class="font-mono">{binding.resource.name}</span>
            </li>
            <li :if={template.bindings == []} class="text-fg-tertiary">None yet</li>
          </ul>
        </:col>
        <:col :let={{id, template}} :if={@manage?} label="">
          <div class="flex justify-end gap-2 whitespace-nowrap">
            <.button
              id={"#{id}-edit"}
              class="btn btn-secondary btn-sm"
              navigate={~p"/templates/#{template.name}/edit"}
            >
              Edit
            </.button>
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
              variant="danger"
              class="btn-sm"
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
    </Layouts.app>
    """
  end

  # D-98: one field for each key the ceiling names, the only keys a template may give, each showing
  # the installation's value; empty keeps it.
  attr :prefix, :string, required: true
  attr :id, :string, required: true
  attr :keys, :list, required: true
  attr :defaults, :map, required: true
  attr :quota, :map, required: true
  attr :errors, :list, default: []

  defp quota_inputs(assigns) do
    ~H"""
    <fieldset id={@id} class="space-y-2">
      <legend class="text-sm text-fg-secondary">
        Quota, each at most the installation's ceiling (empty: the installation's)
      </legend>
      <.input
        :for={key <- @keys}
        name={"#{@prefix}[quota][#{key}]"}
        id={"#{@id}-#{String.replace(key, ".", "-")}"}
        type="text"
        label={key}
        value={shown(@quota[key])}
        placeholder={@defaults[key]}
        autocomplete="off"
      />
      <p
        :for={{message, _opts} <- @errors}
        id={"#{@id}-error"}
        class="mt-1.5 text-[13px] text-error-ink"
      >
        {message}
      </p>
    </fieldset>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    settings = Ephemeral.settings()

    {:ok,
     socket
     |> assign(:manage?, Environments.manage?(socket.assigns.current_scope))
     |> assign(:quota_keys, settings.ceiling |> Map.keys() |> Enum.sort())
     |> assign(:default_quota, Quota.filled(settings.given_quota, settings.ceiling))
     |> assign(:bind_form, to_form(%{}, as: :binding))
     |> assign(:resources_form, to_form(%{}, as: :resources))
     |> assign(:template, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    case socket.assigns.live_action do
      :index ->
        {:noreply, socket |> assign(:page_title, "Templates") |> load()}

      # Changing them needs ehos.environment.manage: someone who may only see them is shown the list.
      _new_or_edit when not socket.assigns.manage? ->
        {:noreply, push_navigate(socket, to: ~p"/templates")}

      :new ->
        {:noreply,
         socket
         |> assign(:page_title, "New template")
         |> assign(:form, to_form(Templates.change_template()))}

      # Read by load/1, which goes back to the list when there is no such template.
      :edit ->
        name = params["name"]

        {:noreply,
         socket |> assign(:page_title, name) |> assign(:template, %Template{name: name}) |> load()}
    end
  end

  @impl true
  def handle_event("validate", %{"template" => %{} = params}, socket) do
    changeset =
      params |> resources_given() |> Templates.change_template() |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("create", %{"template" => %{} = params}, socket) do
    case Templates.create(socket.assigns.current_scope, resources_given(params)) do
      {:ok, template} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{template.name}.")
         |> push_navigate(to: ~p"/templates")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(Map.put(changeset, :action, :insert)))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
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

  def handle_event("resources", %{"resources" => %{} = params}, socket) do
    with_template(socket, "environment_template.update", params, fn template ->
      changes = params |> resources_given() |> Map.take(["quota", "limits"])

      Templates.update(socket.assigns.current_scope, template, changes)
      |> said(socket, &"#{&1.name}'s quota and limits are saved.")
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

  # A form's quota and limits as the decision takes them: a quota's empty fields are the
  # installation's, so left out, and one with none left is nil; limits are JSON, and empty text is
  # nil. Text that is not JSON is kept, for the decision to refuse as the field it is.
  defp resources_given(params) do
    params
    |> then(
      &if(is_map_key(&1, "quota"),
        do: Map.update!(&1, "quota", fn q -> quota_given(q) end),
        else: &1
      )
    )
    |> then(
      &if(is_map_key(&1, "limits"),
        do: Map.update!(&1, "limits", fn l -> limits_given(l) end),
        else: &1
      )
    )
  end

  defp quota_given(quota) when is_map(quota) do
    case Map.reject(quota, fn {_key, value} -> value in [nil, ""] end) do
      empty when map_size(empty) == 0 -> nil
      given -> given
    end
  end

  defp quota_given(other), do: other

  defp limits_given(text) when is_binary(text) do
    case String.trim(text) do
      "" ->
        nil

      json ->
        case Jason.decode(json) do
          {:ok, limits} -> limits
          {:error, _not_json} -> text
        end
    end
  end

  defp limits_given(other), do: other

  # A field shows what was typed back, and nothing a crafted request sent that is not text.
  defp shown(value) when is_binary(value) or is_number(value), do: value
  defp shown(_other), do: nil

  defp quota_text(nil), do: "The installation's"

  defp quota_text(quota),
    do: quota |> Enum.sort() |> Enum.map_join(", ", fn {key, value} -> "#{key} #{value}" end)

  defp limits_text(limits) when is_list(limits), do: Jason.encode!(limits)
  defp limits_text(limits) when is_binary(limits), do: limits
  defp limits_text(_none), do: ""

  # The resources a template may name, read with the templates so a class set meanwhile is seen.
  defp load(socket) do
    bindable =
      if socket.assigns.manage?,
        do: Resources.bindable(%Environment{type: :ephemeral}),
        else: []

    socket
    |> assign(:bindable, bindable)
    |> load_page()
  end

  # The list on its page; on a template's own, the template read again, or the list when it was
  # removed meanwhile.
  defp load_page(%{assigns: %{live_action: :edit, template: %Template{name: name}}} = socket) do
    case Templates.get_template_by_name(name) do
      nil -> socket |> put_flash(:error, refusal(:not_found)) |> push_navigate(to: ~p"/templates")
      template -> assign(socket, :template, template)
    end
  end

  defp load_page(socket), do: stream(socket, :templates, Templates.list_templates(), reset: true)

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

  def refusal(:in_use),
    do:
      "Applications still have secrets as this template's defaults. Whoever manages each " <>
        "application's secrets deletes them first."

  # D-98: a quota or limits above the ceiling, said as the field's own reason.
  def refusal(%Ecto.Changeset{errors: errors} = changeset) do
    case Enum.find(errors, fn {field, _error} -> field in [:quota, :limits] end) do
      {field, {why, _opts}} -> "Its #{field}: #{why}."
      nil -> refusal_changed(changeset)
    end
  end

  defp refusal_changed(_changeset), do: "The template changed meanwhile. Try again."
end
