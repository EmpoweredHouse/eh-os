defmodule Ehos.Mcp.AccessTest do
  # The views cache of the `mcp` role (#2100): each document kept once, and no entry past its bound.
  use ExUnit.Case, async: true

  import Ehos.McpFixtures
  import Hammox

  alias Ehos.Mcp.{Access, GovernanceMock, Settings}

  setup :verify_on_exit!

  setup do
    views = :"mcp_access_views_#{System.unique_integer([:positive])}"
    start_supervised!(Supervisor.child_spec({Cachex, [views, []]}, id: views))

    settings = %Settings{
      governance: "https://ehos-governance.ehos-system.svc:4444",
      governance_ca: "unused",
      token_file: "unused",
      issuer: "https://ehos.test",
      request_state_key_file: "unused"
    }

    %{views: views, opts: [settings: settings, views: views, credentials: :unused]}
  end

  test "answers a view from the cache as EHOS answered it", c do
    token = token()
    mock_view(view(), 1)

    assert Access.view(token, c.opts) == {:ok, view()}
    assert Access.view(token, c.opts) == {:ok, view()}
  end

  test "keeps each document once, however many tokens carry it", c do
    mock_view(view(), 3)

    for token <- [token(), token(), token()] do
      assert Access.view(token, c.opts) == {:ok, view()}
    end

    # Three views and the one document of `billing` they share.
    assert Cachex.size(c.views) == {:ok, 4}
  end

  test "reads a view from EHOS at each call when its document is larger than the cache keeps",
       c do
    token = token()
    # Random, so it stays larger than 64 KiB once compressed.
    guidance = Base.encode64(:crypto.strong_rand_bytes(100_000))
    large = view([Map.put(open_invoices(), "guidance", guidance)])
    mock_view(large, 2)

    assert Access.view(token, c.opts) == {:ok, large}
    assert Access.view(token, c.opts) == {:ok, large}
    assert Cachex.size(c.views) == {:ok, 0}
  end

  test "drops a kept view when a fresh read of it is larger than the cache keeps", c do
    token = token()
    guidance = Base.encode64(:crypto.strong_rand_bytes(100_000))
    large = view([Map.put(open_invoices(), "guidance", guidance)])
    expect(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
    expect(GovernanceMock, :view, 2, fn _settings, _token -> {:ok, large} end)

    assert Access.view(token, c.opts) == {:ok, view()}
    assert Access.view(token, c.opts, fresh: true) == {:ok, large}
    assert Access.view(token, c.opts) == {:ok, large}
  end

  test "drops a kept view when EHOS refuses a fresh read of it, and keeps it when EHOS is away",
       c do
    token = token()
    expect(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)
    expect(GovernanceMock, :view, fn _settings, _token -> {:error, :unavailable} end)
    expect(GovernanceMock, :view, fn _settings, _token -> {:error, :invalid_grant} end)
    expect(GovernanceMock, :view, fn _settings, _token -> {:error, :invalid_grant} end)

    assert Access.view(token, c.opts) == {:ok, view()}
    assert Access.view(token, c.opts, fresh: true) == {:error, :unavailable}
    assert Access.view(token, c.opts) == {:ok, view()}
    assert Access.view(token, c.opts, fresh: true) == {:error, :invalid_grant}
    assert Access.view(token, c.opts) == {:error, :invalid_grant}
  end

  test "reads a view from EHOS again when the cache dropped its document first", c do
    token = token()
    mock_view(view(), 2)

    assert Access.view(token, c.opts) == {:ok, view()}

    {:ok, keys} = Cachex.keys(c.views)
    for {:document, _digest} = key <- keys, do: Cachex.del(c.views, key)

    assert Access.view(token, c.opts) == {:ok, view()}
  end

  test "keeps a shared document for the view's minute, though a token about to end wrote it last",
       c do
    mock_view(view(), 2)

    assert Access.view(token(), c.opts) == {:ok, view()}
    assert Access.view(token(%{"exp" => System.os_time(:second) + 3}), c.opts) == {:ok, view()}

    {:ok, keys} = Cachex.keys(c.views)
    [document] = for {:document, _digest} = key <- keys, do: key
    assert {:ok, ttl} = Cachex.ttl(c.views, document)
    assert ttl > :timer.seconds(50)
  end

  defp mock_view(view, times) do
    expect(GovernanceMock, :view, times, fn _settings, _token -> {:ok, view} end)
  end
end
