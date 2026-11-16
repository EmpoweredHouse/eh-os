defmodule Ehos.DataAccess.GatewayTokens do
  @moduledoc """
  Tells whether a request to the governance plane's internal listener comes from the data gateway
  (D-149): its projected service-account token, for the internal listener's audience, belongs to
  the gateway's service account, as the API server says through a `TokenReview`, which also
  refuses a token whose pod is gone.

  An answer of yes is kept for two minutes at most, and never past the token's own expiry, so a
  gateway's calls every fifteen seconds cost the API server one review in eight. A no is not kept:
  a stranger's request costs a review, and the internal listener admits only the gateway's pods
  on the network. The table is this process's; a check reads it directly.
  """

  use GenServer

  alias Ehos.DataAccess.Cluster

  @keep_ms :timer.minutes(2)

  @doc """
  Starts the table. `name:` is the process's and the table's name, this module's unless given.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @doc """
  Whether `token` is the gateway's: the service account `account` (a user name such as
  `system:serviceaccount:ehos-system:ehos-gateway`), for `audience`. `opts` takes `name:`, the
  table, this module's unless given.
  """
  @spec gateway?(String.t(), String.t(), String.t(), keyword()) :: boolean()
  def gateway?(token, audience, account, opts \\ [])
      when is_binary(token) and is_binary(audience) and is_binary(account) do
    table = Keyword.get(opts, :name, __MODULE__)
    key = :crypto.hash(:sha256, [audience, 0, account, 0, token])
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(table, key) do
      [{^key, until}] when until > now -> true
      _none -> reviewed(table, key, token, audience, account, now)
    end
  end

  defp reviewed(table, key, token, audience, account, now) do
    case Cluster.current().review_token(token, audience) do
      {:ok, ^account} ->
        :ets.insert(table, {key, now + keep_ms(token)})
        _pruned = :ets.select_delete(table, [{{:_, :"$1"}, [{:<, :"$1", now}], [true]}])
        true

      _other ->
        false
    end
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
