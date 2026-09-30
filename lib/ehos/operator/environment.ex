defmodule Ehos.Operator.Environment do
  @moduledoc """
  What the operator makes for an `EhosEnvironment` named `name` (D-55), as Kubernetes manifests.

  In the order it makes them:

    1. the namespace `ehos-env-<name>`, labelled as the operator's and as the environment's, with
       every Pod Security label set to `restricted`;
    2. the `RoleBinding` that gives the operator its rights there, through the `ClusterRole` the
       chart names for it, so it reads Secrets there and nowhere else;
    3. the rest, which it may only write once that binding has taken effect: a `ResourceQuota` and
       a `LimitRange` from the chart's settings, and the `NetworkPolicy` set: deny everything, then
       allow traffic inside the namespace, DNS, and the ingress controller's TLS port, which is how
       a workload fetches EHOS's keys.

  Everything is labelled managed-by `ehos-operator` and with the environment's name, which is how
  the admission policies of the chart recognise it. The rules for a deployment's ports (step 6) and
  for its data resources (step 5) are the deployment's and the binding's, not the environment's.
  """

  @enforce_keys [
    :service_account,
    :namespace_role,
    :quota,
    :limits,
    :ingress_controller,
    :dns,
    :image,
    :owner_connection_limit,
    :runtime_connection_limit
  ]
  defstruct @enforce_keys

  @typedoc """
  The installation's settings for every environment, from the chart:

    * `service_account` — the operator's own, `{namespace, name}`, which the `RoleBinding` names;
    * `namespace_role` — the `ClusterRole` that `RoleBinding` binds;
    * `quota` — the `ResourceQuota`'s `hard`;
    * `limits` — the `LimitRange`'s `limits`;
    * `ingress_controller` and `dns` — where they run: `%{"namespace" => …, "podLabels" => …,
      "ports" => [%{"port" => …, "protocol" => …}]}`;
    * `image` — EHOS's own image, by digest, which a binding's grants Job runs
      (`Ehos.Operator.Binding`);
    * `owner_connection_limit` and `runtime_connection_limit` — how many connections each role
      of a binding may hold at once (D-54).
  """
  @type t :: %__MODULE__{
          service_account: {String.t(), String.t()},
          namespace_role: String.t(),
          quota: map(),
          limits: [map()],
          ingress_controller: peer(),
          dns: peer(),
          image: String.t(),
          owner_connection_limit: pos_integer(),
          runtime_connection_limit: pos_integer()
        }

  @typedoc "Where some pods run, and the ports an environment's pods may reach them on."
  @type peer :: %{required(String.t()) => term()}

  @managed_by "app.kubernetes.io/managed-by"
  @operator "ehos-operator"
  @environment "ehos.empowered.house/environment"

  @doc "The label every object the operator makes carries, with its value."
  @spec managed_by() :: {String.t(), String.t()}
  def managed_by, do: {@managed_by, @operator}

  @doc "The label that names the environment an object belongs to."
  @spec environment_label() :: String.t()
  def environment_label, do: @environment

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
  Reads the settings from the chart's JSON (`EHOS_ENVIRONMENT_SETTINGS`), with the operator's own
  service account and the `ClusterRole` it binds in each namespace.

  Every key is required, and the error says which one is missing or of the wrong kind, since the
  operator cannot realise an environment without them.
  """
  @spec settings(String.t(), {String.t(), String.t()}, String.t(), String.t()) ::
          {:ok, t()} | {:error, String.t()}
  def settings(json, service_account, namespace_role, image) do
    with {:ok, map} <- decode(json),
         {:ok, quota} <- fetch(map, "quota", &is_map/1, "an object"),
         {:ok, limits} <- fetch(map, "limits", &is_list/1, "a list"),
         {:ok, ingress} <- peer(map, "ingressController"),
         {:ok, dns} <- peer(map, "dns"),
         {:ok, roles} <- fetch(map, "databaseRoles", &is_map/1, "an object"),
         {:ok, owner} <- limit(roles, "ownerConnectionLimit"),
         {:ok, runtime} <- limit(roles, "runtimeConnectionLimit") do
      {:ok,
       %__MODULE__{
         service_account: service_account,
         namespace_role: namespace_role,
         quota: quota,
         limits: limits,
         ingress_controller: ingress,
         dns: dns,
         image: image,
         owner_connection_limit: owner,
         runtime_connection_limit: runtime
       }}
    end
  end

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
  `EHOS_NAMESPACE_ROLE`, `BONNY_POD_NAMESPACE`, the namespace that service account lives in, and
  `EHOS_IMAGE`, the pod's own image.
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
          env["EHOS_IMAGE"]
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

  @doc "The namespace, created first and never changed afterwards (D-55)."
  @spec namespace(String.t()) :: map()
  def namespace(name) do
    %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => namespace_name(name),
        "labels" =>
          Map.merge(labels(name), %{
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

  @doc "Everything else, applied once the `RoleBinding` has taken effect."
  @spec contents(String.t(), t()) :: [map()]
  def contents(name, %__MODULE__{} = settings) do
    [
      %{
        "apiVersion" => "v1",
        "kind" => "ResourceQuota",
        "metadata" => metadata("ehos-environment", name),
        "spec" => %{"hard" => settings.quota}
      },
      %{
        "apiVersion" => "v1",
        "kind" => "LimitRange",
        "metadata" => metadata("ehos-environment", name),
        "spec" => %{"limits" => settings.limits}
      },
      network_policy(name, "ehos-default-deny", %{
        "policyTypes" => ["Ingress", "Egress"]
      }),
      network_policy(name, "ehos-allow-same-namespace", %{
        "policyTypes" => ["Ingress", "Egress"],
        "ingress" => [%{"from" => [%{"podSelector" => %{}}]}],
        "egress" => [%{"to" => [%{"podSelector" => %{}}]}]
      }),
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
    ]
  end

  defp network_policy(name, policy, spec) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(policy, name),
      # Every pod in the namespace.
      "spec" => Map.put(spec, "podSelector", %{})
    }
  end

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
