defmodule Ehos.SignIn.AssistantClientsTest do
  # D-214: an administrator lists and removes the URLs of AI assistants' clients; a URL is listed
  # only on a host the chart names, on port 443, and removing one ends its client's sign-ins.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.SignIn.{AssistantClient, AssistantClients, RefreshStore, SettingsMock}

  doctest AssistantClients, only: [check: 3]

  @moduletag evidence: "D-214"

  setup do
    stub(SettingsMock, :assistant_client_hosts, fn -> ["assistant.example", "claude.ai"] end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{admin: Scope.for_person(administrator), administrator: administrator}
  end

  describe "listing a URL" do
    test "an administrator lists a URL on a host the chart names, recorded", c do
      url = unique_url("claude.ai")

      assert {:ok, reading} =
               AssistantClients.add(c.admin, %{"url" => url, "on_computer" => "true"})

      assert Map.take(reading, [:url, :on_computer, :listed_by]) == %{
               url: url,
               on_computer: true,
               listed_by: c.administrator.email
             }

      assert {:ok, listed} = AssistantClients.list(c.admin)
      assert Enum.find(listed, &(&1.url == url)) == reading

      assert [%Event{outcome: :allowed, details: details}] = rows("assistant_client.add")
      assert details == %{"url" => url, "on_computer" => true}
    end

    test "a URL whose host the chart does not name is refused, with that reason, recorded", c do
      url = unique_url("elsewhere.example")

      assert AssistantClients.add(c.admin, %{"url" => url}) == {:error, :host_not_named}
      refute Repo.exists?(from a in AssistantClient, where: a.url == ^url)
      assert [%Event{outcome: :refused, reason: "host_not_named"}] = rows("assistant_client.add")
    end

    test "a URL that is no document's, or on another port, is refused", c do
      for {url, reason} <- [
            {"http://assistant.example/client.json", :invalid_url},
            {"HTTPS://assistant.example/client.json", :invalid_url},
            {"Https://assistant.example/client.json", :invalid_url},
            {"https://assistant.example/", :invalid_url},
            {"https://assistant.example/client.json#a", :invalid_url},
            {"https://user@assistant.example/client.json", :invalid_url},
            {"https://assistant.example/../client.json", :invalid_url},
            {"https://assistant.example/" <> String.duplicate("a", 2_000), :invalid_url},
            {nil, :invalid_url},
            {"https://assistant.example:8443/client.json", :port}
          ] do
        assert AssistantClients.add(c.admin, %{"url" => url}) == {:error, reason}, inspect(url)
      end
    end

    test "a URL listed already is refused", c do
      url = unique_url()
      assert {:ok, _reading} = AssistantClients.add(c.admin, %{"url" => url})
      assert AssistantClients.add(c.admin, %{"url" => url}) == {:error, :taken}
    end

    test "a person without ehos.assistant_client.manage may neither list, read nor remove, recorded" do
      scope = Scope.for_person(person_fixture())
      listed = listed_client_fixture()

      assert AssistantClients.add(scope, %{"url" => unique_url()}) == {:error, :forbidden}
      assert AssistantClients.list(scope) == {:error, :forbidden}
      assert AssistantClients.remove(scope, listed.id) == {:error, :forbidden}
      refute AssistantClients.manages?(scope)

      assert Repo.get(AssistantClient, listed.id)

      assert Repo.all(
               from e in Event,
                 where: like(e.action, "assistant_client.%") and e.outcome == :refused,
                 select: {e.action, e.reason},
                 order_by: e.action
             ) == [
               {"assistant_client.add", "forbidden"},
               {"assistant_client.read", "missing_capability"},
               {"assistant_client.remove", "forbidden"}
             ]
    end
  end

  describe "listing a known assistant (D-219)" do
    @describetag evidence: "D-219"

    test "an administrator lists one by its name, with its URL and kind, recorded", c do
      assert {:ok, reading} = AssistantClients.add(c.admin, %{"known" => "claude-code"})

      assert Map.take(reading, [:url, :on_computer]) == %{
               url: "https://claude.ai/oauth/claude-code-client-metadata",
               on_computer: true
             }

      assert [%Event{outcome: :allowed, details: details}] = rows("assistant_client.add")

      assert details == %{
               "known" => "claude-code",
               "url" => "https://claude.ai/oauth/claude-code-client-metadata",
               "on_computer" => true
             }
    end

    test "known/1 says which are listed and whose host the chart names", c do
      assert {:ok, _reading} = AssistantClients.add(c.admin, %{"known" => "claude"})
      {:ok, listed} = AssistantClients.list(c.admin)

      assert AssistantClients.known(listed)
             |> Enum.map(&{&1.name, &1.listed, &1.host_named}) == [
               {"claude", true, true},
               {"claude-code", false, true},
               {"chatgpt", false, false}
             ]
    end

    test "known/1 does not count its URL listed as the other kind of client", c do
      assert {:ok, _reading} =
               AssistantClients.add(c.admin, %{
                 "url" => "https://claude.ai/oauth/claude-code-client-metadata"
               })

      {:ok, listed} = AssistantClients.list(c.admin)

      assert AssistantClients.known(listed)
             |> Enum.map(&{&1.name, &1.listed, &1.listed_as_other_kind}) == [
               {"claude", false, false},
               {"claude-code", false, true},
               {"chatgpt", false, false}
             ]
    end

    test "one whose URL is listed as the other kind of client is refused, with that kind", c do
      assert {:ok, _reading} =
               AssistantClients.add(c.admin, %{
                 "url" => "https://claude.ai/oauth/claude-code-client-metadata"
               })

      assert AssistantClients.add(c.admin, %{"known" => "claude-code"}) ==
               {:error, :listed_as_web_client}

      assert {:ok, _reading} =
               AssistantClients.add(c.admin, %{
                 "url" => "https://claude.ai/oauth/mcp-oauth-client-metadata",
                 "on_computer" => "true"
               })

      assert AssistantClients.add(c.admin, %{"known" => "claude"}) ==
               {:error, :listed_on_computer}

      assert for(
               %Event{outcome: :refused, reason: reason} <- rows("assistant_client.add"),
               do: reason
             )
             |> Enum.sort() == ["listed_as_web_client", "listed_on_computer"]
    end

    test "one whose host the chart does not name is refused, with that reason", c do
      assert AssistantClients.add(c.admin, %{"known" => "chatgpt"}) == {:error, :host_not_named}
    end

    test "a name that names no known assistant is refused, recorded", c do
      assert AssistantClients.add(c.admin, %{"known" => "Claude"}) ==
               {:error, :unknown_assistant}

      assert [%Event{outcome: :refused, reason: "unknown_assistant", details: details}] =
               rows("assistant_client.add")

      assert details == %{"known" => "Claude"}
    end

    test "a person without ehos.assistant_client.manage may not list one by name" do
      scope = Scope.for_person(person_fixture())

      assert AssistantClients.add(scope, %{"known" => "claude"}) == {:error, :forbidden}
      assert AssistantClients.add(scope, %{"known" => "nobody"}) == {:error, :forbidden}
    end
  end

  describe "removing a URL" do
    test "deletes it and ends every sign-in of its client, and no other's, recorded", c do
      listed = listed_client_fixture()
      environment = environment_fixture(%{type: "ephemeral"})
      grace = person_fixture()
      its = assistant_sign_in_fixture(grace, environment, client_id: listed.url)
      other = assistant_sign_in_fixture(grace, environment, client_id: unique_url())

      assert AssistantClients.listed?(listed.url)
      assert {:ok, %{url: url}} = AssistantClients.remove(c.admin, listed.id)
      assert url == listed.url

      refute Repo.get(AssistantClient, listed.id)
      refute AssistantClients.listed?(listed.url)
      refute live?(its)
      assert live?(other)

      assert [%Event{outcome: :allowed, details: details}] = rows("assistant_client.remove")
      assert details == %{"id" => listed.id, "url" => listed.url, "on_computer" => false}
    end

    test "an id that names no listed client is not found", c do
      assert AssistantClients.remove(c.admin, Ecto.UUID.generate()) == {:error, :not_found}
      assert AssistantClients.remove(c.admin, "not an id") == {:error, :not_found}
    end
  end

  test "a built-in client is always still listed, a URL only while it is" do
    assert AssistantClients.listed?("mcp-inspector")
    refute AssistantClients.listed?(unique_url())
  end

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp rows(action), do: Repo.all(from e in Event, where: e.action == ^action)
end
