defmodule EhosWeb.MeAssistantsControllerTest do
  # D-214, D-215: a person's terminal reads what their AI assistants page shows: whether the MCP
  # server runs, its address of each environment they reach, and the AI assistants they may sign
  # in from, with no capability of their own.
  use EhosWeb.ConnCase, async: true, group: :known_assistants

  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Credentials
  alias Ehos.SignIn.SettingsMock

  @moduletag evidence: "D-214"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "assist#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    %{application_id: version.application_id}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  describe "GET /api/v1/me/assistants" do
    test "a person with no administrator's role reads their addresses and the listed assistants",
         c do
      person = person_fixture()
      staging = environment_fixture()
      _unreached = environment_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application_id, staging.id})
      claude = listed_client_fixture(url: "https://claude.ai/oauth/mcp-oauth-client-metadata")
      other = listed_client_fixture(url: unique_url("assistant.example"), on_computer: true)
      stub(SettingsMock, :mcp_server?, fn -> true end)

      body = c.conn |> as(person) |> get(~p"/api/v1/me/assistants") |> json_response(200)

      assert body == %{
               "mcp_server" => true,
               "addresses" => [
                 %{"environment" => "production", "address" => Credentials.assistant_root()},
                 %{
                   "environment" => staging.name,
                   "address" => Credentials.assistant_root() <> staging.name
                 }
               ],
               "assistants" => [
                 %{
                   "name" => nil,
                   "title" => "assistant.example",
                   "url" => other.url,
                   "on_computer" => true
                 },
                 %{
                   "name" => "claude",
                   "title" => "claude.ai",
                   "url" => claude.url,
                   "on_computer" => false
                 }
               ]
             }
    end

    test "says when the installation runs no MCP server", %{conn: conn} do
      stub(SettingsMock, :mcp_server?, fn -> false end)

      body = conn |> as(person_fixture()) |> get(~p"/api/v1/me/assistants") |> json_response(200)

      assert body == %{
               "mcp_server" => false,
               "addresses" => [
                 %{"environment" => "production", "address" => Credentials.assistant_root()}
               ],
               "assistants" => []
             }
    end

    test "refuses a caller with no credential", %{conn: conn} do
      assert conn |> get(~p"/api/v1/me/assistants") |> json_response(401)
    end
  end
end
