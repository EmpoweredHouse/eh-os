defmodule Ehos.DeploymentIdentities.GitHubJWKSTest do
  # D-110: GitHub's keys fetched from one fixed address, bounded: no redirect, a body of at most
  # 64 KiB, only RSA keys for signing, kept as long as Cache-Control says between a minute and an
  # hour. Req.Test stands in for GitHub, given to the fetch as its `plug:`.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.DeploymentIdentities.GitHubJWKSImpl,
    behaviour: Ehos.DeploymentIdentities.GitHubJWKS

  import Ehos.GitHubTokenFixtures

  alias Ehos.DeploymentIdentities.GitHubJWKS
  alias Ehos.EgressProxy

  @moduletag evidence: "D-110"

  test "gives GitHub's keys by kid, kept for the hour its Cache-Control says" do
    Req.Test.stub(GitHubJWKS, &serve_jwks/1)
    assert {:ok, %{"ehos-test-github-key" => %JOSE.JWK{}}, 3_600_000} = fetched()
  end

  test "Cache-Control shortens the hour, never below a minute" do
    Req.Test.stub(GitHubJWKS, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("cache-control", "public, max-age=0")
      |> Req.Test.json(jwks())
    end)

    assert {:ok, _keys, 60_000} = fetched()
  end

  test "a redirect, a body past 64 KiB or what is no key set gives no keys" do
    for {respond, reason} <- [
          {fn conn ->
             conn
             |> Plug.Conn.put_resp_header("location", "https://elsewhere.example")
             |> Plug.Conn.send_resp(302, "")
           end, {:status, 302}},
          {fn conn -> Plug.Conn.send_resp(conn, 200, String.duplicate(" ", 70_000)) end,
           :too_large},
          {fn conn -> Req.Test.json(conn, %{"not" => "keys"}) end, :not_a_key_set}
        ] do
      Req.Test.stub(GitHubJWKS, respond)
      assert fetched() == {:error, reason}
    end
  end

  test "only RSA keys for signing are kept, and one that is no key is left out" do
    %{"keys" => [rsa]} = jwks()

    Req.Test.stub(GitHubJWKS, fn conn ->
      serve_jwks(conn, %{
        "keys" => [
          %{rsa | "kid" => "encrypting", "use" => "enc"},
          %{"kty" => "RSA", "kid" => "broken", "n" => "not base64url!", "e" => 1},
          %{"kty" => "oct", "kid" => "symmetric", "k" => "c2VjcmV0"},
          rsa
        ]
      })
    end)

    assert {:ok, keys, _max_age} = fetched()
    assert Map.keys(keys) == [kid()]
  end

  test "takes no option that lifts a bound" do
    assert_raise ArgumentError, fn -> fetched(receive_timeout: 60_000) end
    assert_raise ArgumentError, fn -> fetched(redirect: true) end
  end

  describe "through the egress proxy (D-125)" do
    # A proxy of the test's own, which reads what the fetch asks it and refuses the tunnel, as
    # Squid refuses a host it does not admit.
    setup do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      test = self()

      # Whatever the fetch does, the proxy tells what it was asked and does not take the test down
      # with it: a fetch that gave up first has closed the connection (#787).
      spawn_link(fn ->
        with {:ok, socket} <- :gen_tcp.accept(listener),
             {:ok, request} <- :gen_tcp.recv(socket, 0, 10_000) do
          send(test, {:proxy_asked, request})
          _ = :gen_tcp.send(socket, "HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n")
          :gen_tcp.close(socket)
        end
      end)

      on_exit(fn -> :gen_tcp.close(listener) end)
      %{port: port}
    end

    test "asks the proxy for a tunnel to GitHub's token host, and no key comes of a refusal", c do
      options = EgressProxy.request_options({"127.0.0.1", c.port})

      assert {:error, error} = fetch(options)
      # #787: refused by the proxy, not given up on, which would prove nothing of the tunnel.
      assert inspect(error) =~ "{:unexpected_status, 403}"
      assert_received {:proxy_asked, "CONNECT token.actions.githubusercontent.com:443 " <> _}
    end
  end

  # A fetch from Req.Test's stand-in for GitHub.
  defp fetched(opts \\ []), do: fetch(Keyword.put(opts, :plug, {Req.Test, GitHubJWKS}))
end
