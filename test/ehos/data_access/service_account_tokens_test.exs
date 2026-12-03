defmodule Ehos.DataAccess.ServiceAccountTokensTest do
  # D-149, D-214: which of the internal listener's callers a token is, as the API server says.
  use Ehos.DataCase, async: true

  alias Ehos.DataAccess.{ClusterMock, ServiceAccountTokens}

  @audience "ehos-governance-internal"
  @gateway "system:serviceaccount:ehos-system:ehos-gateway"
  @mcp "system:serviceaccount:ehos-system:ehos-mcp"
  @accounts [@gateway, @mcp]

  setup do
    table = :"tokens_#{System.unique_integer([:positive])}"
    start_supervised!({ServiceAccountTokens, name: table})
    %{opts: [name: table]}
  end

  test "names the caller a token is, reviewing it once while it is kept", c do
    expect_reviews(1, {:ok, @mcp})
    mcp = token()

    for _call <- 1..3 do
      assert ServiceAccountTokens.account(mcp, @audience, @accounts, c.opts) == {:ok, @mcp}
    end
  end

  @tag evidence: "D-214"
  test "keeps a token refused, so a stranger's requests cost one review", c do
    expect_reviews(1, {:error, :unauthenticated})
    stranger = token()

    for _call <- 1..3 do
      assert ServiceAccountTokens.account(stranger, @audience, @accounts, c.opts) == :error
    end
  end

  @tag evidence: "D-214"
  test "keeps an account the listener does not admit refused", c do
    expect_reviews(1, {:ok, "system:serviceaccount:ehos-system:ehos-governance"})
    other = token()

    for _call <- 1..2 do
      assert ServiceAccountTokens.account(other, @audience, @accounts, c.opts) == :error
    end
  end

  @tag evidence: "D-214"
  test "makes no review past twenty a second, refusing unkept", c do
    Ehos.RateLimits.stub_hits(%{"token_review:#{c.opts[:name]}" => {:deny, 500}})
    Hammox.expect(ClusterMock, :review_token, 0, fn _token, _audience -> {:ok, @mcp} end)

    assert ServiceAccountTokens.account(token(), @audience, @accounts, c.opts) == :error
    assert_received {:hit, _key, 1_000, 20, 1}
  end

  # A projected token that expires in an hour; only its expiry is read here, so each is unique by
  # a claim of its own.
  defp token do
    payload =
      %{exp: System.os_time(:second) + 3_600, jti: System.unique_integer([:positive])}
      |> JSON.encode!()
      |> Base.url_encode64(padding: false)

    "e30." <> payload <> ".c2ln"
  end

  defp expect_reviews(times, answer),
    do: Hammox.expect(ClusterMock, :review_token, times, fn _token, @audience -> answer end)
end
