defmodule EhosWeb.MyAssistantsLiveTest do
  # D-214, D-215: a person with no administrator's role finds the MCP server's addresses, the steps
  # to add one in each AI assistant the installation lists, and their sign-ins from AI assistants,
  # which they end there.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query, only: [where: 2]
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox
  import Phoenix.LiveViewTest

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.SignIn.{AssistantSignIns, RefreshStore, SettingsMock}

  @moduletag evidence: "D-214"

  setup do
    stub(SettingsMock, :mcp_server?, fn -> true end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "assist#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    %{application_id: version.application_id, administrator: administrator}
  end

  describe "the addresses" do
    test "shows production's address and that of each environment the person reaches", c do
      person = person_fixture()
      staging = environment_fixture()
      unreached = environment_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application_id, staging.id})

      {:ok, lv, _html} = c.conn |> log_in_person(person) |> live(~p"/me/assistants")

      assert has_element?(lv, "#mcp-address_root_text", Credentials.assistant_root())

      assert has_element?(
               lv,
               "#mcp-address-#{staging.name}_text",
               Credentials.assistant_root() <> staging.name
             )

      assert has_element?(
               lv,
               ~s(#mcp-address-#{staging.name}_copy[data-value="#{Credentials.assistant_root()}#{staging.name}"])
             )

      refute has_element?(lv, "#mcp-address-#{unreached.name}")
    end

    test "keeps the root apart from ephemeral environments named production and root", c do
      person = person_fixture()

      for name <- ["production", "root"] do
        named = environment_fixture(%{name: name, type: "ephemeral"})
        bind_role(person, "ehos.data_reader", {:application, c.application_id, named.id})
      end

      {:ok, lv, _html} = c.conn |> log_in_person(person) |> live(~p"/me/assistants")

      assert has_element?(lv, "#mcp-address_root_text", Credentials.assistant_root())

      for name <- ["production", "root"] do
        assert has_element?(lv, "#mcp-address-#{name}_text", Credentials.assistant_root() <> name)
      end
    end

    test "says when the installation runs no MCP server", c do
      stub(SettingsMock, :mcp_server?, fn -> false end)

      {:ok, lv, _html} = c.conn |> log_in_person(person_fixture()) |> live(~p"/me/assistants")

      assert has_element?(lv, "#no-mcp-server")
      refute has_element?(lv, "#mcp-addresses-list")
      refute has_element?(lv, "#assistant-steps")
    end

    test "is a tab of the account, in the account box", c do
      {:ok, lv, _html} = c.conn |> log_in_person(person_fixture()) |> live(~p"/me/activity")

      assert has_element?(lv, ~s(#account #account-assistants[href="/me/assistants"]))
    end
  end

  describe "the steps" do
    test "gives the steps of each listed assistant, known ones by name, another in general", c do
      listed_client_fixture(url: "https://claude.ai/oauth/mcp-oauth-client-metadata")
      listed_client_fixture(url: "https://chatgpt.com/oauth/client.json")

      listed_client_fixture(
        url: "https://claude.ai/oauth/claude-code-client-metadata",
        on_computer: true
      )

      other = listed_client_fixture(url: unique_url("assistant.example"))

      {:ok, lv, _html} = c.conn |> log_in_person(person_fixture()) |> live(~p"/me/assistants")

      assert has_element?(lv, "#assistant-claude", "Add custom connector")
      assert has_element?(lv, "#assistant-chatgpt", "Add custom MCP server")

      assert has_element?(
               lv,
               "#claude-code-command",
               "claude mcp add --transport http ehos #{Credentials.assistant_root()}"
             )

      other_id = "#assistant-other-" <> Base.url_encode64(other.url, padding: false)
      assert has_element?(lv, other_id, "assistant.example")
      assert has_element?(lv, other_id, "remote MCP server")
      refute has_element?(lv, "#no-listed-assistants")
      assert has_element?(lv, "#assistant-consent", "Allow read and change access")
    end

    test "with no listed assistant, says an administrator allows one, linked for an administrator",
         c do
      {:ok, lv, _html} = c.conn |> log_in_person(person_fixture()) |> live(~p"/me/assistants")

      assert has_element?(lv, "#no-listed-assistants")
      refute has_element?(lv, "#assistant-clients-link")

      {:ok, lv, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/me/assistants")

      assert has_element?(lv, ~s(#assistant-clients-link[href="/assistant-clients"]))
    end
  end

  describe "the sign-ins" do
    test "lists the person's assistant sign-ins, and ends one", %{conn: conn} do
      person = person_fixture()
      staging = environment_fixture(%{type: "ephemeral"})
      # Signed in a day ago, so that its first column differs from when it was last used.
      issued = assistant_sign_in_fixture(person, staging, ago: 86_000, ttl: 3600)

      {:ok, lv, _html} = conn |> log_in_person(person) |> live(~p"/me/assistants")

      assert has_element?(lv, "#assistant-name-#{issued.family_id}", "MCP Inspector")
      assert has_element?(lv, "#assistant_sign_ins-#{issued.family_id}", staging.name)

      [listed] = AssistantSignIns.list(Scope.for_person(person), person.id)
      signed_in = Calendar.strftime(listed.signed_in_at, "%Y-%m-%d %H:%M")
      assert has_element?(lv, "#assistant_sign_ins-#{issued.family_id}", signed_in)
      lv |> element("#end-assistant-sign-in-#{issued.family_id}") |> render_click()

      refute has_element?(lv, "#assistant_sign_ins-#{issued.family_id}")
      assert has_element?(lv, "#no-assistant-sign-ins")
      assert RefreshStore.get(Secret.hash(issued.token)) == :error
    end

    test "names a listed AI assistant by its host, and says when its environment was removed",
         %{conn: conn} do
      person = person_fixture()
      staging = environment_fixture(%{type: "ephemeral"})
      client_id = "https://assistant.example/client.json"
      issued = assistant_sign_in_fixture(person, staging, client_id: client_id)

      Ehos.Repo.update_all(
        where(Ehos.Environments.Environment, id: ^staging.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      {:ok, lv, _html} = conn |> log_in_person(person) |> live(~p"/me/assistants")

      row = "#assistant_sign_ins-#{issued.family_id}"

      assert has_element?(
               lv,
               "#assistant-name-#{issued.family_id}",
               ~r/^\s*assistant\.example\s*$/
             )

      assert has_element?(lv, row, client_id)
      assert has_element?(lv, row, "removed")
    end
  end
end
