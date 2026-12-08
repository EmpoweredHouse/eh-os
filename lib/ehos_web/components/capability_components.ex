defmodule EhosWeb.CapabilityComponents do
  @moduledoc """
  Shows an application's capability wherever a role that holds it is reviewed or bound: the
  label its manifest gives the person who binds it (docs/manifest.md), whether it is a command, a
  query or a recording (D-73), and its name, small, as the record. A label is isolated in `<bdi>`,
  so right-to-left text in it does not reorder what is around it (D-75).
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [icon: 1]

  alias EhosWeb.CoreComponents
  alias Phoenix.LiveView.JS

  @doc """
  One capability. Without a description, which a capability no version describes would lack, it is
  shown by its name.
  """
  attr :name, :string, required: true

  attr :described, :map,
    default: nil,
    doc: "the capability as `Ehos.Applications.capabilities/1` describes it"

  attr :row, :boolean,
    default: false,
    doc: "lays its parts out as three cells of a `capability_grid/1`, in line with the others"

  @spec capability(map()) :: Phoenix.LiveView.Rendered.t()
  def capability(assigns) do
    ~H"""
    <span
      class={[
        "capability",
        if(@row, do: "contents", else: "inline-flex flex-wrap items-center gap-x-2")
      ]}
      data-capability={@name}
    >
      <%= if @described do %>
        <bdi class="text-fg">{@described.label}</bdi>
        <CoreComponents.badge
          class={["capability-kind", @row && "justify-center"]}
          data-kind={@described.kind}
        >
          {@described.kind}
        </CoreComponents.badge>
        <span class={[
          "font-mono text-[11px] [overflow-wrap:anywhere] text-fg-tertiary",
          @row && "col-span-2 -mt-1 @md:col-span-1 @md:mt-0"
        ]}>
          {@name}
        </span>
      <% else %>
        <span class={[
          "font-mono text-[12.5px] [overflow-wrap:anywhere] text-fg",
          @row && "col-span-full"
        ]}>
          {@name}
        </span>
      <% end %>
    </span>
    """
  end

  @doc """
  Capabilities one to a line, their labels, kinds and names each in a column, so a list reads
  down as well as across. Where the list is narrow, such as in a table's column, each name goes
  under its label instead of in a third column, so it is not broken after every letter (#1129).

  The grid is a size container, so its content gives it no width: put it where its parent gives it
  one, such as a block, a flex item that grows, or a column of a table as wide as the page, never
  in a parent as wide as its content.
  """
  attr :class, :any, default: nil
  slot :inner_block, required: true

  @spec capability_grid(map()) :: Phoenix.LiveView.Rendered.t()
  def capability_grid(assigns) do
    ~H"""
    <span class={["@container block", @class]}>
      <span class="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-x-3 gap-y-1.5 @md:grid-cols-[auto_auto_minmax(0,1fr)]">
        {render_slot(@inner_block)}
      </span>
    </span>
    """
  end

  @doc "Several capabilities, one to a line, or \"none\"."
  attr :names, :list, required: true
  attr :capabilities, :map, required: true, doc: "descriptions by name, which may lack some"

  @spec capability_list(map()) :: Phoenix.LiveView.Rendered.t()
  def capability_list(assigns) do
    ~H"""
    <%= if @names == [] do %>
      none
    <% else %>
      <.capability_grid>
        <.capability :for={name <- @names} name={name} described={@capabilities[name]} row />
      </.capability_grid>
    <% end %>
    """
  end

  @doc """
  Roles whose capabilities change, as `Ehos.Applications.diff/2` gives them: each role, the verb,
  and the capabilities it gains or loses. Without any, "none".
  """
  attr :changes, :list, required: true, doc: "pairs of a role and the capabilities that change"
  attr :verb, :string, required: true
  attr :capabilities, :map, required: true

  @spec role_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def role_changes(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={{role, names} <- @changes}
        class="role-change mt-1.5 block first:mt-0"
        data-role={role}
      >
        <span class="font-mono text-[12.5px] text-fg">{role}</span> {@verb}
        <.capability_list names={names} capabilities={@capabilities} />
      </span>
    <% end %>
    """
  end

  @doc """
  Roles whose grant rule changes, as `Ehos.Applications.diff/2` gives them: each role, the verb,
  and the roles it may grant or no longer may (D-112). Without any, "none".
  """
  attr :changes, :list,
    required: true,
    doc: "pairs of a role and the roles its rule adds or drops"

  attr :verb, :string, required: true

  @spec grant_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def grant_changes(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={{role, granted} <- @changes}
        class="grant-change mt-1.5 block first:mt-0"
        data-role={role}
      >
        <span class="font-mono text-[12.5px] text-fg">{role}</span> {@verb}
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(granted, ", ")}</span>
      </span>
    <% end %>
    """
  end

  @doc """
  Integration events a version starts to publish, as `Ehos.Applications.described_diff/2` gives
  them in `publications_added`: each name, with the fields it carries and, when it names any, the
  fields that make two deliveries one (D-41). Without any, "none".
  """
  attr :publications, :list, required: true
  attr :id, :string, required: true

  @spec publication_list(map()) :: Phoenix.LiveView.Rendered.t()
  def publication_list(assigns) do
    ~H"""
    <span id={@id}>
      <%= if @publications == [] do %>
        none
      <% else %>
        <span :for={publication <- @publications} class="mt-1.5 block first:mt-0">
          <span class="font-mono text-[12.5px] [overflow-wrap:anywhere] text-fg">
            {publication.name}
          </span>
          carries
          <span class="font-mono text-[12.5px] text-fg">{fields_said(publication.fields)}</span>
          <span :if={publication.idempotent_on != []} class="block">
            One event for each
            <span class="font-mono text-[12.5px] text-fg">
              {Enum.join(publication.idempotent_on, ", ")}
            </span>
          </span>
        </span>
      <% end %>
    </span>
    """
  end

  @doc """
  Integration events a version still publishes in another shape, as `Ehos.Applications.diff/2`
  gives them in `publications_changed`: the fields each adds and removes, each as `name: type`, and
  its `idempotent_on` when that changes (D-41). Without any, "none".
  """
  attr :changes, :list, required: true
  attr :id, :string, required: true

  @spec publication_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def publication_changes(assigns) do
    ~H"""
    <span id={@id}>
      <%= if @changes == [] do %>
        none
      <% else %>
        <span :for={change <- @changes} class="mt-1.5 block first:mt-0">
          <span class="font-mono text-[12.5px] [overflow-wrap:anywhere] text-fg">{change.name}</span>
          <span :if={change.fields_added != []}>
            adds
            <span class="font-mono text-[12.5px] text-fg">
              {Enum.join(change.fields_added, ", ")}
            </span>
          </span>
          <span :if={change.fields_removed != []}>
            removes
            <span class="font-mono text-[12.5px] text-fg">
              {Enum.join(change.fields_removed, ", ")}
            </span>
          </span>
          <span :if={change.idempotent_on && change.idempotent_on.to == []} class="block">
            No longer counts a repeat as one event
          </span>
          <span :if={change.idempotent_on && change.idempotent_on.to != []} class="block">
            One event for each
            <span class="font-mono text-[12.5px] text-fg">
              {Enum.join(change.idempotent_on.to, ", ")}
            </span>
          </span>
        </span>
      <% end %>
    </span>
    """
  end

  defp fields_said([]), do: "no field"
  defp fields_said(fields), do: Enum.join(fields, ", ")

  @doc """
  Capabilities whose exposure to an AI assistant, confirmation or guidance a version changes, as
  `Ehos.Applications.assistant_changes/2` gives them (D-214): for each, its label and name, the
  exposure before and after, whether the person confirms a call, who opens it, and the guidance
  before and after. Without any, "none".

  With `shown`, the first `shown` changes only, the number of the others, and a button that sends
  `show_all` for them: a document can change many capabilities, each with long guidance.
  """
  attr :changes, :list, required: true
  attr :id, :string, required: true
  attr :shown, :integer, default: nil, doc: "how many changes to show; nil for all"
  attr :show_all, :string, default: nil, doc: "the event that asks for all the changes"

  @spec assistant_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def assistant_changes(assigns) do
    assigns =
      assign(assigns,
        listed:
          if(assigns.shown, do: Enum.take(assigns.changes, assigns.shown), else: assigns.changes),
        hidden: if(assigns.shown, do: max(length(assigns.changes) - assigns.shown, 0), else: 0)
      )

    ~H"""
    <span id={@id}>
      <%= if @changes == [] do %>
        none
      <% else %>
        <span
          :for={change <- @listed}
          class="assistant-change mt-2 block first:mt-0"
          data-capability={change.capability}
          data-from={change.from.exposure}
          data-to={change.to.exposure}
        >
          <span class="inline-flex flex-wrap items-center gap-x-2">
            <bdi class="text-fg">{change.label}</bdi>
            <span class="font-mono text-[11px] [overflow-wrap:anywhere] text-fg-tertiary">
              {change.capability}
            </span>
          </span>
          <span :if={change.from.exposure != change.to.exposure} class="block">
            Exposure changes from {change.from.exposure} to {change.to.exposure}.
          </span>
          <span
            :if={confirm_said?(change)}
            class="block"
            data-confirm={to_string(change.to.confirm)}
          >
            {confirm_said(change.to.confirm)}
          </span>
          <span
            :if={change.to.opened_by}
            class="block"
            data-opened-by={change.to.opened_by}
          >
            {opened_by_said(change.to.opened_by)}
          </span>
          <span :if={change.from.guidance != change.to.guidance} class="block text-xs">
            <span class="block" data-guidance="from">
              Guidance before: <.guidance text={change.from.guidance} />
            </span>
            <span class="block" data-guidance="to">
              Guidance after: <.guidance text={change.to.guidance} />
            </span>
          </span>
        </span>
        <span :if={@hidden > 0} id={"#{@id}-more"} class="mt-2 block">
          This list shows {length(@listed)} of {length(@changes)} changes. {@hidden} more are not shown.
          <button
            :if={@show_all}
            type="button"
            id={"#{@id}-all"}
            phx-click={@show_all}
            class="underline focus-ring"
          >
            Show all changes
          </button>
        </span>
      <% end %>
    </span>
    """
  end

  attr :text, :string, required: true

  defp guidance(%{text: nil} = assigns), do: ~H"none"

  defp guidance(assigns),
    do: ~H"""
    <bdi class="whitespace-pre-line break-words text-fg">{@text}</bdi>
    """

  # A query sends nothing, so the person never confirms one; a hidden capability is never called.
  defp confirm_said?(%{kind: "query"}), do: false
  defp confirm_said?(%{to: %{exposure: "hidden"}}), do: false
  defp confirm_said?(%{from: from, to: to}), do: from.confirm != to.confirm

  defp confirm_said(true), do: "The person confirms each call before the assistant sends it."
  defp confirm_said(false), do: "The assistant sends each call without a confirmation."

  defp opened_by_said("contract"), do: "The contract opens it."
  defp opened_by_said("domain"), do: "The domain opens it, as the default of its contracts."

  @doc """
  Hosts outside the installation, as `Ehos.Applications.diff/2` gives them: each `host:port`, one
  to a line (D-135). Without any, "none".
  """
  attr :hosts, :list, required: true
  attr :id, :string, default: nil

  @spec host_list(map()) :: Phoenix.LiveView.Rendered.t()
  def host_list(assigns) do
    ~H"""
    <span id={@id}>
      <%= if @hosts == [] do %>
        none
      <% else %>
        <span
          :for={host <- @hosts}
          class="block font-mono text-[12.5px] [overflow-wrap:anywhere] text-fg"
        >
          {host}
        </span>
      <% end %>
    </span>
    """
  end

  @doc """
  Roles others may grant that give more, as `Ehos.Applications.described_diff/2` gives them in
  `grantable_grown`: who may grant each, and what it gains, capabilities and roles its rule adds
  (D-112, #722). Without any, "none".
  """
  attr :changes, :list, required: true, doc: "`grantable_grown` of a described diff"

  @spec grantable_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def grantable_changes(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={change <- @changes}
        class="grantable-change mt-1.5 block first:mt-0"
        data-role={change.role}
      >
        <span class="font-mono text-[12.5px] text-fg">{Enum.join(change.granted_by, ", ")}</span>
        may grant <span class="font-mono text-[12.5px] text-fg">{change.role}</span>, which
        <%= if change.gains != [] do %>
          gains <span class="font-mono text-[12.5px] text-fg">{Enum.join(change.gains, ", ")}</span>
        <% end %>
        <%= if change.gains != [] and change.may_grant != [] do %>
          and
        <% end %>
        <%= if change.may_grant != [] do %>
          may now grant
          <span class="font-mono text-[12.5px] text-fg">{Enum.join(change.may_grant, ", ")}</span>
        <% end %>
      </span>
    <% end %>
    """
  end

  @doc """
  A role: its label, its name small, and each capability it grants, one to a line; folded, the
  capabilities are counted and open from the role's line (#710). Beneath them, the roles a person
  who holds it may grant (D-112).
  """
  attr :role, :map,
    required: true,
    doc: "a role as `Ehos.Applications.described_roles/1` gives it"

  attr :class, :any, default: nil
  attr :folded, :boolean, default: false

  # A role with nothing to open is not folded.
  @spec role(map()) :: Phoenix.LiveView.Rendered.t()
  def role(%{folded: true, role: %{capabilities: [_ | _]}} = assigns) do
    ~H"""
    <details
      class={["role group", @class]}
      data-role={@role.name}
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary class={[
        "flex cursor-pointer list-none flex-wrap items-baseline gap-x-2 rounded-sm",
        "[&::-webkit-details-marker]:hidden focus-ring"
      ]}>
        <.icon
          name="hero-chevron-right-mini"
          class="size-4 self-center text-fg-tertiary transition-transform duration-200 ease-eh group-open:rotate-90"
        />
        <bdi class="font-medium text-fg">{@role.label}</bdi>
        <span class="font-mono text-[11px] text-fg-tertiary">{@role.name}</span>
        <span class="text-xs text-fg-tertiary">{capabilities_count(@role.capabilities)}</span>
      </summary>
      <.granted capabilities={@role.capabilities} class="mt-1.5 ml-2" />
      <.may_grant role={@role} class="ml-2" />
    </details>
    """
  end

  def role(assigns) do
    ~H"""
    <div class={["role", @class]} data-role={@role.name}>
      <div class="flex flex-wrap items-baseline gap-x-2">
        <bdi class="font-medium text-fg">{@role.label}</bdi>
        <span class="font-mono text-[11px] text-fg-tertiary">{@role.name}</span>
      </div>
      <.granted capabilities={@role.capabilities} class="mt-1.5 ml-0.5" />
      <.may_grant role={@role} class="ml-0.5" />
    </div>
    """
  end

  # D-112: the roles a person who holds the role may grant, when its rule names any.
  attr :role, :map, required: true
  attr :class, :any, default: nil

  defp may_grant(assigns) do
    ~H"""
    <p
      :if={Map.get(@role, :may_grant, []) != []}
      class={["may-grant mt-1.5 text-[12.5px] text-fg-secondary", @class]}
    >
      may grant <span class="font-mono text-fg">{Enum.join(@role.may_grant, ", ")}</span>
    </p>
    """
  end

  attr :capabilities, :list, required: true
  attr :class, :any, default: nil

  defp granted(assigns) do
    ~H"""
    <.capability_grid :if={@capabilities != []} class={[@class, "border-l border-line-soft pl-3"]}>
      <.capability
        :for={capability <- @capabilities}
        name={capability.name}
        described={capability}
        row
      />
    </.capability_grid>
    """
  end

  defp capabilities_count([_one]), do: "1 capability"
  defp capabilities_count(capabilities), do: "#{length(capabilities)} capabilities"

  @doc "Several roles, each as `role/1` shows it, or \"none\"."
  attr :roles, :list, required: true

  @spec role_list(map()) :: Phoenix.LiveView.Rendered.t()
  def role_list(assigns) do
    ~H"""
    <%= if @roles == [] do %>
      none
    <% else %>
      <.role :for={role <- @roles} role={role} class="mb-3 last:mb-0" />
    <% end %>
    """
  end

  @doc """
  Capabilities and roles whose label, kind or principals changed under the same name, which a diff of names
  does not show, as `Ehos.Applications.described_diff/2` gives them. Without any, "none".
  """
  attr :changes, :list, required: true

  @spec redescribed(map()) :: Phoenix.LiveView.Rendered.t()
  def redescribed(assigns) do
    ~H"""
    <%= if @changes == [] do %>
      none
    <% else %>
      <span
        :for={change <- @changes}
        class="redescribed mt-1.5 block first:mt-0"
        data-name={change.name}
      >
        <span class="font-mono text-[12.5px] text-fg">{change.name}</span>:
        <%!-- A change of principals alone says only that; the label stays as it reads. --%>
        <%= if {change.from.label, change.from[:kind]} != {change.to.label, change.to[:kind]} do %>
          <bdi class="was">{change.from.label}</bdi>
          <CoreComponents.badge
            :if={change.from[:kind]}
            class="was-kind"
            data-kind={change.from[:kind]}
          >
            {change.from[:kind]}
          </CoreComponents.badge>
          becomes <bdi class="now text-fg">{change.to.label}</bdi>
          <CoreComponents.badge :if={change.to[:kind]} class="now-kind" data-kind={change.to[:kind]}>
            {change.to[:kind]}
          </CoreComponents.badge>
        <% else %>
          <bdi class="text-fg">{change.to.label}</bdi>
        <% end %>
        <span :if={change.from[:principals] != change.to[:principals]} class="principals block pl-4">
          used by <span class="was-principals font-mono text-[12.5px]">{principals(change.from)}</span>,
          then by
          <span class="now-principals font-mono text-[12.5px] text-fg">{principals(change.to)}</span>
        </span>
      </span>
    <% end %>
    """
  end

  defp principals(description), do: Enum.join(description[:principals] || [], ", ")
end
