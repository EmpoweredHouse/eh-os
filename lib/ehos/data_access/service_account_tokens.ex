defmodule Ehos.DataAccess.ServiceAccountTokens do
  @moduledoc """
  Tells which service account a request to the governance plane's internal listener comes from
  (D-149, D-214): its projected service-account token, for the internal listener's audience, is
  one of the accounts the listener admits, the data gateway's or the `mcp` role's, as the API
  server says through a `TokenReview`, which also refuses a token whose pod is gone.

  An account is kept for two minutes at most, and never past the token's own expiry, so a
  gateway's calls every fifteen seconds cost the API server one review in eight; one the listener
  does not admit is kept so too, and refused. A token the API server refuses is kept refused for
  thirty seconds; an answer that is no answer, a timeout or an error of the API server, is not
  kept. The
  listener makes at most twenty reviews a second for each peer that asks, by its address: the
  `mcp` role faces the internet, and if it were compromised, its pods' tokens must not become a
  review per request, nor spend the gateway's reviews. A review past that bound is not made, and
  the request is refused, unkept. The table is this process's; a check reads it directly.
  """

  use GenServer

  alias Ehos.DataAccess.Cluster

  @keep_ms :timer.minutes(2)
  @keep_refused_ms :timer.seconds(30)
  @reviews_per_second 20

  @doc """
  Starts the table. `name:` is the process's and the table's name, this module's unless given.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @doc """
  The one of `accounts` that `token` is, for `audience`, each a user name such as
  `system:serviceaccount:ehos-system:ehos-gateway`: `{:ok, account}`, or `:error` for a token
  that is none of them, or that could not be reviewed now. `opts` takes `name:`, the table, this
  module's unless given, and `peer:`, the address that presented the token, whose reviews are
  counted apart from every other's.
  """
  @spec account(String.t(), String.t(), [String.t()], keyword()) :: {:ok, String.t()} | :error
  def account(token, audience, accounts, opts \\ [])
      when is_binary(token) and is_binary(audience) and is_list(accounts) do
    table = Keyword.get(opts, :name, __MODULE__)
    key = :crypto.hash(:sha256, [audience, 0, token])
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(table, key) do
      [{^key, account, until}] when until > now -> admitted(account, accounts)
      _none -> reviewed(table, key, token, audience, accounts, now, opts[:peer])
    end
  end

  defp admitted(account, accounts) when is_binary(account),
    do: if(account in accounts, do: {:ok, account}, else: :error)

  defp admitted(_refused_or_unanswered, _accounts), do: :error

  defp reviewed(table, key, token, audience, accounts, now, peer) do
    # Counted per listener and per peer: one caller's pods cannot spend another's reviews.
    case Ehos.RateLimit.current().hit(
           "token_review:#{table}:#{peer_key(peer)}",
           1_000,
           @reviews_per_second,
           1
         ) do
      {:allow, _count} ->
        table
        |> kept(key, token, Cluster.current().review_token(token, audience), now)
        |> admitted(accounts)

      {:deny, _retry_after} ->
        :error
    end
  end

  defp kept(table, key, token, {:ok, account}, now) when is_binary(account),
    do: keep(table, key, account, now + keep_ms(token), now)

  defp kept(table, key, _token, {:error, :unauthenticated}, now),
    do: keep(table, key, :refused, now + @keep_refused_ms, now)

  # A timeout or an error of the API server says nothing of the token: asked again next time.
  defp kept(_table, _key, _token, {:error, _no_answer}, _now), do: :unanswered

  defp peer_key(nil), do: "unknown"
  defp peer_key(peer) when is_tuple(peer), do: peer |> :inet.ntoa() |> to_string()

  defp keep(table, key, answer, until, now) do
    :ets.insert(table, {key, answer, until})
    _pruned = :ets.select_delete(table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
    answer
  end

  # The token's own expiry, read without checking its signature: it only shortens how long a
  # review the API server made is kept.
  defp keep_ms(token) do
    with [_header, payload, _signature] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"exp" => exp}} when is_integer(exp) <- Jason.decode(json) do
      (exp - System.os_time(:second)) |> Kernel.*(1_000) |> max(0) |> min(@keep_ms)
    else
      _unreadable -> 0
    end
  end

  @impl true
  def init(name) do
    _table = :ets.new(name, [:named_table, :public, :set, read_concurrency: true])
    {:ok, name}
  end
end
