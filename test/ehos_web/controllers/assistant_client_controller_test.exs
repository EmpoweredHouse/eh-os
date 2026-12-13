defmodule EhosWeb.AssistantClientControllerTest do
  # D-214 (#2159): the AI assistants' clients an installation lists, through EHOS's API, from the
  # functions the console's page calls: the list, a new URL and a removal.
  use EhosWeb.ConnCase, async: true, group: :known_assistants

  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.SignIn.SettingsMock

  @moduletag evidence: "D-214"

  setup :verify_on_exit!

  setup do
    stub(SettingsMock, :assistant_client_hosts, fn -> ["claude.ai"] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "lists a URL, lists the clients and removes it", c do
    url = unique_url("claude.ai")

    created =
      c.conn
      |> as(c.administrator)
      |> post(~p"/api/v1/assistant-clients", %{"url" => url, "on_computer" => true})
      |> json_response(201)

    assert %{"id" => id, "listed_at" => listed_at} = created

    assert created == %{
             "id" => id,
             "url" => url,
             "on_computer" => true,
             "listed_by" => c.administrator.email,
             "listed_at" => listed_at
           }

    assert %{"assistant_clients" => [^created]} =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/assistant-clients")
             |> json_response(200)

    assert c.conn
           |> as(c.administrator)
           |> delete(~p"/api/v1/assistant-clients/#{id}")
           |> json_response(200) == created

    assert c.conn
           |> as(c.administrator)
           |> delete(~p"/api/v1/assistant-clients/#{id}")
           |> json_response(404) == %{
             "error" => "not_found",
             "message" =>
               "EHOS has no listed client of this id. Run ehosctl assistant-clients to see the " <>
                 "clients."
           }
  end

  @tag evidence: "D-219"
  test "lists a known AI assistant by its name, and shows the known ones", c do
    url = "https://claude.ai/oauth/claude-code-client-metadata"

    assert %{"url" => ^url, "on_computer" => true} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/assistant-clients", %{"known" => "claude-code"})
             |> json_response(201)

    assert %{"known_assistants" => known} =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/assistant-clients")
             |> json_response(200)

    assert known == [
             %{
               "name" => "claude",
               "title" => "claude.ai",
               "url" => "https://claude.ai/oauth/mcp-oauth-client-metadata",
               "on_computer" => false,
               "host_named" => true,
               "listed" => false
             },
             %{
               "name" => "claude-code",
               "title" => "Claude Code",
               "url" => url,
               "on_computer" => true,
               "host_named" => true,
               "listed" => true
             },
             %{
               "name" => "chatgpt",
               "title" => "ChatGPT",
               "url" => "https://chatgpt.com/oauth/client.json",
               "on_computer" => false,
               "host_named" => false,
               "listed" => false
             }
           ]

    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/assistant-clients", %{"known" => "gemini"})
           |> json_response(422) == %{
             "error" => "unknown_assistant",
             "message" =>
               "EHOS does not know an AI assistant of this name. Use one of claude, " <>
                 "claude-code, chatgpt, or list the URL of its client."
           }
  end

  test "refuses a host the chart does not name, a URL listed already, and a person without the capability",
       c do
    assert c.conn
           |> as(c.administrator)
           |> post(~p"/api/v1/assistant-clients", %{"url" => unique_url("elsewhere.example")})
           |> json_response(422) == %{
             "error" => "host_not_named",
             "message" =>
               "The installation does not name this host for AI assistant clients. Add the host " <>
                 "to the chart value governance.assistants.clientHosts, then list the URL."
           }

    listed = listed_client_fixture(url: unique_url("claude.ai"))

    assert %{"error" => "taken"} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/assistant-clients", %{"url" => listed.url})
             |> json_response(409)

    assert %{"error" => "listed_as_web_client"} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/assistant-clients", %{"url" => listed.url, "on_computer" => true})
             |> json_response(409)

    someone = person_fixture()

    for conn <- [
          c.conn |> as(someone) |> get(~p"/api/v1/assistant-clients"),
          c.conn |> as(someone) |> post(~p"/api/v1/assistant-clients", %{"url" => unique_url()}),
          c.conn |> as(someone) |> delete(~p"/api/v1/assistant-clients/#{listed.id}")
        ] do
      assert %{"error" => "forbidden"} = json_response(conn, 403)
    end
  end
end
