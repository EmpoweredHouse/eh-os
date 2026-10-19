defmodule EhosWeb.TLSCertificate do
  @moduledoc """
  The certificate the console serves over HTTPS, as cert-manager last wrote it (D-117).

  The governance plane ends the console's TLS itself: the ingress controller passes the console's
  address through unopened, so the key that people's browsers and every workload trust as EHOS's
  never leaves this pod. The certificate and its key are files in a directory the chart mounts from
  a Secret (`tls.crt`, `tls.key`). cert-manager renews them in place, and the kubelet swaps the
  directory's contents at once, so this process reads them again when they change, at most once a
  minute, and every handshake after that is served the new pair: no restart, no connection dropped.

  `ssl_options/1` gives the HTTPS listener the pair read at start and `sni_fun/1`, which answers
  each handshake that names a host with the current one. A client that names none, which no browser
  or HTTP client does for a host name, is served the pair from start. A pair that does not read is
  logged and the last good one kept.
  """

  use GenServer

  require Logger

  @check_ms :timer.minutes(1)

  @doc false
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  The options of the HTTPS listener for the pair in `directory`, which must read: the listener does
  not start without it. `server` is the process that keeps it current.
  """
  @spec ssl_options(Path.t(), GenServer.server()) :: keyword()
  def ssl_options(directory, server \\ __MODULE__) do
    {:ok, pair} = read(directory)
    [certs_keys: [pair], sni_fun: fn _host -> [certs_keys: [current(server)]] end]
  end

  @doc "The pair a handshake is served now."
  @spec current(GenServer.server()) :: map()
  def current(server \\ __MODULE__) do
    :persistent_term.get({__MODULE__, pid(server)})
  end

  @doc "Reads the directory again now, as the periodic check does when its files change."
  @spec refresh(GenServer.server()) :: :ok
  def refresh(server \\ __MODULE__), do: GenServer.call(server, :refresh)

  @impl true
  def init(opts) do
    directory = Keyword.fetch!(opts, :directory)
    check_ms = Keyword.get(opts, :check_ms, @check_ms)
    {:ok, pair} = read(directory)
    :persistent_term.put({__MODULE__, self()}, pair)
    schedule(check_ms)
    {:ok, %{directory: directory, check_ms: check_ms, seen: seen(directory)}}
  end

  @impl true
  def handle_call(:refresh, _from, state), do: {:reply, :ok, reread(state)}

  @impl true
  def handle_info(:check, state) do
    schedule(state.check_ms)
    {:noreply, if(seen(state.directory) == state.seen, do: state, else: reread(state))}
  end

  @impl true
  def terminate(_reason, _state) do
    _ = :persistent_term.erase({__MODULE__, self()})
    :ok
  end

  defp reread(state) do
    case read(state.directory) do
      {:ok, pair} ->
        :persistent_term.put({__MODULE__, self()}, pair)
        Logger.info("The console's certificate was read again from #{state.directory}")

      {:error, reason} ->
        Logger.warning(
          "The console's certificate could not be read, the last one is kept: #{inspect(reason)}"
        )
    end

    %{state | seen: seen(state.directory)}
  end

  # What changes when the kubelet swaps the Secret's files: their modification times and sizes.
  defp seen(directory) do
    for file <- ["tls.crt", "tls.key"] do
      case File.stat(Path.join(directory, file), time: :posix) do
        {:ok, stat} -> {stat.mtime, stat.size}
        {:error, reason} -> reason
      end
    end
  end

  defp schedule(ms), do: Process.send_after(self(), :check, ms)

  # The chain, leaf first, and the key, as :ssl takes them in `certs_keys`. The directory is the
  # chart's mount, from the release's configuration, never anything a request names.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(directory) do
    with {:ok, chain_pem} <- File.read(Path.join(directory, "tls.crt")),
         {:ok, key_pem} <- File.read(Path.join(directory, "tls.key")),
         [_ | _] = chain <-
           for({:Certificate, der, _} <- :public_key.pem_decode(chain_pem), do: der),
         [{type, der, :not_encrypted}] <- :public_key.pem_decode(key_pem),
         true <- type in [:RSAPrivateKey, :ECPrivateKey, :PrivateKeyInfo] do
      {:ok, %{cert: chain, key: {type, der}}}
    else
      {:error, reason} -> {:error, reason}
      _not_a_pair -> {:error, :not_a_certificate_and_key}
    end
  end

  defp pid(server) when is_pid(server), do: server
  defp pid(server), do: GenServer.whereis(server)
end
