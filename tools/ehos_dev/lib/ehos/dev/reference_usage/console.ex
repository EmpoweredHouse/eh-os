defmodule Ehos.Dev.ReferenceUsage.Console do
  @moduledoc """
  A person in EHOS's console, for the scenario of `Ehos.Dev.ReferenceUsage`: signed in with their
  password, they open a page, keep it open as a browser keeps a LiveView, and open the next one
  every few seconds, through the console's pages in turn.

  Each page is rendered once as HTML, then joined on the LiveView socket the person holds open, as
  `phoenix_live_view`'s JavaScript joins it, so the console holds the LiveView process a browser
  makes; the page before it is left. The socket sends its heartbeat every 30 seconds.

  `pages/0` names every page of the console the person opens, the ledger's pages of an application
  and of an environment among them.
  """

  alias Ehos.Dev.ReferenceUsage.Browser

  @heartbeat_ms 30_000

  # Every LiveView of the console a person reaches (lib/ehos_web/router.ex), with the application
  # `ledger` and the environment `production` where a page names them. The test of this module
  # holds it to the router.
  @pages [
    "/applications",
    "/applications/ledger",
    "/applications/ledger/builds",
    "/applications/ledger/builds/deploy",
    "/applications/ledger/releases",
    "/applications/ledger/environments",
    "/applications/ledger/environments/production",
    "/applications/ledger/previews",
    "/applications/ledger/access",
    "/applications/ledger/secrets",
    "/applications/ledger/logs",
    "/applications/ledger/settings",
    "/people",
    "/installation",
    "/installation/mail",
    "/installation/environments",
    "/installation/environments/production",
    "/installation/templates",
    "/installation/templates/new",
    "/installation/templates/sandbox",
    "/installation/templates/sandbox/edit",
    "/installation/resources",
    "/installation/resources/shared",
    "/installation/domains",
    "/installation/domains/applications",
    "/installation/assistant-clients",
    "/installation/logs",
    "/installation/audit",
    "/promotions",
    "/deploy",
    "/landscape",
    "/environments/production/landscape",
    "/bindings",
    "/ehos-yaml",
    "/account/profile",
    "/account/sign-ins",
    "/account/profile/theme",
    "/account/roles",
    "/account/profile/github",
    "/account/assistants",
    "/account/credentials",
    "/account/data-sessions",
    "/account/activity"
  ]

  @doc "The console's pages a person opens, in turn."
  @spec pages() :: [String.t()]
  def pages, do: @pages

  @doc """
  Starts a person in the console, linked to the caller: `email` and `password` sign them in at
  `host`, through `browser`, and they open the next page every `dwell` milliseconds, from the
  `offset`-th, until `stop/1`. Each page answered other than 200 is counted.
  """
  @spec start(Browser.t(), String.t(), String.t(), String.t(), pos_integer(), non_neg_integer()) ::
          pid()
  def start(browser, host, email, password, dwell, offset) do
    spawn_link(fn ->
      state = %{
        browser: browser,
        host: host,
        email: email,
        password: password,
        jar: nil,
        socket: nil,
        dwell: dwell
      }

      loop(state, @pages |> Stream.cycle() |> Stream.drop(offset), nil, 0)
    end)
  end

  @doc "Stops a person, and returns how many pages were not answered 200."
  @spec stop(pid()) :: non_neg_integer()
  def stop(pid) do
    ref = Process.monitor(pid)
    send(pid, {:stop, self()})

    receive do
      {:stopped, ^pid, failed} ->
        Process.demonitor(ref, [:flush])
        failed

      {:DOWN, ^ref, :process, ^pid, reason} ->
        raise "a person in the console stopped: #{inspect(reason)}"
    end
  end

  # Dialyzer reads `Mint.WebSocket.new/4` with the headers of an upgrade as never answering
  # `{:ok, conn, websocket}`, as test/support/cluster_pages.ex says, so it finds no return from
  # the socket on, and the functions after it never called.
  @dialyzer {:nowarn_function,
             loop: 4,
             connected: 1,
             disconnected: 1,
             waited: 2,
             open: 4,
             view: 1,
             wait: 2,
             heartbeat: 1,
             received: 2,
             push: 4,
             send_frame: 2,
             connect!: 3,
             websocket!: 1}

  # A page that fails, or a socket that closes, as while EHOS restarts in an upgrade, is counted,
  # and the person signs in again and opens a new socket for the next page.
  defp loop(state, pages, joined, failed) do
    [path] = Enum.take(pages, 1)

    {state, joined, failed} =
      try do
        open(connected(state), path, joined, failed)
      rescue
        _exception -> {disconnected(state), nil, failed + 1}
      end

    deadline = System.monotonic_time(:millisecond) + state.dwell

    case waited(state, deadline) do
      {:stop, from, state} ->
        _ = disconnected(state)
        send(from, {:stopped, self(), failed})

      {:next, state} ->
        loop(state, Stream.drop(pages, 1), joined, failed)

      {:lost, state} ->
        loop(state, Stream.drop(pages, 1), nil, failed + 1)
    end
  end

  defp connected(%{socket: nil} = state) do
    {jar, _answer} =
      Browser.log_in!(
        state.browser,
        %{},
        "https://#{state.host}/people/log-in",
        state.email,
        state.password
      )

    %{state | jar: jar, socket: connect!(state.browser, state.host, jar)}
  end

  defp connected(state), do: state

  defp disconnected(%{socket: nil} = state), do: state

  defp disconnected(state) do
    _ = Mint.HTTP.close(state.socket.conn)
    %{state | socket: nil}
  end

  defp waited(%{socket: nil} = state, deadline) do
    receive do
      {:stop, from} -> {:stop, from, state}
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> {:next, state}
    end
  end

  defp waited(state, deadline) do
    wait(state, deadline)
  rescue
    _exception -> {:lost, disconnected(state)}
  end

  # The page rendered as HTML, then joined on the socket, the page before it left.
  defp open(state, path, joined, failed) do
    {jar, page} = Browser.navigate!(state.browser, state.jar, "https://#{state.host}#{path}")
    state = %{state | jar: jar}

    with 200 <- page.status,
         {:ok, view} <- view(page.body) do
      state = if joined, do: push(state, joined, "phx_leave", %{}), else: state
      topic = "lv:" <> view.id

      payload = %{
        "url" => "https://#{state.host}#{path}",
        "params" => %{"_csrf_token" => view.csrf, "_mounts" => 0},
        "session" => view.session,
        "static" => view.static
      }

      {push(state, topic, "phx_join", payload), topic, failed}
    else
      _other -> {state, joined, failed + 1}
    end
  end

  # The main LiveView of a page: its element's id, session and static tokens, and the page's CSRF
  # token, as the dead render writes them.
  defp view(html) do
    with [tag] <- Regex.run(~r/<[^>]*\bdata-phx-main\b[^>]*>/, html),
         [_, id] <- Regex.run(~r/\bid="([^"]+)"/, tag),
         [_, session] <- Regex.run(~r/\bdata-phx-session="([^"]+)"/, tag),
         [_, static] <- Regex.run(~r/\bdata-phx-static="([^"]*)"/, tag),
         [_, csrf] <- Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, html) do
      {:ok, %{id: id, session: session, static: static, csrf: csrf}}
    else
      _none -> :error
    end
  end

  defp wait(state, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)
    heartbeat = max(state.socket.heartbeat_at - System.monotonic_time(:millisecond), 0)

    receive do
      {:stop, from} ->
        {:stop, from, state}

      message ->
        wait(received(state, message), deadline)
    after
      min(left, heartbeat) ->
        if left == 0, do: {:next, state}, else: wait(heartbeat(state), deadline)
    end
  end

  defp heartbeat(state) do
    state = push(state, "phoenix", "heartbeat", %{})
    put_in(state.socket.heartbeat_at, System.monotonic_time(:millisecond) + @heartbeat_ms)
  end

  # What the socket received, read and dropped; a ping is answered, a close raises.
  defp received(state, message) do
    socket = state.socket

    case Mint.WebSocket.stream(socket.conn, message) do
      {:ok, conn, responses} ->
        socket = %{socket | conn: conn}
        data = for {:data, _ref, data} <- responses, into: "", do: data
        {:ok, websocket, frames} = Mint.WebSocket.decode(socket.websocket, data)
        socket = %{socket | websocket: websocket}

        Enum.reduce(frames, %{state | socket: socket}, fn
          {:ping, payload}, state -> send_frame(state, {:pong, payload})
          {:close, code, _reason}, _state -> raise "the console closed the socket (#{code})"
          _frame, state -> state
        end)

      {:error, _conn, error, _responses} ->
        raise "the console's socket failed: #{inspect(error.__struct__)}"

      :unknown ->
        state
    end
  end

  defp push(state, topic, event, payload) do
    socket = state.socket
    ref = Integer.to_string(socket.ref)
    join_ref = if event == "phx_join", do: ref, else: Map.get(socket.joins, topic)
    message = Jason.encode!([join_ref, ref, topic, event, payload])
    joins = if event == "phx_join", do: Map.put(socket.joins, topic, ref), else: socket.joins
    state = %{state | socket: %{socket | ref: socket.ref + 1, joins: joins}}
    send_frame(state, {:text, message})
  end

  defp send_frame(state, frame) do
    socket = state.socket
    {:ok, websocket, data} = Mint.WebSocket.encode(socket.websocket, frame)

    case Mint.WebSocket.stream_request_body(socket.conn, socket.request, data) do
      {:ok, conn} ->
        %{state | socket: %{socket | conn: conn, websocket: websocket}}

      {:error, _conn, error} ->
        raise "sending on the console's socket failed: #{inspect(error.__struct__)}"
    end
  end

  # The LiveView socket, upgraded from HTTPS at 127.0.0.1:443 by the console's host, with the
  # person's cookies and the console's origin, as a browser opens it.
  defp connect!(browser, host, jar) do
    {_jar, page} = Browser.navigate!(browser, jar, "https://#{host}/applications")
    csrf = Browser.csrf!(page, "the console's first page")

    cookies = jar |> Map.get(host, %{}) |> Enum.map_join("; ", fn {k, v} -> "#{k}=#{v}" end)

    {:ok, conn} =
      Mint.HTTP.connect(:https, "127.0.0.1", 443,
        hostname: host,
        protocols: [:http1],
        transport_opts: [cacertfile: browser.ca_file]
      )

    path = "/live/websocket?" <> URI.encode_query(%{"_csrf_token" => csrf, "vsn" => "2.0.0"})

    headers = [
      {"host", host},
      {"cookie", cookies},
      {"origin", "https://#{host}"}
    ]

    {:ok, conn, request} = Mint.WebSocket.upgrade(:wss, conn, path, headers)
    {conn, status, response_headers} = upgraded(conn, request, nil, [])
    {conn, websocket} = websocket!(Mint.WebSocket.new(conn, request, status, response_headers))

    %{
      conn: conn,
      request: request,
      websocket: websocket,
      ref: 1,
      joins: %{},
      heartbeat_at: System.monotonic_time(:millisecond) + @heartbeat_ms
    }
  end

  defp websocket!({:ok, conn, websocket}), do: {conn, websocket}

  defp websocket!({:error, _conn, reason}),
    do: raise("the console refused its socket: #{Exception.message(reason)}")

  defp upgraded(conn, request, status, headers) do
    receive do
      message ->
        {:ok, conn, responses} = Mint.WebSocket.stream(conn, message)

        {status, headers, done?} =
          Enum.reduce(responses, {status, headers, false}, fn
            {:status, ^request, status}, {_s, h, d} -> {status, h, d}
            {:headers, ^request, more}, {s, h, d} -> {s, h ++ more, d}
            {:done, ^request}, {s, h, _d} -> {s, h, true}
            _other, acc -> acc
          end)

        upgrade_done(done?, conn, request, status, headers)
    after
      30_000 -> raise "the console did not open its socket within 30 seconds"
    end
  end

  defp upgrade_done(true, conn, _request, status, headers) when is_integer(status),
    do: {conn, status, headers}

  defp upgrade_done(true, _conn, _request, _status, _headers),
    do: raise("the console answered its socket's upgrade without a status")

  defp upgrade_done(false, conn, request, status, headers),
    do: upgraded(conn, request, status, headers)
end
