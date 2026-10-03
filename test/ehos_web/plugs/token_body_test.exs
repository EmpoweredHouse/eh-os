defmodule EhosWeb.Plugs.TokenBodyTest do
  # #124: the token endpoint's form body, kept as it was sent beside what the parser decodes.
  use ExUnit.Case, async: true

  import Plug.Test

  alias EhosWeb.Plugs.TokenBody

  @body "grant_type=refresh_token&resource=a&resource=b"

  test "keeps the token endpoint's body whole when it is read in more than one chunk" do
    conn = conn(:post, "/oauth/token", @body)

    assert {:more, first, conn} = TokenBody.read_body(conn, length: 20)
    assert {:more, second, conn} = TokenBody.read_body(conn, length: 20)
    assert {:ok, third, conn} = TokenBody.read_body(conn, length: 20)

    assert first <> second <> third == @body
    assert conn.private[:ehos_token_body] == @body
  end

  test "reads no more of the token endpoint's body than a token request needs" do
    body = String.duplicate("a", TokenBody.max_bytes() + 1)
    conn = conn(:post, "/oauth/token", body)

    assert {:more, chunk, _conn} = TokenBody.read_body(conn, length: 1_000_000)
    assert byte_size(chunk) == TokenBody.max_bytes()
  end

  test "keeps the body of the token endpoint's path as the router decodes it" do
    assert {:ok, @body, conn} = :post |> conn("/oauth/%74oken", @body) |> TokenBody.read_body([])
    assert conn.private[:ehos_token_body] == @body
  end

  test "keeps userinfo's body too, where an access token is sent" do
    assert {:ok, @body, conn} = :post |> conn("/oauth/userinfo", @body) |> TokenBody.read_body([])
    assert conn.private[:ehos_token_body] == @body
  end

  test "reads every other request as Plug.Conn.read_body/2 does, keeping nothing" do
    for {method, path} <- [{:post, "/people/log-in"}, {:put, "/oauth/token"}, {:post, "/%zz"}] do
      assert {:ok, @body, conn} = method |> conn(path, @body) |> TokenBody.read_body([])
      refute Map.has_key?(conn.private, :ehos_token_body)
    end
  end

  test "parsed, the body is decoded as before and kept as it was sent" do
    conn =
      :post
      |> conn("/oauth/token", @body)
      |> Plug.Conn.put_req_header("content-type", "application/x-www-form-urlencoded")
      |> Plug.Parsers.call(
        Plug.Parsers.init(parsers: [:urlencoded], body_reader: {TokenBody, :read_body, []})
      )

    assert conn.body_params == %{"grant_type" => "refresh_token", "resource" => "b"}
    assert conn.private[:ehos_token_body] == @body
  end
end
