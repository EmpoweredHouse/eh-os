defmodule Ehos.Mcp.ChildrenTest do
  use ExUnit.Case, async: true

  alias Ehos.Mcp.Settings

  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "/etc/ehos/governance-ca/ca.crt",
    token_file: "/var/run/ehos/governance/token",
    issuer: "https://ehos.test",
    request_state_key_file: "/etc/ehos/mcp-state/key",
    max_views: 2,
    max_credentials: 3
  }

  test "starts its two caches, its rate limit's counter, its probes and its listener" do
    assert [views, credentials, _pool, counter, _probes, listener] =
             Ehos.Mcp.children(settings: @settings)

    assert views.id == Ehos.Mcp.Views
    assert credentials.id == Ehos.Mcp.Credentials
    assert counter == {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)}
    assert endpoint(listener)[:rate] == [calls: 120, commands: 30]
  end

  test "the listener takes the rate limit's start options" do
    [_views, _credentials, _pool, _counter, _probes, listener] =
      Ehos.Mcp.children(settings: @settings, rate: [calls: 5, commands: 2])

    assert endpoint(listener)[:rate] == [calls: 5, commands: 2]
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
