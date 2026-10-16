defmodule Ehos.DeploymentIdentities.GitHubKeys do
  @moduledoc """
  The keys GitHub Actions signs its OIDC tokens with, as this node last fetched them (D-110).

  They come from one fixed address, never discovered, so a changed discovery document cannot point
  elsewhere. Each governance node fetches them itself, one fetch at a time: TLS verified, no
  redirect, five seconds at most and a body of at most 64 KiB. Only RSA keys for signing are kept.

  A successful fetch replaces the set, so a key GitHub withdrew stops being accepted. The set is
  fetched again every hour, or sooner when the response's `Cache-Control` says so, never more than
  once a minute; a token whose key is unknown asks for a fetch within the same once a minute.
  While GitHub cannot be reached, the last set is kept for six hours, and then a key is
  `:keys_unavailable`. Restarting the node clears it.
  """

  use GenServer

  require Logger

  @url "https://token.actions.githubusercontent.com/.well-known/jwks"
  @max_body_bytes 65_536
  @timeout_ms 5_000
  @refresh_ms :timer.hours(1)
  @min_refresh_ms :timer.minutes(1)
  @stale_ms :timer.hours(6)

  @doc false
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  The key whose id is `kid`, as a `JOSE.JWK`, fetching the set again first when it is due or the
  key is unknown and a minute has passed since the last fetch.
  """
  @spec key(String.t(), GenServer.server()) ::
          {:ok, JOSE.JWK.t()} | {:error, :unknown_key | :keys_unavailable}
  def key(kid, server \\ __MODULE__) when is_binary(kid),
    do: GenServer.call(server, {:key, kid}, @timeout_ms * 3)

  @impl true
  def init(opts) do
    {:ok,
     %{
       keys: %{},
       # When the set was last fetched, when it is due again, and when a fetch was last tried,
       # by the monotonic clock.
       fetched_at: nil,
       due_at: nil,
       tried_at: nil,
       clock: Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end)
     }}
  end

  @impl true
  def handle_call({:key, kid}, _from, state) do
    now = state.clock.()
    state = if due?(state, kid, now), do: fetched(state, now), else: state

    reply =
      cond do
        is_nil(state.fetched_at) or now - state.fetched_at > @stale_ms ->
          {:error, :keys_unavailable}

        Map.has_key?(state.keys, kid) ->
          {:ok, Map.fetch!(state.keys, kid)}

        true ->
          {:error, :unknown_key}
      end

    {:reply, reply, state}
  end

  # A fetch is tried when none was tried in the last minute, and the set is due or lacks the key.
  defp due?(%{tried_at: tried_at}, _kid, now)
       when is_integer(tried_at) and now - tried_at < @min_refresh_ms,
       do: false

  defp due?(%{due_at: nil}, _kid, _now), do: true
  defp due?(state, kid, now), do: now >= state.due_at or not Map.has_key?(state.keys, kid)

  defp fetched(state, now) do
    state = %{state | tried_at: now}

    case fetch() do
      {:ok, keys, max_age_ms} ->
        %{state | keys: keys, fetched_at: now, due_at: now + max_age_ms}

      {:error, reason} ->
        Logger.warning("GitHub's OIDC keys could not be fetched: #{inspect(reason)}")
        state
    end
  end

  defp fetch do
    options =
      [
        url: @url,
        redirect: false,
        retry: false,
        receive_timeout: @timeout_ms,
        connect_options: [timeout: @timeout_ms],
        decode_body: false,
        into: &bounded/2
      ] ++ Keyword.get(config(), :req_options, [])

    case Req.get(options) do
      {:ok, %Req.Response{status: 200, body: body} = response} when is_binary(body) ->
        case Jason.decode(body) do
          {:ok, %{"keys" => keys}} when is_list(keys) ->
            {:ok, signing_keys(keys), max_age(response)}

          _not_a_set ->
            {:error, :not_a_key_set}
        end

      {:ok, %Req.Response{status: status}} ->
        {:error, {:status, status}}

      {:error, exception} ->
        {:error, exception}
    end
  end

  # The body, kept only while it fits; a larger one ends the request.
  defp bounded({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) > @max_body_bytes,
      do: {:halt, {request, %{response | status: 413, body: ""}}},
      else: {:cont, {request, %{response | body: body <> data}}}
  end

  defp signing_keys(keys) do
    for %{"kty" => "RSA", "kid" => kid} = key <- keys,
        is_binary(kid),
        Map.get(key, "use", "sig") == "sig",
        Map.get(key, "alg", "RS256") == "RS256",
        into: %{} do
      {kid, JOSE.JWK.from_map(Map.take(key, ["kty", "n", "e", "kid"]))}
    end
  end

  # `Cache-Control: max-age`, clamped between a minute and an hour; an hour without one.
  defp max_age(response) do
    seconds =
      response
      |> Req.Response.get_header("cache-control")
      |> Enum.find_value(fn value ->
        case Regex.run(~r/max-age=(\d+)/, value) do
          [_, seconds] -> String.to_integer(seconds)
          nil -> nil
        end
      end)

    case seconds do
      nil -> @refresh_ms
      seconds -> seconds |> :timer.seconds() |> max(@min_refresh_ms) |> min(@refresh_ms)
    end
  end

  defp config, do: Application.get_env(:ehos, __MODULE__, [])
end
