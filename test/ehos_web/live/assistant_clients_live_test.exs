defmodule EhosWeb.AssistantClientsLiveTest do
  # D-214 (#2159) in the console: the listed AI assistant clients, the form that lists a URL, a
  # refusal under its field, and the button that removes a client.
  use EhosWeb.ConnCase, async: true, group: :known_assistants

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.SignIn.{AssistantClients, SettingsMock}

  @moduletag :capture_log
  @moduletag evidence: "D-214"

  setup :verify_on_exit!

  setup %{conn: conn} do
    stub(SettingsMock, :assistant_client_hosts, fn -> ["claude.ai"] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{conn: log_in_person(conn, administrator), administrator: administrator}
  end

  test "lists a URL from the form and removes it", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/assistant-clients")

    assert has_element?(view, "#assistant-client-hosts", "claude.ai")
    assert has_element?(view, "#no-assistant-clients")

    url = unique_url("claude.ai")

    view
    |> form("#assistant-client-form", assistant_client: %{url: url, on_computer: "true"})
    |> render_submit()

    assert has_element?(view, "#assistant-client-list", url)
    assert has_element?(view, "#assistant-client-list", "Program on the computer")

    {:ok, [listed]} = AssistantClients.list(Scope.for_person(c.administrator))
    view |> element("#remove-assistant-client-#{listed.id}") |> render_click()

    refute has_element?(view, "#assistant-client-list", url)
  end

  @tag evidence: "D-219"
  test "allows a known AI assistant with one action, and says which host the chart lacks", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/assistant-clients")

    assert has_element?(view, "#known-assistant-state-claude", "Not allowed")
    assert has_element?(view, "#allow-known-assistant-chatgpt[disabled]")

    assert has_element?(
             view,
             "#known-assistant-state-chatgpt",
             "Add chatgpt.com to the chart value"
           )

    view |> element("#allow-known-assistant-claude") |> render_click()

    assert has_element?(view, "#known-assistant-state-claude", "Allowed")
    refute has_element?(view, "#allow-known-assistant-claude")

    assert has_element?(
             view,
             "#assistant-client-list",
             "https://claude.ai/oauth/mcp-oauth-client-metadata"
           )

    assert render(view) =~ "You allowed claude.ai. People can now sign in from it."

    {:ok, [listed]} = AssistantClients.list(Scope.for_person(c.administrator))
    view |> element("#remove-assistant-client-#{listed.id}") |> render_click()

    assert has_element?(view, "#allow-known-assistant-claude")
  end

  @tag evidence: "D-219"
  test "offers no Allow for a known assistant whose URL is listed as the other kind, and says why",
       c do
    {:ok, _reading} =
      AssistantClients.add(Scope.for_person(c.administrator), %{
        "url" => "https://claude.ai/oauth/claude-code-client-metadata"
      })

    {:ok, view, _html} = live(c.conn, ~p"/installation/assistant-clients")

    refute has_element?(view, "#allow-known-assistant-claude-code")

    assert has_element?(
             view,
             "#known-assistant-state-claude-code",
             "Its URL is listed as a web client. To allow Claude Code, remove that client"
           )

    assert view
           |> form("#assistant-client-form",
             assistant_client: %{
               url: "https://claude.ai/oauth/claude-code-client-metadata",
               on_computer: "true"
             }
           )
           |> render_submit() =~
             "This URL is listed already as a web client. To list it as a program on the computer"
  end

  test "says a refused URL under its field", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/assistant-clients")

    html =
      view
      |> form("#assistant-client-form",
        assistant_client: %{url: unique_url("elsewhere.example")}
      )
      |> render_submit()

    assert html =~ "The installation does not name this host for AI assistant clients."
    assert has_element?(view, "#no-assistant-clients")
  end

  test "the installation has the tab only for a person who manages clients", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation")

    assert has_element?(
             view,
             "#object-tab-assistant-clients[href='/installation/assistant-clients']"
           )

    {:ok, view, _html} =
      build_conn() |> log_in_person(platform_viewer_fixture()) |> live(~p"/installation")

    refute has_element?(view, "#object-tab-assistant-clients")

    someone = log_in_person(build_conn(), person_fixture())

    assert {:error, {:redirect, %{to: "/"}}} = live(someone, ~p"/installation/assistant-clients")
  end
end
