defmodule EhosWeb.QuotaComponents do
  @moduledoc """
  Draws a quota and a container's limits as a form, beside the installation's values and its
  ceiling: a template's (D-98) and an environment's own (D-143), which the console sets the same
  way. Each field's name is `resources[quota][<key>]` or `resources[limits][<resource>][<kind>]`,
  which `EhosWeb.TemplateResources.given/1` reads back.
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [field_errors: 1, input: 1, table: 1]

  alias EhosWeb.TemplateResources

  @doc """
  The quota as a table of fields: one row for each key the ceiling names, the only keys a template
  may give, beside the installation's value and the ceiling; an empty field keeps the
  installation's.
  """
  attr :id, :string, required: true
  attr :keys, :list, required: true
  attr :installation, :map, required: true
  attr :ceiling, :map, required: true
  attr :quota, :map, required: true
  attr :manage?, :boolean, required: true
  attr :own_label, :string, default: "This template"
  attr :errors, :list, default: [], doc: "why the quota was refused, said under the table"

  @spec quota_table(map()) :: Phoenix.LiveView.Rendered.t()
  def quota_table(assigns) do
    ~H"""
    <div id={@id} class="space-y-2">
      <h3 class="text-sm text-fg">Quota, for the whole environment</h3>
      <.table id={"#{@id}-rows"} rows={@keys} row_id={&"#{@id}-row-#{css_id(&1)}"} align="middle">
        <:col :let={key} label="Resource">
          <span class="text-fg">{TemplateResources.label(key)}</span>
          <span class="ml-1 font-mono text-[11px] text-fg-tertiary">{key}</span>
        </:col>
        <:col :let={key} label="Installation">{@installation[key]}</:col>
        <:col :let={key} label={@own_label}>
          <.input
            :if={@manage?}
            name={"resources[quota][#{key}]"}
            id={"#{@id}-#{css_id(key)}"}
            type="text"
            value={shown(@quota[key])}
            placeholder={@installation[key]}
            aria-label={TemplateResources.label(key)}
            class="input input-sm w-28"
            autocomplete="off"
          />
          <span :if={not @manage?} id={"#{@id}-#{css_id(key)}-text"}>
            {@quota[key] || "The installation's"}
          </span>
        </:col>
        <:col :let={key} label="Ceiling">{@ceiling[key]}</:col>
      </.table>
      <.field_errors id={"#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  @doc """
  A container's limits as a table of fields, one row for each resource, which is the
  installation's while all its fields are empty, and the template's or the environment's own once
  any is given.
  """
  attr :id, :string, required: true
  attr :fields, :map, required: true
  attr :installation, :map, required: true
  attr :manage?, :boolean, required: true

  attr :owner, :string, default: "template"
  attr :errors, :list, default: [], doc: "why the limits were refused, said under the table"

  @spec limits_table(map()) :: Phoenix.LiveView.Rendered.t()
  def limits_table(assigns) do
    ~H"""
    <div id={@id} class="space-y-2">
      <h3 class="text-sm text-fg">Limits, for each container</h3>
      <p class="text-sm">
        A resource with every field empty is the installation's. Once one is given, the resource is
        the {@owner}'s own and an empty field is not set: Kubernetes takes a default limit from the
        most, and a default request from the default limit or the least.
      </p>
      <.table
        id={"#{@id}-rows"}
        rows={TemplateResources.resources()}
        row_id={&"#{@id}-row-#{&1}"}
        align="middle"
      >
        <:col :let={resource} label="Resource">
          <span class="text-fg">{TemplateResources.resource_label(resource)}</span>
          <span
            id={"#{@id}-#{resource}-whose"}
            class="block font-mono text-[11px] text-fg-tertiary"
          >
            {if TemplateResources.own?(@fields, resource),
              do: "its own",
              else: "the installation's"}
          </span>
        </:col>
        <:col :let={resource} :for={{kind, label} <- TemplateResources.kinds()} label={label}>
          <.input
            :if={@manage?}
            name={"resources[limits][#{resource}][#{kind}]"}
            id={"#{@id}-#{resource}-#{kind}"}
            type="text"
            value={shown(@fields[resource][kind])}
            placeholder={
              if TemplateResources.own?(@fields, resource),
                do: "not set",
                else: @installation[resource][kind]
            }
            aria-label={"#{TemplateResources.resource_label(resource)}, #{label}"}
            class="input input-sm w-24"
            autocomplete="off"
          />
          <span :if={not @manage?} id={"#{@id}-#{resource}-#{kind}-text"}>
            {if TemplateResources.own?(@fields, resource),
              do: @fields[resource][kind] || "Not set",
              else: @installation[resource][kind]}
          </span>
        </:col>
      </.table>
      <.field_errors id={"#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  # A field shows what was typed back, and nothing a crafted request sent that is not text.
  defp shown(value) when is_binary(value) or is_number(value), do: value
  defp shown(_other), do: nil

  defp css_id(key), do: String.replace(key, ".", "-")
end
