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

  @typedoc "The sources that run, by name."
  @type t :: %{atom() => pid() | [pid()]}

  @doc """
  Starts every source. `people` are the console's people, `{email, password}` each, as many as
  `:console_users` asks, `ledger` a credential for ledger in production, `sql` the data session's
  connection options for Postgrex, and `mcp` an assistant's token for production.
  """
  @spec start(Browser.t(), String.t(), keyword(), map()) :: t()
  def start(browser, host, rates, %{people: people, ledger: ledger, sql: sql, mcp: mcp}) do
    users =
      people
      |> Enum.take(rates[:console_users])
      |> Enum.with_index()
      |> Enum.map(fn {{email, password}, index} ->
        Console.start(browser, host, email, password, rates[:dwell] * 1000, index * 7)
      end)

    %{
      console: users,
      ledger:
        every(div(1000, max(rates[:ledger_rps], 1)), fn n ->
          ledger_request(browser, host, ledger, n)
        end),
      sql: sql_session(sql, div(1000, max(rates[:sql_per_second], 1))),
      mcp: every(rates[:mcp_every] * 1000, fn n -> mcp_call(browser, host, mcp, n) end)
    }
  end

  @doc "Stops every source, and returns how many of each one's requests failed."
  @spec stop(t()) :: %{atom() => non_neg_integer()}
  def stop(sources) do
    Map.new(sources, fn
      {:console, users} -> {:console, users |> Enum.map(&Console.stop/1) |> Enum.sum()}
      {name, pid} -> {name, stop_loop(pid)}
    end)
  end

  # `fun` called with a count every `ms` milliseconds, its time included, until `stop_loop/1`;
  # each call that does not answer `:ok` is counted.
  defp every(ms, fun) do
    spawn_link(fn -> loop(ms, fun, 0, 0) end)
  end

  defp loop(ms, fun, n, failed) do
    started = System.monotonic_time(:millisecond)
    failed = if safely(fun, n) == :ok, do: failed, else: failed + 1
    wait = max(ms - (System.monotonic_time(:millisecond) - started), 0)

    receive do
      {:stop, from} -> send(from, {:stopped, self(), failed})
    after
      wait -> loop(ms, fun, n + 1, failed)
    end
  end

  defp safely(fun, n) do
    fun.(n)
  rescue
    _exception -> :error
  end

  defp stop_loop(pid) do
    ref = Process.monitor(pid)
    send(pid, {:stop, self()})

    receive do
      {:stopped, ^pid, failed} ->
        Process.demonitor(ref, [:flush])
        failed

      {:DOWN, ^ref, :process, ^pid, reason} ->
        raise "a source of traffic stopped: #{inspect(reason)}"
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
  # query each `ms` milliseconds.
  defp sql_session(options, ms) do
    spawn_link(fn ->
      {:ok, conn} = Postgrex.start_link(options)
      loop(ms, fn _n -> query(conn) end, 0, 0)
    end)
  end

  defp query(conn) do
    case Postgrex.query(conn, "SELECT count(*) FROM information_schema.tables", []) do
      {:ok, _result} -> :ok
      {:error, _error} -> :error
    end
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

    {port, connection!(port, "")}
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

    code = code!(callback!(browser, jar, Browser.location!(answered, host), host), state)
    exchanged!(browser, host, code, verifier)
  end

  # Where EHOS sends the browser back to the assistant, at its callback on the assistant's own
  # computer: read, never opened. EHOS may send it there at once, or through its continue page.
  defp callback!(browser, jar, location, host) do
    if String.starts_with?(location, McpInspector.redirect_uri()) do
      location
    else
      {_jar, page} = Browser.navigate!(browser, jar, location)
      if page.status != 200, do: raise("EHOS's continue page answered #{page.status}")
      Browser.refresh!(page, host, "EHOS's continue page")
    end
  end

  defp continued!(browser, jar, continue, host) do
    {jar, page} = Browser.navigate!(browser, jar, continue)
    if page.status != 200, do: raise("EHOS's continue page answered #{page.status}")
    Browser.navigate!(browser, jar, Browser.refresh!(page, host, "EHOS's continue page"))
  end

  defp code!(location, state) do
    case URI.decode_query(URI.parse(location).query || "") do
      %{"code" => code, "state" => ^state} -> code
      _other -> raise "EHOS returned the assistant's sign-in without a code"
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

  # One of the assistant's calls: in turn, every tool the server lists.
  defp mcp_call(browser, host, %{token: token, tools: tools, environment: environment}, n),
    do: mcp_tool(browser, host, token, environment, Enum.at(tools, rem(n, length(tools))))
end
