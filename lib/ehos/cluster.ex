defmodule Ehos.Cluster do
  @moduledoc """
  EHOS's objects in the Kubernetes API: the contract between the governance plane, which writes
  them, and the operator, which realises them (D-23, D-28).

  Three kinds, all namespaced in `ehos-system`, in the group `ehos.empowered.house`:

    * `EhosEnvironment` — a separate instance of the platform (`Ehos.Cluster.V1Alpha1.EhosEnvironment`)
    * `EhosApplication` — a workload EHOS knows about (`Ehos.Cluster.V1Alpha1.EhosApplication`)
    * `EhosDeployment` — one application's image, by digest, in one environment
      (`Ehos.Cluster.V1Alpha1.EhosDeployment`)

  The governance plane writes `spec`; the operator writes `status`. The YAML the distribution
  installs is generated from these definitions by `mix ehos.gen.crds`.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [
      Quantity,
      Quota,
      Room,
      SecretStore,
      V1Alpha1.EhosApplication,
      V1Alpha1.EhosDeployment,
      V1Alpha1.EhosEnvironment
    ]

  alias Bonny.API.CRD
  alias Ehos.Cluster.V1Alpha1

  @group "ehos.empowered.house"

  # D-28: an image by digest, in OCI's reference grammar and in ASCII alone, as every validator of
  # it reads it the same way: Elixir's, RE2 in the API server and PostgreSQL's. A registry, an
  # optional port, a repository path, then the digest.
  @image_by_digest "^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?" <>
                     "(/[a-z0-9]([a-z0-9._-]*[a-z0-9])?)+@sha256:[a-f0-9]{64}$"
  @max_image_length 255

  # D-38, D-48: an application's name is a DNS label that starts with a letter: its shape, at most
  # 63 characters long. It reaches object names, API paths, host names and SQL, so the governance
  # plane and the operator check it alike.
  @application_name "^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$"
  @application_name_shape "[a-z]([-a-z0-9]*[a-z0-9])?"
  @max_application_name 63
  @application_name_shape_regex Regex.compile!("\\A" <> @application_name_shape <> "\\z")

  # Anchored at the text's very ends: PCRE's `$` also matches before a final newline, which
  # PostgreSQL's and RE2's do not.
  @image_regex Regex.compile!(
                 "\\A" <>
                   (@image_by_digest |> String.trim_leading("^") |> String.trim_trailing("$")) <>
                   "\\z"
               )

  # Anchored as the image's is, for the same reason.
  @application_name_regex Regex.compile!(
                            "\\A" <>
                              (@application_name
                               |> String.trim_leading("^")
                               |> String.trim_trailing("$")) <> "\\z"
                          )

  @doc """
  The pattern an image by digest matches, as a regular expression every engine EHOS uses reads
  alike: `<registry>[:<port>]/<repository>@sha256:<64 hexadecimal digits>`, lowercase ASCII.
  """
  @spec image_by_digest() :: String.t()
  def image_by_digest, do: @image_by_digest

  @doc "The longest image reference EHOS takes, which a `varchar(255)` holds."
  @spec max_image_length() :: pos_integer()
  def max_image_length, do: @max_image_length

  @doc """
  Whether `image` is pinned by digest, as `image_by_digest/0` says, and no longer than
  `max_image_length/0`.

      iex> Ehos.Cluster.pinned?("ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64))
      true
      iex> Ehos.Cluster.pinned?("ghcr.io/empoweredhouse/ledger:1")
      false
  """
  @spec pinned?(term()) :: boolean()
  def pinned?(image) do
    is_binary(image) and byte_size(image) <= @max_image_length and
      Regex.match?(@image_regex, image)
  end

  @doc """
  What a workload's pods say they run, from `image`, pinned by digest: the first 32 hex digits of
  its digest, the value of their `ehos.empowered.house/image` label, and of `ehos.image` on every
  line the log collector attributes to them (D-93's clarification, #454). The operator labels the
  pods with it and `Ehos.Telemetry` reads a deployment's lines by it, so both take it from here.

      iex> Ehos.Cluster.image_label("ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("ab", 32))
      "abababababababababababababababab"
      iex> Ehos.Cluster.image_label("ghcr.io/empoweredhouse/ledger:1")
      nil
  """
  @spec image_label(String.t()) :: String.t() | nil
  def image_label(image) when is_binary(image) do
    case Regex.run(~r/@sha256:([0-9a-f]{32})[0-9a-f]{32}\z/, image, capture: :all_but_first) do
      [prefix] when is_binary(prefix) -> prefix
      _none -> nil
    end
  end

  @doc """
  The pattern an application's name matches, as a regular expression every engine EHOS uses reads
  alike: a DNS label of at most 63 characters that starts with a letter. The `EhosDeployment`
  definition carries it; `application_name?/1` is the same rule in Elixir.
  """
  @spec application_name() :: String.t()
  def application_name, do: @application_name

  @doc """
  Whether `name` is one an application can have, as `application_name/0` says: the one copy of the
  rule the governance plane (`Ehos.Applications.name?/1`) and the operator both check, which
  cannot depend on each other (D-23).

      iex> Ehos.Cluster.application_name?("ledger-2")
      true
      iex> Ehos.Cluster.application_name?("Ledger")
      false
  """
  @spec application_name?(term()) :: boolean()
  def application_name?(name),
    do: is_binary(name) and Regex.match?(@application_name_regex, name)

  @doc "The longest an application's name may be, a DNS label's length."
  @spec max_application_name() :: pos_integer()
  def max_application_name, do: @max_application_name

  @doc """
  Whether `name` has the shape of an application's name, whatever its length: so a name refused
  by `application_name?/1` can be told to be too long, or badly formed.

      iex> Ehos.Cluster.application_name_shape?(String.duplicate("a", 64))
      true
      iex> Ehos.Cluster.application_name_shape?("ledger-")
      false
  """
  @spec application_name_shape?(term()) :: boolean()
  def application_name_shape?(name),
    do: is_binary(name) and Regex.match?(@application_name_shape_regex, name)

  @doc "The API group of every EHOS object."
  @spec group() :: String.t()
  def group, do: @group

  @doc """
  The label naming the application an object belongs to: on an `EhosDeployment`, which the
  governance plane writes, and on what the operator makes for it.
  """
  @spec application_label() :: String.t()
  def application_label, do: "ehos.empowered.house/application"

  @doc """
  The label naming the environment an object belongs to, by which an environment's namespace
  waits for its `EhosDeployment`s (D-100).
  """
  @spec environment_label() :: String.t()
  def environment_label, do: "ehos.empowered.house/environment"

  @doc """
  The label naming the schema an `EhosDeployment` binds, by which the operator drops a schema only
  when no other deployment names it (D-101).
  """
  @spec schema_label() :: String.t()
  def schema_label, do: "ehos.empowered.house/schema"

  @doc "The namespace every EHOS object lives in (D-28)."
  @spec namespace() :: String.t()
  def namespace, do: "ehos-system"

  @doc """
  The namespace the operator realises the environment `name` in (D-55). An environment's name has
  at most 54 characters, so that this is a DNS label of at most 63.

      iex> Ehos.Cluster.environment_namespace("production")
      "ehos-env-production"
  """
  @spec environment_namespace(String.t()) :: String.t()
  def environment_namespace(name), do: "ehos-env-" <> name

  @doc """
  What an application's entry is called in its environment, the name of its `Service` and, when it
  is public, of its `Ingress` and its host's first label (D-55): `<application>` for `web`,
  `<application>-<entry>` for any other. The governance plane refuses a deployment whose names
  another application's are there; the operator names its objects so.

      iex> Ehos.Cluster.entry_name("ledger", "web")
      "ledger"
      iex> Ehos.Cluster.entry_name("ledger", "api")
      "ledger-api"
  """
  @spec entry_name(String.t(), String.t()) :: String.t()
  def entry_name(application, "web"), do: application
  def entry_name(application, entry), do: "#{application}-#{entry}"

  @doc """
  The public entry whose host is `PHX_HOST`, among `entries`, a workload's public entries in the
  order it serves them (D-56): `web` when it is one, otherwise the first; `nil` for none. The
  operator sets `PHX_HOST` from it, and the governance plane maps sign-in to the same one (D-155).

      iex> Ehos.Cluster.host_entry(["api", "web"])
      "web"
      iex> Ehos.Cluster.host_entry(["api", "admin"])
      "api"
      iex> Ehos.Cluster.host_entry([])
      nil
  """
  @spec host_entry([String.t()]) :: String.t() | nil
  def host_entry(entries), do: if("web" in entries, do: "web", else: List.first(entries))


  @doc "The custom resource definitions for every EHOS kind, in a stable order."
  @spec crds() :: [CRD.t()]
  def crds do
    [
      crd("EhosEnvironment", ["ehosenv"], V1Alpha1.EhosEnvironment),
      crd("EhosApplication", ["ehosapp"], V1Alpha1.EhosApplication),
      crd("EhosDeployment", ["ehosdeploy"], V1Alpha1.EhosDeployment)
    ]
  end

  @doc """
  The manifest of each custom resource definition, as the distribution installs it.

  Every definition is labelled as part of EHOS and kept by Helm when the chart is uninstalled:
  deleting a definition deletes every object of its kind (D-30).
  """
  @spec manifests() :: [map()]
  def manifests do
    for crd <- crds() do
      crd
      |> CRD.to_manifest()
      # `kubectl get ehos` lists every kind. Set here because bonny's CRD type has no categories.
      |> put_in([:spec, :names, :categories], ["ehos"])
      |> put_in([:metadata, :labels], %{"app.kubernetes.io/part-of" => "ehos"})
      |> put_in([:metadata, :annotations], %{"helm.sh/resource-policy" => "keep"})
    end
  end

  @typedoc """
  How a node reaches the Kubernetes API: the pod's own service account, in the cluster, or a
  kubeconfig file and one of its contexts, in development.
  """
  @type connection :: :service_account | {:kubeconfig, Path.t(), String.t()}

  @doc """
  A connection to the Kubernetes API, built from the pod's service account or a kubeconfig file.
  Nothing here contacts the API server: a cluster that cannot be reached shows up at the first call.
  """
  #
  # It starts the `k8s` application first: a service account's token is renewed by a process it
  # supervises, and a release command run with `bin/ehos eval` starts no application of its own.
  # What `k8s` exits with here is returned, like any other failure.
  @spec connect(connection()) :: {:ok, K8s.Conn.t()} | {:error, String.t()}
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

  defp connected({:ok, conn}, _source), do: {:ok, conn}

  defp connected({:error, reason}, source),
    do: {:error, "cannot connect to Kubernetes through #{source}: #{inspect(reason)}"}

  @typedoc "Why a call failed: the API server's reason, or `:timeout`."
  @type error ::
          :not_found
          | :already_exists
          | :conflict
          | {:forbidden, String.t()}
          | {:invalid, String.t()}
          | :timeout
          | term()

  @doc """
  Runs `operation` against the API through `conn`, and answers within `timeout` milliseconds or
  with `{:error, :timeout}`: the `k8s` library sets no timeout of its own, so the request runs in a
  task that is killed when the time is up.

  A `get` or `list`, in one namespace or all, answers `{:ok, object}`, any other verb `:ok`. The API
  server's reasons that a caller acts on are atoms; a refusal keeps the API server's message.

  The request runs in a process of its own, monitored and not linked, so nothing that happens to
  it, or to the connection processes `k8s` links to it, takes the caller down: whatever it raises,
  exits with or dies of is returned as an error. That process watches the caller in turn, and ends
  the request when the caller is gone, so a page closed while the API server hangs leaves nothing
  waiting behind it. It needs no supervisor, so a release command can call it too.
  """
  @spec run(K8s.Conn.t(), K8s.Operation.t(), pos_integer()) ::
          :ok | {:ok, map()} | {:error, error()}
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

  @doc "Describes a failure `run/3` returned, for a log line or a condition's message."
  @spec describe(error()) :: String.t()
  def describe({:forbidden, message}), do: message
  def describe({:invalid, message}), do: message
  def describe(:timeout), do: "the Kubernetes API did not answer in time"
  def describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  # A middleware's error carries the request, whose headers hold the operator's token and whose
  # body may hold a password: only the error itself is said.
  def describe(%K8s.Middleware.Error{middleware: middleware, error: error}),
    do: "#{inspect(middleware)} failed: #{describe(error)}"

  def describe(%{__exception__: true} = exception), do: Exception.message(exception)
  def describe({:exit, reason}), do: "the Kubernetes client stopped: " <> exited(reason)
  # Any other struct may hold the connection or the request, so it is named, never inspected.
  def describe(%module{}), do: inspect(module)
  def describe(reason), do: inspect(reason)

  # A stack's frames may carry their arguments, the connection among them.
  defp exited({%{__exception__: true} = exception, _stack}), do: Exception.message(exception)
  defp exited(reason) when is_atom(reason), do: inspect(reason)
  defp exited(_reason), do: "for a reason not shown, since it may hold the request"

  defp crd(kind, short_names, version) do
    %CRD{
      group: @group,
      scope: :Namespaced,
      names: CRD.kind_to_names(kind, short_names),
      versions: [version]
    }
  end
end
