defmodule Ehos.Dev.ReferenceUsage.Traffic do
  @moduledoc """
  The traffic of a small team on the reference installation of `Ehos.Dev.ReferenceUsage`: people
  in the console (`Ehos.Dev.ReferenceUsage.Console`), requests to ledger in production, one data
  session with a query each second through the data gateway, and an AI assistant calling a tool of
  EHOS's MCP server every few seconds. `traffic/1` holds its rates, which the task takes as options.

  Each source runs in a process of its own, linked to the caller, and counts the requests that were
  not answered as it expects; `stop/1` ends them all and returns the counts. Nothing here prints a
  credential, a password, a code or a token.
  """

  alias Ehos.Dev.McpInspector
  alias Ehos.Dev.ReferenceUsage.Browser
  alias Ehos.Dev.ReferenceUsage.Console
  alias Ehos.Dev.ReferenceUsage.Terminal

  @protocol "2026-07-28"
  @client "mcp-inspector"

  @defaults [
    console_users: 3,
    ledger_rps: 5,
    sql_per_second: 1,
    mcp_every: 5,
    dwell: 10,
    steady: 300
  ]

  @doc """
  The traffic's rates, `opts` over the defaults: `:console_users` people in the console (3), each
  opening a page every `:dwell` seconds (10); `:ledger_rps` requests to ledger each second (5);
  `:sql_per_second` queries each second in the data session (1); a tool call every `:mcp_every`
  seconds (5); and `:steady`, the seconds the traffic runs alone (300).
  """
  @spec traffic(keyword()) :: keyword()
  def traffic(opts), do: Keyword.merge(@defaults, Keyword.take(opts, Keyword.keys(@defaults)))

  @typedoc "The sources that run, and what renews their tokens, by name."
  @type t :: %{atom() => pid() | [pid()]}

  @typedoc """
  What a source did: in each phase, the requests it sent and how many failed, and, for the
  console's people, the paths of the pages that failed.
  """
  @type counts :: %{
          phases: %{String.t() => %{sent: non_neg_integer(), failed: non_neg_integer()}},
          failed_pages: [String.t()]
        }

  # Ledger's credential and the assistant's token live ten minutes (D-33): each is renewed well
  # before.
  @renew_ms 300_000

  # A source stops between two requests: past a request's 30 seconds, and past a tunnel's 120
  # seconds to open again.
  @stop_ms 150_000
  @reopen_ms 10_000

  @doc """
  Starts every source. `people` are the console's people, `{email, password}` each, as many as
  `:console_users` asks; `ledger` makes a credential for ledger in production; `sql` opens the
  data session's tunnel and answers its port and Postgrex's connection options (`tunnel!/1`); and
  `mcp` holds the assistant's `:sign_in`, which makes its token, its `:tools` and its
  `:environment`. A credential and a token are made again every 5 minutes, and a tunnel that ends,
  as a deployment ends a data session (D-116), is opened again.
  """
  @spec start(Browser.t(), String.t(), keyword(), map()) :: t()
  def start(browser, host, rates, %{people: people, ledger: ledger, sql: sql, mcp: mcp}) do
    users =
      people
      |> Enum.take(rates[:console_users])
      |> Enum.with_index()
      |> Enum.map(fn {{email, password}, index} ->
        Console.start(browser, host, email, password, rates[:dwell] * 1000, index * 7, "steady")
      end)

    {credential, ledger_renewal} = held(ledger)
    {token, mcp_renewal} = held(mcp.sign_in)
    assistant = %{token: token, tools: mcp.tools, environment: mcp.environment}

    %{
      console: users,
      ledger:
        every(div(1000, rates[:ledger_rps]), fn n ->
          ledger_request(browser, host, Agent.get(credential, & &1), n)
        end),
      sql: sql_session(sql, div(1000, rates[:sql_per_second])),
      mcp: every(rates[:mcp_every] * 1000, fn n -> mcp_call(browser, host, assistant, n) end),
      ledger_credential: ledger_renewal,
      mcp_token: mcp_renewal,
      holders: [credential, token]
    }
  end

  @doc "Counts each later request of every source in the phase `phase`."
  @spec phase(t(), String.t()) :: :ok
  def phase(sources, phase) do
    for {name, pids} <- sources,
        name != :holders,
        pid <- List.wrap(pids),
        do: send(pid, {:phase, phase})

    :ok
  end

  @doc """
  Stops every source, and returns what each one did; `:ledger_credential` and `:mcp_token` count
  their renewals.
  """
  @spec stop(t()) :: %{atom() => counts()}
  def stop(sources) do
    {holders, sources} = Map.pop(sources, :holders, [])

    counts =
      Map.new(sources, fn
        {:console, users} -> {:console, users |> Enum.map(&Console.stop/1) |> merged()}
        {name, pid} -> {name, %{phases: stop_loop(pid), failed_pages: []}}
      end)

    Enum.each(holders, &Agent.stop/1)
    counts
  end

  @doc """
  The counts of several sources as one: each phase's requests and failures added, and the pages
  that failed for any of them.

      iex> Ehos.Dev.ReferenceUsage.Traffic.merged([
      ...>   %{phases: %{"steady" => %{sent: 30, failed: 1}}, failed_pages: ["/a"]},
      ...>   %{phases: %{"steady" => %{sent: 29, failed: 0}, "upgrade" => %{sent: 3, failed: 3}},
      ...>     failed_pages: ["/a", "/b"]}
      ...> ])
      %{phases: %{"steady" => %{sent: 59, failed: 1}, "upgrade" => %{sent: 3, failed: 3}}, failed_pages: ["/a", "/b"]}
  """
  @spec merged([counts()]) :: counts()
  def merged(all) do
    %{
      phases:
        Enum.reduce(all, %{}, fn counts, total ->
          Map.merge(total, counts.phases, fn _phase, a, b ->
            %{sent: a.sent + b.sent, failed: a.failed + b.failed}
          end)
        end),
      failed_pages: all |> Enum.flat_map(& &1.failed_pages) |> Enum.uniq() |> Enum.sort()
    }
  end

  @doc """
  Ends whatever of `sources` still runs, its tunnel included, without counting: for a run that
  failed. Sources already stopped are skipped.
  """
  @spec halt(t() | nil) :: :ok
  def halt(nil), do: :ok

  def halt(sources) do
    {holders, sources} = Map.pop(sources, :holders, [])
    {sql, sources} = Map.pop(sources, :sql)
    {people, sources} = Map.pop(sources, :console, [])

    # Each on its own, the data session first, so one that does not stop leaves no tunnel open.
    loops = [sql | Map.values(sources)]
    Enum.each(loops, &ignored(fn -> stop_loop(&1) end))
    Enum.each(people, &ignored(fn -> Console.stop(&1) end))
    Enum.each(holders, &ignored(fn -> Agent.stop(&1) end))
  end

  defp ignored(fun) do
    _ = fun.()
    :ok
  rescue
    _exception -> :ok
  catch
    :exit, _reason -> :ok
  end

  # A value `make` returns, held by an Agent and made again every @renew_ms; a making that fails
  # keeps the value before and is counted.
  # The first value is made in the caller: one that raises there is the run's error, where inside
  # the Agent it would end the caller through the link, past every `after` that cleans up.
  defp held(make) do
    first = make.()
    {:ok, agent} = Agent.start_link(fn -> first end)

    renewal =
      every(@renew_ms, fn
        0 ->
          :ok

        _n ->
          value = make.()
          Agent.update(agent, fn _old -> value end)
      end)

    {agent, renewal}
  end

  # `fun` called with a count every `ms` milliseconds, its time included, until `stop_loop/1`;
  # each call is counted in the phase it was made in, and each that does not answer `:ok` failed.
  defp every(ms, fun) do
    spawn_link(fn -> loop(ms, fun, 0, "steady", %{}) end)
  end

  defp loop(ms, fun, n, phase, phases) do
    deadline = System.monotonic_time(:millisecond) + ms
    phases = counted(phases, phase, safely(fun, n))
    loop_wait(ms, fun, n + 1, phase, phases, deadline)
  end

  defp loop_wait(ms, fun, n, phase, phases, deadline) do
    receive do
      {:stop, from} -> send(from, {:stopped, self(), phases})
      {:phase, next} -> loop_wait(ms, fun, n, next, phases, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> loop(ms, fun, n, phase, phases)
    end
  end

  defp counted(phases, phase, answer) do
    failed = if answer == :ok, do: 0, else: 1

    Map.update(
      phases,
      phase,
      %{sent: 1, failed: failed},
      &%{sent: &1.sent + 1, failed: &1.failed + failed}
    )
  end

  # A call that raised or exited, as a library's call that timed out exits, is a failure: it never
  # ends the source.
  defp safely(fun, n) do
    fun.(n)
  rescue
    _exception -> :error
  catch
    :exit, _reason -> :error
  end

  defp stop_loop(pid) do
    ref = Process.monitor(pid)
    send(pid, {:stop, self()})

    receive do
      {:stopped, ^pid, counts} ->
        Process.demonitor(ref, [:flush])
        counts

      {:DOWN, ^ref, :process, ^pid, reason} ->
        raise "a source of traffic stopped: #{inspect(reason)}"
    after
      @stop_ms -> raise "a source of traffic did not stop within #{div(@stop_ms, 1000)} seconds"
    end
  end

  @doc """
  Records an entry in ledger in production, with `credential`, as its clients' commands do
  (`POST /api/commands/ledger.record_entry`).
  """
  @spec ledger_request(Browser.t(), String.t(), String.t(), non_neg_integer()) :: :ok | :error
  def ledger_request(browser, host, credential, n) do
    entry = "reference-#{System.unique_integer([:positive])}-#{n}"

    case Browser.at(browser, "ledger.production.#{host}", "/api/commands/ledger.record_entry",
           method: :post,
           json: %{entry_id: entry, amount: rem(n, 1000) + 1},
           auth: {:bearer, credential}
         ) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> :ok
      _other -> :error
    end
  end

  # The data session: a Postgrex connection to the tunnel `ehosctl db tunnel` holds open, with a
  # query each `ms` milliseconds. The source owns the tunnel: one that ends is opened again at the
  # next query, and `stop_loop/1` closes it.
  defp sql_session(open, ms) do
    spawn_link(fn -> sql_loop(%{open: open, ms: ms, phase: "steady"}, nil, %{}) end)
  end

  defp sql_loop(source, session, phases) do
    deadline = System.monotonic_time(:millisecond) + source.ms
    {session, answer} = sql_query(source.open, session)
    sql_wait(source, session, counted(phases, source.phase, answer), deadline)
  end

  defp sql_wait(source, session, phases, deadline) do
    tunnel = if is_map(session), do: session.port

    receive do
      {:stop, from} ->
        _ = closed(session)
        send(from, {:stopped, self(), phases})

      {:phase, phase} ->
        sql_wait(%{source | phase: phase}, session, phases, deadline)

      {^tunnel, {:exit_status, _status}} ->
        sql_wait(source, closed(session), phases, deadline)

      {_closed, {:exit_status, _status}} ->
        sql_wait(source, session, phases, deadline)

      {_port, {:data, _data}} ->
        sql_wait(source, session, phases, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        sql_loop(source, session, phases)
    end
  end

  # A tunnel that could not be opened is tried again 10 seconds later, not at every query: a
  # refusal would otherwise start ehosctl, and ask EHOS for a session, each second.
  defp sql_query(open, nil) do
    case safely(fn _n -> opened(open) end, 0) do
      %{} = session -> sql_query(open, session)
      :error -> {{:closed_until, System.monotonic_time(:millisecond) + @reopen_ms}, :error}
    end
  end

  defp sql_query(open, {:closed_until, at} = closed) do
    if System.monotonic_time(:millisecond) >= at,
      do: sql_query(open, nil),
      else: {closed, :error}
  end

  defp sql_query(_open, session) do
    {session,
     safely(
       fn _n ->
         case Postgrex.query(session.conn, "SELECT count(*) FROM information_schema.tables", []) do
           {:ok, _result} -> :ok
           {:error, _error} -> :error
         end
       end,
       0
     )}
  end

  defp opened(open) do
    {port, options} = open.()

    case Postgrex.start_link(options) do
      {:ok, conn} ->
        %{port: port, conn: conn}

      _error ->
        _ = close_tunnel(port)
        :error
    end
  end

  defp closed(session) when not is_map(session), do: nil

  defp closed(session) do
    _ = close_tunnel(session.port)

    _ =
      try do
        GenServer.stop(session.conn, :normal, 5_000)
      catch
        :exit, _reason -> :ok
      end

    nil
  end

  @doc """
  Opens `ehosctl db tunnel` for ledger in production in `terminal`, and returns the port it runs
  in and the connection options for Postgrex, from the libpq connection string it prints and the
  password file it names. The port's program is ended with `close_tunnel/1`.
  """
  @spec tunnel!(Terminal.t()) :: {port(), keyword()}
  def tunnel!(terminal) do
    env =
      for {name, value} <- terminal.env,
          do: {String.to_charlist(name), if(value, do: String.to_charlist(value), else: false)}

    port =
      Port.open({:spawn_executable, String.to_charlist(terminal.binary)}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["db", "tunnel", "ledger", "--env", "production", "--ttl", "2h"],
        env: env,
        cd: String.to_charlist(terminal.dir)
      ])

    try do
      {port, connection!(port, "")}
    rescue
      exception ->
        _ = close_tunnel(port)
        reraise exception, __STACKTRACE__
    end
  end

  @doc "Ends the tunnel `tunnel!/1` opened, and its data session with it."
  @spec close_tunnel(port()) :: :ok
  def close_tunnel(port) do
    case Port.info(port, :os_pid) do
      {:os_pid, pid} ->
        _ = System.cmd("pkill", ["-INT", "-P", Integer.to_string(pid)], stderr_to_stdout: true)
        _ = System.cmd("kill", ["-INT", Integer.to_string(pid)], stderr_to_stdout: true)
        :ok

      nil ->
        :ok
    end
  end

  defp connection!(port, seen) do
    case libpq(seen) do
      nil ->
        receive do
          {^port, {:data, data}} ->
            connection!(port, seen <> data)

          {^port, {:exit_status, status}} ->
            raise "ehosctl db tunnel exited #{status}:\n#{Terminal.shown(seen)}"
        after
          120_000 -> raise "ehosctl db tunnel gave no connection within 2 minutes"
        end

      fields ->
        postgrex_options(fields)
    end
  end

  @doc """
  The fields of the first libpq connection string in `output`: a line of `key=value` pairs that
  names a host, a port and a password file. `nil` when there is none yet.

      iex> Ehos.Dev.ReferenceUsage.Traffic.libpq("  host=shared-rw hostaddr=127.0.0.1 port=6543 dbname=ledger user=s_1 passfile=/tmp/p sslmode=verify-full\\n")
      %{"host" => "shared-rw", "hostaddr" => "127.0.0.1", "port" => "6543", "dbname" => "ledger", "user" => "s_1", "passfile" => "/tmp/p", "sslmode" => "verify-full"}
  """
  @spec libpq(String.t()) :: %{String.t() => String.t()} | nil
  def libpq(output) do
    output
    |> String.split("\n")
    |> Enum.find_value(fn line ->
      fields =
        for pair <- String.split(String.trim(line)),
            [key, value] <- [String.split(pair, "=", parts: 2)],
            into: %{},
            do: {key, String.trim(value, "'")}

      if Enum.all?(~w(host port passfile), &Map.has_key?(fields, &1)), do: fields
    end)
  end

  # The password is the last field of the line in the password file, as libpq reads it.
  # sobelow_skip ["Traversal.FileModule"]
  defp postgrex_options(fields) do
    password =
      fields["passfile"]
      |> File.read!()
      |> String.split("\n", trim: true)
      |> List.first()
      |> String.split(":")
      |> List.last()

    ssl =
      [verify: :verify_peer, server_name_indication: String.to_charlist(fields["host"])] ++
        if(fields["sslrootcert"], do: [cacertfile: fields["sslrootcert"]], else: [])

    [
      hostname: fields["hostaddr"] || fields["host"],
      port: String.to_integer(fields["port"]),
      database: fields["dbname"],
      username: fields["user"],
      password: password,
      ssl: ssl,
      pool_size: 1
    ]
  end

  @doc """
  Signs in as the assistant `mcp-inspector` for `environment`, as the person `email` with
  `password`, through EHOS's log-in and consent pages, with PKCE, allowing it to read; returns the
  access token.
  """
  @spec mcp_sign_in!(Browser.t(), String.t(), String.t(), String.t(), String.t()) :: String.t()
  def mcp_sign_in!(browser, host, email, password, environment) do
    verifier = random(32)
    state = random(12)

    query =
      URI.encode_query(%{
        "response_type" => "code",
        "client_id" => @client,
        "redirect_uri" => McpInspector.redirect_uri(),
        "scope" => "ehos.mcp.read",
        "state" => state,
        "code_challenge" => Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false),
        "code_challenge_method" => "S256",
        "resource" => "https://mcp.#{host}/#{environment}"
      })

    {jar, sent} = Browser.navigate!(browser, %{}, "https://#{host}/oauth/authorize?" <> query)
    log_in = Browser.location!(sent, host)
    {jar, logged_in} = Browser.log_in!(browser, jar, log_in, email, password)
    {jar, consent} = continued!(browser, jar, Browser.location!(logged_in, host), host)

    [request] =
      Regex.run(~r/name="request" value="([^"]+)"/, consent.body, capture: :all_but_first) ||
        raise "EHOS's consent page names no request"

    {jar, answered} =
      Browser.post_form!(browser, jar, host, "/oauth/authorize/consent", [
        {"_csrf_token", Browser.csrf!(consent, "EHOS's consent page")},
        {"answer", "read"},
        {"request", request}
      ])

    {_jar, back} = continued!(browser, jar, Browser.location!(answered, host), host)
    code = code!(Browser.location!(back, host), state)
    exchanged!(browser, host, code, verifier)
  end

  # The continue page sends the browser on to the authorization request, by a meta refresh, which
  # answers with the assistant's callback on its own computer: read, never opened.
  defp continued!(browser, jar, continue, host) do
    {jar, page} = Browser.navigate!(browser, jar, continue)
    if page.status != 200, do: raise("EHOS's continue page answered #{page.status}")
    Browser.navigate!(browser, jar, Browser.refresh!(page, host, "EHOS's continue page"))
  end

  defp code!(location, state) do
    case URI.decode_query(URI.parse(location).query || "") do
      %{"code" => code, "state" => ^state} ->
        code

      %{"error" => error} = answer ->
        raise "EHOS refused the assistant's sign-in: #{error} #{answer["error_description"]}"

      _other ->
        raise "EHOS returned the assistant's sign-in without a code, at " <>
                Browser.first_segment(URI.parse(location).path || "/")
    end
  end

  defp exchanged!(browser, host, code, verifier) do
    body =
      URI.encode_query(%{
        "grant_type" => "authorization_code",
        "client_id" => @client,
        "code" => code,
        "redirect_uri" => McpInspector.redirect_uri(),
        "code_verifier" => verifier
      })

    case Browser.at(browser, host, "/oauth/token",
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: body
         ) do
      {:ok, %Req.Response{status: 200, body: %{"access_token" => token}}} -> token
      {:ok, %Req.Response{status: status}} -> raise "EHOS's token endpoint answered #{status}"
      {:error, exception} -> raise "EHOS's token endpoint: #{Browser.failure(exception)}"
    end
  end

  defp random(bytes), do: Base.url_encode64(:crypto.strong_rand_bytes(bytes), padding: false)

  @doc """
  A JSON-RPC request `method` with `params` to `environment` on EHOS's MCP server, as a client of
  the stateless protocol sends it, with the assistant's `token`. Answers the status and the
  JSON-RPC response.
  """
  @spec mcp_rpc(Browser.t(), String.t(), String.t(), String.t(), String.t(), map()) ::
          {:ok, pos_integer(), term()} | {:error, String.t()}
  def mcp_rpc(browser, host, token, environment, method, params) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => @protocol,
      "io.modelcontextprotocol/clientCapabilities" => %{}
    }

    name = if method == "tools/call", do: [{"mcp-name", params["name"]}], else: []

    headers =
      [
        {"accept", "application/json, text/event-stream"},
        {"mcp-protocol-version", @protocol},
        {"mcp-method", method},
        {"authorization", "Bearer " <> token}
      ] ++ name

    body = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => method,
      "params" => Map.put(params, "_meta", meta)
    }

    case Browser.at(browser, "mcp.#{host}", "/" <> environment,
           method: :post,
           json: body,
           headers: headers
         ) do
      {:ok, %Req.Response{status: status, body: body}} -> {:ok, status, decoded(body)}
      {:error, exception} -> {:error, Browser.failure(exception)}
    end
  end

  defp decoded("event: message\ndata: " <> data), do: data |> String.trim() |> Jason.decode!()
  defp decoded(body), do: body

  @doc "The names of the tools EHOS's MCP server lists in `environment`."
  @spec mcp_tools!(Browser.t(), String.t(), String.t(), String.t()) :: [String.t()]
  def mcp_tools!(browser, host, token, environment) do
    case mcp_rpc(browser, host, token, environment, "tools/list", %{}) do
      {:ok, 200, %{"result" => %{"tools" => tools}}} -> Enum.map(tools, & &1["name"])
      {:ok, status, _body} -> raise "EHOS's MCP server listed no tools: #{status}"
      {:error, reason} -> raise "EHOS's MCP server: #{reason}"
    end
  end

  @doc """
  Calls the tool `name` with no arguments: a tool that needs some answers a tool error, which is
  answered all the same. `:ok` for any JSON-RPC result.
  """
  @spec mcp_tool(Browser.t(), String.t(), String.t(), String.t(), String.t()) :: :ok | :error
  def mcp_tool(browser, host, token, environment, name) do
    case mcp_rpc(browser, host, token, environment, "tools/call", %{
           "name" => name,
           "arguments" => %{}
         }) do
      {:ok, 200, %{"result" => _result}} -> :ok
      _other -> :error
    end
  end

  # One of the assistant's calls: in turn, every tool the server lists, with the token held now.
  defp mcp_call(browser, host, %{token: token, tools: tools, environment: environment}, n) do
    tool = Enum.at(tools, rem(n, length(tools)))
    mcp_tool(browser, host, Agent.get(token, & &1), environment, tool)
  end
end
