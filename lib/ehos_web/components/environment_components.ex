defmodule EhosWeb.EnvironmentComponents do
  @moduledoc """
  Shows what the operator reported about an environment (D-55): `Ready` as the
  one state that matters, anything else with its reason; how each application there takes the
  events it subscribes to (D-206), and the messages parked there (D-216); and the ephemeral
  environments that hold a count, when one refused a new environment (D-156).

  It also asks the operator to deliver again or drop a parked message (`request_parked/3`), and
  says why such a request was refused, for the console and for EHOS's API (`parked_refusal/1`).
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: EhosWeb.Endpoint,
    router: EhosWeb.Router,
    statics: EhosWeb.static_paths()

  import EhosWeb.CoreComponents,
    only: [badge: 1, button: 1, field_errors: 1, input: 1, section: 1, table: 1, table_card: 1]

  import EhosWeb.SourceComponents, only: [build_link: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Environments.Environment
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
  The queue of events of an environment: how each application of `applications` takes the events
  it subscribes to there, and the messages parked there (D-206, D-216). The page of an environment
  of an application draws it, and so does the page of a shared environment, so that the queue
  reads the same on both (`docs/DESIGN.md`, "Reviews and states"). Each row and each count
  is of the applications in `applications` alone: give it only those whose deployments the reader
  may see there. A row of an application in `deployable` has **Deliver again** and **Drop message**, which
  send `parked`; `request_parked/3` handles it.

  The ids are `environment-delivery` and `environment-parked`. The queue also tells its page when
  the browser hides or shows the tab, with `shown` and `%{"hidden" => boolean}`, so that a page in
  a hidden tab reads nothing from the cluster (#2375).

  ## Examples

      <.event_queue state={@state} applications={@visible} deployable={@deployable} />
  """
  attr :state, :any, required: true, doc: "a `t:state/0`, as `state/1` reads it"
  attr :applications, :any, required: true, doc: "the names of the applications shown, a `MapSet`"

  attr :deployable, :any,
    required: true,
    doc: "the names of those whose parked messages the reader may handle, a `MapSet`"

  @spec event_queue(map()) :: Phoenix.LiveView.Rendered.t()
  def event_queue(assigns) do
    ~H"""
    <div id="environment-shown" phx-hook=".Shown" hidden></div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Shown">
      // #2375: tells the page when the tab is hidden or shown, so a hidden tab reads nothing. It
      // tells it at once too, and again after a reconnect, whose new page knows nothing yet.
      export default {
        mounted() {
          // Refused while the page is not connected; reconnected() tells it again.
          this.told = () => this.pushEvent("shown", {hidden: document.hidden}).catch(() => {})
          document.addEventListener("visibilitychange", this.told)
          this.told()
        },
        reconnected() {
          this.told()
        },
        destroyed() {
          document.removeEventListener("visibilitychange", this.told)
        }
      }
    </script>
    <.delivery id="environment-delivery" state={@state} applications={@applications} />
    <.parked
      id="environment-parked"
      state={@state}
      applications={@applications}
      deployable={@deployable}
    />
    """
  end

  @doc """
  Asks the operator to deliver again or drop a parked message of `environment`, from the params
  that **Deliver again** and **Drop message** of `event_queue/1` send with `parked`. Answers the
  kind of flash and its sentence: what EHOS recorded, or why it refused.
  """
  @spec request_parked(Scope.t(), Environment.t(), map()) :: {:info | :error, String.t()}
  def request_parked(scope, %Environment{} = environment, params) do
    attrs =
      %{
        "action" => params["action"],
        "consumer" => params["consumer"],
        "sequence" => sequence(params["sequence"])
      }
      |> chosen(params["parked-id"])

    case Deployments.request_parked(scope, environment, attrs) do
      {:ok, request} ->
        {:info, parked_done(request)}

      {:error, reason} ->
        {:error, parked_refusal(reason)}
    end
  end

  # D-216: one message chosen by its id, as the page saw it at that sequence.
  defp chosen(attrs, id) when is_binary(id) and id != "", do: Map.put(attrs, "parked_id", id)
  defp chosen(attrs, _none), do: attrs

  # A sequence as the page sends it; anything else is handed on to be refused.
  defp sequence(text) when is_binary(text) do
    case Integer.parse(text) do
      {number, ""} -> number
      _other -> text
    end
  end

  defp sequence(other), do: other

  defp parked_done(%{action: :deliver}),
    do:
      "EHOS recorded your request to deliver the message again. When the operator delivers " <>
        "it, the message leaves this list. If the message is still here after 1 hour, and no " <>
        "message of this durable consumer shows \"requested\", ask again."

  defp parked_done(%{action: :drop}),
    do:
      "EHOS recorded your request to drop the message. You cannot undo a drop. When the " <>
        "operator drops it, the message leaves this list. If the message is still here after " <>
        "1 hour and does not show \"requested\", ask again."

  @doc """
  What the page and EHOS's API say when a request about a parked message is refused (D-216).
  """
  @spec parked_refusal(Ehos.Deployments.Parked.refusal()) :: String.t()
  def parked_refusal(:forbidden),
    do:
      "You cannot deliver again or drop this message. This needs ehos.application.deploy on " <>
        "its application in this environment. Ask an administrator for a role binding."

  def parked_refusal(:not_found),
    do:
      "No application here has a durable consumer of that name, or the message that you chose " <>
        "is no longer at that sequence. Read the parked messages of the environment again."

  def parked_refusal(:invalid),
    do:
      "The request is not valid. The action must be deliver or drop, the consumer a name, " <>
        "and the sequence, if given, a whole number from 1."

  def parked_refusal(:not_in_force),
    do:
      "This durable consumer does not take messages in this environment now, so nothing would " <>
        "take the message. Drop it, or deliver it again once its application takes events here."

  def parked_refusal(:too_many_waiting),
    do:
      "100 requests about parked messages wait for the operator in this environment. Ask " <>
        "again in about 30 seconds, after the operator does some of them."

  def parked_refusal(:delivery_waiting),
    do:
      "Another request to deliver again a message of this durable consumer waits, and the " <>
        "status of the environment says why. Ask again after the operator does that request."

  def parked_refusal({:rate_limited, retry_after_ms}),
    do:
      "You sent too many requests about parked messages in this environment. Ask again in " <>
        "#{EhosWeb.Duration.seconds(div(retry_after_ms, 1000) + 1)}."

  def parked_refusal(:cluster_refused),
    do:
      "EHOS could not read the status of the environment from the cluster. Try again. If it " <>
        "fails again, read the logs of EHOS."

  # How each application of `applications` takes the events it subscribes to in the environment,
  # from `state`, as the operator read it on its last pass: a row for each engine consumer, with the
  # messages that wait, those not acknowledged and those delivered again, and its problems. Nothing
  # when the environment has no such consumer, or the operator has not been asked yet.
  attr :id, :string, required: true
  attr :state, :any, required: true, doc: "a `t:state/0`"
  attr :applications, :any, required: true, doc: "the names of the applications shown, a `MapSet`"

  @spec delivery(map()) :: Phoenix.LiveView.Rendered.t()
  defp delivery(assigns) do
    rows =
      case assigns.state do
        %{delivery: delivery} ->
          Enum.filter(delivery, &MapSet.member?(assigns.applications, &1.application))

        _not_read ->
          []
      end

    assigns = assign(assigns, :rows, rows)

    ~H"""
    <.table_card :if={@rows != []} id={@id} title="Events taken here" count={length(@rows)}>
      <:description>
        How each application here takes the events that it subscribes to. EHOS reads this from
        the server for events every 30 seconds. A message waits until the application acknowledges
        it. If the stream of the publisher drops a message that waits, the application does not
        get it.
      </:description>
      <:empty>
        No application here subscribes to events. A row shows here when a deployment that takes
        events is in force.
      </:empty>
      <.table
        id={"#{@id}-list"}
        rows={@rows}
        row_id={&"#{@id}-#{&1.application}-#{:erlang.phash2({&1.event, &1.engine_consumer})}"}
      >
        <:col :let={row} label="Application">{row.application}</:col>
        <:col :let={row} label="Event">
          <span class="font-mono text-xs break-all">{row.event}</span>
          <span class="block font-mono text-xs break-all text-fg-tertiary">
            {row.engine_consumer}
          </span>
        </:col>
        <:col :let={row} label="Waiting">{row.waiting}</:col>
        <:col :let={row} label="Not acknowledged">{row.unacknowledged}</:col>
        <:col :let={row} label="Delivered again">{row.redelivered}</:col>
        <:col :let={row} label="Oldest waits since">
          <span :if={row.since} class="eh-record whitespace-nowrap">
            {Calendar.strftime(row.since, "%Y-%m-%d %H:%M UTC")}
          </span>
        </:col>
        <:col :let={row} label="State">
          <%= if row.problems == [] do %>
            <.badge kind={:accent}>taking</.badge>
          <% else %>
            <.badge
              :for={problem <- row.problems}
              kind={problem_kind(problem)}
              title={problem_help(problem, row)}
            >
              {problem_label(problem)}
            </.badge>
          <% end %>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # The messages parked in the environment, from `state`, of the applications in `applications`
  # (D-216): an application did not take each one after 10 deliveries. Each row names the
  # application, the event, the id of the message and when it was parked, never its content. A row
  # of an application in `deployable` has **Deliver again** and **Drop message**, which send
  # `parked` with the action, the durable consumer, the sequence and the id of the message. A row a
  # request not done yet covers says so, and why the request waits when the operator said; a row
  # whose request waits keeps **Drop message**. Under the list, the messages
  # lost before they were parked. Nothing when nothing is parked or lost of those applications.
  attr :id, :string, required: true
  attr :state, :any, required: true, doc: "a `t:state/0`"
  attr :applications, :any, required: true, doc: "the names of the applications shown, a `MapSet`"

  attr :deployable, :any,
    required: true,
    doc: "the names of those whose parked messages the reader may handle, a `MapSet`"

  @spec parked(map()) :: Phoenix.LiveView.Rendered.t()
  defp parked(assigns) do
    parked =
      case assigns.state do
        %{parked: _parked} = status -> Ehos.Deployments.parked(status, assigns.applications)
        _not_read -> nil
      end

    assigns = assign(assigns, :parked, parked)

    ~H"""
    <.table_card
      :if={@parked && (@parked.messages != [] or @parked.lost != [] or @parked.full)}
      id={@id}
      title="Parked messages"
      count={length(@parked.messages)}
    >
      <:description>
        An application did not take each of these messages after 10 deliveries. EHOS keeps the
        message here, so that the application can take the next messages. Deliver it again
        after you correct the application, or drop it. EHOS does not show the content of a
        message.
      </:description>

      <:notice :if={@parked.full or @parked.count > length(@parked.messages)}>
        <p :if={@parked.full} id={"#{@id}-full"} class="text-[13px] text-error-ink">
          The store of parked messages is full. EHOS does not park more messages until a person
          delivers again or drops some. A message that waits longer than the maximum age of its
          stream is lost.
        </p>

        <p :if={@parked.count > length(@parked.messages)} id={"#{@id}-more"} class="text-[13px]">
          The applications that you can see have {@parked.count} messages parked here. The list shows the oldest messages of each subscriber.
        </p>
      </:notice>

      <:empty>
        No message of the applications that you can see is parked here now.
      </:empty>

      <.table
        id={"#{@id}-list"}
        rows={@parked.messages}
        row_id={&"#{@id}-#{&1.sequence}"}
      >
        <:col :let={row} label="Application">{row.application}</:col>
        <:col :let={row} label="Event">
          <span class="font-mono text-xs break-all">{row.event}</span>
          <span class="block font-mono text-xs break-all text-fg-tertiary">
            {row.engine_consumer}
          </span>
        </:col>
        <:col :let={row} label="Message">
          <span class="font-mono text-xs break-all">{row.id}</span>
          <span :if={row.reason} class="block text-xs text-fg-tertiary">{row.reason}</span>
        </:col>
        <:col :let={row} label="Parked">
          <span :if={row.parked_at} class="eh-record whitespace-nowrap">
            {Calendar.strftime(row.parked_at, "%Y-%m-%d %H:%M UTC")}
          </span>
        </:col>
        <:col :let={row} label="">
          <%= cond do %>
            <% request = request_of(@parked.requested, row) -> %>
              <.badge id={"#{@id}-#{row.sequence}-requested"}>requested</.badge>
              <span
                :if={waits_on?(request, row)}
                id={"#{@id}-#{row.sequence}-waiting"}
                class="block text-xs text-fg-tertiary"
              >
                {request.waiting}
              </span>
              <div
                :if={waits_on?(request, row) && MapSet.member?(@deployable, row.application)}
                class="mt-2 flex justify-end"
              >
                <.drop_button id={@id} row={row} />
              </div>
            <% MapSet.member?(@deployable, row.application) -> %>
              <div class="flex justify-end gap-2">
                <.button
                  id={"#{@id}-#{row.sequence}-deliver"}
                  class="btn btn-secondary btn-sm"
                  phx-click="parked"
                  phx-value-action="deliver"
                  phx-value-consumer={row.consumer}
                  phx-value-sequence={row.sequence}
                  phx-value-parked-id={row.id}
                >
                  Deliver again
                </.button>
                <.drop_button id={@id} row={row} />
              </div>
            <% true -> %>
          <% end %>
        </:col>
      </.table>

      <:foot :if={@parked.lost != []}>
        <div id={"#{@id}-lost"}>
          <p class="mb-2 text-[13px]">
            An application did not take these messages, and EHOS could not park them. If a message
            has no reason, its stream dropped it first. Reset the relay of the publisher, so that it
            publishes its log again. If the reason says that the message is larger than NATS takes,
            a reset does not help. NATS refuses the copy of the message again. The message stays in
            the stream of its publisher until the stream drops it.
          </p>
          <.table
            id={"#{@id}-lost-list"}
            rows={Enum.with_index(@parked.lost)}
            row_id={fn {_row, index} -> "#{@id}-lost-#{index}" end}
          >
            <:col :let={{row, _index}} label="Application">{row.application}</:col>
            <:col :let={{row, _index}} label="Event">
              <span class="font-mono text-xs break-all">{row.event}</span>
            </:col>
            <:col :let={{row, _index}} label="Found">
              <span :if={row.parked_at} class="eh-record whitespace-nowrap">
                {Calendar.strftime(row.parked_at, "%Y-%m-%d %H:%M UTC")}
              </span>
            </:col>
            <:col :let={{row, index}} label="Reason">
              <span :if={row.reason} id={"#{@id}-lost-#{index}-reason"} class="text-[13px]">
                {row.reason}
              </span>
            </:col>
          </.table>
        </div>
      </:foot>
    </.table_card>
    """
  end

  attr :id, :string, required: true
  attr :row, :map, required: true

  defp drop_button(assigns) do
    ~H"""
    <.button
      id={"#{@id}-#{@row.sequence}-drop"}
      class="btn btn-secondary btn-sm"
      phx-click="parked"
      phx-value-action="drop"
      phx-value-consumer={@row.consumer}
      phx-value-sequence={@row.sequence}
      phx-value-parked-id={@row.id}
      data-confirm={"Drop the message #{@row.id} of #{@row.event}? #{@row.application} does not get it. You cannot undo this."}
    >
      Drop message
    </.button>
    """
  end

  # The request the operator has not done yet that covers the message: by its sequence, or all of
  # its consumer's. A request that waits says why (D-218).
  # A request waits on a row when why it waits names no copy, or names this one.
  defp waits_on?(request, row),
    do: request.waiting != nil and request.waiting_sequence in [nil, row.sequence]

  # The request that waits on the row, when one does, or else the first that covers it.
  defp request_of(requested, row) do
    covering =
      Enum.filter(
        requested,
        &(&1.consumer == row.consumer and &1.sequence in [nil, row.sequence])
      )

    Enum.find(covering, &waits_on?(&1, row)) || List.first(covering)
  end

  @doc "A consumer's problem as a person reads it, in a badge."
  @spec problem_label(Ehos.Environments.Cluster.problem()) :: String.t()
  def problem_label(:missed), do: "missed messages"
  def problem_label(:blocked), do: "blocked"
  def problem_label(:at_risk), do: "at risk"
  def problem_label(:stuck), do: "stuck"

  @doc "What a consumer's problem means, and what to do, as its badge's title says it."
  @spec problem_help(Ehos.Environments.Cluster.problem(), Ehos.Environments.Cluster.delivery()) ::
          String.t()
  def problem_help(:missed, %{missed_at: %DateTime{} = at}),
    do:
      "By #{Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")}, the stream had dropped a message that " <>
        "the application did not acknowledge. Reset the relay of the publisher, so that it " <>
        "publishes its log again."

  def problem_help(:missed, _row),
    do:
      "The stream dropped a message that the application did not acknowledge. Reset the relay " <>
        "of the publisher, so that it publishes its log again."

  def problem_help(:blocked, _row),
    do:
      "The application did not acknowledge as many messages as the server hands out. The " <>
        "server delivers no more until the application acknowledges one. Read the logs of the " <>
        "application."

  def problem_help(:at_risk, _row),
    do:
      "The stream will soon drop a message that the application did not acknowledge. Read the " <>
        "logs of the application."

  def problem_help(:stuck, _row),
    do:
      "The oldest message waits for an acknowledgement for 5 minutes or more. Read the logs of " <>
        "the application."

  defp problem_kind(:at_risk), do: :neutral
  defp problem_kind(:stuck), do: :neutral
  defp problem_kind(_grave), do: :error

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
