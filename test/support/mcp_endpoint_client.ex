defmodule Ehos.Mcp.EndpointClient do
  @moduledoc """
  The `mcp` role's listener as an assistant reaches it, for the role's tests: the listener started
  on a free port with caches of its own, and requests in MCP's stateless protocol of 2026-07-28,
  with their answers read as phantom_mcp streams them.
  """

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [start_supervised!: 1]

  alias Ehos.Mcp.{Checks, Endpoint, InFlight, Rate, Settings}

  @protocol "2026-07-28"

  @doc """
  Starts the listener with `opts` added to its own (`rate:`, `Ehos.Mcp.Rate.defaults/0` when none), and answers its `url`, and the
  `views:` and `credentials:` caches, the `checks:` registry and the `in_flight:` registry it
  uses. `origins:` is the setting's, `[]` when none.
  """
  @spec start_endpoint(keyword()) :: %{
          url: String.t(),
          views: atom(),
          credentials: atom(),
          checks: atom(),
          in_flight: atom()
        }
  def start_endpoint(opts \\ []) do
    {origins, opts} = Keyword.pop(opts, :origins, [])

    settings = %Settings{
      origins: origins,
      governance: "https://ehos-governance.ehos-system.svc:4444",
      governance_ca: "unused",
      token_file: "unused",
      issuer: "https://ehos.test",
      request_state_key_file: "unused"
    }

    id = System.unique_integer([:positive])
    views = :"mcp_views_#{id}"
    credentials = :"mcp_credentials_#{id}"
    start_supervised!(Supervisor.child_spec({Cachex, [views, []]}, id: views))
    start_supervised!(Supervisor.child_spec({Cachex, [credentials, []]}, id: credentials))
    in_flight = :"mcp_in_flight_#{id}"
    start_supervised!(InFlight.child_spec(in_flight))
    checks = :"mcp_checks_#{id}"
    start_supervised!(Checks.child_spec(checks))

    endpoint =
      [
        settings: settings,
        views: views,
        credentials: credentials,
        checks: checks,
        rate: Rate.defaults(),
        in_flight: in_flight
      ]
      |> Keyword.merge(opts)

    bandit =
      start_supervised!({Bandit, plug: {Endpoint, endpoint}, ip: :loopback, port: 0})

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)

    %{
      url: "http://127.0.0.1:#{port}",
      views: views,
      credentials: credentials,
      checks: checks,
      in_flight: in_flight
    }
  end

  @doc "A `GET` of `path`."
  @spec get(%{url: String.t()}, String.t()) :: Req.Response.t()
  def get(c, path), do: Req.get!(c.url <> path, retry: false)

  @doc """
  Posts the JSON-RPC request `body` to `path` with `token`: a token, `{scheme, token}`, or `nil`
  for none.
  """
  @spec mcp(%{url: String.t()}, String.t(), term(), map(), [{String.t(), String.t()}]) ::
          Req.Response.t()
  def mcp(c, path, token, body, more_headers \\ []) do
    headers =
      more_headers ++
        [
          {"accept", "application/json, text/event-stream"},
          {"mcp-protocol-version", @protocol},
          {"mcp-method", body["method"]}
        ] ++
        for({name, value} <- [{"mcp-name", body["params"]["name"]}], value, do: {name, value}) ++
        authorization(token)

    Req.post!(c.url <> path, json: body, headers: headers, retry: false)
  end

  @doc "A `tools/list` with `token` (or `nil`), as a page at `origin` sends it."
  @spec mcp_from(%{url: String.t()}, String.t(), String.t(), String.t() | nil) :: Req.Response.t()
  def mcp_from(c, path, origin, token),
    do: mcp(c, path, token, list_tools(), [{"origin", origin}])

  @doc "A `GET` of `path`, as a page at `origin` sends it."
  @spec get_from(%{url: String.t()}, String.t(), String.t()) :: Req.Response.t()
  def get_from(c, path, origin),
    do: Req.get!(c.url <> path, headers: [{"origin", origin}], retry: false)

  @doc """
  The browser's preflight of a `POST` to `path` from a page at `origin`, with the headers an MCP
  client sends.
  """
  @spec preflight(%{url: String.t()}, String.t(), String.t()) :: Req.Response.t()
  def preflight(c, path, origin) do
    Req.request!(
      method: :options,
      url: c.url <> path,
      headers: [
        {"origin", origin},
        {"access-control-request-method", "POST"},
        {"access-control-request-headers", "authorization, content-type, mcp-protocol-version"}
      ],
      retry: false
    )
  end

  @doc "The headers of `conn` a page may read, as `access-control-expose-headers` names them."
  @spec exposed(Req.Response.t()) :: [String.t()]
  def exposed(conn) do
    conn.headers
    |> Map.get("access-control-expose-headers", [])
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.map(&String.trim/1)
  end

  defp authorization(nil), do: []
  defp authorization({scheme, token}), do: [{"authorization", scheme <> token}]
  defp authorization(token), do: [{"authorization", "Bearer " <> token}]

  @doc "A `tools/list` request."
  @spec list_tools() :: map()
  def list_tools, do: request("tools/list", %{})

  @doc """
  A `tools/call` of `name` with `arguments`. `params` adds to the request's own, such as
  `requestState` and `inputResponses`; `capabilities` are the client's (elicitation, for one).
  """
  @spec call(String.t(), term(), map(), map()) :: map()
  def call(name, arguments, params \\ %{}, capabilities \\ %{}) do
    request(
      "tools/call",
      Map.merge(%{"name" => name, "arguments" => arguments}, params),
      capabilities
    )
  end

  defp request(method, params, capabilities \\ %{}) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => @protocol,
      "io.modelcontextprotocol/clientCapabilities" => capabilities
    }

    %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => method,
      "params" => Map.put(params, "_meta", meta)
    }
  end

  @doc "The JSON-RPC response, as phantom_mcp streams it: one event, whose data is the response."
  @spec response(Req.Response.t()) :: map()
  def response(%Req.Response{body: "event: message\ndata: " <> data}),
    do: data |> String.trim() |> JSON.decode!()

  def response(conn), do: conn.body

  @doc "The response's result."
  @spec result(Req.Response.t()) :: map()
  def result(conn), do: Map.fetch!(response(conn), "result")

  @doc "A tool's answer that is not an error, decoded from its text."
  @spec text(Req.Response.t()) :: term()
  def text(conn) do
    assert conn.status == 200
    %{"content" => [%{"type" => "text", "text" => text}]} = result = result(conn)
    refute result["isError"]
    JSON.decode!(text)
  end

  @doc "A tool's error, as the model reads it."
  @spec tool_error(Req.Response.t()) :: String.t()
  def tool_error(conn) do
    %{"isError" => true, "content" => [%{"text" => text}]} = result(conn)
    text
  end

  @doc """
  Holds one of `person`'s checks in the `checks:` registry `registry` from a process linked to the
  test, until the process gets `:release`, and answers that process.
  """
  @spec hold_check(atom(), String.t()) :: pid()
  def hold_check(registry, person) do
    test = self()

    pid =
      spawn_link(fn ->
        {:ok, _owner} = Registry.register(registry, person, nil)
        send(test, {:held, self()})

        receive do
          :release -> :ok
        end
      end)

    receive do
      {:held, ^pid} -> pid
    after
      1_000 -> raise "the check of #{person} was not held"
    end
  end
end
