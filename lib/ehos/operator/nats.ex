defmodule Ehos.Operator.Nats do
  @moduledoc """
  The operator's hold on NATS JetStream, the server events between applications travel through
  (D-206): it makes and keeps NATS's keys and the server's configuration (`Ehos.Operator.Nats.Keys`),
  then keeps a connection to the server, over TLS checked against the installation's data CA, as a
  user of the system account it issues itself.

  The server waits for the configuration this writes, so the connection is made only after it;
  until the API server or NATS answer, it tries again, and says why in its log.
  """

  use GenServer

  require Logger

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats.Keys
  alias Ehos.Operator.Nats.Settings

  # The Secret cert-manager writes for the server, whose CA the connection checks it against.
  @tls_secret "ehos-nats-tls"

  @doc "The name the connection is registered under."
  @spec connection() :: atom()
  def connection, do: Ehos.Operator.Nats.Connection

  @doc """
  Starts it. Options:

    * `:conn` — the connection to the Kubernetes API, required;
    * `:settings` — the `Ehos.Operator.Nats.Settings`, required;
    * `:namespace` — where the keys, the configuration and the server's certificate are, required;
    * `:connect` — starts the supervised NATS connection from its options; defaults to
      `Gnat.ConnectionSupervisor.start_link/1`;
    * `:retry_after` — milliseconds before it tries again; defaults to 10 seconds;
    * `:name` — defaults to the module.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "The keys, once they are made or read; `nil` before."
  @spec keys(GenServer.server()) :: Keys.t() | nil
  def keys(server \\ __MODULE__), do: GenServer.call(server, :keys)

  @doc """
  The data CA's certificate, in DER, from the Secret of the server's certificate in `namespace`.
  """
  @spec ca(K8s.Conn.t(), String.t()) :: {:ok, binary()} | {:error, String.t()}
  def ca(conn, namespace) do
    with {:ok, secret} <- tls_secret(conn, namespace),
         {:ok, pem} <- ca_pem(secret),
         [{:Certificate, der, :not_encrypted} | _] <- :public_key.pem_decode(pem) do
      {:ok, der}
    else
      {:error, message} -> {:error, message}
      _ -> {:error, "#{@tls_secret} holds no certificate under ca.crt"}
    end
  end

  @doc """
  What a connection to the server in `settings` is made with: TLS that checks the server's name
  against `ca`, a CA's certificate in DER, and `user`, a NATS user and its seed, which the
  connection reads only when it signs the server's challenge.
  """
  @spec connection_settings(Settings.t(), binary(), %{seed: String.t(), jwt: String.t()}) :: map()
  def connection_settings(%Settings{host: host, port: port}, ca, %{seed: seed, jwt: jwt}) do
    %{
      host: host,
      port: port,
      tls: true,
      ssl_opts: [
        verify: :verify_peer,
        cacerts: [ca],
        server_name_indication: String.to_charlist(host),
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ],
        versions: [:"tlsv1.3", :"tlsv1.2"]
      ],
      jwt: jwt,
      nkey_seed: fn -> seed end,
      name: "ehos-operator",
      connection_timeout: 5_000
    }
  end

  @impl true
  def init(opts) do
    state = %{
      conn: Keyword.fetch!(opts, :conn),
      settings: Keyword.fetch!(opts, :settings),
      namespace: Keyword.fetch!(opts, :namespace),
      connect: Keyword.get(opts, :connect, &Gnat.ConnectionSupervisor.start_link/1),
      retry_after: Keyword.get(opts, :retry_after, 10_000),
      keys: nil
    }

    {:ok, state, {:continue, :start}}
  end

  @impl true
  def handle_continue(:start, state), do: start(state)

  @impl true
  def handle_info(:start, state), do: start(state)

  @impl true
  def handle_call(:keys, _from, state), do: {:reply, state.keys, state}

  defp start(state) do
    now = DateTime.utc_now()

    with {:ok, keys} <- Keys.ensure(state.conn, state.namespace, now),
         {:ok, ca} <- ca(state.conn, state.namespace),
         settings = connection_settings(state.settings, ca, Keys.operator_user(keys, now)),
         {:ok, _supervisor} <-
           state.connect.(%{
             name: connection(),
             backoff_period: 2_000,
             connection_settings: [settings]
           }) do
      {:noreply, %{state | keys: keys}}
    else
      {:error, reason} ->
        Logger.warning("NATS is not ready: #{describe(reason)}; trying again")
        Process.send_after(self(), :start, state.retry_after)
        {:noreply, state}
    end
  end

  defp tls_secret(conn, namespace) do
    case Kube.current().get(conn, "v1", "Secret", namespace, @tls_secret) do
      {:ok, secret} -> {:ok, secret}
      {:error, reason} -> {:error, "cannot read #{@tls_secret}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp ca_pem(%{"data" => %{"ca.crt" => encoded}}) when is_binary(encoded),
    do: Base.decode64(encoded)

  defp ca_pem(_secret), do: :error

  defp describe(message) when is_binary(message), do: message
  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
