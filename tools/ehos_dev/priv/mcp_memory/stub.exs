# The governance plane's internal listener and an application, for `mix ehos.mcp.memory`
# (`Ehos.Dev.McpMemory`): one HTTPS listener, reached as `governance` and as `billing`, that
# answers each request at the MCP server's bounds. EHOS's view of every person holds one
# application, billing, with one command the person may run without a confirmation; the view is
# padded to VIEW_BYTES with tiny objects, the shape that decodes largest. The exchange answers a
# credential, and the command answers ANSWER_BYTES of JSON after 2 seconds, as an application at
# work. Run in the image with `bin/ehos eval`, in a container of its own.
{:ok, _apps} = Application.ensure_all_started(:bandit)

dir = "/etc/ehos-mcp-memory"
view_bytes = String.to_integer(System.fetch_env!("VIEW_BYTES"))
answer_bytes = String.to_integer(System.fetch_env!("ANSWER_BYTES"))
# Each `{"a":0},` is 8 bytes, so the list is at most `bytes`.
tiny = fn bytes -> for i <- 1..div(bytes - 8, 8), do: %{"a" => rem(i, 10)} end

capability = %{
  "capability" => "billing.record_note",
  "contract" => "billing.notes",
  "kind" => "command",
  "name" => "record_note",
  "label" => "Record a note",
  "description" => "Records a note.",
  "guidance" => nil,
  "exposure" => "listed",
  "opened_by" => "domain",
  "confirm" => false,
  "creates" => false,
  "input" => %{
    "type" => "object",
    "additionalProperties" => false,
    "properties" => %{"note" => %{"type" => "string"}}
  }
}

view = fn padding ->
  Jason.encode!(%{
    "environment" => "staging",
    "applications" => [
      %{
        "application" => "billing",
        "environment" => "staging",
        "address" => "https://billing:4444",
        "audience" => "billing/staging",
        "capabilities" => ["billing.record_note"],
        "document" => %{
          "schema" => "ehos.assistant/v1",
          "capabilities" => [
            Map.put(capability, "output", %{"type" => "object", "examples" => padding})
          ],
          "contracts" => [
            %{
              "id" => "billing.notes",
              "context" => "notes",
              "context_label" => "Notes",
              "description" => "Notes."
            }
          ],
          "processes" => []
        }
      }
    ]
  })
end

:persistent_term.put(:view, view.(tiny.(view_bytes - byte_size(view.([])))))
:persistent_term.put(:answer, Jason.encode!(tiny.(answer_bytes)))

defmodule Ehos.Dev.McpMemory.Stub do
  @behaviour Plug
  import Plug.Conn

  @exchanged ~s({"access_token":"credential","token_type":"Bearer","expires_in":600,) <>
               ~s("issued_token_type":"urn:ietf:params:oauth:token-type:access_token"})

  def init(opts), do: opts

  def call(conn, _opts) do
    {:ok, _body, conn} = read_body(conn, length: 1_000_000)

    case conn.request_path do
      "/internal/v1/assistants/view" ->
        answer(conn, :persistent_term.get(:view))

      "/internal/v1/assistants/exchange" ->
        answer(conn, @exchanged)

      "/api/commands/" <> _capability ->
        Process.sleep(2_000)
        answer(conn, :persistent_term.get(:answer))

      _other ->
        send_resp(conn, 404, "{}")
    end
  end

  defp answer(conn, body),
    do: conn |> put_resp_content_type("application/json") |> send_resp(200, body)
end

{:ok, _pid} =
  Bandit.start_link(
    plug: Ehos.Dev.McpMemory.Stub,
    scheme: :https,
    port: 4444,
    certfile: Path.join(dir, "stub.crt"),
    keyfile: Path.join(dir, "stub.key"),
    http_2_options: [enabled: false]
  )

IO.puts(
  "ehos-mcp-memory: stub ready, view #{byte_size(:persistent_term.get(:view))} bytes, " <>
    "answer #{byte_size(:persistent_term.get(:answer))} bytes"
)

Process.sleep(:infinity)
