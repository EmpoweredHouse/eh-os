defmodule Ehos.Mcp.ChildrenTest do
  use ExUnit.Case, async: true

  alias Ehos.Mcp.{RequestStateKeyImpl, Settings}

  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "/etc/ehos/governance-ca/ca.crt",
    token_file: "/var/run/ehos/governance/token",
    issuer: "https://ehos.test",
    request_state_key_file: "/etc/ehos/mcp-state/key",
    max_views: 2,
    max_credentials: 3
  }

  test "starts its two caches, its pools to EHOS and to applications, the registry of open requests, its rate limit's counter, its count of checks, its probes and its listener" do
    assert [
             views,
             credentials,
             _pool,
             applications,
             in_flight,
             counter,
             checks,
             _probes,
             listener
           ] =
             Ehos.Mcp.children(settings: @settings)

    assert views.id == Ehos.Mcp.Views
    assert credentials.id == Ehos.Mcp.Credentials
    assert applications.id == Ehos.Mcp.ApplicationsPool
    assert in_flight.id == Ehos.Mcp.InFlight
    assert counter == {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)}
    assert checks.start == {Registry, :start_link, [[keys: :duplicate, name: Ehos.Mcp.Checks]]}
    assert endpoint(listener)[:rate] == [calls: 120, commands: 30]
    assert endpoint(listener)[:in_flight] == Ehos.Mcp.InFlight
    assert endpoint(listener)[:checks] == Ehos.Mcp.Checks
  end

  test "the listener takes the rate limit's start options" do
    [_views, _credentials, _pool, _applications, _in_flight, _counter, _checks, _probes, listener] =
      Ehos.Mcp.children(settings: @settings, rate: [calls: 5, commands: 2])

    assert endpoint(listener)[:rate] == [calls: 5, commands: 2]
  end

  test "the listener holds at most 8 connections at once, each over HTTP/1.1, closes one after 2 seconds without a request, and keeps the next in line for 5 seconds" do
    [
      _views,
      _credentials,
      _pool,
      _applications,
      _in_flight,
      _counter,
      _checks,
      _probes,
      {Bandit, listener}
    ] =
      Ehos.Mcp.children(settings: @settings)

    assert listener[:thousand_island_options] ==
             [
               num_acceptors: 1,
               num_connections: 8,
               max_connections_retry_wait: 100,
               max_connections_retry_count: 50,
               read_timeout: 2_000
             ]

    assert listener[:http_2_options] == [enabled: false]
  end

  describe "preflight/1" do
    @describetag :tmp_dir

    test "keeps a key of 64 bytes or more, without the space around it", %{tmp_dir: dir} do
      key = String.duplicate("k", 64)
      file = Path.join(dir, "key")
      File.write!(file, key <> "\n")

      assert Ehos.Mcp.preflight(settings: %{@settings | request_state_key_file: file}) == :ok
      assert RequestStateKeyImpl.read() == key
    end

    test "refuses to start without the key, or with a short one, and says why", %{tmp_dir: dir} do
      missing = Path.join(dir, "missing")
      short = Path.join(dir, "short")
      File.write!(short, String.duplicate("k", 63))

      assert Ehos.Mcp.preflight(settings: %{@settings | request_state_key_file: missing}) ==
               {:error,
                "the request-state key #{missing} does not read: no such file or directory"}

      assert Ehos.Mcp.preflight(settings: %{@settings | request_state_key_file: short}) ==
               {:error, "the request-state key #{short} is shorter than 64 bytes"}
    end

    test "refuses to start on settings it could not read" do
      assert Ehos.Mcp.preflight(settings_error: "EHOS_MCP is not set") ==
               {:error, "cannot start the mcp role: EHOS_MCP is not set"}
    end
  end

  defp endpoint({Bandit, options}) do
    {Ehos.Mcp.Endpoint, endpoint} = Keyword.fetch!(options, :plug)
    endpoint
  end

  test "each cache keeps at most its bound, the oldest written dropped first" do
    name = :"mcp_bounded_#{System.unique_integer([:positive])}"

    [views | _rest] = Ehos.Mcp.children(settings: @settings, views: name, credentials: :unused)
    start_supervised!(views)

    # Written a few milliseconds apart, so the oldest is the first.
    for n <- 1..3 do
      {:ok, true} = Cachex.put(name, n, n)
      Process.sleep(5)
    end

    # Cachex.Limit.Evented prunes in its own process after the write that passes the bound.
    assert pruned?(name, 1, 100)
    assert Cachex.get(name, 3) == {:ok, 3}
    assert {:ok, size} = Cachex.size(name)
    assert size <= 2
  end

  defp pruned?(name, key, tries) do
    cond do
      Cachex.get(name, key) == {:ok, nil} ->
        true

      tries == 0 ->
        false

      true ->
        Process.sleep(10)
        pruned?(name, key, tries - 1)
    end
  end

  test "does not start on settings it could not read, and says why" do
    assert_raise RuntimeError, "cannot start the mcp role: EHOS_MCP is not set", fn ->
      Ehos.Mcp.children(settings_error: "EHOS_MCP is not set")
    end
  end
end
