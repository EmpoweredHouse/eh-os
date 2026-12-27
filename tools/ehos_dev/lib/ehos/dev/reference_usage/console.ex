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
  # Each page at the address it is drawn at: one that sends the browser on (an old address, a
  # page that picks its first environment) answers 302, and is counted as failed.
  @pages [
    "/applications",
    "/applications/ledger",
    "/applications/ledger/promotions",
    "/applications/ledger/promotions/deploy",
    "/applications/ledger/environments",
    "/applications/ledger/environments/production",
    "/applications/ledger/previews",
    "/applications/ledger/access",
    "/applications/ledger/domains",
    "/applications/ledger/secrets",
    "/applications/ledger/logs?environment=production",
    "/applications/ledger/settings",
    "/people",
    "/installation",
    "/installation/mail",
    "/installation/environments",
    "/installation/environments/production",
    "/installation/templates",
    "/installation/templates/new",
    "/installation/templates/sandbox",
    "/installation/resources",
    "/installation/resources/shared",
    "/installation/domains",
    "/installation/domains/applications",
    "/installation/assistant-clients",
    "/installation/empowered-intelligence",
    "/installation/license",
    "/installation/second-factor",
    "/installation/logs",
    "/installation/logs/security",
    "/installation/audit",
    "/promotions",
    "/deploy",
    "/landscape",
    "/landscape?environment=production",
    "/bindings",
    "/ehos-yaml",
    "/account/profile",
    "/account/sign-ins",
    "/account/second-factor",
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

  @typedoc """
  What a person did: in each phase, the pages they opened and how many failed, and the paths of
  the pages that failed.
  """
  @type counts :: %{
          phases: %{String.t() => %{sent: non_neg_integer(), failed: non_neg_integer()}},
          failed_pages: [String.t()]
        }

  @doc """
  Starts a person in the console, linked to the caller: `email` and `password` sign them in at
  `host`, through `browser`, and they open the next page every `dwell` milliseconds, from the
  `offset`-th, until `stop/1`. Each page answered other than 200 is counted, in the phase
  `phase`, or the one `phase/2` sent last.
  """
  @spec start(
          Browser.t(),
          String.t(),
          String.t(),
          String.t(),
          pos_integer(),
          non_neg_integer(),
          String.t()
        ) :: pid()
  def start(browser, host, email, password, dwell, offset, phase) do
    spawn_link(fn ->
      browser |> person(host, email, password, dwell, phase) |> loop(offset, nil)
    end)
  end

  @doc "Counts each later page of the person `pid` in the phase `phase`."
  @spec phase(pid(), String.t()) :: :ok
  def phase(pid, phase) do
    send(pid, {:phase, phase})
    :ok
  end

  @doc "Stops a person, and returns what they did."
  @spec stop(pid()) :: counts()
  def stop(pid) do
    ref = Process.monitor(pid)
    send(pid, {:stop, self()})

    receive do
      {:stopped, ^pid, counts} ->
        Process.demonitor(ref, [:flush])
        counts

      {:DOWN, ^ref, :process, ^pid, reason} ->
        raise "a person in the console stopped: #{inspect(reason)}"
    end
  end

  @doc """
  Opens every page once, in the caller, as the person `email`, each for `dwell` milliseconds, and
  returns what they did, in the phase `warm`.
  """
  @spec walk(Browser.t(), String.t(), String.t(), String.t(), pos_integer()) :: counts()
  def walk(browser, host, email, password, dwell) do
    state = person(browser, host, email, password, dwell, "warm")

    {state, _joined} =
      Enum.reduce(@pages, {state, nil}, fn path, {state, joined} ->
        {state, joined} = visit(state, path, joined)

        case waited(state, System.monotonic_time(:millisecond) + dwell) do
          {:lost, state} -> {failed(state, path), nil}
          {:next, state} -> {state, joined}
          {:stop, _from, state} -> {state, joined}
        end
      end)

    state |> disconnected() |> counts()
  end

  defp person(browser, host, email, password, dwell, phase) do
    %{
      browser: browser,
      host: host,
      email: email,
      password: password,
      jar: nil,
      socket: nil,
      dwell: dwell,
      phase: phase,
      phases: %{},
      failed_pages: MapSet.new()
    }
  end

  defp counts(state),
    do: %{phases: state.phases, failed_pages: Enum.sort(state.failed_pages)}

  defp sent(state) do
    phases =
      Map.update(state.phases, state.phase, %{sent: 1, failed: 0}, &%{&1 | sent: &1.sent + 1})

    %{state | phases: phases}
  end

  defp failed(state, path) do
    phases =
      Map.update(state.phases, state.phase, %{sent: 1, failed: 1}, &%{&1 | failed: &1.failed + 1})

    %{state | phases: phases, failed_pages: MapSet.put(state.failed_pages, path)}
  end

  # Dialyzer reads `Mint.WebSocket.new/4` with the headers of an upgrade as never answering
  # `{:ok, conn, websocket}`, as test/support/cluster_pages.ex says, so it finds no return from
  # the socket on, and the functions after it never called.
  @dialyzer {:nowarn_function,
             walk: 5,
             loop: 3,
             visit: 3,
             connected: 1,
             signed_in: 1,
             disconnected: 1,
             waited: 2,
             open: 3,
             view: 1,
             wait: 2,
             heartbeat: 1,
             received: 2,
             push: 4,
             send_frame: 2,
             connect!: 3,
             websocket!: 1}

  # A page that fails, or a socket that closes, as while EHOS restarts in an upgrade, is counted,
  # and the person opens a new socket for the next page.
  defp loop(state, index, joined) do
    path = Enum.at(@pages, rem(index, length(@pages)))
    {state, joined} = visit(state, path, joined)
    deadline = System.monotonic_time(:millisecond) + state.dwell

    case waited(state, deadline) do
      {:stop, from, state} ->
        state = disconnected(state)
        send(from, {:stopped, self(), counts(state)})

      {:next, state} ->
        loop(state, index + 1, joined)

      {:lost, state} ->
        loop(failed(state, path), index + 1, nil)
    end
  end

  # One page, opened on a socket that is connected first: a failure at either step is counted, and
  # leaves no socket open.
  defp visit(state, path, joined) do
    state = sent(state)

    with {:ok, state} <- attempt(state, fn -> connected(state) end),
         {:ok, {state, joined, :ok}} <- attempt(state, fn -> open(state, path, joined) end) do
      {state, joined}
    else
      {:ok, {state, joined, :error}} -> {failed(state, path), joined}
      {:error, state} -> {state |> disconnected() |> failed(path), nil}
    end
  end

  # `fun`'s result, or the state with no socket when it raised or exited (a library's call that
  # timed out exits): a person's failure never ends the person.
  defp attempt(state, fun) do
    {:ok, fun.()}
  rescue
    _exception -> {:error, state}
  catch
    :exit, _reason -> {:error, state}
  end

  # A socket with the session the person holds, as a browser opens one again; a person with no
  # session, or one EHOS no longer knows, signs in with their password first.
  defp connected(%{socket: nil, jar: nil} = state), do: connected(signed_in(state))

  defp connected(%{socket: nil} = state) do
    %{state | socket: connect!(state.browser, state.host, state.jar)}
  rescue
    _exception ->
      state |> signed_in() |> then(&%{&1 | socket: connect!(&1.browser, &1.host, &1.jar)})
  end

  defp connected(state), do: state

  defp signed_in(state) do
    {jar, _answer} =
      Browser.log_in!(
        state.browser,
        %{},
        "https://#{state.host}/people/log-in",
        state.email,
        state.password
      )

    %{state | jar: jar}
  end

  defp disconnected(%{socket: nil} = state), do: state

  defp disconnected(state) do
    _ = Mint.HTTP.close(state.socket.conn)
    %{state | socket: nil}
  end

  defp waited(%{socket: nil} = state, deadline) do
    receive do
      {:stop, from} -> {:stop, from, state}
      {:phase, phase} -> waited(%{state | phase: phase}, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> {:next, state}
    end
  end

  defp waited(state, deadline) do
    wait(state, deadline)
  rescue
    _exception -> {:lost, disconnected(state)}
  catch
    :exit, _reason -> {:lost, disconnected(state)}
  end

  # The page rendered as HTML, then joined on the socket, the page before it left.
  defp open(state, path, joined) do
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

      {push(state, topic, "phx_join", payload), topic, :ok}
    else
      _other -> {state, joined, :error}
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

      {:phase, phase} ->
        wait(%{state | phase: phase}, deadline)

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
