defmodule Ehos.Operator.Environment do
  @moduledoc """
  Builds the Kubernetes manifests the operator makes for an `EhosEnvironment` named `name` (D-55).

  In the order it makes them:

    1. the namespace `ehos-env-<name>`, labelled as the operator's, as the environment's, with the
       uid of its `EhosEnvironment` (D-172) and with its type (D-174), with every Pod Security
       label set to `restricted`;
    2. the `RoleBinding` that gives the operator its rights there, through the `ClusterRole` the
       chart names for it, so it reads Secrets there and nowhere else;
    3. the rest, which it may only write once that binding has taken effect: a `LimitRange` and a
       `ResourceQuota` from the chart's settings, and the `NetworkPolicy` set: deny everything, then
       allow traffic inside the namespace, except to and from a utility service's pods, which the
       callers their service agreements name reach (D-175), DNS, and the ingress controller's TLS port, which is how a workload
       fetches EHOS's keys; and, when the installation has one, the pull credential for
       its private registry, copied from the file the chart mounts into the operator (D-55).

  Everything is labelled managed-by `ehos-operator` and with the environment's name, which is how
  the admission policies of the chart recognise it. The rules for a deployment's ports and for its
  data resources are `Ehos.Operator.Workload`'s and `Ehos.Operator.Binding`'s, not the
  environment's.
  """

  alias Ehos.ChannelBinding
  alias Ehos.Cluster.{Quantity, Quota}

  @pull_secret "ehos-pull"

  # D-116: the longest a person's database session may last, eight hours.
  @data_session_max_ttl 28_800

  @enforce_keys [
    :service_account,
    :namespace_role,
    :quota,
    :limits,
    :ingress_controller,
    :dns,
    :image,
    :owner_connection_limit,
    :runtime_connection_limit,
    :domain,
    :issuer,
    :ingress,
    :ehos_ca,
    :pull_credential,
    :tmp_size_limit
  ]
  defstruct @enforce_keys ++
              [
                telemetry: nil,
                events: nil,
                ephemeral: nil,
                sign_in_limits: nil,
                ceiling: nil,
                priority: nil,
                allowed_domains: [],
                data_session_max_ttl: @data_session_max_ttl,
                external_resources: %{},
                data_pull_secrets: []
              ]

  @typedoc """
  The installation's settings for every environment, from the chart:

    * `service_account` — the operator's own, `{namespace, name}`, which the `RoleBinding` names;
    * `namespace_role` — the `ClusterRole` that `RoleBinding` binds;
    * `quota` — the `ResourceQuota`'s `hard`;
    * `limits` — the `LimitRange`'s `limits`;
    * `ceiling` — the most an environment that is not ephemeral may be given, its own quota
      included (D-143): `environments.ceiling`, each key it leaves out at `quota`'s value;
    * `ephemeral` — an ephemeral environment's, unless its spec names its own, and the ceiling its
      spec is held to: `%{quota: …, limits: …, ceiling: …}` (D-98);
    * `ingress_controller` and `dns` — where they run: `%{"namespace" => …, "podLabels" => …,
      "ports" => [%{"port" => …, "protocol" => …}]}`;
    * `image` — EHOS's own image, by digest, which a binding's grants Job runs
      (`Ehos.Operator.Binding`);
    * `owner_connection_limit` and `runtime_connection_limit` — how many connections each role
      of a binding may hold at once (D-54);
    * `domain` — the installation's host name, under which each application's address is
      `<name>.<environment>.<domain>` (D-55);
    * `issuer` — EHOS's public address, the issuer of the credentials a workload accepts (D-56);
    * `ingress` — what every `Ingress` the operator makes carries: `%{"className" => …,
      "annotations" => …, "tls" => …}`, the class (`""` for the cluster's default), the
      annotations, and whether it asks for a certificate for its host (D-62);
    * `allowed_domains` — the company's domains a person may map an application's entry to,
      `environments.domains.allowed` (D-155): a mapping is a name under one of them, never
      `domain` or a name under it; empty from a chart before it;
    * `ehos_ca` — whether the installation's CA is its own, so a workload is given it as
      `EHOS_CA_FILE` from the `ehos-ca` ConfigMap (D-56, D-59);
    * `pull_credential` — the path of the mounted file holding the pull credential for the
      installation's private registry, in `.dockerconfigjson`'s form, or nil when there is none;
    * `telemetry` — where the log collector runs, as `ingress_controller`, with the `"endpoint"`
      a workload sends OpenTelemetry to, whether it takes `"traces"` (only when the
      installation sends them on), and the `"collectorPodLabels"` that every log collector's pod
      carries, EHOS's own one's too (D-246), or nil when the installation collects no logs (D-93);
    * `events` — where the server for events runs, as `ingress_controller`, which a bus proxy's
      rule admits it out to, or nil when the installation runs no events (D-206);
    * `sign_in_limits` — how long a sign-in to an application lasts, `%{absolute: …, idle: …}`
      in seconds, which every workload is given (D-113); always set by `settings/5`;
    * `priority` — the `PriorityClass` each workload's pods run as, by its environment's type,
      `%{production: …, ephemeral: …}`, or nil from a chart before it, which installs none (D-143);
    * `tmp_size_limit` — the most a pod the operator makes may write to a `/tmp`, a quantity such
      as `512Mi`: the `sizeLimit` of each scratch volume of a workload, its migration and seed
      have one of their own (#576), and of a grants Job (#586);
    * `data_session_max_ttl` — the longest a person's database session may last, in seconds:
      eight hours unless the chart's `dataAccess.maxSessionTtl` sets it lower (D-116, D-171), and
      eight hours from a chart before it. Nothing holds a session to it yet;
    * `external_resources` — the PostgreSQL databases outside the installation the chart lists,
      by name, each with where it is, the ranges it answers from, the Secret of its managing
      role, the administrator's role, nil when none is given (D-170), and whether the
      administrator marked it gone for good, false from a chart before it (D-192), and how its
      logins are bound to TLS, `:require` from a chart before it (D-240). A deployment's
      resource is one of them only when the chart says so, never from what the governance plane
      wrote. Empty from a chart before it;
    * `data_pull_secrets` — the Secrets in `ehos-data` a pod of EHOS's image there pulls with, as
      the keeper does: the chart's `imagePullSecrets`, whose copies there the installer makes
      (D-170). Empty from a chart before it.
  """
  @type t :: %__MODULE__{
          service_account: {String.t(), String.t()},
          namespace_role: String.t(),
          quota: map(),
          limits: [map()],
          ceiling: map(),
          ingress_controller: peer(),
          dns: peer(),
          image: String.t(),
          owner_connection_limit: pos_integer(),
          runtime_connection_limit: pos_integer(),
          domain: String.t(),
          issuer: String.t(),
          ingress: %{required(String.t()) => term()},
          allowed_domains: [String.t()],
          ehos_ca: boolean(),
          pull_credential: Path.t() | nil,
          telemetry: peer() | nil,
          events: peer() | nil,
          sign_in_limits: %{absolute: pos_integer(), idle: pos_integer()} | nil,
          priority: %{production: String.t(), ephemeral: String.t()} | nil,
          tmp_size_limit: String.t(),
          data_session_max_ttl: pos_integer(),
          external_resources: %{optional(String.t()) => external_resource()},
          data_pull_secrets: [String.t()]
        }

  @typedoc "A PostgreSQL database outside the installation, as the chart lists it (D-170)."
  @type external_resource :: %{
          version: pos_integer(),
          host: String.t(),
          port: 1..65_535,
          database: String.t(),
          address_ranges: [String.t()],
          managing_role_secret: String.t(),
          administrator_role: String.t() | nil,
          gone: boolean(),
          channel_binding: ChannelBinding.t()
        }

  @typedoc "Where some pods run, and the ports an environment's pods may reach them on."
  @type peer :: %{required(String.t()) => term()}

  @managed_by "app.kubernetes.io/managed-by"
  @operator "ehos-operator"
  @environment Ehos.Cluster.environment_label()
  @environment_uid "ehos.empowered.house/environment-uid"
  @environment_type "ehos.empowered.house/environment-type"
  @kind "ehos.empowered.house/kind"
  @service "service"

  @doc "The label every object the operator makes carries, with its value."
  @spec managed_by() :: {String.t(), String.t()}
  def managed_by, do: {@managed_by, @operator}

  @doc "The label that names the environment an object belongs to."
  @spec environment_label() :: String.t()
  def environment_label, do: @environment

  @doc "The label that names the uid of the `EhosEnvironment` a namespace was made for (D-172)."
  @spec environment_uid_label() :: String.t()
  def environment_uid_label, do: @environment_uid

  @doc """
  The label that names the type of the environment a namespace was made for, `ephemeral` or
  `production` (D-174).
  """
  @spec environment_type_label() :: String.t()
  def environment_type_label, do: @environment_type

  @doc """
  The label that marks a utility service's pods, `kind_label() => service_kind()` (D-175). An
  application's pods carry none. Admission lets only the operator, and the controllers that copy
  it to a workload's pods, set it in an environment.
  """
  @spec kind_label() :: String.t()
  def kind_label, do: @kind

  @doc "The value of `kind_label/0` on a utility service's pods."
  @spec service_kind() :: String.t()
  def service_kind, do: @service

  @doc "The namespace of the environment `name` (`Ehos.Cluster.environment_namespace/1`)."
  @spec namespace_name(String.t()) :: String.t()
  def namespace_name(name), do: Ehos.Cluster.environment_namespace(name)

  @doc """
  Whether `namespace`, a namespace as the API server returned it, is the one the operator made for
  the environment `name`: it carries both labels, with those values.
  """
  @spec ours?(map(), String.t()) :: boolean()
  def ours?(namespace, name) do
    labels = get_in(namespace, ["metadata", "labels"]) || %{}
    labels[@managed_by] == @operator and labels[@environment] == name
  end

  @doc """
  Whether `namespace` is the one the operator made for the `EhosEnvironment` named `name` with the
  uid `uid`: `ours?/2`, and its uid label, when it has one, is `uid` (D-172). A namespace that an
  earlier object of the same name left behind is not this one's. One made before the label has
  none, and its name decides.
  """
  @spec ours?(map(), String.t(), String.t()) :: boolean()
  def ours?(namespace, name, uid) do
    ours?(namespace, name) and
      get_in(namespace, ["metadata", "labels", @environment_uid]) in [nil, uid]
  end

  @doc """
  Whether the chart lists the resource `name` as a database outside the installation (D-170). Only
  the chart says so, never a deployment's spec.
  """
  @spec outside?(t(), String.t()) :: boolean()
  def outside?(%__MODULE__{external_resources: external}, name), do: Map.has_key?(external, name)

  @doc """
  Reads the settings from the chart's JSON (`EHOS_ENVIRONMENT_SETTINGS`), with the operator's own
  service account and the `ClusterRole` it binds in each namespace, EHOS's image, and the path of
  the mounted pull credential (`pull_credential:`, nil when the installation has none).

  Every key is required, and the error says which one is missing or of the wrong kind, since the
  operator cannot realise an environment without them.
  """
  @spec settings(String.t(), {String.t(), String.t()}, String.t(), String.t(), keyword()) ::
          {:ok, t()} | {:error, String.t()}
  def settings(json, service_account, namespace_role, image, opts \\ []) do
    with {:ok, map} <- decode(json),
         {:ok, quota} <- fetch(map, "quota", &is_map/1, "an object"),
         {:ok, limits} <- fetch(map, "limits", &is_list/1, "a list"),
         {:ok, ceiling} <- ceiling(map, quota, limits),
         {:ok, ingress_controller} <- peer(map, "ingressController"),
         {:ok, dns} <- peer(map, "dns"),
         {:ok, roles} <- fetch(map, "databaseRoles", &is_map/1, "an object"),
         {:ok, owner} <- limit(roles, "ownerConnectionLimit"),
         {:ok, runtime} <- limit(roles, "runtimeConnectionLimit"),
         {:ok, domain} <- fetch(map, "domain", &domain?/1, "a lowercase DNS name"),
         {:ok, issuer} <- fetch(map, "issuer", &issuer?/1, "an https or http URL"),
         {:ok, ingress} <- ingress(map),
         {:ok, allowed_domains} <- allowed_domains(map),
         {:ok, ehos_ca} <- fetch(map, "ehosCa", &is_boolean/1, "true or false"),
         {:ok, telemetry} <- telemetry(map),
         {:ok, events} <- events(map),
         {:ok, ephemeral} <- ephemeral(map),
         {:ok, sign_in_limits} <- sign_in_limits(map),
         {:ok, priority} <- priority_classes(map),
         {:ok, tmp_size_limit} <-
           fetch(map, "tmpSizeLimit", &size?/1, "a quantity of bytes, such as 512Mi"),
         {:ok, data_session_max_ttl} <- data_session_max_ttl(map),
         {:ok, external_resources} <- external_resources(map),
         {:ok, data_pull_secrets} <- data_pull_secrets(map) do
      {:ok,
       %__MODULE__{
         service_account: service_account,
         namespace_role: namespace_role,
         quota: quota,
         limits: limits,
         ceiling: ceiling,
         ingress_controller: ingress_controller,
         dns: dns,
         image: image,
         owner_connection_limit: owner,
         runtime_connection_limit: runtime,
         domain: domain,
         issuer: issuer,
         ingress: ingress,
         allowed_domains: allowed_domains,
         ehos_ca: ehos_ca,
         pull_credential: opts[:pull_credential],
         telemetry: telemetry,
         events: events,
         ephemeral: ephemeral,
         sign_in_limits: sign_in_limits,
         priority: priority,
         tmp_size_limit: tmp_size_limit,
         data_session_max_ttl: data_session_max_ttl,
         external_resources: external_resources,
         data_pull_secrets: data_pull_secrets
       }}
    end
  end

  # D-170: the names alone; the chart checks them as Secrets' names. Absent from a chart before it.
  defp data_pull_secrets(%{"dataPullSecrets" => names}) when is_list(names) do
    if Enum.all?(names, &text?/1),
      do: {:ok, names},
      else: {:error, "the environment settings' dataPullSecrets is not a list of names"}
  end

  defp data_pull_secrets(%{"dataPullSecrets" => _other}),
    do: {:error, "the environment settings' dataPullSecrets is not a list of names"}

  defp data_pull_secrets(_map), do: {:ok, []}

  # D-170: the chart checks each entry's forms; the operator takes its kinds, and a name once.
  # Absent from a chart before it, which lists none.
  defp external_resources(%{"externalResources" => list}) when is_list(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn item, {:ok, resources} ->
      case external_resource(item) do
        {:ok, name, _resource} when is_map_key(resources, name) ->
          {:halt, {:error, "the environment settings' externalResources lists #{name} twice"}}

        {:ok, name, resource} ->
          {:cont, {:ok, Map.put(resources, name, resource)}}

        :error ->
          {:halt,
           {:error,
            "the environment settings' externalResources has an entry that lacks a name, a " <>
              "version, a host, a port, a database, addressRanges, a managingRoleSecret or an " <>
              "administratorRole, or has one of the wrong kind, gone and channelBinding " <>
              "included"}}
      end
    end)
  end

  defp external_resources(%{"externalResources" => _other}),
    do: {:error, "the environment settings' externalResources is not a list"}

  defp external_resources(_map), do: {:ok, %{}}

  defp external_resource(item) when is_map(item) do
    if Enum.all?(external_checks(), fn {key, check?} -> check?.(Map.get(item, key)) end),
      do:
        {:ok, item["name"],
         %{
           version: item["version"],
           host: item["host"],
           port: item["port"],
           database: item["database"],
           address_ranges: item["addressRanges"],
           managing_role_secret: item["managingRoleSecret"],
           administrator_role:
             if(item["administratorRole"] == "", do: nil, else: item["administratorRole"]),
           gone: item["gone"] == true,
           channel_binding: channel_binding(item["channelBinding"])
         }},
      else: :error
  end

  defp external_resource(_item), do: :error

  # Each key of an entry, and what its value must be.
  defp external_checks do
    [
      {"name", &text?/1},
      {"version", &positive?/1},
      {"host", &text?/1},
      {"port", &(is_integer(&1) and &1 in 1..65_535)},
      {"database", &text?/1},
      {"addressRanges",
       &(is_list(&1) and &1 != [] and Enum.all?(&1, fn range -> text?(range) end))},
      {"managingRoleSecret", &text?/1},
      {"administratorRole", &is_binary/1},
      # D-192: absent from a chart before it.
      {"gone", &(is_nil(&1) or is_boolean(&1))},
      # D-240: absent from a chart before it, which requires binding.
      {"channelBinding", &(ChannelBinding.parse(&1) != :error)}
    ]
  end

  defp channel_binding(value) do
    {:ok, binding} = ChannelBinding.parse(value)
    binding
  end

  defp text?(value), do: is_binary(value) and value != ""

  # D-113: whole seconds, idle at most absolute. The chart and the governance plane hold them to the
  # rest (a minute to 366 days); the operator only passes them on to the workloads.
  defp sign_in_limits(map) do
    with {:ok, given} <- fetch(map, "signIn", &is_map/1, "an object"),
         :ok <- field(given, "signIn", "absolute", &positive?/1, "a positive integer"),
         :ok <- field(given, "signIn", "idle", &positive?/1, "a positive integer") do
      %{"absolute" => absolute, "idle" => idle} = given

      if idle <= absolute,
        do: {:ok, %{absolute: absolute, idle: idle}},
        else:
          {:error,
           "the environment settings' signIn.idle (#{idle}) is longer than its absolute (#{absolute})"}
    end
  end

  defp positive?(value), do: is_integer(value) and value > 0

  # D-116: at most eight hours, and eight hours from a chart before it, which says nothing.
  defp data_session_max_ttl(%{"dataSessionMaxTtl" => ttl})
       when is_integer(ttl) and ttl > 0 and ttl <= @data_session_max_ttl,
       do: {:ok, ttl}

  defp data_session_max_ttl(%{"dataSessionMaxTtl" => _ttl}),
    do:
      {:error,
       "the environment settings' dataSessionMaxTtl is not a number of seconds from 1 to 28800"}

  defp data_session_max_ttl(_map), do: {:ok, @data_session_max_ttl}

  # #586: written as the chart writes it, a quantity of at least a byte, so a pod's volume never
  # asks for nothing or fails the API server's check. In thousandths, as the chart compares it.
  defp size?(value) do
    case is_binary(value) && Quantity.millicores(value) do
      {:ok, thousandths} -> thousandths >= 1000
      _not_one -> false
    end
  end

  # D-143 (#1039): absent from a chart before it, which installs no class, so its workloads name none.
  defp priority_classes(map) do
    case Map.fetch(map, "priorityClasses") do
      :error ->
        {:ok, nil}

      {:ok, %{"production" => production, "ephemeral" => ephemeral}}
      when is_binary(production) and production != "" and is_binary(ephemeral) and
             ephemeral != "" ->
        {:ok, %{production: production, ephemeral: ephemeral}}

      {:ok, _other} ->
        {:error,
         "the environment settings' priorityClasses is not an object of production and " <>
           "ephemeral, each a class's name"}
    end
  end

  # D-143: absent from a chart before it, which is the quota's own; held as the chart and the
  # governance plane hold it: each key it leaves out at the quota's value, so every key the quota
  # bounds is bounded, and the quota within it (#1013's review).
  defp ceiling(map, quota, limits) do
    quota = Quota.normalized(quota)

    with {:ok, given} <- given_ceiling(map),
         ceiling = Quota.filled(given, quota),
         :ok <- setting(Quota.check(ceiling, ceiling), "ceiling"),
         :ok <- setting(Quota.check(quota, ceiling), "quota"),
         # An environment's own quota is filled with the keys only the ceiling names, so the
         # limits give a default for those too, as the chart and the governance plane hold them.
         :ok <- setting(Quota.check_limits(Quota.normalized_limits(limits), ceiling), "limits") do
      {:ok, ceiling}
    end
  end

  defp setting(:ok, _field), do: :ok
  defp setting({:error, why}, field), do: {:error, "the environment settings' #{field}: #{why}"}

  defp given_ceiling(map) do
    case Map.get(map, "ceiling", %{}) do
      ceiling when is_map(ceiling) -> {:ok, Quota.normalized(ceiling)}
      _other -> {:error, "the environment settings' ceiling: is not an object"}
    end
  end

  # D-98: held to the ceiling as the chart and the governance plane hold them.
  defp ephemeral(map) do
    with {:ok, given} <- fetch(map, "ephemeral", &is_map/1, "an object"),
         {:ok, ceiling} <- fetch(given, "ceiling", &is_map/1, "an object"),
         {:ok, quota} <- fetch(given, "quota", &is_map/1, "an object"),
         {:ok, limits} <- fetch(given, "limits", &is_list/1, "a list") do
      ephemeral_settings(ceiling, quota, limits)
    end
  end

  defp ephemeral_settings(ceiling, quota, limits) do
    case Quota.settings(ceiling, quota, limits) do
      {:ok, ephemeral} -> {:ok, ephemeral}
      {:error, why} -> {:error, "ephemeral.#{why}"}
    end
  end

  @doc """
  The quota and limits an environment's namespace gets, from its `EhosEnvironment`'s spec, and a
  sentence for each value held to the ceiling (D-143):

    * an ephemeral one's own, filled with the chart's ephemeral ceiling, or the chart's ephemeral
      ones when it names none (D-98);
    * any other's own quota merged key by key over the chart's `environments.quota`, and its own
      limits over `environments.limits` for each resource they name, or the chart's alone.

  Built with `Ehos.Cluster.Quota.own/5`, as the governance plane counts it. Each key the ceiling
  bounds is applied at the lower of the spec and the ceiling, and the limits are held to that quota
  (`Ehos.Cluster.Quota.applied/3`), `held` saying what was, and `dropped` the CPU limits left out
  (D-143): the operator cannot
  tell a ceiling lowered under a spec from a spec written too high, and treats both alike, which
  amends D-98's refusal. A value that is not a quantity is still refused, as `QuotaRefused`.
  """
  @spec resources(map(), t()) ::
          {:ok, map(), [map()], %{held: [String.t()], dropped: [String.t()]}}
          | {:error, String.t(), String.t()}
  def resources(%{"type" => "production"} = spec, %__MODULE__{} = settings) do
    ceiling = settings.ceiling

    spec["quota"]
    |> Quota.own(spec["limits"], settings.quota, settings.limits, ceiling)
    |> held(ceiling)
  end

  # A key the ceiling no longer names only narrows the namespace, and is kept. A key the spec leaves
  # out gets the ceiling's value, so no EhosEnvironment drops a bound the chart sets, and a key the
  # chart adds to the ceiling later reaches environments made before it. A resource the spec's
  # limits name nowhere gets the chart's ephemeral limits for it, for the same reason:
  # ephemeral-storage (#586) reaches the limits of environments made before it, which the quota
  # filled with it would refuse otherwise.
  def resources(%{"quota" => quota} = spec, %__MODULE__{ephemeral: ephemeral})
      when not is_nil(quota) do
    quota
    |> Quota.own(spec["limits"], %{}, ephemeral.limits, ephemeral.ceiling)
    |> held(ephemeral.ceiling)
  end

  def resources(%{"limits" => _limits}, %__MODULE__{}),
    do: {:error, "QuotaRefused", "The environment's limits name no quota to hold them to."}

  def resources(_ephemeral_spec, %__MODULE__{ephemeral: ephemeral}),
    do: {:ok, ephemeral.quota, ephemeral.limits, %{held: [], dropped: []}}

  defp held({quota, _limits}, _ceiling) when not is_map(quota),
    do: refused("is not an object of quantities")

  defp held({quota, limits}, ceiling) do
    {quota, limits, held, dropped} = Quota.applied(quota, limits, ceiling)

    with :ok <- Quota.check(Map.take(quota, Map.keys(ceiling)), ceiling),
         :ok <- Quota.check_limits(limits, quota) do
      {:ok, quota, limits, %{held: held, dropped: dropped}}
    else
      {:error, why} -> refused(why)
    end
  end

  defp refused(why),
    do: {:error, "QuotaRefused", "The environment's quota or limits: #{why}."}

  # D-93: absent or null when the installation collects no logs, a chart from before Stage 15's
  # step 3 among them.
  defp telemetry(map) do
    case Map.get(map, "telemetry") do
      nil ->
        {:ok, nil}

      _collector ->
        telemetry_peer(map)
    end
  end

  # D-206: absent or null when the installation runs no events, a chart before Stage 17 among them.
  defp events(map) do
    case Map.get(map, "events") do
      nil -> {:ok, nil}
      _server -> peer(map, "events")
    end
  end

  defp telemetry_peer(map) do
    with {:ok, peer} <- peer(map, "telemetry"),
         :ok <- field(peer, "telemetry", "endpoint", &issuer?/1, "an http or https URL"),
         :ok <- field(peer, "telemetry", "traces", &is_boolean/1, "true or false"),
         :ok <- field(peer, "telemetry", "collectorPodLabels", &is_map/1, "an object"),
         do: {:ok, peer}
  end

  # D-155 (#1250): absent from a chart before it, which allows none. The chart checked the form of
  # each, and that none is the console's host or under it.
  defp allowed_domains(map) do
    case Map.fetch(map, "domains") do
      :error ->
        {:ok, []}

      {:ok, %{"allowed" => allowed}} when is_list(allowed) ->
        if Enum.all?(allowed, &domain?/1),
          do: {:ok, allowed},
          else: {:error, "the environment settings' domains.allowed is not a list of DNS names"}

      {:ok, _other} ->
        {:error, "the environment settings' domains is not an object with a list allowed"}
    end
  end

  defp domain?(domain) do
    is_binary(domain) and
      domain =~ ~r/\A[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\z/
  end

  defp issuer?(issuer) do
    case is_binary(issuer) && URI.new(issuer) do
      {:ok, %URI{scheme: scheme, host: host}} when scheme in ["https", "http"] ->
        is_binary(host) and host != ""

      _not_a_url ->
        false
    end
  end

  defp ingress(map) do
    with {:ok, ingress} <- fetch(map, "ingress", &is_map/1, "an object"),
         :ok <- field(ingress, "ingress", "className", &is_binary/1, "a string"),
         :ok <- field(ingress, "ingress", "annotations", &string_map?/1, "a map of strings"),
         :ok <- field(ingress, "ingress", "tls", &is_boolean/1, "true or false"),
         do: {:ok, Map.take(ingress, ["className", "annotations", "tls"])}
  end

  defp string_map?(map),
    do: is_map(map) and Enum.all?(map, fn {key, value} -> is_binary(key) and is_binary(value) end)

  defp limit(roles, key) do
    case Map.get(roles, key) do
      limit when is_integer(limit) and limit > 0 ->
        {:ok, limit}

      _missing ->
        {:error, "the environment settings' databaseRoles.#{key} is not a positive integer"}
    end
  end

  @doc """
  Reads the settings from the operator pod's environment, as the chart sets it:
  `EHOS_ENVIRONMENT_SETTINGS`, `EHOS_OPERATOR_SERVICE_ACCOUNT` (the pod's own service account),
  `EHOS_NAMESPACE_ROLE`, `BONNY_POD_NAMESPACE`, the namespace that service account lives in,
  `EHOS_IMAGE`, the pod's own image, and `EHOS_PULL_CREDENTIAL_FILE`, when the installation has a
  pull credential, the path it is mounted at.
  `env` is `System.get_env/0`'s map.
  """
  @spec from_env(%{String.t() => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    required = ~w(EHOS_ENVIRONMENT_SETTINGS EHOS_OPERATOR_SERVICE_ACCOUNT EHOS_NAMESPACE_ROLE
                  BONNY_POD_NAMESPACE EHOS_IMAGE)

    case Enum.reject(required, &(Map.get(env, &1, "") != "")) do
      [] ->
        settings(
          env["EHOS_ENVIRONMENT_SETTINGS"],
          {env["BONNY_POD_NAMESPACE"], env["EHOS_OPERATOR_SERVICE_ACCOUNT"]},
          env["EHOS_NAMESPACE_ROLE"],
          env["EHOS_IMAGE"],
          pull_credential:
            if(env["EHOS_PULL_CREDENTIAL_FILE"] in [nil, ""],
              do: nil,
              else: env["EHOS_PULL_CREDENTIAL_FILE"]
            )
        )

      missing ->
        {:error, "the operator's environment lacks #{Enum.join(missing, ", ")}"}
    end
  end

  defp decode(json) do
    case Jason.decode(json) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _not_an_object -> {:error, "the environment settings are not a JSON object"}
    end
  end

  defp fetch(map, key, valid?, kind) do
    case Map.fetch(map, key) do
      {:ok, value} ->
        if valid?.(value),
          do: {:ok, value},
          else: {:error, "the environment settings' #{key} is not #{kind}"}

      :error ->
        {:error, "the environment settings have no #{key}"}
    end
  end

  defp peer(map, key) do
    with {:ok, peer} <- fetch(map, key, &is_map/1, "an object"),
         :ok <- field(peer, key, "namespace", &is_binary/1, "a string"),
         :ok <- field(peer, key, "podLabels", &is_map/1, "an object"),
         :ok <- field(peer, key, "ports", &is_list/1, "a list"),
         do: {:ok, peer}
  end

  defp field(peer, key, field, valid?, kind) do
    if valid?.(Map.get(peer, field)),
      do: :ok,
      else: {:error, "the environment settings' #{key}.#{field} is missing or not #{kind}"}
  end

  @doc """
  The namespace of the environment `name`, made for its `EhosEnvironment` of the uid `uid` and of
  the type `type`, created first and never changed afterwards (D-55). Its uid label ties it to that
  one object (D-172), and its type label says whether the operator may delete it once that object
  is gone (D-174). An environment's type does not change.
  """
  @spec namespace(String.t(), String.t(), String.t()) :: map()
  def namespace(name, uid, type) when type in ["ephemeral", "production"] do
    %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => namespace_name(name),
        "labels" =>
          Map.merge(labels(name), %{
            @environment_uid => uid,
            @environment_type => type,
            "pod-security.kubernetes.io/enforce" => "restricted",
            "pod-security.kubernetes.io/audit" => "restricted",
            "pod-security.kubernetes.io/warn" => "restricted"
          })
      }
    }
  end

  @doc "The `RoleBinding` that gives the operator its rights in the namespace, made second."
  @spec role_binding(String.t(), t()) :: map()
  def role_binding(name, %__MODULE__{} = settings) do
    {sa_namespace, sa_name} = settings.service_account

    %{
      "apiVersion" => "rbac.authorization.k8s.io/v1",
      "kind" => "RoleBinding",
      "metadata" => metadata("ehos-operator", name),
      "roleRef" => %{
        "apiGroup" => "rbac.authorization.k8s.io",
        "kind" => "ClusterRole",
        "name" => settings.namespace_role
      },
      "subjects" => [
        %{"kind" => "ServiceAccount", "name" => sa_name, "namespace" => sa_namespace}
      ]
    }
  end

  @doc """
  Everything else, applied once the `RoleBinding` has taken effect, with the quota and limits
  `resources/2` gave.
  """
  @spec contents(String.t(), t(), map(), [map()]) :: [map()]
  def contents(name, %__MODULE__{} = settings, quota, limits) do
    [
      # #586: the limits first, so no pod is made between a quota that bounds a new resource and the
      # default for it, which the quota would refuse it for.
      %{
        "apiVersion" => "v1",
        "kind" => "LimitRange",
        "metadata" => metadata("ehos-environment", name),
        "spec" => %{"limits" => limits}
      },
      %{
        "apiVersion" => "v1",
        "kind" => "ResourceQuota",
        "metadata" => metadata("ehos-environment", name),
        "spec" => %{"hard" => quota}
      },
      network_policy(name, "ehos-default-deny", %{
        "policyTypes" => ["Ingress", "Egress"]
      }),
      # D-175: every pod but a utility service's reaches, and admits, the others; a utility
      # service's pods open no connection to them, and admit only the applications whose service
      # agreement holds (`Ehos.Operator.Workload.callers_policy/1`).
      network_policy(
        name,
        "ehos-allow-same-namespace",
        %{
          "policyTypes" => ["Ingress", "Egress"],
          "ingress" => [%{"from" => [%{"podSelector" => %{}}]}],
          "egress" => [%{"to" => [%{"podSelector" => %{}}]}]
        },
        not_services()
      ),
      network_policy(name, "ehos-allow-dns", %{
        "policyTypes" => ["Egress"],
        "egress" => [egress_to(settings.dns)]
      }),
      # D-55: kube-router evaluates after the Service's translation, so the rule names the
      # controller's pods and their own TLS port, not the Service's 443.
      network_policy(name, "ehos-allow-ingress-controller", %{
        "policyTypes" => ["Egress"],
        "egress" => [egress_to(settings.ingress_controller)]
      })
    ] ++ telemetry_policy(name, settings)
  end

  @doc """
  The rules an earlier release wrote in every environment and this one does not, which the
  operator deletes where it finds them: `ehos-admit-same-namespace-to-services`, which admitted
  every pod of an environment to its utility services' pods before service agreements did (D-175).
  """
  @spec retired_policies() :: [String.t()]
  def retired_policies, do: ["ehos-admit-same-namespace-to-services"]

  # D-93: a workload sends its traces and logs to the collector, which its Service keeps on the
  # workload's own node, and to nothing else in ehos-system. An installation that stops collecting
  # keeps the rule until the namespace goes, admitting pods that no longer run.
  defp telemetry_policy(_name, %__MODULE__{telemetry: nil}), do: []

  defp telemetry_policy(name, %__MODULE__{telemetry: collector}) do
    [
      network_policy(name, "ehos-allow-telemetry", %{
        "policyTypes" => ["Egress"],
        "egress" => [egress_to(collector)]
      })
    ]
  end

  @doc """
  The scratch volume every pod the operator makes in an environment mounts at `/tmp`, its root
  filesystem being read-only: on the node's disk, at most the installation's `tmp_size_limit`
  (#586). A pod that writes more is evicted, alone; what else it writes, its logs among them, is
  held by its containers' `ephemeral-storage` limits, which the environment's `LimitRange` gives
  them. A workload's and a grants Job's take it from here, named `name`.
  """
  @spec tmp_volume(t(), String.t()) :: map()
  def tmp_volume(%{tmp_size_limit: size}, name \\ "tmp"),
    do: %{"name" => name, "emptyDir" => %{"sizeLimit" => size}}

  @doc """
  What a pod spec in an environment of `type`, `:production` or `:ephemeral`, adds to run as its
  `PriorityClass` (D-143): `priorityClassName` naming the chart's class for that type, so the
  scheduler places a production environment's pods before an ephemeral one's, and EHOS's own
  before both; nothing when the chart installs no class or the type is not known. Every pod the
  operator makes there, a workload's, its egress proxy's or a grants Job's, takes it from here.
  """
  @spec priority(t(), :production | :ephemeral | nil) :: map()
  def priority(%{priority: %{} = classes}, type) when type in [:production, :ephemeral],
    do: %{"priorityClassName" => Map.fetch!(classes, type)}

  def priority(_settings, _type), do: %{}

  @doc "The name of the pull credential's copy in each environment's namespace."
  @spec pull_secret_name() :: String.t()
  def pull_secret_name, do: @pull_secret

  @doc """
  What a pod spec in an environment's namespace adds to pull from the installation's private
  registry: `imagePullSecrets` naming the pull credential's copy when the installation has one
  (D-55), nothing otherwise. Every pod the operator makes there, a workload's or a grants Job's,
  takes it from here.
  """
  @spec image_pull_secrets(t()) :: map()
  def image_pull_secrets(%{pull_credential: nil}), do: %{}

  def image_pull_secrets(%{pull_credential: _path}),
    do: %{"imagePullSecrets" => [%{"name" => @pull_secret}]}

  @doc """
  The pull credential's copy in the environment's namespace, from the `.dockerconfigjson`
  document the installation mounts into the operator, which a workload's pod and a grants Job's
  name in `imagePullSecrets` (D-55): it pulls EHOS's image as well as the applications'. The operator reads it from its file, since it may read no Secret in
  `ehos-system`.
  """
  @spec pull_secret(String.t(), binary()) :: map()
  def pull_secret(name, dockerconfigjson) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/dockerconfigjson",
      "metadata" => metadata(@pull_secret, name),
      "data" => %{".dockerconfigjson" => Base.encode64(dockerconfigjson)}
    }
  end

  # Every pod in the namespace, unless `pods` selects some of them.
  defp network_policy(name, policy, spec, pods \\ %{}) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(policy, name),
      "spec" => Map.put(spec, "podSelector", pods)
    }
  end

  # A pod with no kind label is an application's, or another pod the operator makes there, such as
  # a grants Job's: the rule they had before a utility service was deployed.
  defp not_services,
    do: %{
      "matchExpressions" => [%{"key" => @kind, "operator" => "NotIn", "values" => [@service]}]
    }

  defp egress_to(%{"namespace" => namespace, "podLabels" => labels, "ports" => ports}) do
    %{
      "to" => [
        %{
          "namespaceSelector" => %{
            "matchLabels" => %{"kubernetes.io/metadata.name" => namespace}
          },
          "podSelector" => %{"matchLabels" => labels}
        }
      ],
      "ports" => ports
    }
  end

  defp metadata(object, name) do
    %{"name" => object, "namespace" => namespace_name(name), "labels" => labels(name)}
  end

  defp labels(name), do: %{@managed_by => @operator, @environment => name}
end
