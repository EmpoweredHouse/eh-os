defmodule Ehos.DeploymentIdentities.GitHubKeys do
  @moduledoc """
  The keys GitHub Actions signs its OIDC tokens with, as this node last fetched them (D-110).

  They come from one fixed address, never discovered, so a changed discovery document cannot point
  elsewhere. Each governance node fetches them itself, one fetch at a time: TLS verified, no
  redirect, five seconds at most in all and a body of at most 64 KiB. Only RSA keys for signing
  are kept, and one that does not read as a key is left out.

  A lookup reads the set from memory and waits for nobody; only a lookup that finds the set due,
  or its key unknown, asks the process to fetch, and waits for that fetch alone. A successful
  fetch replaces the set, so a key GitHub withdrew stops being accepted. The set is due every
  hour, or sooner when the response's `Cache-Control` says so, and is never fetched more than once
  a minute, whatever asks. While GitHub cannot be reached, the last set is kept for six hours,
  and then a key is `:keys_unavailable`. Restarting the node clears it.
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
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  The key whose id is `kid`, as a `JOSE.JWK`: from memory, or after a fetch when the set is due or
  lacks it and a minute has passed since the last fetch.
  """
  @spec key(String.t(), GenServer.server()) ::
          {:ok, JOSE.JWK.t()} | {:error, :unknown_key | :keys_unavailable}
  def key(kid, server \\ __MODULE__) when is_binary(kid) do
    case read(server) do
      {:ok, set} ->
        if fresh?(set, kid), do: answer(set, kid), else: fetched(server, kid)

      :none ->
        fetched(server, kid)
    end
  end

  defp fetched(server, kid) do
    case GenServer.call(server, {:fetch, kid}, @timeout_ms * 2) do
      {:ok, set} -> answer(set, kid)
      :none -> {:error, :keys_unavailable}
    end
  catch
    # The process away, or a fetch past its bound: no key, never a crash of the exchange.
    :exit, _reason -> {:error, :keys_unavailable}
  end

  defp answer(set, kid) do
    cond do
      set.now.() - set.fetched_at > @stale_ms -> {:error, :keys_unavailable}
      Map.has_key?(set.keys, kid) -> {:ok, Map.fetch!(set.keys, kid)}
      true -> {:error, :unknown_key}
    end
  end

  # The set holds when it is not due and names the key, or when a fetch was tried within a minute.
  defp fresh?(set, kid) do
    now = set.now.()
    (now < set.due_at and Map.has_key?(set.keys, kid)) or now - set.tried_at < @min_refresh_ms
  end

  defp read(server) do
    case pid(server) && :persistent_term.get({__MODULE__, pid(server)}, nil) do
      nil -> :none
      set -> {:ok, set}
    end
  end

  defp pid(server) when is_pid(server), do: server
  defp pid(server), do: GenServer.whereis(server)

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    clock = Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end)
    {:ok, %{set: nil, now: clock}}
  end

  @impl true
  def handle_call({:fetch, kid}, _from, state) do
    now = state.now.()

    # Another lookup may have fetched while this one waited: one fetch a minute, whatever asks.
    state = if due?(state.set, kid, now), do: refreshed(state, now), else: state

    reply = if state.set.fetched_at, do: {:ok, state.set}, else: :none
    {:reply, reply, state}
  end

  @impl true
  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}
  def handle_info({ref, _result}, state) when is_reference(ref), do: {:noreply, state}

  @impl true
  def terminate(_reason, _state) do
    _ = :persistent_term.erase({__MODULE__, self()})
    :ok
  end

  defp due?(nil, _kid, _now), do: true
  defp due?(set, kid, now), do: now - set.tried_at >= @min_refresh_ms and not fresh?(set, kid)

  defp refreshed(state, now) do
    previous = state.set || %{keys: %{}, fetched_at: nil, due_at: now, now: state.now}

    set =
      case bounded_fetch() do
        {:ok, keys, max_age_ms} ->
          %{previous | keys: keys, fetched_at: now, due_at: now + max_age_ms}

        {:error, reason} ->
          Logger.warning("GitHub's OIDC keys could not be fetched: #{inspect(reason)}")
          previous
      end
      |> Map.put(:tried_at, now)

    # A set never fetched is not kept for lookups to read; they ask, and are told within a minute.
    _ = if set.fetched_at, do: :persistent_term.put({__MODULE__, self()}, set)
    %{state | set: set}
  end

  # The fetch, five seconds at most in all, whatever the connection does.
  defp bounded_fetch do
    task = Task.async(&fetch/0)

    case Task.yield(task, @timeout_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      {:exit, reason} -> {:error, reason}
      nil -> {:error, :timeout}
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
        {:ok, jwk} <- [jwk(key)],
        into: %{} do
      {kid, jwk}
    end
  end

  # A key that does not read as one is left out, not the set.
  defp jwk(key) do
    {:ok, JOSE.JWK.from_map(Map.take(key, ["kty", "n", "e", "kid"]))}
  rescue
    _exception -> :error
  end

  # `Cache-Control: max-age`, clamped between a minute and an hour; an hour without one.
  defp max_age(response) do
    seconds =
      response
      |> Req.Response.get_header("cache-control")
      |> Enum.find_value(fn value ->
        case Regex.run(~r/max-age=(\d{1,9})/, value) do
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
