# The assistants, for `mix ehos.mcp.memory` (`Ehos.Dev.McpMemory`): WAVES waves of REQUESTS
# requests at once to the MCP server, each with a signed assistant token of a person of its own and
# a body of BODY_BYTES that runs billing's command. The stub answers each with the largest view and
# answer, so the server holds the most its bounds let in. Prints how the requests ended, as JSON.
# Run in the image with `bin/ehos eval`, in a container of its own.
{:ok, _apps} = Application.ensure_all_started(:req)

waves = String.to_integer(System.fetch_env!("WAVES"))
requests = String.to_integer(System.fetch_env!("REQUESTS"))
body_bytes = String.to_integer(System.fetch_env!("BODY_BYTES"))
jwk = JOSE.JWK.generate_key({:okp, :Ed25519})

token = fn person ->
  claims = %{
    "aud" => "https://mcp.ehos.example.com/staging",
    "exp" => System.os_time(:second) + 600,
    "scope" => "ehos.mcp.read ehos.mcp.write",
    "sub" => person,
    "client_id" => "mcp-memory",
    "jti" => Base.url_encode64(:crypto.strong_rand_bytes(9))
  }

  {_jws, compact} =
    jwk |> JOSE.JWT.sign(%{"alg" => "EdDSA", "typ" => "at+jwt"}, claims) |> JOSE.JWS.compact()

  compact
end

meta = %{
  "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
  "io.modelcontextprotocol/clientCapabilities" => %{}
}

body = fn note ->
  Jason.encode!(%{
    "jsonrpc" => "2.0",
    "id" => 1,
    "method" => "tools/call",
    "params" => %{
      "name" => "command",
      "_meta" => meta,
      "arguments" => %{
        "application" => "billing",
        "capability" => "billing.record_note",
        "arguments" => %{"note" => note}
      }
    }
  })
end

payload = body.(String.duplicate("a", body_bytes - byte_size(body.(""))))

outcome = fn
  {:ok, %Req.Response{status: 200, body: "event: message\ndata: " <> data}} ->
    case Jason.decode!(data) do
      %{"result" => %{"isError" => true, "content" => [%{"text" => text} | _rest]}} ->
        "tool error: " <> String.slice(text, 0, 120)

      %{"result" => %{"content" => _content}} ->
        "answered"

      other ->
        "other: " <> String.slice(inspect(other), 0, 120)
    end

  {:ok, %Req.Response{status: status}} ->
    "status #{status}"

  {:error, error} ->
    "error: " <> Exception.message(error)
end

call = fn person ->
  "http://mcp:8080/staging"
  |> Req.post(
    body: payload,
    retry: false,
    receive_timeout: 60_000,
    headers: [
      {"content-type", "application/json"},
      {"accept", "application/json, text/event-stream"},
      {"mcp-protocol-version", "2026-07-28"},
      {"mcp-method", "tools/call"},
      {"mcp-name", "command"},
      {"authorization", "Bearer " <> token.(person)}
    ]
  )
  |> outcome.()
end

outcomes =
  Enum.flat_map(1..waves, fn wave ->
    1..requests
    |> Task.async_stream(&call.("person-#{wave}-#{&1}"),
      max_concurrency: requests,
      timeout: 90_000
    )
    |> Enum.map(fn {:ok, outcome} -> outcome end)
  end)

IO.puts("ehos-mcp-memory: outcomes " <> Jason.encode!(Enum.frequencies(outcomes)))
