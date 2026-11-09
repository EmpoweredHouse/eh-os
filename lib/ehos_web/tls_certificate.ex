defmodule EhosWeb.TLSCertificate do
  @moduledoc """
  Keeps the certificate the console serves over HTTPS, as cert-manager last wrote it (D-117).

  The governance plane ends the console's TLS itself: the ingress controller passes the console's
  address through unopened, so the key that people's browsers and every workload trust as EHOS's
  never leaves this pod. The certificate and its key are files in a directory the chart mounts from
  a Secret (`tls.crt`, `tls.key`). cert-manager renews them in place, and the kubelet swaps the
  directory's contents at once, so this process reads them again when they change, at most once a
  minute, and every handshake after that is served the new pair: no restart, no connection dropped.

  `listener_options/4` gives the HTTPS listener the files' paths, for a client that names no host,
  and `sni_fun`, which answers each handshake that names one with the current pair. A pair that does
  not read, or whose key is not its certificate's, is logged and the last good one kept; the files
  are looked at again at the next check. The pair is kept under the process's name, so a handshake
  during a restart of the process is served the last one.
  """

  use GenServer

  require Logger

  @check_ms :timer.minutes(1)

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  Whether the pair in `directory` reads, as the listener needs it to start: `:ok`, or why not.
  """
  @spec check(Path.t()) :: :ok | {:error, String.t()}
  def check(directory) do
    case read(directory) do
      {:ok, _pair} ->
        :ok

      {:error, reason} ->
        {:error, "the console's certificate in #{directory} does not read: #{inspect(reason)}"}
    end
  end

  @doc """
  The TLS options of the HTTPS listener for the pair in `directory`. The files' paths, never the
  key itself, which would otherwise be in every acceptor's arguments, and so in a crash report of
  one. A client may not renegotiate: each one is a handshake's work in the pod that holds the
  signing keys.
  """
  @spec ssl_options(Path.t(), term()) :: keyword()
  def ssl_options(directory, server \\ __MODULE__) do
    [
      certs_keys: [
        %{certfile: Path.join(directory, "tls.crt"), keyfile: Path.join(directory, "tls.key")}
      ],
      sni_fun: fn _host -> [certs_keys: [current(server)]] end,
      client_renegotiation: false
    ]
  end

  @doc """
  The endpoint's HTTPS listener, on `port`, from the plain listener's options `http`: HTTP/1.1
  alone and the bounded LiveView messages hold for both. TLS 1.2 and 1.3 with OTP's default suites,
  all of them AEAD, no weaker than Traefik offered before. A handshake is bounded
  (`EhosWeb.TLSTransport`), and at most a thousand connections are open at once, ten acceptors of
  a hundred each.
  """
  @spec listener_options(keyword(), Path.t(), :inet.port_number(), term()) :: keyword()
  def listener_options(http, directory, port, server \\ __MODULE__) do
    island = Keyword.get(http, :thousand_island_options, [])

    http
    |> Keyword.drop([:ip, :port, :thousand_island_options])
    |> Keyword.merge(
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port,
      thousand_island_options:
        Keyword.merge(island,
          transport_module: EhosWeb.TLSTransport,
          num_acceptors: 10,
          num_connections: 100,
          transport_options: ssl_options(directory, server)
        )
    )
  end

  @doc """
  The pair a handshake is served now, kept under the keeper's `key`: the one it was started with,
  which a test gives, else its name, this module's.
  """
  @spec current(term()) :: map()
  def current(name \\ __MODULE__), do: :persistent_term.get({__MODULE__, name})

  @doc "Reads the directory again now, as the periodic check does when its files change."
  @spec refresh(GenServer.server()) :: :ok
  def refresh(server \\ __MODULE__), do: GenServer.call(server, :refresh)

  @impl true
  def init(opts) do
    directory = Keyword.fetch!(opts, :directory)
    check_ms = Keyword.get(opts, :check_ms, @check_ms)
    key = {__MODULE__, Keyword.get(opts, :key) || Keyword.get(opts, :name, __MODULE__) || self()}
    state = reread(%{directory: directory, check_ms: check_ms, key: key, seen: nil})
    schedule(check_ms)

    # At start the pair must read: the listener does not start without one. After a restart of
    # this process alone, the last good pair is kept while the files do not read.
    case :persistent_term.get(key, nil) do
      nil -> {:stop, "the console's certificate in #{directory} does not read"}
      _pair -> {:ok, state}
    end
  end

  @impl true
  def handle_call(:refresh, _from, state), do: {:reply, :ok, reread(state)}

  @impl true
  def handle_info(:check, state) do
    schedule(state.check_ms)
    {:noreply, if(seen(state.directory) == state.seen, do: state, else: reread(state))}
  end

  # The files as they were before the read: a swap during the read changes them again, so the next
  # check reads once more. A pair that does not read leaves them unseen, to be tried again.
  defp reread(state) do
    seen = seen(state.directory)

    case read(state.directory) do
      {:ok, pair} ->
        :persistent_term.put(state.key, pair)
        Logger.info("The console's certificate was read from #{state.directory}")
        %{state | seen: seen}

      {:error, reason} ->
        Logger.warning(
          "The console's certificate could not be read, the last one is kept: #{inspect(reason)}"
        )

        %{state | seen: nil}
    end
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

  # The chain, leaf first, and the key, as :ssl takes them in `certs_keys`, when the key is the
  # leaf's. The directory is the chart's mount, from the release's configuration, never anything a
  # request names.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(directory) do
    with {:ok, chain_pem} <- File.read(Path.join(directory, "tls.crt")),
         {:ok, key_pem} <- File.read(Path.join(directory, "tls.key")),
         [leaf | _] = chain <-
           for({:Certificate, der, _} <- :public_key.pem_decode(chain_pem), do: der),
         [{type, der, :not_encrypted} = entry] <- :public_key.pem_decode(key_pem),
         true <- type in [:RSAPrivateKey, :ECPrivateKey, :PrivateKeyInfo],
         true <- matches?(leaf, entry) do
      {:ok, %{cert: chain, key: {type, der}}}
    else
      {:error, reason} -> {:error, reason}
      false -> {:error, :key_is_not_the_certificates}
      _not_a_pair -> {:error, :not_a_certificate_and_key}
    end
  end

  # Whether the key signs what the leaf's public key verifies: a pair read across a swap, the
  # certificate of one renewal and the key of another, does not.
  defp matches?(leaf, key_entry) do
    key = :public_key.pem_entry_decode(key_entry)
    signature = :public_key.sign("ehos", :sha256, key)
    :public_key.verify("ehos", :sha256, signature, public_key(leaf))
  rescue
    _not_a_key -> false
  end

  # The leaf's public key, as :public_key.verify/4 takes it: an EC point with its curve.
  defp public_key(leaf) do
    {:OTPCertificate, tbs, _, _} = :public_key.pkix_decode_cert(leaf, :otp)
    {:OTPSubjectPublicKeyInfo, {:PublicKeyAlgorithm, _oid, parameters}, key} = elem(tbs, 7)

    case key do
      {:ECPoint, _} -> {key, parameters}
      key -> key
    end
  end
end
