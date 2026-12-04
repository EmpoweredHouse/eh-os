defmodule Ehos.Environments.Cluster do
  @moduledoc """
  The governance plane's side of an environment in the cluster: it writes the `EhosEnvironment`
  object and reads back the status the operator wrote (D-55). It writes EHOS objects in
  `ehos-system` and nothing else, which is all its `Role` allows.

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Environments.ClusterMock`
  in tests). The implementation is `Ehos.Environments.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.Environments.Cluster, impl: …` (D-160). Every call answers within
  `timeout/0`: they are made while a person waits, inside a decision's transaction.
  """

  alias Ehos.Cluster.Client
  alias Ehos.Environments.{Environment, Settings}

  @typedoc "What the operator reported about an environment."
  @type status :: %{
          type: String.t() | nil,
          ready: boolean() | :unknown,
          reason: String.t() | nil,
          message: String.t() | nil,
          clamped: String.t() | nil,
          deleting: boolean(),
          delivery: [delivery()]
        }

  @typedoc """
  How one durable consumer for events takes its messages, as the operator read it (D-206): the
  application that takes the event, through which engine consumer; how many messages wait, wait
  for an acknowledgement and were delivered again; since when the oldest message not acknowledged
  waits, when its stream dropped one it had not acknowledged, and its problems, the gravest first.
  """
  @type delivery :: %{
          application: String.t(),
          event: String.t(),
          engine_consumer: String.t(),
          waiting: non_neg_integer(),
          unacknowledged: non_neg_integer(),
          redelivered: non_neg_integer(),
          since: DateTime.t() | nil,
          missed_at: DateTime.t() | nil,
          problems: [problem()]
        }

  @typedoc """
  A problem of a durable consumer: its stream dropped a message it had not acknowledged
  (`:missed`), it delivers nothing more until a message is acknowledged (`:blocked`), its stream
  drops one soon (`:at_risk`), or nothing was acknowledged for 5 minutes while messages waited
  (`:stuck`).
  """
  @type problem :: :missed | :blocked | :at_risk | :stuck

  @problems %{
    "missed" => :missed,
    "blocked" => :blocked,
    "atRisk" => :at_risk,
    "stuck" => :stuck
  }

  @doc "Writes the environment's object, creating it or making it equal to `environment`."
  @callback apply_environment(Environment.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "Deletes the environment's object. One that is already gone is `:ok`."
  @callback delete_environment(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  The status of the environment's object, or `{:error, :not_found}` when there is no such object.
  An object being deleted still exists, with `deleting: true`.
  """
  @callback environment_status(name :: String.t()) ::
              {:ok, status()} | {:error, Ehos.Cluster.error()}

  @doc "The status of every environment's object, by name."
  @callback environment_statuses() ::
              {:ok, %{optional(String.t()) => status()}} | {:error, Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The governance plane's connection to the Kubernetes API, as `Ehos.Environments.Settings` names
  it, for every client of its own: environments,
  deployments and the installation's reading. Built for each call: from a service account it reads
  the token the kubelet renews.
  """
  @spec conn() :: {:ok, K8s.Conn.t()} | {:error, :not_configured | String.t()}
  def conn do
    case Settings.current().cluster_conn() do
      nil -> {:error, :not_configured}
      connection -> Client.current().connect(connection)
    end
  end

  @doc """
  The status an `EhosEnvironment` object carries, read from its `Ready` condition (D-28). No
  condition yet is `:unknown`. `clamped` is what the operator said it held to the installation's
  ceiling, from its `QuotaClamped` condition, or nil when it held nothing (D-143). `delivery` is
  how each durable consumer for events takes its messages, from `eventsDelivery`.
  """
  @spec status(map()) :: status()
  def status(object) do
    conditions = object |> get_in(["status", "conditions"]) |> List.wrap()
    ready = Enum.find(conditions, &(is_map(&1) and &1["type"] == "Ready"))
    clamped = Enum.find(conditions, &(is_map(&1) and &1["type"] == "QuotaClamped"))

    %{
      type: get_in(object, ["spec", "type"]),
      ready: ready(ready),
      reason: ready && ready["reason"],
      message: ready && ready["message"],
      clamped: clamped(clamped),
      deleting: is_map_key(object["metadata"] || %{}, "deletionTimestamp"),
      delivery:
        object
        |> get_in(["status", "eventsDelivery"])
        |> List.wrap()
        |> Enum.filter(&is_map/1)
        |> Enum.map(&delivery/1)
    }
  end

  defp delivery(record) do
    %{
      application: record["application"],
      event: record["event"],
      engine_consumer: record["engineConsumer"],
      waiting: record["waiting"] || 0,
      unacknowledged: record["unacknowledged"] || 0,
      redelivered: record["redelivered"] || 0,
      since: time(record["since"]),
      missed_at: time(record["missedAt"]),
      problems:
        for(problem <- List.wrap(record["problems"]), known = @problems[problem], do: known)
    }
  end

  defp time(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> time
      {:error, _reason} -> nil
    end
  end

  defp time(_none), do: nil

  defp clamped(%{"status" => "True", "message" => message}) when is_binary(message), do: message
  defp clamped(_none), do: nil

  defp ready(%{"status" => "True"}), do: true
  defp ready(%{"status" => "False"}), do: false
  defp ready(_none), do: :unknown
end

defmodule Ehos.Environments.ClusterImpl do
  @moduledoc """
  `Ehos.Environments.Cluster` through the Kubernetes API, as the governance plane's own service
  account in the cluster, or a kubeconfig context in development: `config :ehos,
  Ehos.Environments.Cluster, conn: …`, as `c:Ehos.Cluster.Client.connect/1` takes it.
  """

  @behaviour Ehos.Environments.Cluster

  alias Ehos.Cluster.Client
  alias Ehos.Environments.Cluster
  alias Ehos.Environments.Environment

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @kind "EhosEnvironment"
  @field_manager "ehos-governance"

  @impl true
  def apply_environment(%Environment{name: name, type: type} = environment) do
    object = %{
      "apiVersion" => @api_version,
      "kind" => @kind,
      "metadata" => %{"name" => name, "namespace" => Ehos.Cluster.namespace()},
      "spec" => spec(Atom.to_string(type), environment)
    }

    object
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  # D-98: an ephemeral environment's quota and limits, which the operator applies.
  defp spec("ephemeral", %Environment{quota: quota, limits: limits}) when is_map(quota),
    do: %{"type" => "ephemeral", "quota" => quota, "limits" => limits || []}

  # D-143: any other's own, which the operator merges over the chart's; only what it names, so a
  # server-side apply drops what a clearing took away.
  defp spec("production", %Environment{quota: quota, limits: limits}) do
    %{"type" => "production"}
    |> then(&if(is_map(quota), do: Map.put(&1, "quota", quota), else: &1))
    |> then(&if(is_list(limits), do: Map.put(&1, "limits", limits), else: &1))
  end

  defp spec(type, _environment), do: %{"type" => type}

  @impl true
  def delete_environment(name) do
    case @api_version |> K8s.Client.delete(@kind, path(name)) |> run() do
      {:error, :not_found} -> :ok
      result -> result
    end
  end

  @impl true
  def environment_status(name) do
    with {:ok, object} <- @api_version |> K8s.Client.get(@kind, path(name)) |> read() do
      {:ok, Cluster.status(object)}
    end
  end

  @impl true
  def environment_statuses do
    operation = K8s.Client.list(@api_version, @kind, namespace: Ehos.Cluster.namespace())

    with {:ok, items} <- operation |> read() |> Ehos.Cluster.items() do
      {:ok, Map.new(items, &{&1["metadata"]["name"], Cluster.status(&1)})}
    end
  end

  defp path(name), do: [namespace: Ehos.Cluster.namespace(), name: name]

  defp run(operation) do
    with {:ok, conn} <- Cluster.conn() do
      Client.current().run(conn, operation, Cluster.timeout())
    end
  end

  defp read(operation) do
    with {:ok, conn} <- Cluster.conn() do
      Client.current().read(conn, operation, Cluster.timeout())
    end
  end
end
