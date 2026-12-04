defmodule Ehos.Credentials.AssistantAddressTest do
  # D-215: each environment's address on the `mcp` role, in one form, and the assistant token that
  # holds one environment.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.Environments.Environment

  @moduletag evidence: "D-215"

  @root "https://mcp.ehos.test/"

  describe "an environment's address" do
    test "is the root for the environment named production of the production type, and its name for another" do
      production = environment_fixture(%{name: "production", type: "production"})
      staging = environment_fixture()

      assert Credentials.assistant_address(production) == @root
      assert Credentials.assistant_address(staging) == @root <> staging.name
    end

    test "the root with or without its slash, and in capitals, is the same address" do
      production = environment_fixture(%{name: "production", type: "production"})

      for address <- [
            @root,
            "https://mcp.ehos.test",
            "HTTPS://MCP.EHOS.TEST/",
            "Https://Mcp.Ehos.Test"
          ] do
        assert Credentials.assistant_environment(address) == {:ok, @root, production}, address
      end
    end

    test "an environment's address in capitals is that address" do
      staging = environment_fixture()

      assert Credentials.assistant_environment("HTTPS://MCP.EHOS.TEST/#{staging.name}") ==
               {:ok, @root <> staging.name, staging}
    end

    test "the root names no environment when the one named production is not of the production type" do
      ephemeral = environment_fixture(%{name: "production"})

      assert Credentials.assistant_environment(@root) == :error

      assert Credentials.assistant_environment(@root <> "production") ==
               {:ok, @root <> "production", ephemeral}
    end

    test "production at the root is not also at its name" do
      _production = environment_fixture(%{name: "production", type: "production"})
      assert Credentials.assistant_environment(@root <> "production") == :error
    end

    test "names no environment with a port, a query, a fragment, user information, percent-encoding or another path" do
      staging = environment_fixture()
      name = staging.name

      for address <- [
            "https://mcp.ehos.test:443/#{name}",
            "https://mcp.ehos.test/#{name}/",
            "https://mcp.ehos.test/#{name}?a=b",
            "https://mcp.ehos.test/#{name}#top",
            "https://grace@mcp.ehos.test/#{name}",
            "https://mcp.ehos.test/%61#{name}",
            "https://mcp.ehos.test/#{name}/tools",
            "https://mcp.ehos.test//#{name}",
            "http://mcp.ehos.test/#{name}",
            "https://ehos.test/#{name}",
            "https://mcp.other.test/#{name}",
            "https://mcp.ehos.test/Nowhere",
            nil
          ] do
        assert Credentials.assistant_environment(address) == :error, inspect(address)
      end
    end

    test "names no environment that is removed" do
      staging = environment_fixture()

      Repo.update_all(from(e in Environment, where: e.id == ^staging.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      assert Credentials.assistant_environment(@root <> staging.name) == :error
    end
  end

  describe "an assistant token" do
    test "verifies for its environment's address, and names the environment's id" do
      person = person_fixture()
      staging = environment_fixture()
      address = Credentials.assistant_address(staging)

      {:ok, issued} =
        Credentials.issue_for_assistant(
          person,
          "mcp-inspector",
          ["ehos.mcp.read"],
          Ecto.UUID.generate(),
          {address, staging}
        )

      assert {:ok, claims} = Credentials.verify_assistant(issued.token)
      assert claims["aud"] == address
      assert claims["ehos_environment_id"] == staging.id
    end

    test "is refused for a credential of EHOS's API and for what is no token" do
      {:ok, ehos} = Credentials.issue(Scope.for_person(admin()), :ehos)

      assert Credentials.verify_assistant(ehos.token) == {:error, :wrong_audience}
      assert Credentials.verify_assistant("not.a.token") == {:error, :malformed}
    end
  end

  defp admin do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    person
  end
end
