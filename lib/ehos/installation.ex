defmodule Ehos.Installation do
  @moduledoc """
  Where the installation runs and what it uses (D-87, D-90; Stage 7, step 11, #349): what the
  installer said it is, each node's capacity and current use, and each environment's quota, what
  is requested against it, and what it and each of its applications use now.

  `read/1` is the one function the console's Installation page and `GET /api/installation` call,
  so both show the same numbers (P-4). It needs one of D-82's platform capabilities at any scope,
  as the Environments and Resources pages do; a refusal is recorded as `installation.read`.

  The numbers come from four lists of the cluster (`Ehos.Installation.Cluster`), made in parallel
  while the person waits. When the metrics API is absent, as on a cluster without metrics-server,
  the reading says the usage is unavailable and still shows capacity and quotas; when the cluster
  cannot be read at all, it says so and shows the description.
  """

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Environments
  alias Ehos.Installation.{Cluster, Quantity}

  @environment_label "ehos.empowered.house/environment"
  @application_label "ehos.empowered.house/application"

  # The quota the operator makes in each environment's namespace (D-55), as the reading names it.
  @quota %{
    "requests.cpu" => {:cpu_requests_millicores, :millicores},
    "requests.memory" => {:memory_requests_bytes, :bytes},
    "limits.memory" => {:memory_limits_bytes, :bytes},
    "pods" => {:pods, :count}
  }

  # Kubernetes takes `cpu` and `memory` in a quota for `requests.cpu` and `requests.memory`.
  @quota_shorthands %{"cpu" => "requests.cpu", "memory" => "requests.memory"}

  @fields %{"name" => :name, "provider" => :provider, "region" => :region, "size" => :size}

  # What the chart may say of the installation, in code points: a name is a DNS label, the rest a
  # provider's own words, such as `eu-frankfurt-1` or `VM.Standard.A1.Flex, 4 OCPUs, 24 GB`.
  @max_field_length 100

  @typedoc "What the installer said the installation is, and the console's address."
  @type description :: %{
          name: String.t() | nil,
          provider: String.t() | nil,
          region: String.t() | nil,
          size: String.t() | nil,
          console: String.t()
        }

  @typedoc "CPU in millicores and memory in bytes."
  @type measure :: %{cpu_millicores: integer(), memory_bytes: integer()}

  @typedoc "A node: its capacity, what Kubernetes lets pods have of it, and its use now."
  @type node_reading :: %{
          name: String.t(),
          capacity: measure(),
          allocatable: measure(),
          used: measure() | nil
        }

  @typedoc """
  A quota, or what is requested against it, by its key: `:cpu_requests_millicores`,
  `:memory_requests_bytes`, `:memory_limits_bytes` and `:pods`.
  """
  @type quota :: %{optional(atom()) => integer()}

  @typedoc "An environment: its quota, what is requested against it, and its use now."
  @type environment_reading :: %{
          name: String.t(),
          quota: quota() | nil,
          requested: quota() | nil,
          used: measure() | nil,
          applications: [%{name: String.t(), pods: non_neg_integer(), used: measure()}]
        }

  @typedoc """
  A reading. `cluster` is `:unavailable` when the nodes or the quotas could not be listed, `usage`
  when the metrics could not: what could not be read is `nil` or empty, and the rest is shown.
  """
  @type t :: %{
          description: description(),
          cluster: :available | :unavailable,
          usage: :available | :unavailable,
          nodes: [node_reading()],
          environments: [environment_reading()]
        }

  @doc """
  The installation as the cluster shows it now, for `scope`, who must hold one of D-82's platform
  capabilities anywhere; otherwise the refusal is recorded as `installation.read`.
  """
  @spec read(Scope.t() | nil) :: {:ok, t()} | {:error, :forbidden}
  def read(scope) do
    with :ok <- Environments.may_read(scope, "installation.read") do
      {:ok, reading(lists())}
    end
  end

  @doc """
  What the chart said the installation is (`EHOS_INSTALLATION`), with the console's address.
  Every field but the address may be missing: an installation made by hand says nothing.
  """
  @spec description() :: description()
  def description do
    said = :ehos |> Application.get_env(__MODULE__, []) |> Keyword.get(:description, %{})

    %{name: nil, provider: nil, region: nil, size: nil}
    |> Map.merge(said)
    |> Map.put(:console, Ehos.Credentials.issuer())
  end

  @doc """
  The description the chart gives, `EHOS_INSTALLATION`: a JSON object whose fields `name`,
  `provider`, `region` and `size` are each missing or a line of text of at most
  #{@max_field_length} characters. Read when the governance plane starts, which refuses to start
  on anything else, as it does on a list of data resources it cannot read.
  """
  @spec settings(String.t()) :: {:ok, map()} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, object} when is_map(object) -> fields(object)
      _not_an_object -> {:error, "the installation's description is not a JSON object"}
    end
  end

  defp fields(object) do
    case Map.keys(object) -- Map.keys(@fields) do
      [] ->
        Enum.reduce_while(object, {:ok, %{}}, &field/2)

      unknown ->
        {:error,
         "the installation's description has fields EHOS does not know: " <>
           Enum.join(Enum.sort(unknown), ", ")}
    end
  end

  defp field({key, value}, {:ok, fields}) do
    if text?(value),
      do: {:cont, {:ok, Map.put(fields, Map.fetch!(@fields, key), value)}},
      else:
        {:halt,
         {:error,
          "the installation's #{key} is not a line of text of at most " <>
            "#{@max_field_length} characters"}}
  end

  defp text?(value) do
    is_binary(value) and value != "" and String.valid?(value) and
      String.length(value) <= @max_field_length and not String.match?(value, ~r/[\x00-\x1f\x7f]/)
  end

  # The four lists at once, whatever the node's schedulers: each waits at most the cluster's
  # timeout, so a reading does too.
  defp lists do
    cluster = Cluster.impl()

    [:nodes, :node_metrics, :quotas, :pod_metrics]
    |> Task.async_stream(&{&1, listed(cluster, &1)},
      max_concurrency: 4,
      timeout: :infinity,
      ordered: false
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end

  # Whatever a list raises or exits with is a list not read: the task runs linked to the page's.
  defp listed(cluster, kind) do
    case contained(fn -> cluster.list(kind) end) do
      {:ok, items} ->
        {:ok, items}

      # A cluster without metrics-server has no metrics API, which D-90 expects, and the reading
      # says so: it is not logged as a warning on every reading.
      {:error, reason} ->
        Logger.log(
          if(kind in [:node_metrics, :pod_metrics], do: :debug, else: :warning),
          "The installation's #{kind} could not be listed: #{Ehos.Cluster.describe(reason)}"
        )

        :error
    end
  end

  defp contained(list) do
    list.()
  rescue
    exception -> {:error, exception}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp reading(lists) do
    nodes = ok(lists.nodes)
    quotas = ok(lists.quotas)
    # Usage is shown whole or not at all, so a node's use never stands beside environments' none.
    {node_metrics, pod_metrics} =
      case {ok(lists.node_metrics), ok(lists.pod_metrics)} do
        {nodes_used, pods_used} when is_list(nodes_used) and is_list(pods_used) ->
          {nodes_used, pods_used}

        _either_missing ->
          {nil, nil}
      end

    %{
      description: description(),
      cluster: if(nodes && quotas, do: :available, else: :unavailable),
      usage: if(node_metrics && pod_metrics, do: :available, else: :unavailable),
      nodes: nodes(nodes || [], node_metrics),
      environments: environments(quotas, pod_metrics)
    }
  end

  defp ok({:ok, items}), do: items
  defp ok(:error), do: nil

  defp nodes(nodes, metrics) do
    used = metrics && Map.new(metrics, &{name(&1), measure(&1["usage"])})

    nodes
    |> Enum.map(fn node ->
      %{
        name: name(node),
        capacity: measure(get_in(node, ["status", "capacity"])),
        allocatable: measure(get_in(node, ["status", "allocatable"])),
        used: used && Map.get(used, name(node))
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  # Every environment EHOS knows, with what the cluster says of it: an environment whose namespace
  # the operator has not made yet has no quota and no use.
  defp environments(quotas, pod_metrics) do
    quotas = quotas && Map.new(quotas, &{environment(&1), &1})
    pods = pod_metrics && Enum.group_by(pod_metrics, &environment/1)

    for environment <- Environments.list_environments() do
      quota = quotas && Map.get(quotas, environment.name)
      pods = pods && Map.get(pods, environment.name, [])

      %{
        name: environment.name,
        quota: quota && quota(get_in(quota, ["spec", "hard"])),
        requested: quota && quota(get_in(quota, ["status", "used"])),
        used: pods && sum(Enum.map(pods, &pod_use/1)),
        applications: applications(pods)
      }
    end
  end

  defp applications(nil), do: []

  defp applications(pods) do
    pods
    |> Enum.group_by(&label(&1, @application_label))
    |> Enum.reject(fn {application, _pods} -> is_nil(application) end)
    |> Enum.map(fn {application, pods} ->
      %{name: application, pods: length(pods), used: sum(Enum.map(pods, &pod_use/1))}
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp pod_use(pod) do
    pod
    |> Map.get("containers", [])
    |> List.wrap()
    |> Enum.map(&measure(is_map(&1) && &1["usage"]))
    |> sum()
  end

  defp sum(measures) do
    Enum.reduce(measures, %{cpu_millicores: 0, memory_bytes: 0}, fn measure, total ->
      %{
        cpu_millicores: total.cpu_millicores + measure.cpu_millicores,
        memory_bytes: total.memory_bytes + measure.memory_bytes
      }
    end)
  end

  # A quantity the API server would not have sent counts as nothing, rather than failing the page.
  defp measure(resources) when is_map(resources) do
    %{
      cpu_millicores: amount(&Quantity.millicores/1, resources["cpu"]),
      memory_bytes: amount(&Quantity.bytes/1, resources["memory"])
    }
  end

  defp measure(_none), do: %{cpu_millicores: 0, memory_bytes: 0}

  defp quota(resources) when is_map(resources) do
    resources =
      Enum.reduce(@quota_shorthands, resources, fn {short, long}, resources ->
        case resources do
          %{^short => amount} -> Map.put_new(resources, long, amount)
          _without -> resources
        end
      end)

    for {key, {field, unit}} <- @quota, is_map_key(resources, key), into: %{} do
      {field, amount(Function.capture(Quantity, unit, 1), resources[key])}
    end
  end

  defp quota(_none), do: nil

  defp amount(parse, text) do
    case parse.(text) do
      {:ok, amount} -> amount
      :error -> 0
    end
  end

  # The environment an object the operator made belongs to: its label, in that environment's own
  # namespace. An object labelled for one environment in another namespace belongs to none.
  defp environment(object) do
    environment = label(object, @environment_label)

    if is_binary(environment) and
         get_in(object, ["metadata", "namespace"]) ==
           Ehos.Cluster.environment_namespace(environment),
       do: environment
  end

  defp name(object), do: get_in(object, ["metadata", "name"])
  defp label(object, label), do: get_in(object, ["metadata", "labels", label])
end
