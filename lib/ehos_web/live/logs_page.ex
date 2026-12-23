defmodule EhosWeb.LogsPage do
  @moduledoc """
  Reads, filters and follows logs for the console's pages of logs: an application's in an
  environment (`EhosWeb.LogsLive`), EHOS's own (`EhosWeb.PlatformLogsLive`) and the security lines
  (`EhosWeb.SecurityLogsLive`, D-244). Each reads through
  `Ehos.Telemetry`, as the API does, so a reading is checked and recorded alike (D-93).

  The filters are the page's address: `since`, `grep` and, for an application, `deployment`, so a
  reading can be linked to. The newest lines come first; "Older" reads the next page of the same
  range. "Follow" holds a tail and puts each new line at the top, keeping the newest
  500; it ends when the person stops it, leaves, loses the binding, or after an hour.
  """

  use EhosWeb, :html

  alias Ehos.Authority
  alias Ehos.Telemetry
  alias EhosWeb.Forms
  alias Phoenix.LiveView

  # The most lines a page keeps while it follows: a tail can run for an hour.
  @kept 500

  @doc "The filters the page's address may carry."
  @spec filters(map()) :: map()
  def filters(params), do: Map.take(params, ["since", "grep", "deployment"])

  @doc "Sets up the page's assigns for `target`, before its first reading."
  @spec mount(LiveView.Socket.t(), Telemetry.target() | nil) :: LiveView.Socket.t()
  def mount(socket, target) do
    socket
    |> assign(target: target, filters: %{}, next: nil, since: nil, refusal: nil, follower: nil)
    |> assign(read_at: nil, line_count: 0)
    |> assign(:form, filters_form(%{}))
    |> LiveView.stream_configure(:lines, dom_id: & &1.id)
    |> LiveView.stream(:lines, [])
  end

  @doc "Reads the first page of `target` for `filters`, the page's address, ending any tail."
  @spec read(LiveView.Socket.t(), Telemetry.target(), map()) :: LiveView.Socket.t()
  def read(socket, target, filters) do
    socket = stop_following(socket)

    socket =
      assign(socket,
        target: target,
        filters: filters,
        form: filters_form(filters)
      )

    case Telemetry.read(socket.assigns.current_scope, target, filters) do
      {:ok, page} ->
        socket
        |> assign(next: page.next, since: page.since, refusal: nil)
        |> assign(read_at: System.monotonic_time(:second), line_count: length(page.lines))
        |> LiveView.stream(:lines, Enum.map(page.lines, &shown/1), reset: true)

      {:error, refusal} ->
        socket
        |> assign(next: nil, refusal: refusal, line_count: 0)
        |> LiveView.stream(:lines, [], reset: true)
    end
  end

  # The filters as the address gives them. Their refusal, from the parser the API shares, names
  # its field in its words and is said above the lines (#1215).
  defp filters_form(filters),
    do: Forms.form(%{since: :string, grep: :string, deployment: :string}, filters, as: :filters)

  @doc "Reads the page after the one shown, and adds it under it."
  @spec older(LiveView.Socket.t()) :: LiveView.Socket.t()
  def older(%{assigns: %{next: nil}} = socket), do: socket

  def older(socket) do
    %{target: target, filters: filters, next: next, since: since} = socket.assigns
    params = Map.merge(filters, %{"after" => next, "since" => DateTime.to_iso8601(since)})

    case Telemetry.read(socket.assigns.current_scope, target, params) do
      {:ok, page} ->
        socket
        |> assign(:next, page.next)
        |> then(&Enum.reduce(page.lines, &1, fn line, socket -> add(socket, line, -1) end))

      {:error, refusal} ->
        assign(socket, next: nil, refusal: refusal)
    end
  end

  @doc "Starts a tail of the page's target and filters, whose lines come to the page."
  @spec follow(LiveView.Socket.t()) :: LiveView.Socket.t()
  def follow(%{assigns: %{follower: follower}} = socket) when is_pid(follower), do: socket
  def follow(%{assigns: %{target: nil}} = socket), do: socket

  def follow(socket) do
    %{current_scope: scope, target: target, filters: filters, read_at: read_at} = socket.assigns
    # From when the page was read, so nothing written since is missed.
    start_offset = if read_at, do: System.monotonic_time(:second) - read_at + 1, else: 0

    case Telemetry.follow(scope, target, filters, start_offset: start_offset) do
      {:ok, follower} ->
        _ref = Process.monitor(follower)
        assign(socket, :follower, follower)

      {:error, :too_many_tails} ->
        LiveView.put_flash(socket, :error, refusal(:too_many_tails))

      {:error, refusal} ->
        assign(socket, :refusal, refusal)
    end
  end

  @doc "Ends the page's tail, if it has one."
  @spec stop_following(LiveView.Socket.t()) :: LiveView.Socket.t()
  def stop_following(%{assigns: %{follower: follower}} = socket) when is_pid(follower) do
    :ok = Telemetry.unfollow(follower)
    assign(socket, :follower, nil)
  end

  def stop_following(socket), do: socket

  @doc "What the page does with a message from its tail: new lines on top, or its end said."
  @spec handle_tail(LiveView.Socket.t(), pid(), term()) :: LiveView.Socket.t()
  def handle_tail(%{assigns: %{follower: follower}} = socket, follower, {:lines, lines}),
    do: Enum.reduce(lines, socket, &add(&2, &1, 0))

  def handle_tail(%{assigns: %{follower: follower}} = socket, follower, {:end, reason}) do
    socket
    |> assign(:follower, nil)
    |> LiveView.put_flash(:info, ended(reason))
  end

  # A tail stopped before its last message came.
  def handle_tail(socket, _follower, _message), do: socket

  @doc """
  What the page does when a process it monitors goes: its tail, gone without a word, as when the
  store never began its answer, is said to have stopped.
  """
  @spec handle_down(LiveView.Socket.t(), pid()) :: LiveView.Socket.t()
  def handle_down(%{assigns: %{follower: follower}} = socket, follower),
    do: handle_tail(socket, follower, {:end, :unavailable})

  def handle_down(socket, _pid), do: socket

  @doc "Empties the lines, as when the page shows no target."
  @spec clear(LiveView.Socket.t()) :: LiveView.Socket.t()
  def clear(socket) do
    socket
    |> assign(:line_count, 0)
    |> LiveView.stream(:lines, [], reset: true)
  end

  # The stream keeps at most 500 lines, and so does the count its card shows.
  defp add(socket, line, at) do
    socket
    |> LiveView.stream_insert(:lines, shown(line), at: at, limit: limit(at))
    |> assign(:line_count, min(socket.assigns.line_count + 1, @kept))
  end

  # New lines go on top, and the oldest go past 500; older pages go under, and the newest go.
  defp limit(0), do: @kept
  defp limit(_at), do: -@kept

  defp ended(:refused),
    do: "EHOS stopped the new lines, because you can no longer read these logs."

  defp ended(:expired),
    do: "EHOS stopped the new lines after 1 hour. Select Follow logs to continue."

  defp ended(:unavailable),
    do:
      "EHOS stopped the new lines, because the log store stopped answering. " <>
        "Select Follow logs to try again."

  defp ended(:too_slow),
    do:
      "EHOS stopped the new lines, because they came faster than the page could show them. " <>
        "Select Follow logs to try again."

  # A line as the page shows it: an id of its own, its time, its message, where it came from, and
  # the rest of its fields.
  defp shown(fields) do
    {time, fields} = Map.pop(fields, "_time")
    {message, fields} = Map.pop(fields, "_msg", "")

    %{
      id: "line-#{System.unique_integer([:positive, :monotonic])}",
      time: time,
      message: message,
      # A server's own line comes from no pod, and names its node (D-245).
      pod: fields["k8s.pod.name"] || fields["k8s.node.name"],
      level: fields["severity_text"] || fields["log.level"],
      fields: Map.drop(fields, ~w(k8s.pod.name severity_text log.level))
    }
  end

  @doc """
  What a refused reading, or a refused follow, says in the page's words; EHOS's API says the same
  (`EhosWeb.LogController`), but names for a terminal the capability and the place that the page
  shows around it: `{:forbidden, capability, place}`.
  """
  @spec refusal(
          Telemetry.refusal()
          | :too_many_tails
          | {:forbidden, Authority.capability(), String.t()}
        ) ::
          String.t()
  def refusal(:forbidden),
    do:
      "You cannot read these logs. " <>
        "Ask a person who manages role bindings for a role that lets you read them."

  def refusal({:forbidden, capability, place}),
    do:
      "You cannot read these logs. Ask a person who manages role bindings for a role that " <>
        "grants #{capability} #{place}."

  def refusal(:not_found),
    do: "EHOS has no application or environment with this name. Choose another environment."

  def refusal(:unavailable),
    do:
      "EHOS cannot read the logs now. The log store did not answer, or this installation " <>
        "keeps no logs. Try again later."

  def refusal(:too_large),
    do:
      "EHOS cannot show the newest line, because it is too large. " <>
        "Add a Text or Deployment filter to read other lines."

  def refusal(:too_many_tails), do: "You already follow 3 logs. Stop one to follow another."

  def refusal({:invalid, reasons}),
    do: Enum.map_join(reasons, " ", &(first_up(&1) <> "."))

  @doc """
  The two sources of the installation's tab Logs (D-244): EHOS's own lines and the security lines,
  each a link to its page, the one shown marked as the current page. A page shows it above the
  card, outside the card's sentence, which is a paragraph.
  """
  attr :active, :atom, required: true, values: [:platform, :security]

  @spec logs_source(map()) :: Phoenix.LiveView.Rendered.t()
  def logs_source(assigns) do
    ~H"""
    <nav id="logs-source" aria-label="Source of the logs" class="mt-4 flex gap-4 text-sm">
      <.link
        navigate={~p"/installation/logs"}
        class={["link", @active == :platform && "font-semibold"]}
        aria-current={@active == :platform && "page"}
      >
        EHOS
      </.link>
      <.link
        navigate={~p"/installation/logs/security"}
        class={["link", @active == :security && "font-semibold"]}
        aria-current={@active == :security && "page"}
      >
        Security
      </.link>
    </nav>
    """
  end

  @doc """
  The card of logs: "Follow logs" or "Stop following" in its head, the filters under it, then the
  lines, newest first, and "Show older lines" in its foot. The page gives the card's sentence.
  """
  attr :form, :any, required: true
  attr :lines, :any, required: true
  attr :count, :integer, required: true, doc: "the number of lines the stream holds"
  attr :next, :string, default: nil
  attr :following, :boolean, required: true
  attr :refusal, :any, default: nil
  attr :origin, :string, default: "Pod", doc: "the heading of the column with a line's origin"

  attr :deployments, :list,
    default: nil,
    doc: "an application's, to narrow to one; nil for EHOS's"

  slot :description, required: true

  @spec logs(map()) :: Phoenix.LiveView.Rendered.t()
  def logs(assigns) do
    ~H"""
    <.table_card id="log-lines" title="Logs" count={@count}>
      <:description>{render_slot(@description)}</:description>
      <:actions>
        <.button
          :if={not @following}
          id="follow-logs"
          class="btn btn-secondary btn-sm"
          type="button"
          phx-click="follow"
        >
          Follow logs
        </.button>
        <.button
          :if={@following}
          id="stop-following"
          class="btn btn-secondary btn-sm"
          type="button"
          phx-click="stop"
        >
          Stop following
        </.button>
      </:actions>
      <:form>
        <%!-- In a card narrower than 36rem, each filter and the button take the whole line. --%>
        <.form for={@form} id="log-filters" phx-submit="filter" class="form-row">
          <div class="w-32 @max-xl:w-full">
            <.input field={@form[:since]} label="Since" placeholder="1h" />
          </div>
          <div class="min-w-48 flex-1">
            <.input field={@form[:grep]} label="Text" />
          </div>
          <div :if={@deployments} class="w-64 @max-xl:w-full">
            <.input
              field={@form[:deployment]}
              type="select"
              label="Deployment"
              prompt="All deployments"
              options={Enum.map(@deployments, &{deployment_label(&1), &1.id})}
            />
          </div>
          <.button id="read-logs" type="submit" class="btn btn-secondary @max-xl:w-full">
            Read logs
          </.button>
        </.form>
      </:form>
      <:notice :if={@refusal || @following}>
        <.notice :if={@refusal} id="logs-refused" kind={:error}>{refusal(@refusal)}</.notice>
        <p :if={@following} id="following" class="text-sm text-fg-tertiary">
          EHOS adds each new line at the top.
        </p>
      </:notice>
      <:empty>
        <span id="no-log-lines">
          No log lines in this range. A line shows here when a workload writes it.
        </span>
      </:empty>
      <:foot :if={@next}>
        <.button id="older-logs" type="button" phx-click="older">Show older lines</.button>
      </:foot>
      <.table id="log-lines-list" rows={@lines}>
        <:col :let={{_id, line}} label="When">
          <time class="eh-record whitespace-nowrap" title={line.time}>{line.time}</time>
        </:col>
        <:col :let={{_id, line}} label={@origin}>
          <span class="font-mono text-xs">{line.pod}</span>
        </:col>
        <:col :let={{_id, line}} label="Line">
          <span :if={line.level} class="mr-2 font-mono text-xs uppercase">{line.level}</span>
          <span class="whitespace-pre-wrap break-all font-mono text-xs">{line.message}</span>
        </:col>
      </.table>
    </.table_card>
    """
  end

  defp deployment_label(%{image: image, at: at}) do
    short =
      case String.split(image, "@sha256:", parts: 2) do
        [_repository, hex] -> "sha256:" <> String.slice(hex, 0, 12)
        _other -> image
      end

    "#{Calendar.strftime(at, "%Y-%m-%d %H:%M")} · #{short}"
  end

  # As String.capitalize/1, without lowering the rest: "… not EHOS's" keeps its names.
  defp first_up(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp first_up(""), do: ""
end
