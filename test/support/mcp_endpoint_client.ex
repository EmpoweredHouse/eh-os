defmodule Ehos.Mcp.EndpointClient do
  @moduledoc """
  The `mcp` role's listener as an assistant reaches it, for the role's tests: the listener started
  on a free port with caches of its own, and requests in MCP's stateless protocol of 2026-07-28,
  with their answers read as phantom_mcp streams them.
  """

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [start_supervised!: 1]

  alias Ehos.Mcp.{Endpoint, Rate, Settings}

  @protocol "2026-07-28"

  @doc """
  Starts the listener with `opts` added to its own (`rate:`, `Ehos.Mcp.Rate.defaults/0` when none), and answers its `url`, and the
  `views:` and `credentials:` caches it uses.
  """
  @spec start_endpoint(keyword()) :: %{url: String.t(), views: atom(), credentials: atom()}
  def start_endpoint(opts \\ []) do
    settings = %Settings{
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

    endpoint =
      [settings: settings, views: views, credentials: credentials, rate: Rate.defaults()]
      |> Keyword.merge(opts)

    bandit =
      start_supervised!({Bandit, plug: {Endpoint, endpoint}, ip: :loopback, port: 0})

    {:ok, {_address, port}} = ThousandIsland.listener_info(bandit)
    %{url: "http://127.0.0.1:#{port}", views: views, credentials: credentials}
  end

  @doc "A `GET` of `path`."
  @spec get(%{url: String.t()}, String.t()) :: Req.Response.t()
  def get(c, path), do: Req.get!(c.url <> path, retry: false)

  @doc """
  Posts the JSON-RPC request `body` to `path` with `token`: a token, `{scheme, token}`, or `nil`
  for none.
  """
  @spec mcp(%{url: String.t()}, String.t(), term(), map()) :: Req.Response.t()
  def mcp(c, path, token, body) do
    headers =
      [
        {"accept", "application/json, text/event-stream"},
        {"mcp-protocol-version", @protocol},
        {"mcp-method", body["method"]}
      ] ++
        for({name, value} <- [{"mcp-name", body["params"]["name"]}], value, do: {name, value}) ++
        authorization(token)

    Req.post!(c.url <> path, json: body, headers: headers, retry: false)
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
end
