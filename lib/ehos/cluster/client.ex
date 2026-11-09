defmodule Ehos.Cluster.Client do
  @moduledoc """
  How EHOS reaches the Kubernetes API: a connection, from the pod's service account or a
  kubeconfig file, and a request sent through it that answers in time. The governance plane's
  cluster implementations and the operator's `Ehos.Operator.KubeImpl` send every request through
  it, and the operator connects with it before it starts.

  A behaviour, as every way out of EHOS is (`Ehos.Cluster.ClientMock` in tests, D-160). The
  implementation is `Ehos.Cluster.ClientImpl`, chosen at compile time with
  `config :ehos, Ehos.Cluster.Client, impl: …`. A test of a module that reaches a fake API server
  stubs the mock with it.
  """

  @doc """
  A connection to the Kubernetes API, built from the pod's service account or a kubeconfig file.
  Nothing here contacts the API server: a cluster that cannot be reached shows up at the first
  call. A failure names through what it tried.
  """
  @callback connect(Ehos.Cluster.connection()) :: {:ok, K8s.Conn.t()} | {:error, String.t()}

  @doc """
  Runs `operation` against the API through `conn`, and answers within `timeout` milliseconds or
  with `{:error, :timeout}`. A `get` or `list`, in one namespace or all, answers `{:ok, object}`,
  any other verb `:ok`. The API server's reasons that a caller acts on are atoms; a refusal keeps
  the API server's message. Nothing that happens to the request takes the caller down: it is
  returned as an error, which `Ehos.Cluster.describe/1` says.
  """
  @callback run(K8s.Conn.t(), K8s.Operation.t(), timeout :: pos_integer()) ::
              :ok | {:ok, map()} | {:error, Ehos.Cluster.error()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Cluster.ClientImpl do
  @moduledoc """
  `Ehos.Cluster.Client` through the `k8s` library. The library sets no timeout of its own, so each
  request runs in a process of its own that is killed when the time is up.
  """

  @behaviour Ehos.Cluster.Client

  # It starts the `k8s` application first: a service account's token is renewed by a process it
  # supervises, and a release command run with `bin/ehos eval` starts no application of its own.
  # What `k8s` exits with here is returned, like any other failure.
  @impl true
  def connect(:service_account) do
    contained(fn -> started(fn -> K8s.Conn.from_service_account() end) end)
    |> connected("the pod's service account (is it in a cluster?)")
  end

  def connect({:kubeconfig, path, context}) do
    contained(fn ->
      started(fn -> K8s.Conn.from_file(Path.expand(path), context: context) end)
    end)
    |> connected("#{path}, context #{context}")
  end

  defp started(connect) do
    case Application.ensure_all_started(:k8s) do
      {:ok, _started} -> connect.()
      {:error, reason} -> {:error, {:k8s_not_started, reason}}
    end
  end

  # Every connection carries the connect timeout in its TLS options, which `k8s` hands to Mint
  # for discovery and requests alike.
  defp connected({:ok, conn}, _source),
    do: {:ok, %{conn | auth: %Ehos.Cluster.ConnectTimeout{auth: conn.auth}}}

  defp connected({:error, reason}, source),
    do: {:error, "cannot connect to Kubernetes through #{source}: #{unread(reason)}"}

  # What `k8s` and the YAML parser raise or return about a kubeconfig quotes the file: a name a
  # context gives, the value a parser choked on, either of which may be a token. Each is said by its
  # kind, never by its message.
  defp unread(%K8s.Conn.Error{message: "Error parsing kube config. No `context`" <> _rest}),
    do: "the file has no such context"

  defp unread(%K8s.Conn.Error{message: "Error parsing kube config. No `" <> rest}) do
    [kind | _name] = String.split(rest, "`", parts: 2)
    "the file has no #{kind} that the context names"
  end

  # The rest of k8s's own messages about a kubeconfig are fixed text.
  defp unread(%K8s.Conn.Error{message: message}) when is_binary(message), do: message

  defp unread(%YamlElixir.FileNotFoundError{}), do: "the file cannot be opened"

  defp unread(%YamlElixir.ParsingError{line: line, column: column})
       when is_integer(line) and is_integer(column),
       do: "the file is not valid YAML (line #{line}, column #{column})"

  defp unread(%module{__exception__: true}),
    do: "the Kubernetes client failed with #{inspect(module)}"

  defp unread(reason), do: Ehos.Cluster.describe(reason)

  # The request runs in a process of its own, monitored and not linked, so nothing that happens to
  # it, or to the connection processes `k8s` links to it, takes the caller down: whatever it
  # raises, exits with or dies of is returned as an error. That process watches the caller in
  # turn, and ends the request when the caller is gone, so a page closed while the API server
  # hangs leaves nothing waiting behind it. It needs no supervisor, so a release command can call
  # it too.
  @impl true
  def run(conn, %K8s.Operation{} = operation, timeout) do
    caller = self()
    tag = make_ref()

    {pid, monitor} = spawn_monitor(fn -> request(caller, tag, conn, operation) end)

    receive do
      {^tag, result} ->
        Process.demonitor(monitor, [:flush])
        result(operation.verb, result)

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        {:error, {:exit, reason}}
    after
      timeout ->
        Process.exit(pid, :kill)

        # The kill is asynchronous: the process may still answer. Once it is down, any answer it
        # sent is already here, and is dropped, since the caller has given up on it.
        receive do
          {:DOWN, ^monitor, :process, ^pid, _reason} -> :ok
        end

        receive do
          {^tag, _late} -> :ok
        after
          0 -> :ok
        end

        {:error, :timeout}
    end
  end

  # Runs the request in a process linked to this one, and waits for it or for the caller to go. On
  # either exit, the link takes the request down with this process.
  defp request(caller, tag, conn, operation) do
    watch = Process.monitor(caller)
    this = self()

    _worker =
      spawn_link(fn ->
        send(this, {:answer, contained(fn -> K8s.Client.run(conn, operation) end)})
      end)

    receive do
      {:answer, result} -> send(caller, {tag, result})
      {:DOWN, ^watch, :process, _caller, _reason} -> exit(:caller_gone)
    end
  end

  defp contained(call) do
    call.()
  rescue
    exception -> {:error, exception}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp result(verb, {:ok, object}) when verb in [:get, :list, :list_all_namespaces],
    do: {:ok, object}

  defp result(_verb, {:ok, _object}), do: :ok
  defp result(_verb, {:error, %K8s.Client.APIError{} = error}), do: {:error, reason(error)}
  defp result(_verb, {:error, reason}), do: {:error, reason}

  defp reason(%{reason: "NotFound"}), do: :not_found
  defp reason(%{reason: "AlreadyExists"}), do: :already_exists
  defp reason(%{reason: "Conflict"}), do: :conflict
  defp reason(%{reason: "Forbidden", message: message}), do: {:forbidden, message}
  defp reason(%{reason: "Invalid", message: message}), do: {:invalid, message}
  defp reason(error), do: error
end
