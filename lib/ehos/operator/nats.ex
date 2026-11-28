defmodule Ehos.Operator.Nats do
  @moduledoc """
  The operator's hold on NATS JetStream, the server events between applications travel through
  (D-206): it makes and keeps NATS's keys and the server's configuration (`Ehos.Operator.Nats.Keys`),
  then starts a connection to the server, over TLS checked against the NATS CA of the installation, as a
  user of the system account it issues itself.

  The server waits for the configuration this writes. Until the API server answers with the keys,
  the configuration and the CA, this tries again every `:retry_after` and says why in its log. Once
  the connection is started, its supervisor connects again whenever the server does not answer, and
  logs each attempt that fails.

  Only the replica that leads acts, as only it runs the controllers that push accounts through the
  connection: this waits until the operator's controllers run on its node, the process named
  `:leader`, which it looks for every second, and stops its connection when they stop, until they
  run here again.
  """

  use GenServer

  require Logger

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats.Connector
  alias Ehos.Operator.Nats.Keys
  alias Ehos.Operator.Nats.Settings

  # trust-manager's copy of the NATS CA's certificate in the operator's namespace, which the
  # connection checks the server against: the server's own Secret holds its private key too.
  @ca_config_map "ehos-nats-ca"

  # How often a replica that does not lead looks whether it leads now, in milliseconds: the
  # controllers push accounts at once when they start.
  @leader_poll 1_000

  @doc "The name the connection is registered under."
  @spec connection() :: atom()
  def connection, do: Ehos.Operator.Nats.Connection

  @doc """
  Starts it. Options:

    * `:conn` — the connection to the Kubernetes API, required;
    * `:settings` — the `Ehos.Operator.Nats.Settings`, required;
    * `:namespace` — where the keys, the configuration and the CA's copy are, required;
    * `:retry_after` — milliseconds before it tries again; defaults to 10 seconds;
    * `:leader` — the name of the process that runs only on the replica that leads; defaults to
      `Ehos.Operator.Manager`, bonny's supervisor of the controllers;
    * `:name` — defaults to the module.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  The NATS CA's certificate, in DER, from trust-manager's copy of it in `namespace`.
  """
  @spec ca(K8s.Conn.t(), String.t()) :: {:ok, binary()} | {:error, String.t()}
  def ca(conn, namespace) do
    with {:ok, config_map} <- ca_config_map(conn, namespace),
         %{"data" => %{"ca.crt" => pem}} when is_binary(pem) <- config_map,
         [{:Certificate, der, :not_encrypted} | _] <- :public_key.pem_decode(pem) do
      {:ok, der}
    else
      {:error, message} -> {:error, message}
      _ -> {:error, "#{@ca_config_map} holds no certificate under ca.crt"}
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
      retry_after: Keyword.get(opts, :retry_after, 10_000),
      leader: Keyword.get(opts, :leader, Ehos.Operator.Manager),
      connection: nil
    }

    {:ok, state, {:continue, :start}}
  end

  @impl true
  def handle_continue(:start, state), do: start(state)

  @impl true
  def handle_info(:start, state), do: start(state)

  # Leadership moved to another replica: its connection goes, and this waits to lead again.
  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{connection: {pid, ref}} = state) do
    Process.unlink(pid)
    Process.exit(pid, :shutdown)
    Logger.info("NATS: this replica no longer leads; its connection is closed")
    Process.send_after(self(), :start, state.retry_after)
    {:noreply, %{state | connection: nil}}
  end

  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}

  defp start(state) do
    case Process.whereis(state.leader) do
      nil ->
        Process.send_after(self(), :start, min(state.retry_after, @leader_poll))
        {:noreply, state}

      leader ->
        connect(state, leader)
    end
  end

  # The keys stay in this function: nothing of them is kept in the state, which a crash report
  # prints.
  defp connect(state, leader) do
    now = DateTime.utc_now()

    with {:ok, keys} <- Keys.ensure(state.conn, state.namespace, now),
         {:ok, ca} <- ca(state.conn, state.namespace),
         settings = connection_settings(state.settings, ca, Keys.operator_user(keys, now)),
         {:ok, supervisor} <-
           Connector.current().start_link(%{
             name: connection(),
             backoff_period: 2_000,
             connection_settings: [settings]
           }) do
      {:noreply, %{state | connection: {supervisor, Process.monitor(leader)}}}
    else
      {:error, reason} ->
        Logger.warning("NATS is not ready: #{describe(reason)}; trying again")
        Process.send_after(self(), :start, state.retry_after)
        {:noreply, state}
    end
  end

  defp ca_config_map(conn, namespace) do
    case Kube.current().get(conn, "v1", "ConfigMap", namespace, @ca_config_map) do
      {:ok, config_map} ->
        {:ok, config_map}

      {:error, reason} ->
        {:error, "cannot read #{@ca_config_map}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp describe(message) when is_binary(message), do: message
  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
