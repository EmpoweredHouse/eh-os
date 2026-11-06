defmodule Ehos.Installation do
  @moduledoc """
  Where the installation runs and what it uses (D-87, D-90; Stage 7, step 11, #349): what the
  installer said it is, each node's capacity and current use, and each environment's quota, what
  is requested against it, and what it and each of its applications use now.

  `read/1` is the one function the console's Installation page and `GET /api/v1/installation` call,
  so both show the same numbers (P-4). It needs one of D-82's platform capabilities at any scope,
  as the Environments and Resources pages do; a refusal is recorded as `installation.read`.

  The numbers come from four lists of the cluster (`Ehos.Installation.Cluster`), made in parallel
  while the person waits. Each part of a reading says whether it was read, and what was read is
  shown: when the metrics API is absent, as on a cluster without metrics-server, the usage is
  unavailable and capacity and quotas are shown; when nothing can be listed, the description is.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Clock,
      Ehos.Credentials,
      Ehos.DNS,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.Version
    ],
    exports: [Domain, Domain.Checker]

  import Ecto.Query

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Cluster.Quantity
  alias Ehos.Environments
  alias Ehos.Installation.Cluster
  alias Ehos.Installation.Domain
  alias Ehos.Installation.FourEyes
  alias Ehos.Installation.Installed
  alias Ehos.Installation.Settings
  alias Ehos.Repo

  @environment_label Ehos.Cluster.environment_label()
  @application_label Ehos.Cluster.application_label()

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

  # What an installation made by hand says: nothing.
  @nothing_said %{name: nil, provider: nil, region: nil, size: nil}

  @typedoc "What the installer said the installation is, and the console's address."
  @type description :: %{
          name: String.t() | nil,
          provider: String.t() | nil,
          region: String.t() | nil,
          size: String.t() | nil,
          console: String.t()
        }

  @typedoc """
  The EHOS that runs: its version, the commit it was built from (`nil` when its image did not say),
  and when `bin/migrate` first ran that version and commit here (`nil` when it never did, as in
  development).
  """
  @type ehos :: %{
          version: String.t(),
          commit: String.t() | nil,
          installed_at: DateTime.t() | nil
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
  A reading. Each part says whether it was read: `nodes` is `nil` when the nodes could not be
  listed, `quotas` is `:unavailable` when the quotas could not be, and every environment's `quota`
  and `requested` is then `nil`, and `usage` is `:unavailable` when the metrics could not be, and
  every `used` is then `nil`. The rest is shown.
  """
  @type t :: %{
          description: description(),
          ehos: ehos(),
          four_eyes: four_eyes(),
          nodes: [node_reading()] | nil,
          quotas: :available | :unavailable,
          usage: :available | :unavailable,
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

  @typedoc "Whether four eyes holds on promotions, and since when (`four_eyes/0`)."
  @type four_eyes :: %{on: boolean(), since: DateTime.t() | nil}

  @doc """
  Whether four eyes holds on the installation's promotions as the chart set it (D-128), and since
  when it has held as it does, as the audit record says (#749): part of the reading, and shown
  before it is read. `since` is the time of the last `installation.four_eyes` recorded
  (`record_four_eyes/0`) when that record says the same and was a change, and `nil` when it says
  otherwise, when it was the first one recorded, which does not say since when it held, or when
  there is none.
  """
  @spec four_eyes() :: four_eyes()
  defdelegate four_eyes, to: FourEyes, as: :setting

  @doc """
  Whether four eyes holds: off unless the installation's chart turned it on
  (`governance.promotion.fourEyes`, D-105, D-128). Nothing in the console or the API changes it.
  `Ehos.Promotions` asks it of every promotion.
  """
  @spec four_eyes?() :: boolean()
  defdelegate four_eyes?, to: FourEyes

  @doc """
  Records the installation's four eyes, `four_eyes?/0`, as `installation.four_eyes`, the
  governance plane's own decision (`Scope.governance/0`), when it differs from the last one it
  recorded, or none was (#749). The governance plane's server runs it as it starts
  (`record_four_eyes_at_start/0`), with the setting it enforces, so a change the chart made between
  two starts is in the audit record, with what it was; the first is recorded with `was` none. Two
  servers starting at once record it once. While a rollout runs, servers before and after it
  enforce each their own, and one that restarts then records what it enforces: the record follows
  the servers, not the chart.
  """
  @spec record_four_eyes() :: {:unchanged, boolean()} | {:changed, boolean(), boolean() | nil}
  defdelegate record_four_eyes, to: FourEyes, as: :record_setting

  @doc """
  `record_four_eyes/0`, logged, tried `attempts` times `interval` ms apart while the database does
  not answer, as a server that serves runs it as it starts (`Ehos.Application`): it runs beside
  the endpoint, and nobody waits for it. Given up, it says so, and the next start records it.
  """
  @spec record_four_eyes_at_start(pos_integer(), non_neg_integer()) :: :ok | :gave_up
  defdelegate record_four_eyes_at_start(attempts \\ 20, interval \\ 3_000),
    to: FourEyes,
    as: :record_at_start

  @doc """
  The EHOS that runs, and when it was installed here: when `record_installed/0` first recorded its
  version and commit.
  """
  @spec ehos() :: ehos()
  def ehos do
    version = Ehos.Version.version()
    commit = Ehos.Version.commit()

    installed_at =
      Installed
      |> where([i], i.version == ^version)
      |> same_commit(commit)
      |> select([i], i.installed_at)
      |> Repo.one()

    %{version: version, commit: commit, installed_at: installed_at}
  end

  @doc """
  Records that the EHOS that runs is installed, unless its version and commit were recorded before.
  `bin/migrate` calls it after the migrations, each time a governance pod starts: the first pod of
  an install or upgrade records it, and a pod that restarts, or an old one rescheduled while an
  upgrade rolls out, records nothing. Pods that start together record it once. A version installed
  again after another keeps when it was first installed.
  """
  @spec record_installed() :: {:ok, :recorded | :unchanged}
  def record_installed do
    version = Ehos.Version.version()
    commit = Ehos.Version.commit()

    # The unique index on both keeps one row each: of two pods starting together, one inserts.
    case Repo.insert_all(
           Installed,
           [%{version: version, commit: commit, installed_at: DateTime.utc_now()}],
           on_conflict: :nothing,
           conflict_target: [:version, :commit]
         ) do
      {1, _rows} -> {:ok, :recorded}
      {0, _rows} -> {:ok, :unchanged}
    end
  end

  defp same_commit(query, nil), do: where(query, [i], is_nil(i.commit))
  defp same_commit(query, commit), do: where(query, [i], i.commit == ^commit)

  @doc """
  What the chart said the installation is (`EHOS_INSTALLATION`), with the console's address.
  Every field but the address may be missing: an installation made by hand says nothing.
  """
  @spec description() :: description()
  def description,
    do: Map.put(Settings.current().description(), :console, Ehos.Credentials.issuer())

  @doc """
  The name a person knows the installation by: the name the installer gave it, or its console's
  host when it was given none. The console, its tab and EHOS's messages show it, so a person with
  several installations can tell them apart.
  """
  @spec display_name() :: String.t()
  def display_name do
    case description() do
      %{name: name} when is_binary(name) -> name
      %{console: console} -> host(URI.parse(console), console)
    end
  end

  defp host(%URI{host: host}, _console) when is_binary(host), do: host
  defp host(_uri, console), do: console

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `description:` from `EHOS_INSTALLATION`, each field it leaves out
  `nil`, and nothing said when it is unset; and `domain_records:` from `EHOS_DOMAIN_RECORDS`
  (`Ehos.Installation.Domain.values_from_env/1`); and `four_eyes:` from
  `EHOS_PROMOTION_FOUR_EYES`, `"true"` or `"false"`, and off when it is unset (D-128). Raises
  `ArgumentError` on a description `settings/1` refuses, values that are not the records', or four
  eyes that are neither, so a mistyped value is never taken for either.

      iex> Ehos.Installation.from_env!(%{})
      [
        description: %{name: nil, provider: nil, region: nil, size: nil},
        domain_records: :off,
        four_eyes: false
      ]
      iex> Ehos.Installation.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "true"})[:four_eyes]
      true
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [
          description: Settings.said(),
          domain_records: Domain.said(),
          four_eyes: boolean()
        ]
  def from_env!(env) do
    [description: description!(env), domain_records: domain_records!(env)] ++
      FourEyes.from_env!(env)
  end

  defp description!(env) do
    case settings(env["EHOS_INSTALLATION"] || "{}") do
      {:ok, said} -> Map.merge(@nothing_said, said)
      {:error, message} -> raise ArgumentError, "EHOS_INSTALLATION: #{message}"
    end
  end

  defp domain_records!(env) do
    case Domain.values_from_env(env["EHOS_DOMAIN_RECORDS"]) do
      {:ok, said} -> said
      {:error, message} -> raise ArgumentError, "EHOS_DOMAIN_RECORDS: #{message}"
    end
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
    cluster = Cluster.current()

    kinds = [:nodes, :node_metrics, :quotas, :pod_metrics]

    kinds
    |> Task.async_stream(&{&1, listed(cluster, &1)},
      max_concurrency: length(kinds),
      timeout: :infinity,
      ordered: false
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end

  # Whatever a list raises, throws or exits with is a list not read: the task runs linked to the
  # page's. Only items that are objects are kept: the metrics API is any backend's to serve.
  defp listed(cluster, kind) do
    case contained(fn -> cluster.list(kind) end) do
      {:ok, items} when is_list(items) ->
        {:ok, Enum.filter(items, &is_map/1)}

      {:error, reason} ->
        Logger.log(
          level(kind, reason),
          "The installation's #{kind} could not be listed: #{Ehos.Cluster.describe(reason)}"
        )

        :error
    end
  end

  # A cluster without metrics-server has no metrics API, which D-90 expects and the reading says:
  # that is not a warning on every reading. Any other failure, a refusal or a timeout, is.
  defp level(kind, :not_found) when kind in [:node_metrics, :pod_metrics], do: :debug

  defp level(kind, %K8s.Discovery.Error{}) when kind in [:node_metrics, :pod_metrics],
    do: :debug

  defp level(_kind, _reason), do: :warning

  defp contained(list) do
    list.()
  rescue
    exception -> {:error, exception}
  catch
    kind, reason -> {:error, {kind, reason}}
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
      ehos: ehos(),
      four_eyes: four_eyes(),
      nodes: nodes && nodes(nodes, node_metrics),
      quotas: if(quotas, do: :available, else: :unavailable),
      usage: if(node_metrics && pod_metrics, do: :available, else: :unavailable),
      environments: environments(quotas, pod_metrics)
    }
  end

  defp ok({:ok, items}), do: items
  defp ok(:error), do: nil

  defp nodes(nodes, metrics) do
    used = metrics && Map.new(metrics, &{name(&1), measure(&1["usage"])})

    nodes
    |> Enum.filter(&is_binary(name(&1)))
    |> Enum.map(fn node ->
      %{
        name: name(node),
        capacity: measure(dig(node, ["status", "capacity"])),
        allocatable: measure(dig(node, ["status", "allocatable"])),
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
        quota: quota && quota(dig(quota, ["spec", "hard"])),
        requested: quota && quota(dig(quota, ["status", "used"])),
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
    |> dig(["containers"])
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
    quota =
      for {key, {field, unit}} <- @quota, is_map_key(resources, key), into: %{} do
        {field, amount(Function.capture(Quantity, unit, 1), resources[key])}
      end

    # Kubernetes enforces both a shorthand and its long key, so the smaller binds.
    for {short, long} <- @quota_shorthands, is_map_key(resources, short), reduce: quota do
      quota ->
        {field, unit} = @quota[long]
        amount = amount(Function.capture(Quantity, unit, 1), resources[short])
        Map.update(quota, field, amount, &min(&1, amount))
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
         dig(object, ["metadata", "namespace"]) ==
           Ehos.Cluster.environment_namespace(environment),
       do: environment
  end

  defp name(object), do: dig(object, ["metadata", "name"])
  defp label(object, label), do: dig(object, ["metadata", "labels", label])

  # `get_in/2` that answers `nil` where a level is not an object, rather than raising: what the
  # API server and the metrics API send is read, not trusted.
  defp dig(value, []), do: value
  defp dig(%{} = object, [key | keys]), do: dig(Map.get(object, key), keys)
  defp dig(_value, _keys), do: nil
end
