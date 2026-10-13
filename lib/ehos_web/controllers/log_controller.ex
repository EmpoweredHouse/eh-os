defmodule EhosWeb.LogController do
  @moduledoc """
  The logs EHOS keeps, through its API (D-93, #464), for a caller `EhosWeb.Plugs.APIAuth` has
  authenticated, read by the same function as the console's Logs view (`Ehos.Telemetry.read/3`):

  - `GET /api/v1/applications/:name/environments/:environment/logs`, an application's in one
    environment, for whoever holds `ehos.telemetry.read` there;
  - `GET /api/v1/platform/logs`, EHOS's own, for whoever holds it at the whole platform.

  Both take `deployment` (an application's only), `since`, `grep`, `limit` and `after`, and answer
  the newest lines first, a page at a time, the next one named in a `Link` header.

  `…/logs/tail` follows the same logs as they come, as server-sent events (D-97), narrowed by
  `deployment` and `grep`:

  - `event: line`, whose `data` is a line as a reading gives it and whose `id` is its time;
  - `: keep-alive`, a comment, every 15 seconds without a line;
  - `event: end`, whose `data` says why the tail ended: `refused` once the binding that let it
    read is gone, `expired` after an hour, `unavailable` when the store stops answering, `too_slow`
    when the client does not take the lines as they come.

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

    case Telemetry.follow(scope, target, filters, start_offset: resumed_from(conn)) do
      {:ok, follower} ->
        conn
        |> put_resp_content_type("text/event-stream")
        |> put_resp_header("cache-control", "no-cache")
        # A proxy that buffers replies would hold the events back.
        |> put_resp_header("x-accel-buffering", "no")
        |> send_chunked(200)
        |> events(follower)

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

  # Last-Event-ID is the last line's time the client had: it is asked for again from there, at
  # most five minutes back, which Ehos.Telemetry.follow/4 bounds.
  defp resumed_from(conn) do
    with [id | _] <- get_req_header(conn, "last-event-id"),
         {:ok, at, 0} <- DateTime.from_iso8601(id) do
      max(DateTime.diff(DateTime.utc_now(), at) + 1, 0)
    else
      _none -> 0
    end
  end

  # The request's process holds the stream until the tail ends or the client goes: a chunk that
  # cannot be sent says so, and the tail is let go.
  defp events(conn, follower) do
    receive do
      {Telemetry, ^follower, {:lines, lines}} ->
        lines
        |> Enum.map(&event/1)
        |> then(&send_or_stop(conn, follower, &1))
        |> continue(follower)

      {Telemetry, ^follower, {:end, reason}} ->
        case chunk(conn, "event: end\ndata: #{reason}\n\n") do
          {:ok, conn} -> conn
          {:error, _closed} -> conn
        end
    after
      heartbeat() ->
        conn |> send_or_stop(follower, ": keep-alive\n\n") |> continue(follower)
    end
  end

  defp continue({:ok, conn}, follower), do: events(conn, follower)
  defp continue({:gone, conn}, _follower), do: conn

  defp send_or_stop(conn, follower, data) do
    case chunk(conn, data) do
      {:ok, conn} ->
        {:ok, conn}

      {:error, _closed} ->
        :ok = Telemetry.unfollow(follower)
        {:gone, conn}
    end
  end

  defp event(fields) do
    line = line(fields)
    ["id: ", line.time || "", "\nevent: line\ndata: ", Jason.encode!(line), "\n\n"]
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
    |> json(Map.put(about, :lines, Enum.map(page.lines, &line/1)))
  end

  defp answer({:error, :forbidden}, conn, _params, about) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading #{whose(about)} needs ehos.telemetry.read#{where(about)}."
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
