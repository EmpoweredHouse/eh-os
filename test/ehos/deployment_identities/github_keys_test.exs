defmodule Ehos.DeploymentIdentities.GitHubKeysTest do
  # D-110: GitHub's OIDC keys on one node, refreshed when the fetch says they are due, and kept
  # for six hours while GitHub cannot be reached. A clock of the test's own moves time; what a fetch
  # gives is the mock's (Ehos.DeploymentIdentities.GitHubJWKSImplTest has the fetch itself).
  use ExUnit.Case, async: true

  import Ehos.GitHubTokenFixtures
  import Hammox

  alias Ehos.DeploymentIdentities.GitHubKeys

  @moduletag evidence: "D-110"
  @moduletag :capture_log

  setup do
    {:ok, clock} = Agent.start_link(fn -> 0 end)
    {:ok, fetches} = Agent.start_link(fn -> 0 end)
    %{clock: clock, fetches: fetches}
  end

  doctest GitHubKeys, only: [from_env!: 1]

  defp start(c, opts \\ []) do
    keys =
      start_supervised!(
        {GitHubKeys, [name: nil, clock: fn -> Agent.get(c.clock, & &1) end] ++ opts}
      )

    allow(Ehos.DeploymentIdentities.GitHubJWKSMock, self(), keys)
    keys
  end

  defp at(c, ms), do: Agent.update(c.clock, fn _ -> ms end)
  defp fetches(c), do: Agent.get(c.fetches, & &1)

  @minute 60_000
  @hour 3_600_000

  test "a key is fetched once, and served from memory until it is due", c do
    mock_fetch(c, fn -> keys_fetched() end)
    keys = start(c)

    assert {:ok, %JOSE.JWK{}} = GitHubKeys.key(kid(), keys)
    at(c, 30 * @minute)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert fetches(c) == 1

    at(c, @hour + 1)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert fetches(c) == 2
  end

  test "an unknown key fetches again at most once a minute", c do
    mock_fetch(c, fn -> keys_fetched() end)
    keys = start(c)

    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    for _ <- 1..20, do: assert(GitHubKeys.key("random", keys) == {:error, :unknown_key})
    assert fetches(c) == 1

    at(c, @minute + 1)
    assert GitHubKeys.key("random", keys) == {:error, :unknown_key}
    assert fetches(c) == 2
  end

  test "a fetch replaces the set, so a key GitHub withdrew is no longer accepted", c do
    {:ok, served} = Agent.start_link(fn -> [key()] end)
    mock_fetch(c, fn -> keys_fetched(Agent.get(served, & &1)) end)
    keys = start(c)

    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    Agent.update(served, fn _ -> [] end)
    at(c, @hour + 1)
    assert GitHubKeys.key(kid(), keys) == {:error, :unknown_key}
  end

  test "while GitHub cannot be reached the last keys hold six hours, then none", c do
    {:ok, up?} = Agent.start_link(fn -> true end)

    mock_fetch(c, fn ->
      if Agent.get(up?, & &1), do: keys_fetched(), else: {:error, {:status, 503}}
    end)

    keys = start(c)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    Agent.update(up?, fn _ -> false end)

    at(c, 5 * @hour)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    at(c, 6 * @hour + 1)
    assert GitHubKeys.key(kid(), keys) == {:error, :keys_unavailable}
  end

  test "a set due within a minute is fetched again once it is due", c do
    mock_fetch(c, fn -> {:ok, elem(keys_fetched(), 1), @minute} end)
    keys = start(c)

    for _ <- 1..5, do: assert({:ok, _} = GitHubKeys.key(kid(), keys))
    assert fetches(c) == 1

    at(c, @minute + 1)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert fetches(c) == 2
  end

  test "fetches through the proxy it was started with (D-125)", c do
    options = GitHubKeys.proxy_options("proxy.example:3128")
    mock_fetch_reported()
    keys = start(c, proxy: "proxy.example:3128")
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert_received {:fetched_with, ^options}
  end

  test "a lookup with the process away is no key, never a crash", _c do
    {:ok, keys} = GitHubKeys.start_link(name: nil)
    GenServer.stop(keys)
    assert GitHubKeys.key(kid(), keys) == {:error, :keys_unavailable}
  end

  test "a proxy is host:port, or EHOS does not start" do
    assert GitHubKeys.proxy_options("t-egress-proxy.ehos-system.svc.cluster.local:3128") == [
             connect_options: [
               proxy:
                 {:http, "t-egress-proxy.ehos-system.svc.cluster.local", 3128,
                  transport_opts: [timeout: 5000], tunnel_timeout: 5000}
             ]
           ]

    # The refusal never repeats the value, which the environment gave.
    for address <- ["", "proxy", ":3128", "proxy:http", "proxy:0", "proxy:3128:1", "proxy:70000"] do
      assert_raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port", fn ->
        GitHubKeys.from_env!(%{"EHOS_EGRESS_PROXY" => address})
      end
    end

    # A proxy a start names, not the environment, is refused as such.
    assert {:error, {%ArgumentError{message: "the egress proxy must be host:port"}, _stack}} =
             GenServer.start(GitHubKeys, name: nil, proxy: "proxy")
  end

  # Each fetch answers what `answer` gives, and is counted.
  defp mock_fetch(c, answer) do
    stub(Ehos.DeploymentIdentities.GitHubJWKSMock, :fetch, fn _opts ->
      Agent.update(c.fetches, &(&1 + 1))
      answer.()
    end)
  end

  # Each fetch says the options it was given, and answers the keys.
  defp mock_fetch_reported do
    test = self()

    stub(Ehos.DeploymentIdentities.GitHubJWKSMock, :fetch, fn opts ->
      send(test, {:fetched_with, opts})
      keys_fetched()
    end)
  end
end
