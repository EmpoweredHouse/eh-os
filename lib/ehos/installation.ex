defmodule Ehos.Installation do
  @moduledoc """
  Reads where the installation runs and what it uses (D-87, D-90): what the installer said it is,
  each node's capacity and current use, and each environment's quota, what is requested against
  it, and what it and each of its applications use now.

  `read/1` is the one function the console's Installation page and `GET /api/v1/installation` call,
  so both show the same numbers (P-4). It needs, at any scope, one of the platform capabilities
  that the Environments and Resources pages accept; a refusal is recorded as `installation.read`.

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
      Ehos.Console,
      Ehos.Credentials,
      Ehos.DNS,
      Ehos.Environments,
      Ehos.Images,
      Ehos.Repo,
      Ehos.Version
    ],
    exports: [Domain, Domain.Check, Domain.Checker, Settings]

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

  @who_takes_the_password "If a person on the path to the database holds a certificate that " <>
                            "EHOS trusts for it, that person can take the password. "
  @raise_channel_binding "Set governance.database.channelBinding to require in the chart if " <>
                           "the database offers TLS and channel binding."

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

  @typedoc "What the installer said the installation is, and the console's address."
  @type description :: Ehos.Console.description()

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
          database_channel_binding: channel_binding(),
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

  @typedoc "How the governance plane's login to its own database is bound to TLS (D-240)."
  @type channel_binding :: :require | :prefer | :disable

  @doc """
  The channel binding the governance plane signs in to its own database with (D-240): `:require`
  unless the chart's `governance.database.channelBinding` lowered it. Part of the reading, and
  shown before it is read.
  """
  @spec database_channel_binding() :: channel_binding()
  def database_channel_binding, do: Settings.current().database_channel_binding()

  @doc """
  What the governance plane's channel binding leaves open, and what to set, when the chart
  lowered it: the console's installation page shows it, and the server logs it as it starts.
  `nil` at `:require`.
  """
  @spec database_channel_binding_risk() :: String.t() | nil
  def database_channel_binding_risk, do: channel_binding_risk(database_channel_binding())

  defp channel_binding_risk(:require), do: nil

  defp channel_binding_risk(:prefer),
    do:
      "EHOS signs in to its own database with channel binding at prefer, not require. " <>
        @who_takes_the_password <>
        "With some certificates, that person can also pass the sign-in on. " <>
        @raise_channel_binding

  defp channel_binding_risk(:disable),
    do:
      "EHOS signs in to its own database without channel binding. If TLS is off, any person " <>
        "on the path to the database can take the password and pass the sign-in on. With " <>
        "TLS, a person there who holds a certificate that EHOS trusts for it can do the same. " <>
        @raise_channel_binding

  @doc """
  Logs, as the governance plane's server starts, what its channel binding leaves open when the
  chart lowered it (D-240).
  """
  @spec log_database_channel_binding() :: :ok
  def log_database_channel_binding do
    if risk = database_channel_binding_risk(), do: Logger.warning(risk)
    :ok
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
  defdelegate four_eyes, to: FourEyes

  @doc """
  The registry prefixes an environment runs images from (`environments.allowedImagePrefixes`,
  D-237), or `nil` when the governance plane was started without them, and checks none.
  """
  @spec allowed_image_prefixes() :: [String.t(), ...] | nil
  def allowed_image_prefixes, do: Settings.current().allowed_image_prefixes()

  @doc """
  Whether an environment of this installation runs `image`, as the image policy
  `ehos-environment-images` decides (`Ehos.Images`): `:ok`, or `:image_not_allowed` with the
  prefixes it allows as the details a refusal records (D-237). Every image is `:ok` when
  `allowed_image_prefixes/0` is `nil`: the admission policy still bounds what runs.
  """
  @spec image_allowed(String.t()) ::
          :ok | {:error, :image_not_allowed, [details: %{String.t() => [String.t()]}]}
  def image_allowed(image) when is_binary(image),
    do: image_allowed(image, allowed_image_prefixes())

  defp image_allowed(_image, nil), do: :ok

  defp image_allowed(image, prefixes) do
    if Ehos.Images.allowed?(image, prefixes),
      do: :ok,
      else: {:error, :image_not_allowed, details: %{"allowed_prefixes" => prefixes}}
  end

  @doc """
  What a refusal as `:image_not_allowed` says (`image_allowed/1`): the prefixes this installation
  runs images from, and how an operator adds one.
  """
  @spec image_refusal() :: String.t()
  def image_refusal, do: image_refusal(allowed_image_prefixes())

  defp image_refusal([_ | _] = prefixes), do: Ehos.Images.refusal(prefixes)

  # Started without them, it refuses no image; a refusal said after a restart without them.
  defp image_refusal(nil),
    do:
      "This installation does not run images under the prefix of the image. Ask an operator " <>
        "to add its prefix with `ehosctl upgrade --allowed-image-prefix <prefix>`."

  @doc """
  Logs, as the governance plane's server starts, that it checks no image's prefix when it was
  started without `EHOS_IMAGES_ALLOWED` (D-237): its deployments are still bounded by the image
  policy, which refuses their pods instead.
  """
  @spec log_unchecked_images() :: :ok
  def log_unchecked_images do
    if is_nil(allowed_image_prefixes()),
      do:
        Logger.warning(
          "EHOS_IMAGES_ALLOWED is not set: EHOS checks no image against the prefixes an " <>
            "environment runs images from, and the image policy refuses the pods of one outside them"
        )

    :ok
  end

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
  defdelegate record_four_eyes, to: FourEyes

  @doc """
  `record_four_eyes/0`, logged, tried `attempts` times `interval` ms apart while the database does
  not answer, as a server that serves runs it as it starts (`Ehos.Application`): it runs beside
  the endpoint, and nobody waits for it. Given up, it says so, and the next start records it.
  """
  @spec record_four_eyes_at_start(pos_integer(), non_neg_integer()) :: :ok | :gave_up
  defdelegate record_four_eyes_at_start(attempts \\ 20, interval \\ 3_000), to: FourEyes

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

  @doc "What the installer said the installation is, with the console's address (`Ehos.Console`)."
  @spec description() :: description()
  defdelegate description, to: Ehos.Console

  @doc "The name a person knows the installation by: `Ehos.Console.display_name/0`."
  @spec display_name() :: String.t()
  defdelegate display_name, to: Ehos.Console

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `domain_records:` from `EHOS_DOMAIN_RECORDS`
  (`Ehos.Installation.Domain.values_from_env/1`); `allowed_domains:` from `EHOS_DOMAINS_ALLOWED`,
  a JSON list of the domains a person may map (D-155), empty when it is unset;
  `allowed_image_prefixes:` from `EHOS_IMAGES_ALLOWED`, a JSON list of the registry prefixes an
  environment runs images from (D-237), each as the chart checks it, `nil` when it is unset; and
  `four_eyes:` from `EHOS_PROMOTION_FOUR_EYES`, `"true"` or `"false"`, and off when it is unset
  (D-128). Raises `ArgumentError` on values that are not the records', domains that are not
  lowercase A-labels of at least two labels, prefixes that are not registry prefixes, or four eyes
  that are neither, so a mistyped value is never taken for another. What the installer said the
  installation is, `EHOS_INSTALLATION`, is
  `Ehos.Console.from_env!/1`'s.

      iex> Ehos.Installation.from_env!(%{})
      [domain_records: :off, allowed_domains: [], allowed_image_prefixes: nil, four_eyes: false]
      iex> Ehos.Installation.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "true"})[:four_eyes]
      true
      iex> Ehos.Installation.from_env!(%{"EHOS_DOMAINS_ALLOWED" => ~s(["client.example"])})[:allowed_domains]
      ["client.example"]
      iex> Ehos.Installation.from_env!(%{"EHOS_IMAGES_ALLOWED" => ~s(["ghcr.io/empoweredhouse/"])})[:allowed_image_prefixes]
      ["ghcr.io/empoweredhouse/"]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [
          domain_records: Domain.said(),
          allowed_domains: [String.t()],
          allowed_image_prefixes: [String.t(), ...] | nil,
          four_eyes: boolean()
        ]
  def from_env!(env) do
    [
      domain_records: domain_records!(env),
      allowed_domains: allowed_domains!(env["EHOS_DOMAINS_ALLOWED"]),
      allowed_image_prefixes: allowed_image_prefixes!(env["EHOS_IMAGES_ALLOWED"]),
      four_eyes: FourEyes.from_env!(env)
    ]
  end

  defp domain_records!(env) do
    case Domain.values_from_env(env["EHOS_DOMAIN_RECORDS"]) do
      {:ok, said} -> said
      {:error, message} -> raise ArgumentError, "EHOS_DOMAIN_RECORDS: #{message}"
    end
  end

  # The chart's own check (`ehos.allowedDomains`): lowercase A-labels, at least two labels, at
  # most 200 characters, the last label starting with a letter.
  @allowed_domain ~r/\A([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z]([-a-z0-9]{0,61}[a-z0-9])?\z/

  defp allowed_domains!(nil), do: []

  defp allowed_domains!(json) do
    case Jason.decode(json) do
      {:ok, domains} when is_list(domains) ->
        if Enum.all?(domains, &domain_name?/1),
          do: Enum.uniq(domains),
          else: raise(ArgumentError, "EHOS_DOMAINS_ALLOWED: a domain is not a lowercase A-label")

      _other ->
        raise ArgumentError, "EHOS_DOMAINS_ALLOWED: not a JSON list of domains"
    end
  end

  # The chart's own check (`ehos.allowedImagePrefixes`): a registry, with an optional port and
  # path, ending in a slash.
  @image_prefix ~r/\A[a-z0-9]([a-z0-9._-]*[a-z0-9])?(:[0-9]+)?(\/[a-z0-9._-]+)*\/\z/

  defp allowed_image_prefixes!(nil), do: nil

  defp allowed_image_prefixes!(json) do
    case Jason.decode(json) do
      {:ok, [_ | _] = prefixes} ->
        image_prefixes!(prefixes)

      _other ->
        raise ArgumentError, "EHOS_IMAGES_ALLOWED: not a JSON list of registry prefixes"
    end
  end

  defp image_prefixes!(prefixes) do
    if Enum.all?(prefixes, &(is_binary(&1) and Regex.match?(@image_prefix, &1))),
      do: Enum.uniq(prefixes),
      else: raise(ArgumentError, "EHOS_IMAGES_ALLOWED: a prefix is not a registry prefix")
  end

  @doc """
  Whether `name` is a DNS name as the chart's `environments.domains.allowed` and a mapped domain
  take one (D-155): lowercase A-labels, at least two, at most 200 characters, the last label
  starting with a letter, so never an address.

      iex> Ehos.Installation.domain_name?("ledger.client.example")
      true
      iex> Ehos.Installation.domain_name?("Client.example")
      false
  """
  @spec domain_name?(term()) :: boolean()
  def domain_name?(name),
    do: is_binary(name) and byte_size(name) <= 200 and Regex.match?(@allowed_domain, name)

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
      database_channel_binding: database_channel_binding(),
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
