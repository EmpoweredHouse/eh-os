defmodule Ehos.SignIn.AssistantConnectionsTest do
  # D-214, D-215: a person learns the MCP server's address of each environment they reach, and
  # which AI assistants they may sign in from, with no capability of their own.
  use Ehos.DataCase, async: true, group: :known_assistants

  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.SignIn.{AssistantConnections, SettingsMock}

  @moduletag evidence: "D-214"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "assist#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    # A person holds `ehos.member` at the platform, as an invitation binds it.
    person = person_fixture()
    _ = Ehos.Authority.bind_member(person)

    %{
      admin: Scope.for_person(administrator),
      application_id: version.application_id,
      person: person,
      scope: Scope.for_person(person)
    }
  end

  describe "the addresses" do
    test "a member with no other role binding gets production's address alone", c do
      _unreached = environment_fixture()

      assert AssistantConnections.for_person(c.scope).addresses == [root()]
    end

    test "a role binding in one environment gives that environment's address", c do
      reached = environment_fixture()
      _unreached = environment_fixture()
      bind_role(c.person, "ehos.data_reader", {:application, c.application_id, reached.id})

      assert AssistantConnections.for_person(c.scope).addresses == [
               root(),
               %{environment: reached.name, address: Credentials.assistant_root() <> reached.name}
             ]
    end

    test "a role binding for a whole application reaches its environments, not another's", c do
      production = environment_fixture(%{type: "production"})

      template = template(c)
      own = owned_by(environment_fixture(), c.application_id, template.id)
      _another = owned_by(environment_fixture(), other_application(), template.id)
      bind_role(c.person, "ehos.data_reader", {:application, c.application_id})

      assert AssistantConnections.for_person(c.scope).addresses ==
               [root() | Enum.sort_by([address(production), address(own)], & &1.environment)]
    end

    test "a platform capability in one application reaches every environment, as D-82 reads them",
         c do
      first = environment_fixture()
      another = owned_by(environment_fixture(), other_application(), template(c).id)
      bind_role(c.person, "ehos.application_administrator", {:application, c.application_id})

      assert AssistantConnections.for_person(c.scope).addresses ==
               [root() | Enum.sort_by([address(first), address(another)], & &1.environment)]
    end

    test "a role binding past its end gives no address", c do
      environment = environment_fixture()

      binding =
        bind_role(c.person, "ehos.data_reader", {:application, c.application_id, environment.id})

      binding
      |> Ecto.Changeset.change(
        expires_at: DateTime.add(DateTime.utc_now(:second), -60),
        reason: "Ended for a test"
      )
      |> Repo.update!()

      assert AssistantConnections.for_person(c.scope).addresses == [root()]
    end

    test "a platform capability reaches every environment", c do
      first = environment_fixture()
      second = environment_fixture()
      bind_role(c.person, "ehos.platform_operator")

      assert AssistantConnections.for_person(c.scope).addresses ==
               [root() | Enum.sort_by([address(first), address(second)], & &1.environment)]
    end

    test "an agent's role binding gives its owner no address", c do
      environment = environment_fixture()

      {:ok, agent} =
        Ehos.Agents.create_agent(c.scope, "agent#{System.unique_integer([:positive])}")

      bind_role(agent, "ehos.data_reader", {:application, c.application_id, environment.id})

      assert AssistantConnections.for_person(c.scope).addresses == [root()]
    end
  end

  describe "the assistants and the MCP server" do
    test "each listed client, a known one by its catalogue entry, another by its host", c do
      claude = listed_client_fixture(url: "https://claude.ai/oauth/mcp-oauth-client-metadata")
      other = listed_client_fixture(url: unique_url("assistant.example"), on_computer: true)
      stub(SettingsMock, :mcp_server?, fn -> true end)

      assert AssistantConnections.for_person(c.scope) == %{
               mcp_server: true,
               addresses: [root()],
               assistants: [
                 %{name: nil, title: "assistant.example", url: other.url, on_computer: true},
                 %{name: "claude", title: "claude.ai", url: claude.url, on_computer: false}
               ]
             }
    end

    test "says when the installation runs no MCP server", c do
      stub(SettingsMock, :mcp_server?, fn -> false end)

      assert AssistantConnections.for_person(c.scope) == %{
               mcp_server: false,
               addresses: [root()],
               assistants: []
             }
    end
  end

  defp template(c) do
    {:ok, template} =
      Templates.create(c.admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    template
  end

  defp root, do: %{environment: "production", address: Credentials.assistant_root()}

  defp address(environment),
    do: %{environment: environment.name, address: Credentials.assistant_address(environment)}

  # An ephemeral environment of one application, made from an environment template and expiring,
  # as every such one is.
  defp owned_by(environment, application_id, template_id) do
    expires_at = DateTime.add(DateTime.utc_now(:second), 86_400)

    environment
    |> Ecto.Changeset.change(
      application_id: application_id,
      expires_at: expires_at,
      template_id: template_id
    )
    |> Repo.update!()
  end

  defp other_application do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "other#{System.unique_integer([:positive])}"
    submit_manifest!(administrator, rename_manifest(manifest_fixture(), name)).application_id
  end
end
