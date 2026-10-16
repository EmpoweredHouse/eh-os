defmodule Ehos.DeploymentIdentities.GitHubKeysTest do
  # D-110: GitHub's OIDC keys on one node, fetched from one fixed address, bounded, refreshed
  # within an hour, and kept for six hours while GitHub cannot be reached. A clock of the test's
  # own moves time.
  use ExUnit.Case, async: true

  import Ehos.GitHubTokenFixtures

  alias Ehos.DeploymentIdentities.GitHubKeys

  @moduletag evidence: "D-110"
  @moduletag :capture_log

  setup do
    {:ok, clock} = Agent.start_link(fn -> 0 end)
    {:ok, fetches} = Agent.start_link(fn -> 0 end)
    %{clock: clock, fetches: fetches}
  end

  defp start(c) do
    keys =
      start_supervised!({GitHubKeys, name: nil, clock: fn -> Agent.get(c.clock, & &1) end})

    Req.Test.allow(GitHubKeys, self(), keys)
    keys
  end

  defp serve(c, respond) do
    Req.Test.stub(GitHubKeys, fn conn ->
      Agent.update(c.fetches, &(&1 + 1))
      respond.(conn)
    end)
  end

  defp at(c, ms), do: Agent.update(c.clock, fn _ -> ms end)
  defp fetches(c), do: Agent.get(c.fetches, & &1)

  @minute 60_000
  @hour 3_600_000

  test "a key is fetched once, and served from memory until it is due", c do
    serve(c, &serve_jwks/1)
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
    serve(c, &serve_jwks/1)
    keys = start(c)

    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    for _ <- 1..20, do: assert({:error, :unknown_key} = GitHubKeys.key("random", keys))
    assert fetches(c) == 1

    at(c, @minute + 1)
    assert {:error, :unknown_key} = GitHubKeys.key("random", keys)
    assert fetches(c) == 2
  end

  test "a fetch replaces the set, so a key GitHub withdrew is no longer accepted", c do
    {:ok, served} = Agent.start_link(fn -> jwks() end)
    serve(c, fn conn -> serve_jwks(conn, Agent.get(served, & &1)) end)
    keys = start(c)

    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    Agent.update(served, fn _ -> %{"keys" => []} end)
    at(c, @hour + 1)
    assert {:error, :unknown_key} = GitHubKeys.key(kid(), keys)
  end

  test "Cache-Control shortens the hour, never below a minute", c do
    serve(c, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("cache-control", "public, max-age=0")
      |> Req.Test.json(jwks())
    end)

    keys = start(c)

    for _ <- 1..5, do: assert({:ok, _} = GitHubKeys.key(kid(), keys))
    assert fetches(c) == 1

    at(c, @minute + 1)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert fetches(c) == 2
  end

  test "while GitHub cannot be reached the last keys hold six hours, then none", c do
    {:ok, up?} = Agent.start_link(fn -> true end)

    serve(c, fn conn ->
      if Agent.get(up?, & &1),
        do: serve_jwks(conn),
        else: Plug.Conn.send_resp(conn, 503, "")
    end)

    keys = start(c)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    Agent.update(up?, fn _ -> false end)

    at(c, 5 * @hour)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    at(c, 6 * @hour + 1)
    assert {:error, :keys_unavailable} = GitHubKeys.key(kid(), keys)
  end

  test "a lookup with the process away is no key, never a crash", _c do
    {:ok, keys} = GitHubKeys.start_link(name: nil)
    GenServer.stop(keys)
    assert {:error, :keys_unavailable} = GitHubKeys.key(kid(), keys)
  end

  test "a redirect, a body past 64 KiB or what is no key set gives no keys", c do
    for respond <- [
          fn conn ->
            conn
            |> Plug.Conn.put_resp_header("location", "https://elsewhere.example")
            |> Plug.Conn.send_resp(302, "")
          end,
          fn conn -> Plug.Conn.send_resp(conn, 200, String.duplicate(" ", 70_000)) end,
          fn conn -> Req.Test.json(conn, %{"not" => "keys"}) end
        ] do
      serve(c, respond)
      keys = start(c)
      assert {:error, :keys_unavailable} = GitHubKeys.key(kid(), keys)
      stop_supervised!(GitHubKeys)
    end
  end

  test "only RSA keys for signing are kept, and one that is no key is left out", c do
    %{"keys" => [rsa]} = jwks()

    serve(c, fn conn ->
      serve_jwks(conn, %{
        "keys" => [
          %{rsa | "kid" => "encrypting", "use" => "enc"},
          %{"kty" => "oct", "kid" => "symmetric", "k" => "c2VjcmV0"},
          %{"kty" => "RSA", "kid" => "broken", "n" => "not base64url!", "e" => 1},
          rsa
        ]
      })
    end)

    keys = start(c)
    assert {:ok, _} = GitHubKeys.key(kid(), keys)
    assert {:error, :unknown_key} = GitHubKeys.key("encrypting", keys)
    assert {:error, :unknown_key} = GitHubKeys.key("symmetric", keys)
    assert {:error, :unknown_key} = GitHubKeys.key("broken", keys)
  end
end
