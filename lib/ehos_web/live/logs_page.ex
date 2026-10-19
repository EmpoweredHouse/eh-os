defmodule EhosWeb.LogsPage do
  @moduledoc """
  What the console's two pages of logs share (#464): an application's in an environment
  (`EhosWeb.LogsLive`) and EHOS's own (`EhosWeb.PlatformLogsLive`). Both read through
  `Ehos.Telemetry`, as the API does, so a reading is checked and recorded alike (P-4).

  The filters are the page's address: `since`, `grep` and, for an application, `deployment`, so a
  reading can be linked to. The newest lines come first; "Older" reads the next page of the same
  range. "Follow" holds a tail (D-97) and puts each new line at the top, keeping the newest
  500; it ends when the person stops it, leaves, loses the binding, or after an hour.
  """

  use EhosWeb, :html

  alias Ehos.Telemetry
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
    |> assign(:read_at, nil)
    |> assign(:form, to_form(%{}, as: :filters))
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
        form: to_form(filters, as: :filters)
      )

    case Telemetry.read(socket.assigns.current_scope, target, filters) do
      {:ok, page} ->
        socket
        |> assign(next: page.next, since: page.since, refusal: nil)
        |> assign(:read_at, System.monotonic_time(:second))
        |> LiveView.stream(:lines, Enum.map(page.lines, &shown/1), reset: true)

      {:error, refusal} ->
        socket
        |> assign(next: nil, refusal: refusal)
        |> LiveView.stream(:lines, [], reset: true)
    end
  end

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
        LiveView.put_flash(socket, :error, too_many())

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

  defp add(socket, line, at),
    do: LiveView.stream_insert(socket, :lines, shown(line), at: at, limit: limit(at))

  # New lines go on top, and the oldest go past 500; older pages go under, and the newest go.
  defp limit(0), do: @kept
  defp limit(_at), do: -@kept

  defp ended(:refused), do: "Following stopped: you may no longer read these logs."
  defp ended(:expired), do: "Following stopped after an hour. Follow again to go on."
  defp ended(:unavailable), do: "Following stopped: the log store stopped answering."
  defp ended(:too_slow), do: "Following stopped: lines came faster than the page could show them."

  defp too_many, do: "You already follow three logs. Stop one to follow another."

  # A line as the page shows it: an id of its own, its time, its message, where it came from, and
  # the rest of its fields.
  defp shown(fields) do
    {time, fields} = Map.pop(fields, "_time")
    {message, fields} = Map.pop(fields, "_msg", "")

    %{
      id: "line-#{System.unique_integer([:positive, :monotonic])}",
      time: time,
      message: message,
      pod: fields["k8s.pod.name"],
      level: fields["severity_text"] || fields["log.level"],
      fields: Map.drop(fields, ~w(k8s.pod.name severity_text log.level))
    }
  end

  @doc "What a refused reading says, in the page's words."
  @spec refusal(Telemetry.refusal()) :: String.t()
  def refusal(:forbidden), do: "You may not read these logs."
  def refusal(:not_found), do: "There is nothing of that name."

  def refusal(:unavailable),
    do:
      "The logs cannot be read now: the log store did not answer, or this installation keeps none."

  def refusal(:too_large),
    do:
      "The newest line asked for is larger than a reading takes. Narrow it with the text or a deployment."

  def refusal({:invalid, reasons}),
    do: Enum.map_join(reasons, " ", &(String.capitalize(&1) <> "."))

  @doc "The filters, the buttons and the lines."
  attr :form, :any, required: true
  attr :lines, :any, required: true
  attr :next, :string, default: nil
  attr :following, :boolean, required: true
  attr :refusal, :any, default: nil

  attr :deployments, :list,
    default: nil,
    doc: "an application's, to narrow to one; nil for EHOS's"

  def logs(assigns) do
    ~H"""
    <.form
      for={@form}
      id="log-filters"
      phx-submit="filter"
      class="flex flex-wrap items-end gap-3 [&_.fieldset]:mb-0 [&_.fieldset]:py-0"
    >
      <div class="w-32">
        <.input field={@form[:since]} label="Since" placeholder="1h" />
      </div>
      <div class="min-w-48 flex-1">
        <.input field={@form[:grep]} label="Text" />
      </div>
      <div :if={@deployments} class="w-64">
        <.input
          field={@form[:deployment]}
          type="select"
          label="Deployment"
          prompt="Every deployment"
          options={Enum.map(@deployments, &{deployment_label(&1), &1.id})}
        />
      </div>
      <.button id="read-logs" type="submit">Read</.button>
      <.button :if={not @following} id="follow-logs" type="button" phx-click="follow">
        Follow
      </.button>
      <.button :if={@following} id="stop-following" type="button" phx-click="stop">
        Stop following
      </.button>
    </.form>

    <.notice :if={@refusal} id="logs-refused" kind={:error}>{refusal(@refusal)}</.notice>
    <p :if={@following} id="following" class="text-sm text-fg-tertiary">
      Following: new lines appear at the top.
    </p>

    <.table id="log-lines" rows={@lines}>
      <:col :let={{_id, line}} label="When">
        <time class="eh-record whitespace-nowrap" title={line.time}>{line.time}</time>
      </:col>
      <:col :let={{_id, line}} label="Pod">
        <span class="font-mono text-xs">{line.pod}</span>
      </:col>
      <:col :let={{_id, line}} label="Line">
        <span :if={line.level} class="mr-2 font-mono text-xs uppercase">{line.level}</span>
        <span class="whitespace-pre-wrap break-all font-mono text-xs">{line.message}</span>
      </:col>
      <:empty><span id="no-log-lines">No lines in this range.</span></:empty>
    </.table>

    <.button :if={@next} id="older-logs" type="button" phx-click="older">Older</.button>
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
end
