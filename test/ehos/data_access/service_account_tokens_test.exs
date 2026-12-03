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

  test "keeps no answer that is none: a token reviewed during a timeout is reviewed again", c do
    gateway = token()
    Hammox.expect(ClusterMock, :review_token, fn _token, @audience -> {:error, :timeout} end)
    assert ServiceAccountTokens.account(gateway, @audience, @accounts, c.opts) == :error

    expect_reviews(1, {:ok, @gateway})
    assert ServiceAccountTokens.account(gateway, @audience, @accounts, c.opts) == {:ok, @gateway}
  end

  @tag evidence: "D-214"
  test "makes no review past twenty a second for one peer, refusing unkept, and the next peer's apart",
       c do
    flooding = [peer: {10, 0, 0, 7}] ++ c.opts
    gateway = [peer: {10, 0, 0, 8}] ++ c.opts

    flooding_key = "token_review:#{c.opts[:name]}:10.0.0.7"
    Ehos.RateLimits.stub_hits(%{flooding_key => {:deny, 500}})
    expect_reviews(1, {:ok, @gateway})

    assert ServiceAccountTokens.account(token(), @audience, @accounts, flooding) == :error
    assert_received {:hit, ^flooding_key, 1_000, 20, 1}

    assert ServiceAccountTokens.account(token(), @audience, @accounts, gateway) == {:ok, @gateway}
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
