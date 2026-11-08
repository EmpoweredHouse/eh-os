defmodule Ehos.DeploymentIdentities.GitHubKeys do
  @moduledoc """
  The keys GitHub Actions signs its OIDC tokens with, as this node last fetched them (D-110).

  They come from one fixed address, never discovered, so a changed discovery document cannot point
  elsewhere. Each governance node fetches them itself, one fetch at a time: TLS verified, no
  redirect, five seconds at most to connect and five to answer, a body of at most 64 KiB, through the egress proxy
  when one is configured (D-125). Only RSA keys for signing are kept, and one that does not read as
  a key is left out.

  A lookup reads the set from memory and waits for nobody; only a lookup that finds the set due,
  or its key unknown, asks the process to fetch, and waits for that fetch alone. A successful
  fetch replaces the set, so a key GitHub withdrew stops being accepted. The set is due every
  hour, or sooner when the response's `Cache-Control` says so, and is never fetched more than once
  a minute, whatever asks. While GitHub cannot be reached, the last set is kept for six hours,
  and then a key is `:keys_unavailable`. Restarting the node clears it.
  """

  use GenServer

  require Logger

  alias Ehos.DeploymentIdentities.GitHubJWKS

  @timeout_ms 5_000
  @min_refresh_ms :timer.minutes(1)
  @stale_ms :timer.hours(6)

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `proxy:`, the egress proxy `EHOS_EGRESS_PROXY` names (D-125), or
  `nil` when it names none. Raises `ArgumentError` when it is not `host:port`, without the value.

      iex> Ehos.DeploymentIdentities.GitHubKeys.from_env!(%{})
      [proxy: nil]
      iex> Ehos.DeploymentIdentities.GitHubKeys.from_env!(%{"EHOS_EGRESS_PROXY" => "proxy.example:3128"})
      [proxy: "proxy.example:3128"]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [proxy: String.t() | nil]
  def from_env!(env), do: [proxy: proxy!(env["EHOS_EGRESS_PROXY"])]

  defp proxy!(nil), do: nil

  defp proxy!(address) do
    case parse(address) do
      {:ok, _host, _port} -> address
      :error -> raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port"
    end
  end

  @doc """
  The request options that send the fetch through the proxy at `address`, `host:port` (D-125): a
  `CONNECT` tunnel to GitHub, inside which TLS is still verified against GitHub's name. Raises
  `ArgumentError`, without the value, when `address` is not `host:port`.
  """
  @spec proxy_options(String.t()) :: keyword()
  def proxy_options(address) when is_binary(address) do
    case parse(address) do
      {:ok, host, port} ->
        [
          connect_options: [
            proxy:
              {:http, host, port,
               [transport_opts: [timeout: @timeout_ms], tunnel_timeout: @timeout_ms]}
          ]
        ]

      :error ->
        raise ArgumentError, "the egress proxy must be host:port"
    end
  end

  defp parse(address) do
    with [host, port] <- String.split(address, ":"),
         true <- host != "",
         {port, ""} when port in 1..65_535 <- Integer.parse(port) do
      {:ok, host, port}
    else
      _not_an_address -> :error
    end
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
    end
  catch
    # The process away, or a fetch past its bound: no key, never a crash of the exchange.
    :exit, _reason -> {:error, :keys_unavailable}
  end

  defp answer(%{fetched_at: nil}, _kid), do: {:error, :keys_unavailable}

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

    # Only the proxy's connection options reach a fetch (D-125): a start may name the proxy it
    # tunnels through, and nothing else of the request; TLS is still verified against GitHub.
    req_options =
      case Keyword.get_lazy(opts, :proxy, &configured_proxy/0) do
        nil -> []
        address -> proxy_options(address)
      end

    {:ok, %{set: nil, now: clock, req_options: req_options}}
  end

  @impl true
  def handle_call({:fetch, kid}, _from, state) do
    now = state.now.()

    # Another lookup may have fetched while this one waited: one fetch a minute, whatever asks.
    state = if due?(state.set, kid, now), do: refreshed(state, now), else: state

    {:reply, {:ok, state.set}, state}
  end

  @impl true
  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}
  def handle_info(_stray, state), do: {:noreply, state}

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
      case bounded_fetch(state.req_options) do
        {:ok, keys, max_age_ms} ->
          %{previous | keys: keys, fetched_at: now, due_at: now + max_age_ms}

        {:error, reason} ->
          Logger.warning("GitHub's OIDC keys could not be fetched: #{inspect(reason)}")
          previous
      end
      |> Map.put(:tried_at, now)

    # Kept for lookups to read even when nothing was ever fetched, so they wait for no call within
    # the minute and are told no keys.
    :ok = :persistent_term.put({__MODULE__, self()}, set)
    %{state | set: set}
  end

  # The fetch, five seconds at most in all, whatever the connection does.
  defp bounded_fetch(req_options) do
    task = Task.async(fn -> GitHubJWKS.current().fetch(req_options) end)

    case Task.yield(task, @timeout_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      {:exit, reason} -> {:error, reason}
      nil -> {:error, :timeout}
    end
  end

  defp configured_proxy,
    do: :ehos |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:proxy)
end
