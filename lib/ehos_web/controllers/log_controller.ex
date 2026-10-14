defmodule EhosWeb.LogController do
  @moduledoc """
  The logs EHOS keeps, through its API (D-93, #464), for a caller `EhosWeb.Plugs.APIAuth` has
  authenticated, read by the same function as the console's Logs view (`Ehos.Telemetry.read/3`):

  - `GET /api/v1/applications/:name/environments/:environment/logs`, an application's in one
    environment, for whoever holds `ehos.telemetry.read` there;
  - `GET /api/v1/platform/logs`, EHOS's own, for whoever holds `ehos.platform_telemetry.read` at
    the whole platform (D-102).

  Both take `deployment` (an application's only), `since`, `grep`, `limit` and `after`, and answer
  the newest lines first, a page at a time, the next one named in a `Link` header.

  `…/logs/tail` follows the same logs as they come, as server-sent events (D-97), narrowed by
  `deployment` and `grep`:

  - `event: line`, whose `data` is a line as a reading gives it and whose `id` is its time;
  - `: keep-alive`, a comment, every 15 seconds without a line;
  - `event: end`, whose `data` says why the tail ended: `refused` once the binding that let it
    read is gone, `expired` after an hour, `credential_expired` when the credential that opened
    it expires, which a client renews before it reconnects with `Last-Event-ID`, `unavailable`
    when the store stops answering or never begins, `too_slow` when the client does not take the
    lines as they come.

  A client that reconnects with `Last-Event-ID` gets the lines after that time again, from at most
  five minutes back. A principal follows at most three logs at once; a fourth is
  `429 too_many_tails`. A refusal before the stream starts is the reading's, as JSON.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Telemetry

  @doc false
  def index(conn, %{"name" => name, "environment" => environment} = params) do
    conn
    |> read({name, environment}, params)
    |> answer(conn, params, %{application: name, environment: environment})
  end

  @doc false
  def platform(conn, params) do
    conn
    |> read(:platform, params)
    |> answer(conn, params, %{application: "ehos"})
  end

  @doc false
  def tail(conn, %{"name" => name, "environment" => environment} = params),
    do: follow(conn, {name, environment}, params, %{application: name, environment: environment})

  @doc false
  def platform_tail(conn, params), do: follow(conn, :platform, params, %{application: "ehos"})

  defp follow(conn, target, params, about) do
    filters = Map.take(params, ["deployment", "grep"])
    scope = conn.assigns.current_scope

    resumed = resumed_after(conn)

    opts = [
      start_offset: start_offset(resumed),
      ends_at: conn.assigns[:credential_expires_at]
    ]

    case Telemetry.follow(scope, target, filters, opts) do
      {:ok, follower} ->
        # A tail that goes without a word, as one whose store never began its answer, ends too.
        ref = Process.monitor(follower)

        conn
        |> put_resp_content_type("text/event-stream")
        |> put_resp_header("cache-control", "no-store")
        # A proxy that buffers replies would hold the events back.
        |> put_resp_header("x-accel-buffering", "no")
        |> send_chunked(200)
        |> events({follower, ref}, resumed)

      {:error, :too_many_tails} ->
        refuse(
          conn,
          :too_many_requests,
          :too_many_tails,
          "You already follow three logs. Stop one to follow another."
        )

      refused ->
        answer(refused, conn, params, about)
    end
  end

  # Last-Event-ID is the last line's time the client had: the store is asked again from a second
  # before it, at most five minutes back, which Ehos.Telemetry.follow/4 bounds, and what is not
  # after it is not sent again.
  defp resumed_after(conn) do
    # Only an id this API gave, a line's time as the store writes it, is taken back.
    with [id | _] <- get_req_header(conn, "last-event-id"),
         true <- Telemetry.store_time?(id),
         {:ok, at, 0} <- DateTime.from_iso8601(id) do
      {at, Telemetry.nanoseconds(id)}
    else
      _none -> nil
    end
  end

  defp start_offset(nil), do: 0
  defp start_offset({at, _id}), do: max(DateTime.diff(DateTime.utc_now(), at) + 1, 0)

  # The request's process holds the stream until the tail ends or the client goes: a chunk that
  # cannot be sent says so, and the tail is let go.
  defp events(conn, {follower, ref} = tail, resumed) do
    receive do
      {Telemetry, ^follower, {:lines, lines}} ->
        lines
        |> Enum.filter(&after?(&1, resumed))
        |> Enum.map(&event/1)
        |> then(&send_or_stop(conn, tail, &1))
        |> continue(tail, resumed)

      {Telemetry, ^follower, {:end, reason}} ->
        ended(conn, ref, reason)

      {:DOWN, ^ref, :process, ^follower, _reason} ->
        ended(conn, ref, :unavailable)
    after
      heartbeat() ->
        conn |> send_or_stop(tail, ": keep-alive\n\n") |> continue(tail, resumed)
    end
  end

  defp after?(_line, nil), do: true

  defp after?(%{"_time" => time}, {_at, id}) when is_binary(time),
    do: Telemetry.nanoseconds(time) > id

  defp after?(_line, _resumed), do: true

  # Bandit may serve the connection's next request from this process: nothing of the tail is left.
  defp ended(conn, ref, reason) do
    Process.demonitor(ref, [:flush])

    case chunk(conn, "event: end\ndata: #{reason}\n\n") do
      {:ok, conn} -> conn
      {:error, _closed} -> conn
    end
  end

  defp continue({:ok, conn}, tail, resumed), do: events(conn, tail, resumed)
  defp continue({:gone, conn}, _tail, _resumed), do: conn

  defp send_or_stop(conn, {follower, ref}, data) do
    case chunk(conn, data) do
      {:ok, conn} ->
        {:ok, conn}

      {:error, _closed} ->
        Process.demonitor(ref, [:flush])
        :ok = Telemetry.unfollow(follower)
        {:gone, conn}
    end
  end

  # A line without a time sends no id, which would reset the client's place to nothing. The store
  # writes the time; a line break in it would end the field all the same.
  defp event(fields) do
    line = line(fields)
    data = ["event: line\ndata: ", Jason.encode!(line), "\n\n"]

    case line.time do
      time when is_binary(time) -> ["id: ", String.replace(time, ["\r", "\n"], ""), "\n" | data]
      nil -> data
    end
  end

  defp heartbeat,
    do: Application.get_env(:ehos, __MODULE__, [])[:heartbeat] || :timer.seconds(15)

  defp read(conn, target, params),
    do:
      Telemetry.read(
        conn.assigns.current_scope,
        target,
        Map.drop(params, ["name", "environment"])
      )

  defp answer({:ok, page}, conn, params, about) do
    conn
    |> next_link(params, page)
    # Logs can hold what no cache should keep.
    |> put_resp_header("cache-control", "no-store")
    |> json(Map.put(about, :lines, Enum.map(page.lines, &line/1)))
  end

  defp answer({:error, :forbidden}, conn, _params, about) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading #{whose(about)} needs #{Telemetry.capability(target(about))}#{where(about)}."
    )
  end

  defp answer({:error, :not_found}, conn, _params, about) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "No application is named #{about.application}, or no environment #{about.environment}."
    )
  end

  defp answer({:error, {:invalid, reasons}}, conn, _params, _about) do
    refuse(conn, :unprocessable_entity, :invalid, Enum.map_join(reasons, " ", &(&1 <> ".")))
  end

  defp answer({:error, :too_large}, conn, _params, _about) do
    refuse(
      conn,
      :unprocessable_entity,
      :too_large,
      "The newest line asked for is larger than a reading takes, so none can be shown. " <>
        "Narrow the reading with grep or deployment."
    )
  end

  defp answer({:error, :unavailable}, conn, _params, _about) do
    refuse(
      conn,
      :service_unavailable,
      :logs_unavailable,
      "The logs cannot be read now: this installation keeps none, or its store did not answer. Try again."
    )
  end

  defp whose(%{environment: environment} = about),
    do: "#{about.application}'s logs in #{environment}"

  defp whose(_platform), do: "EHOS's own logs"

  # Only whether the reading is an application's or EHOS's own, for the capability it needs.
  defp target(%{environment: _environment}), do: {:application, nil, nil}
  defp target(_platform), do: :platform

  defp where(%{environment: _environment}), do: " for it there"
  defp where(_platform), do: " at the whole platform"

  # A line as the store keeps it: its time, its message, and the attributes the collector set.
  defp line(fields) do
    {time, fields} = Map.pop(fields, "_time")
    {message, fields} = Map.pop(fields, "_msg", "")
    %{time: time, message: message, fields: fields}
  end

  defp next_link(conn, _params, %{next: nil}), do: conn

  # The next page reads the same range: from the time the first one read from, not again from a
  # duration, which would move with the clock.
  defp next_link(conn, params, page) do
    query =
      params
      |> Map.take(["deployment", "grep", "limit"])
      |> Map.merge(%{"since" => DateTime.to_iso8601(page.since), "after" => page.next})

    put_resp_header(
      conn,
      "link",
      ~s(<#{unverified_url(conn, conn.request_path, query)}>; rel="next")
    )
  end
end
