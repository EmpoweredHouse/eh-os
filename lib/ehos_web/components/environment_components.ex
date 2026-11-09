defmodule EhosWeb.EnvironmentComponents do
  @moduledoc """
  Shows what the operator reported about an environment (D-55): `Ready` as the
  one state that matters, anything else with its reason; and the ephemeral environments that hold
  a count, when one refused a new environment (D-156).
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: EhosWeb.Endpoint,
    router: EhosWeb.Router,
    statics: EhosWeb.static_paths()

  import EhosWeb.CoreComponents,
    only: [badge: 1, button: 1, field_errors: 1, input: 1, section: 1, table: 1]

  import EhosWeb.SourceComponents, only: [build_link: 1]

  alias EhosWeb.Forms

  @typedoc """
  What is known of an environment's object: its status, `:absent` when the cluster has none,
  `:unknown` when the cluster could not be asked, or `:pending` while it is being asked.
  """
  @type state :: Ehos.Environments.Cluster.status() | :absent | :unknown | :pending

  @doc """
  The state of the environment `name`'s object, from what `Ehos.Environments.statuses/0` answered,
  or `:pending` while it has not answered yet.
  """
  @spec state({:ok, map()} | {:error, term()} | :pending, String.t()) :: state()
  def state(:pending, _name), do: :pending
  def state({:ok, statuses}, name), do: Map.get(statuses, name, :absent)
  def state({:error, _reason}, _name), do: :unknown

  @doc "The state of one object, from what `Ehos.Environments.status/1` answered."
  @spec state({:ok, map()} | {:error, term()}) :: state()
  def state({:ok, status}), do: status
  def state({:error, :not_found}), do: :absent
  def state({:error, _reason}), do: :unknown

  @doc "The state as a badge, with the operator's reason when it is not ready."
  attr :state, :any, required: true
  attr :id, :string, default: nil

  @spec status_badge(map()) :: Phoenix.LiveView.Rendered.t()
  def status_badge(assigns) do
    ~H"""
    <%= case @state do %>
      <% %{deleting: true} -> %>
        <.badge id={@id}>removing</.badge>
      <% %{ready: true} -> %>
        <.badge id={@id} kind={:accent}>ready</.badge>
      <% %{ready: false, reason: reason} -> %>
        <.badge id={@id} kind={:error} title={reason}>not ready</.badge>
      <% %{ready: :unknown} -> %>
        <.badge id={@id}>waiting for the operator</.badge>
      <% :absent -> %>
        <.badge id={@id} kind={:error}>not in the cluster</.badge>
      <% :unknown -> %>
        <.badge id={@id}>unknown</.badge>
      <% :pending -> %>
        <.badge id={@id}>checking</.badge>
    <% end %>
    """
  end

  @doc """
  The ephemeral environments that hold a count, from a refusal of
  `Ehos.EnvironmentLifecycle.create_ephemeral/2` (D-156): each name, linked to its page, its
  application, the build it runs, short and linked to its application's builds, and when it
  expires. Each one in `removable` has **Remove**, which sends `choose_removal` with its name: at
  the end of its row, or under its name on a narrow screen, so it is never out of sight (#1210).
  Each one in `on_own_page` has **Remove** in the same places, leading to its own page (D-133).
  The inner block goes under the table, where the typed confirmation opens.
  """
  attr :id, :string, required: true
  attr :at_count, :map, required: true, doc: "an `t:Ehos.EnvironmentLifecycle.at_count/0`"

  attr :removable, :any,
    default: MapSet.new(),
    doc: "the ids of the environments the reader may remove, a `MapSet`"

  attr :on_own_page, :any,
    default: MapSet.new(),
    doc: "the ids of those the reader may remove on their own page alone, a `MapSet`"

  slot :inner_block, doc: "under the table, such as the form that Remove opens"

  @spec at_count(map()) :: Phoenix.LiveView.Rendered.t()
  def at_count(assigns) do
    ~H"""
    <.section id={@id} title="Ephemeral environments that count">
      <:description>
        <%= if @at_count.environments == [] do %>
          The maximum is {@at_count.cap}. You cannot open any of the ephemeral environments that
          count.
        <% else %>
          Each ephemeral environment below counts toward the maximum of {@at_count.cap}.
          If you remove one, you can create a new one.
        <% end %>
      </:description>
      <.table
        :if={@at_count.environments != []}
        id={"#{@id}-list"}
        rows={@at_count.environments}
        row_id={&"#{@id}-row-#{&1.environment.id}"}
        align="middle"
      >
        <:col :let={held} label="Name">
          <.link
            navigate={~p"/environments/#{held.environment.name}"}
            class="whitespace-nowrap font-mono underline"
          >
            {held.environment.name}
          </.link>
          <.remove_button
            :if={MapSet.member?(@removable, held.environment.id)}
            id={"#{@id}-remove-#{held.environment.id}-narrow"}
            name={held.environment.name}
            class="mt-2 flex w-fit sm:hidden"
          />
          <.remove_on_own_page
            :if={MapSet.member?(@on_own_page, held.environment.id)}
            id={"#{@id}-remove-#{held.environment.id}-narrow"}
            name={held.environment.name}
            class="mt-2 flex w-fit sm:hidden"
          />
        </:col>
        <:col :let={held} label="Belongs to">
          {held.environment.application && held.environment.application.name}
        </:col>
        <:col :let={held} label="Build">
          <%= if held.build do %>
            <.build_link
              id={"#{@id}-build-#{held.environment.id}"}
              build={held.build}
              application={held.environment.application && held.environment.application.name}
            />
          <% else %>
            <span class="whitespace-nowrap text-fg-tertiary">No build</span>
          <% end %>
        </:col>
        <:col :let={held} label="Expires">
          <span :if={held.environment.expires_at} class="eh-record whitespace-nowrap">
            {Calendar.strftime(held.environment.expires_at, "%Y-%m-%d %H:%M UTC")}
          </span>
        </:col>
        <:action
          :let={held}
          :if={MapSet.size(@removable) > 0 or MapSet.size(@on_own_page) > 0}
        >
          <.remove_button
            :if={MapSet.member?(@removable, held.environment.id)}
            id={"#{@id}-remove-#{held.environment.id}"}
            name={held.environment.name}
            class="hidden sm:inline-flex"
          />
          <.remove_on_own_page
            :if={MapSet.member?(@on_own_page, held.environment.id)}
            id={"#{@id}-remove-#{held.environment.id}"}
            name={held.environment.name}
            class="hidden sm:inline-flex"
          />
        </:action>
      </.table>
      {render_slot(@inner_block)}
      <p :if={@at_count.more > 0} id={"#{@id}-more"} class="text-sm text-fg-secondary">
        {more(@at_count.more)} that you can open also {if @at_count.more == 1,
          do: "counts",
          else: "count"}. The Environments page lists all of
        them.
      </p>
    </.section>
    """
  end

  @doc """
  The form that removes the ephemeral environment `name`, of one application, once its name is
  typed (D-100), as the environment's page asks it: it sends `remove_environment` with `name` and
  `remove[confirm]`. The field is left alone by a re-render, so a list read again keeps what was
  typed; `refused` says under it why the name typed did not remove the environment.
  A page offers it for no environment of no application, which is removed on its own page, where
  it says whose deployments go with it (D-133); the decision itself does not ask which page.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :refused, :string, default: nil, doc: "why the name typed was refused, under the field"

  @spec remove_form(map()) :: Phoenix.LiveView.Rendered.t()
  def remove_form(assigns) do
    errors = if assigns.refused, do: [confirm: assigns.refused], else: []

    assigns =
      assign(assigns, :form, Forms.form(%{confirm: :string}, %{}, as: :remove, errors: errors))

    ~H"""
    <.form
      for={@form}
      id={@id}
      phx-submit="remove_environment"
      phx-value-name={@name}
      class="form-row gap-2"
    >
      <div id={"#{@id}-field"} phx-update="ignore">
        <.input
          name={@form[:confirm].name}
          id={"#{@id}-confirm"}
          value=""
          type="text"
          label={"Type #{@name} to remove it"}
          autocomplete="off"
          spellcheck="false"
        />
      </div>
      <.button variant="danger" id={"#{@id}-button"} phx-disable-with="Removing...">
        Remove environment
      </.button>
      <%!-- Under the row, outside the field that a re-render leaves alone. --%>
      <.field_errors
        id={"#{@id}-confirm-errors"}
        errors={Forms.errors(@form, :confirm)}
        class="w-full -mt-1"
      />
      <p id={"#{@id}-help"} class="w-full text-[13px] text-fg-secondary">
        EHOS takes the environment down with its deployments and its data. You cannot undo this.
      </p>
    </.form>
    """
  end

  @doc """
  **Remove** for the ephemeral environment `name` in a list (#1210): it sends `choose_removal`
  with the name, and with `environment_id` as `id` where given, and the page opens `removal/1` under its
  list, never in the row.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true

  attr :environment_id, :string,
    default: nil,
    doc: "the id of the environment shown, sent beside its name where the page keeps no list"

  attr :class, :string, default: nil
  attr :label, :string, default: "Remove"

  @spec remove_button(map()) :: Phoenix.LiveView.Rendered.t()
  def remove_button(assigns) do
    ~H"""
    <.button
      type="button"
      variant="danger"
      id={@id}
      class={@class}
      phx-click="choose_removal"
      phx-value-name={@name}
      phx-value-id={@environment_id}
    >
      {@label}
    </.button>
    """
  end

  @doc """
  **Remove** for an ephemeral environment of no application in a list (D-133): it leads to the
  environment's own page, which says whose deployments go with it and asks for the typed name.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :class, :string, default: nil

  @spec remove_on_own_page(map()) :: Phoenix.LiveView.Rendered.t()
  def remove_on_own_page(assigns) do
    ~H"""
    <.button
      variant="danger"
      id={@id}
      class={@class}
      navigate={~p"/environments/#{@name}" <> "#environment-removal"}
    >
      Remove
    </.button>
    """
  end

  @doc """
  The typed confirmation that `remove_button/1` opens, under a list (#1210): `remove_form/1` for
  the environment `name`, and **Cancel**, which sends `cancel_removal`.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :refused, :string, default: nil, doc: "why the name typed was refused, under the field"

  @spec removal(map()) :: Phoenix.LiveView.Rendered.t()
  def removal(assigns) do
    ~H"""
    <div id={@id} class="space-y-3 rounded-lg border border-line-faint bg-surface-1 px-4 py-4">
      <%!-- Its field takes the focus, so the browser brings it into view under a long list; the
           wrapper is new for each environment chosen, so the focus follows the choice. --%>
      <div id={"#{@id}-#{@name}"} phx-mounted={Phoenix.LiveView.JS.focus_first()}>
        <.remove_form id={"remove-#{@name}"} name={@name} refused={@refused} />
      </div>
      <.button type="button" id={"#{@id}-cancel"} phx-click="cancel_removal">Cancel</.button>
    </div>
    """
  end

  defp more(1), do: "1 more ephemeral environment"
  defp more(count), do: "#{count} more ephemeral environments"
end
