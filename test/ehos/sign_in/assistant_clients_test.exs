defmodule Ehos.SignIn.AssistantClientsTest do
  # D-214: an administrator lists and removes the URLs of AI assistants' clients; a URL is listed
  # only on a host the chart names, on port 443, and removing one ends its client's sign-ins.
  use Ehos.DataCase, async: true, group: :known_assistants

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event

  alias Ehos.SignIn.{
    AssistantClient,
    AssistantClients,
    Client,
    ClientDocumentMock,
    RefreshStore,
    SettingsMock
  }

  doctest AssistantClients, only: [check: 3]

  @moduletag evidence: "D-214"

  @redirect "https://assistant.example/callback"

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

  describe "a listed client's document" do
    test "two sign-ins at once fetch it once, and both are answered from that fetch" do
      client = listed_client_fixture()
      test = self()

      expect(ClientDocumentMock, :fetch, fn url, _opts ->
        send(test, {:fetching, self()})
        receive do: (:answer -> {:ok, document(url), :timer.hours(1)})
      end)

      first = Task.async(fn -> AssistantClients.client(client.url) end)
      assert_receive {:fetching, fetcher}
      second = Task.async(fn -> AssistantClients.client(client.url) end)
      :ok = waiting_on(fetcher, second.pid)
      send(fetcher, :answer)

      answer = {:ok, Client.listed(client.url, [@redirect], false)}
      assert Task.await_many([first, second]) == [answer, answer]
      refute_received {:fetching, _another}
    end

    @tag :capture_log
    test "a fetch that crashed answers unreachable to each sign-in that waited for it, and fetches once" do
      client = listed_client_fixture()
      test = self()

      # Every fetch is reported, so a second one shows; only the first waits to be answered.
      calls = :atomics.new(1, [])

      stub(ClientDocumentMock, :fetch, fn _url, _opts ->
        send(test, {:fetching, self()})
        crashed(:atomics.add_get(calls, 1, 1))
      end)

      first = Task.async(fn -> AssistantClients.client(client.url) end)
      assert_receive {:fetching, fetcher}
      second = Task.async(fn -> AssistantClients.client(client.url) end)
      :ok = waiting_on(fetcher, second.pid)
      send(fetcher, :answer)

      assert Task.await_many([first, second]) == [
               {:error, :unreachable},
               {:error, :unreachable}
             ]

      refute_received {:fetching, _another}
    end

    @tag :capture_log
    test "a fetch that crashed is kept unreachable for a minute, as a failed one is" do
      client = listed_client_fixture()
      test = self()

      stub(ClientDocumentMock, :fetch, fn _url, _opts ->
        send(test, :fetched)
        raise "a defect in the fetch"
      end)

      started = Ehos.ClockImpl.monotonic_ms()
      stub(Ehos.ClockMock, :monotonic_ms, fn -> started end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}

      stub(Ehos.ClockMock, :monotonic_ms, fn -> started + :timer.minutes(1) - 1 end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}
      assert_received :fetched
      refute_received :fetched

      stub(Ehos.ClockMock, :monotonic_ms, fn -> started + :timer.minutes(1) end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}
      assert_received :fetched
    end

    @tag :capture_log
    test "a crash does not replace a decision another sign-in kept after it" do
      client = listed_client_fixture()
      test = self()
      calls = :atomics.new(1, [])

      stub(ClientDocumentMock, :fetch, fn url, _opts ->
        send(test, {:fetching, self()})

        case :atomics.add_get(calls, 1, 1) do
          1 -> crashed(1)
          _later -> {:ok, document(url), :timer.hours(1)}
        end
      end)

      # The first sign-in's fetch crashes while that sign-in is paused, so a second one fetches
      # and keeps its decision before the first answers.
      first = Task.async(fn -> AssistantClients.client(client.url) end)
      assert_receive {:fetching, fetcher}
      gone = Process.monitor(fetcher)
      true = :erlang.suspend_process(first.pid)
      send(fetcher, :answer)
      assert_receive {:DOWN, ^gone, :process, ^fetcher, _crashed}

      answer = {:ok, Client.listed(client.url, [@redirect], false)}
      assert AssistantClients.client(client.url) == answer
      assert_received {:fetching, _second}

      true = :erlang.resume_process(first.pid)
      assert Task.await(first) == {:error, :unreachable}

      assert AssistantClients.client(client.url) == answer
      refute_received {:fetching, _third}
    end

    test "a failed fetch is kept a minute" do
      client = listed_client_fixture()
      test = self()

      stub(ClientDocumentMock, :fetch, fn _url, _opts ->
        send(test, :fetched)
        {:error, :unreachable}
      end)

      started = Ehos.ClockImpl.monotonic_ms()
      stub(Ehos.ClockMock, :monotonic_ms, fn -> started end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}

      stub(Ehos.ClockMock, :monotonic_ms, fn -> started + :timer.minutes(1) - 1 end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}
      assert_received :fetched
      refute_received :fetched

      stub(Ehos.ClockMock, :monotonic_ms, fn -> started + :timer.minutes(1) end)
      assert AssistantClients.client(client.url) == {:error, :unreachable}
      assert_received :fetched
    end

    test "a refused document is kept: two refused sign-ins fetch it once (D-217)" do
      client = listed_client_fixture()
      test = self()

      stub(ClientDocumentMock, :fetch, fn url, _opts ->
        send(test, :fetched)
        {:ok, Map.put(document(url), "client_id", "https://assistant.example/another"), 60_000}
      end)

      assert AssistantClients.client(client.url) == {:error, :client_id_mismatch}
      assert AssistantClients.client(client.url) == {:error, :client_id_mismatch}
      assert_received :fetched
      refute_received :fetched
    end

    test "is kept for the time the node counts, which a step of the wall clock does not move" do
      client = listed_client_fixture()
      test = self()

      stub(ClientDocumentMock, :fetch, fn url, _opts ->
        send(test, :fetched)
        {:ok, document(url), :timer.minutes(1)}
      end)

      started = Ehos.ClockImpl.monotonic_ms()
      answer = {:ok, Client.listed(client.url, [@redirect], false)}
      assert AssistantClients.client(client.url) == answer

      # The wall clock steps back a day: the document is still due after its minute.
      a_day_ago = DateTime.add(DateTime.utc_now(), -1, :day)
      stub(Ehos.ClockMock, :utc_now, fn -> a_day_ago end)
      stub(Ehos.ClockMock, :monotonic_ms, fn -> started + :timer.minutes(2) end)

      assert AssistantClients.client(client.url) == answer
      assert_received :fetched
      assert_received :fetched
    end

    test "is fetched, with its keys, through the egress proxy its cache was started with (D-125)" do
      name = Module.concat(__MODULE__, Proxied)
      start_supervised!({AssistantClients, name: name, proxy: {"egress.ehos", 3128}})
      client = listed_client_fixture()
      jwks_uri = "https://assistant.example/jwks.json"
      {_kty, key} = {:okp, :Ed25519} |> JOSE.JWK.generate_key() |> JOSE.JWK.to_public_map()
      test = self()

      stub(ClientDocumentMock, :fetch, fn
        ^jwks_uri, opts ->
          send(test, {:fetched_through, jwks_uri, opts[:connect_options][:proxy]})
          {:ok, %{"keys" => [key]}, :timer.hours(1)}

        url, opts ->
          send(test, {:fetched_through, url, opts[:connect_options][:proxy]})

          {:ok,
           Map.merge(document(url), %{
             "token_endpoint_auth_method" => "private_key_jwt",
             "jwks_uri" => jwks_uri
           }), :timer.hours(1)}
      end)

      assert AssistantClients.client(client.url, name) ==
               {:ok,
                Client.listed(
                  client.url,
                  [@redirect],
                  false,
                  {:private_key_jwt, jwks_uri, %{"keys" => [key]}}
                )}

      url = client.url
      assert_received {:fetched_through, ^url, {:http, "egress.ehos", 3128, _tunnel}}
      assert_received {:fetched_through, ^jwks_uri, {:http, "egress.ehos", 3128, _tunnel}}
    end
  end

  test "a built-in client is always still listed, a URL only while it is" do
    assert AssistantClients.listed?("mcp-inspector")
    refute AssistantClients.listed?(unique_url())
  end

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp rows(action), do: Repo.all(from e in Event, where: e.action == ^action)

  defp crashed(1), do: receive(do: (:answer -> raise "a defect in the fetch"))
  defp crashed(_again), do: raise("fetched again")

  defp document(url), do: %{"client_id" => url, "redirect_uris" => [@redirect]}

  # Until `waiter` waits for the fetch `fetcher` makes, a second at most.
  defp waiting_on(fetcher, waiter, attempts \\ 100)
  defp waiting_on(_fetcher, _waiter, 0), do: :timeout

  defp waiting_on(fetcher, waiter, attempts) do
    {:monitored_by, watchers} = Process.info(fetcher, :monitored_by)

    if waiter in watchers do
      :ok
    else
      Process.sleep(10)
      waiting_on(fetcher, waiter, attempts - 1)
    end
  end
end
