defmodule Ehos.Operator.BusProxy do
  @moduledoc """
  The objects of an application's bus proxy in an environment, in `ehos-bus` (D-206): what the
  proxy holds, its configuration, its address, its rule and the proxy itself, EHOS's image in the
  `bus-proxy` role (`Ehos.BusProxy`).

  What a proxy holds is the union of the specs whose pods may still run (`held/2`): a name listed by
  two of them is written twice, with the fields of each, which the proxy reads as their union. Its
  configuration is the document `Ehos.BusProxy.Config` reads, kept in a Secret, since it holds the
  NATS user's seed; the document's digest is on the proxy's pods, so a change is a new pod. The rule
  admits in only the application's workload in its environment, on the proxy's port, and out only
  DNS and the server for events. The proxy has no service account token and a read-only root, and
  only its configuration and a scratch directory are mounted.
  """

  alias Ehos.Operator.{Binding, Environment, Workload}
  alias Ehos.Operator.Nats.Streams

  @namespace "ehos-bus"
  @port 8080
  @component "app.kubernetes.io/component"
  @config_dir "/etc/ehos/bus"
  @config_file "config.json"
  @user 65_534
  # Read by the kubelet as the pod's group, fsGroup: the seed is no one else's to read.
  @config_mode 0o440
  # The digest of the configuration on a proxy's pods.
  @config_annotation "ehos.empowered.house/config"
  # The users a proxy held before the one its configuration holds, still to revoke once the pod of
  # its successor serves alone: on the Secret, outside the configuration, so writing it rolls no pod.
  @retired "ehos.empowered.house/retired-users"

  # NATS holds a client's CONNECT, which carries its user's JWT, to the control line's limit, which
  # the chart's server sets (deploy/charts/ehos/templates/events-nats.yaml, #2001). A user's rights
  # may take 90 000 bytes of names, which the JWT's encoding and the rest of CONNECT keep under it;
  # one version a quarter, so the versions whose pods run together during a rollout fit.
  @max_control_line 131_072
  @max_rights 90_000
  @max_version_rights div(@max_rights, 4)

  @event ~r/\A[a-z][a-z0-9-]*(\.[a-z][a-z0-9_]*)+\.v[1-9][0-9]*\z/
  @consumer ~r/\A[a-z][a-z0-9-]*(\.[a-z][a-z0-9_]*)+:inbox:[a-z][a-z0-9_]*\z/
  @field ~r/\A[a-z][a-z0-9_]*\z/

  @typedoc "A name the application may publish, with the field names approved for it."
  @type publication :: %{name: String.t(), fields: [String.t()]}

  @typedoc """
  A durable consumer the application fetches from: the engine consumer and the name it takes, the
  publisher's stream and the consumer's NATS name (`Ehos.Operator.Nats.Streams.consumer_name/3`).
  """
  @type consumer :: %{
          consumer: String.t(),
          name: String.t(),
          stream: String.t(),
          durable: String.t()
        }

  @typedoc "What a proxy holds: its publications, each spec's listed apart, and its consumers."
  @type held :: %{publishes: [publication()], consumers: [consumer()]}

  @typedoc "A user replaced and not yet revoked: its public key and when it was issued."
  @type retired :: {String.t(), integer()}

  @typedoc "Where the proxy reaches NATS, and the user it connects as."
  @type nats :: %{url: String.t(), ca: binary(), jwt: String.t(), seed: String.t()}

  @doc "The namespace of every bus proxy (D-206)."
  @spec namespace() :: String.t()
  def namespace, do: @namespace

  @doc """
  The container `resources` of every bus proxy. No CPU limit, and the 50m a pod of EHOS's release
  requests so that it starts during an upgrade (D-241). The memory is not from the reference
  installation, whose one application uses no events (#1972): a publish's largest body took about
  360 MB to decode (D-206, #1959), and a proxy at rest used about 240 MiB on a server with two
  applications (#2072).
  """
  @spec resources() :: %{String.t() => %{String.t() => String.t()}}
  def resources do
    %{
      "requests" => %{"cpu" => "50m", "memory" => "256Mi", "ephemeral-storage" => "16Mi"},
      "limits" => %{"memory" => "1Gi", "ephemeral-storage" => "64Mi"}
    }
  end

  @doc "The port a bus proxy serves its application on, and its probes."
  @spec port() :: pos_integer()
  def port, do: @port

  @doc """
  The name of the application's bus proxy in its environment: one an application and environment
  name together, digested, so no two pairs share it and it stays a Service's name.
  """
  @spec name(Workload.names()) :: String.t()
  def name(%{application: application, environment: environment}) do
    digest =
      :crypto.hash(:sha256, environment <> "/" <> application)
      |> Base.encode16(case: :lower)
      |> binary_part(0, 20)

    "ehos-bus-" <> digest
  end

  @doc """
  The labels of the application's bus proxy's pods in its environment, which its rule, the rule of
  the workload's that names it and NATS's rule select, and by which the chart's admission
  recognises it.
  """
  @spec selector(Workload.names()) :: %{String.t() => String.t()}
  def selector(%{application: application, environment: environment}) do
    %{
      @component => "bus-proxy",
      Binding.application_label() => application,
      Environment.environment_label() => environment
    }
  end

  @doc "The proxy's address as the workload is given it, `EHOS_BUS_URL` (D-56)."
  @spec url(Workload.names()) :: String.t()
  def url(names), do: "http://#{name(names)}.#{@namespace}.svc.cluster.local:#{@port}"

  @doc "The name of the rule admitting the workload to its bus proxy."
  @spec policy_name(Workload.names()) :: String.t()
  def policy_name(%{application: application}), do: "ehos-bus-" <> application

  @doc "The kinds of object a proxy is made of, as `{apiVersion, kind}`, the proxy first."
  @spec kinds() :: [{String.t(), String.t()}]
  def kinds do
    [
      {"apps/v1", "Deployment"},
      {"networking.k8s.io/v1", "NetworkPolicy"},
      {"v1", "Service"},
      {"v1", "Secret"}
    ]
  end

  @doc """
  What the proxy of `application` holds for `specs`, the `EhosDeployment` specs whose pods may
  run: each one's publications, and the consumers of each one's subscriptions, once each.
  `{:error, message}` for a name or a field the definition would refuse, which the operator does not
  rely on it for (D-55): a name not the application's to publish, or a consumer not its own.
  """
  @spec held(String.t(), [map()]) :: {:ok, held()} | {:error, String.t()}
  def held(application, specs) do
    publishes = for spec <- specs, publication <- spec["publishes"] || [], do: publication

    subscriptions =
      for spec <- specs,
          subscription <- spec["subscribes"] || [],
          pair <- pairs(subscription),
          do: pair

    with {:ok, publishes} <- publications(application, publishes),
         {:ok, consumers} <- consumers(application, subscriptions) do
      {:ok, %{publishes: publishes, consumers: consumers}}
    end
  end

  @doc """
  What the proxy of `application` holds by its configuration, `document`, the JSON object
  `config/3` wrote, decoded: checked as `held/2` checks a spec, each durable consumer's names made
  again from its engine consumer and name, so nothing the configuration says reaches a user's rights
  that a spec could not give. A configuration that check refuses holds nothing.
  """
  @spec held_of(String.t(), map()) :: held()
  def held_of(application, document) do
    subscribes =
      for %{"name" => name, "consumer" => consumer} <- List.wrap(document["consumers"]),
          do: %{"name" => name, "consumers" => [consumer]}

    spec = %{"publishes" => List.wrap(document["publishes"]), "subscribes" => subscribes}

    case held(application, [spec]) do
      {:ok, held} -> held
      {:error, _message} -> %{publishes: [], consumers: []}
    end
  end

  @doc "What `held` and `other` hold together, each publication and consumer once."
  @spec union(held(), held()) :: held()
  def union(held, other) do
    %{
      publishes:
        Enum.sort_by(Enum.uniq(held.publishes ++ other.publishes), &{&1.name, &1.fields}),
      consumers: Enum.sort_by(Enum.uniq(held.consumers ++ other.consumers), & &1.durable)
    }
  end

  @doc "The control line NATS takes from a client, which the chart's server is configured with."
  @spec max_control_line() :: pos_integer()
  def max_control_line, do: @max_control_line

  @doc "The most bytes a proxy user's rights may take, and one version's (`version_fits/2`)."
  @spec max_rights() :: %{all: pos_integer(), version: pos_integer()}
  def max_rights, do: %{all: @max_rights, version: @max_version_rights}

  @doc """
  The bytes the rights of `held` take as its user's JWT lists them: each subject `rights/1` gives,
  quoted, with its separator.
  """
  @spec rights_size(held()) :: non_neg_integer()
  def rights_size(held), do: held |> rights() |> Enum.reduce(0, &(byte_size(&1) + 3 + &2))

  @doc """
  `:ok` when `spec`, one version of `application`'s `EhosDeployment`, holds no more rights than one
  version may, a quarter of a proxy's; `{:error, message}` otherwise. A name `held/2` refuses is
  left to it, and counts as nothing here.
  """
  @spec version_fits(String.t(), map()) :: :ok | {:error, String.t()}
  def version_fits(application, spec) do
    size =
      case held(application, [spec]) do
        {:ok, held} -> rights_size(held)
        {:error, _message} -> 0
      end

    if size <= @max_version_rights,
      do: :ok,
      else:
        {:error,
         "This version publishes and subscribes to more events than its bus proxy can hold: " <>
           "their names take #{size} bytes, and one version may take #{@max_version_rights}. " <>
           "Publish or subscribe to fewer events, or give them shorter names, and deploy " <>
           "again. The version that runs now keeps running."}
  end

  @doc """
  `:ok` when a proxy holding `held`, the versions whose pods may run together, stays within what
  NATS takes from its user; `{:error, message}` otherwise.
  """
  @spec fits(held()) :: :ok | {:error, String.t()}
  def fits(held) do
    size = rights_size(held)

    if size <= @max_rights,
      do: :ok,
      else:
        {:error,
         "The bus proxy would hold the events of every version whose pods may run, " <>
           "#{size} bytes of names, and it may hold #{@max_rights}. The version that runs now " <>
           "keeps running, and this one is applied once only the last available version's pods " <>
           "run; if that does not come, deploy the version whose pods run again."}
  end

  @doc "Whether `held` names anything: a proxy holding nothing is not run."
  @spec any?(held()) :: boolean()
  def any?(%{publishes: publishes, consumers: consumers}),
    do: publishes != [] or consumers != []

  @doc """
  The subjects the proxy's NATS user may publish on for `held`, sorted (D-206): its approved names,
  and, for each of its durable consumers, the request for its next messages and its
  acknowledgements, by its exact name. It also receives on an inbox of its own
  (`Ehos.Operator.Nats.Users`).
  """
  @spec rights(held()) :: [String.t()]
  def rights(%{publishes: publishes, consumers: consumers}) do
    names = for %{name: name} <- publishes, do: name

    fetches =
      for %{stream: stream, durable: durable} <- consumers do
        [
          "$JS.API.CONSUMER.MSG.NEXT.#{stream}.#{durable}",
          "$JS.ACK.#{stream}.#{durable}.>"
        ]
      end

    Enum.sort(Enum.uniq(names ++ List.flatten(fetches)))
  end

  @doc "The proxy's configuration, the JSON document `Ehos.BusProxy.Config.parse/1` reads."
  @spec config(Workload.names(), held(), nats()) :: String.t()
  def config(%{application: application, environment: environment}, held, nats) do
    Jason.encode!(%{
      "application" => application,
      "environment" => environment,
      "nats" => %{
        "url" => nats.url,
        "ca" => :public_key.pem_encode([{:Certificate, nats.ca, :not_encrypted}]),
        "jwt" => nats.jwt,
        "seed" => nats.seed
      },
      "publishes" => for(p <- held.publishes, do: %{"name" => p.name, "fields" => p.fields}),
      "consumers" =>
        for c <- held.consumers do
          %{
            "consumer" => c.consumer,
            "name" => c.name,
            "stream" => c.stream,
            "durable" => c.durable
          }
        end
    })
  end

  @doc "The configuration `secret`, the proxy's Secret as the API server returned it, holds."
  @spec config_of(map()) :: {:ok, String.t()} | :error
  def config_of(%{"data" => %{@config_file => encoded}}) when is_binary(encoded),
    do: Base.decode64(encoded)

  def config_of(_secret), do: :error

  @doc """
  The objects of the application's bus proxy in `ehos-bus` for `config`, its configuration, in the
  order they are applied: its configuration, its address, its rule and the proxy itself. `type` is
  its environment's, which its pods' priority follows (D-143).
  """
  @spec objects(
          Workload.names(),
          Environment.t(),
          String.t(),
          :production | :ephemeral | nil,
          [retired()]
        ) :: [map()]
  def objects(names, %Environment{events: %{}} = settings, config, type, retired \\ []) do
    digest = digest(config)

    [
      secret(names, config, retired),
      service(names),
      rule(names, settings),
      deployment(names, settings, digest, type)
    ]
  end

  @doc "The digest of `config` that a proxy's pods carry, so another configuration is a new pod."
  @spec digest(String.t()) :: String.t()
  def digest(config), do: :crypto.hash(:sha256, config) |> Base.encode16(case: :lower)

  @doc """
  The users a proxy's Secret, as the API server returned it, names as replaced and not yet revoked:
  each the public key and when it was issued, in Unix seconds.
  """
  @spec retired_of(map()) :: [retired()]
  def retired_of(secret) do
    with json when is_binary(json) <- get_in(secret, ["metadata", "annotations", @retired]),
         {:ok, entries} when is_list(entries) <- Jason.decode(json) do
      for %{"user" => user, "issuedAt" => at} <- entries,
          is_binary(user) and is_integer(at),
          do: {user, at}
    else
      _none -> []
    end
  end

  @doc """
  Whether `deployment`, a proxy's `Deployment` as the API server returned it, has rolled out the
  configuration of `digest`: its one pod made from it is available, and no other runs.
  """
  @spec rolled_out?(map() | nil, String.t()) :: boolean()
  def rolled_out?(%{} = deployment, digest) do
    status = deployment["status"] || %{}
    count = &(status[&1] || 0)

    get_in(deployment, ["spec", "template", "metadata", "annotations", @config_annotation]) ==
      digest and
      (status["observedGeneration"] || 0) >= (get_in(deployment, ["metadata", "generation"]) || 0) and
      count.("replicas") == 1 and count.("updatedReplicas") == 1 and
      count.("availableReplicas") == 1
  end

  def rolled_out?(nil, _digest), do: false

  @doc """
  The rule that admits the workload's pods to their bus proxy, on its port, and nothing else beside
  what the environment's own rules admit.
  """
  @spec workload_policy(Workload.names()) :: map()
  def workload_policy(names) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{
        "name" => policy_name(names),
        "namespace" => Workload.namespace(names),
        "labels" => Workload.labels(names)
      },
      "spec" => %{
        "podSelector" => %{"matchLabels" => Workload.selector(names)},
        "policyTypes" => ["Egress"],
        "egress" => [
          %{
            "to" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{"kubernetes.io/metadata.name" => @namespace}
                },
                "podSelector" => %{"matchLabels" => selector(names)}
              }
            ],
            "ports" => [%{"port" => @port, "protocol" => "TCP"}]
          }
        ]
      }
    }
  end

  defp publications(application, publishes) do
    parsed = Enum.map(publishes, &publication(application, &1))

    if :error in parsed,
      do:
        {:error,
         "A publication of the deployment is not a name of #{application}'s own with field names."},
      else: {:ok, parsed |> Enum.uniq() |> Enum.sort_by(&{&1.name, &1.fields})}
  end

  defp publication(application, %{"name" => name, "fields" => fields})
       when is_binary(name) and is_list(fields) do
    if Regex.match?(@event, name) and String.starts_with?(name, application <> ".") and
         Enum.all?(fields, &(is_binary(&1) and Regex.match?(@field, &1))),
       do: %{name: name, fields: Enum.sort(Enum.uniq(fields))},
       else: :error
  end

  defp publication(_application, _publication), do: :error

  defp consumers(application, subscriptions) do
    parsed = Enum.map(subscriptions, &consumer(application, &1))

    if :error in parsed,
      do:
        {:error,
         "A subscription of the deployment is not another application's name taken by " <>
           "#{application}'s own consumers."},
      else: {:ok, parsed |> Enum.uniq() |> Enum.sort_by(& &1.durable)}
  end

  defp consumer(application, {name, consumer}) when is_binary(name) and is_binary(consumer) do
    if Regex.match?(@event, name) and not String.starts_with?(name, application <> ".") and
         Regex.match?(@consumer, consumer) and String.starts_with?(consumer, application <> "."),
       do: %{
         consumer: consumer,
         name: name,
         stream: Streams.stream_of(name),
         durable: Streams.consumer_name(application, name, consumer)
       },
       else: :error
  end

  defp consumer(_application, _subscription), do: :error

  # Each engine consumer of a subscription, with its name; one not of that shape is refused.
  defp pairs(%{"name" => name, "consumers" => [_ | _] = consumers}),
    do: for(consumer <- consumers, do: {name, consumer})

  defp pairs(subscription), do: [subscription]

  defp metadata(names) do
    %{
      "name" => name(names),
      "namespace" => @namespace,
      "labels" => Map.merge(Workload.labels(names), selector(names))
    }
  end

  defp secret(names, config, retired) do
    annotation = Jason.encode!(for {user, at} <- retired, do: %{"user" => user, "issuedAt" => at})

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "Opaque",
      "metadata" => Map.put(metadata(names), "annotations", %{@retired => annotation}),
      "stringData" => %{@config_file => config}
    }
  end

  defp service(names) do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => metadata(names),
      "spec" => %{
        "selector" => selector(names),
        "ports" => [
          %{"name" => "http", "port" => @port, "targetPort" => "http", "protocol" => "TCP"}
        ]
      }
    }
  end

  defp rule(names, %Environment{dns: dns, events: events}) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(names),
      "spec" => %{
        "podSelector" => %{"matchLabels" => selector(names)},
        "policyTypes" => ["Ingress", "Egress"],
        "ingress" => [
          %{
            "from" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{"kubernetes.io/metadata.name" => Workload.namespace(names)}
                },
                "podSelector" => %{"matchLabels" => Workload.selector(names)}
              }
            ],
            "ports" => [%{"port" => @port, "protocol" => "TCP"}]
          }
        ],
        "egress" => [to(dns), to(events)]
      }
    }
  end

  defp to(%{"namespace" => namespace, "podLabels" => labels, "ports" => ports}) do
    %{
      "to" => [
        %{
          "namespaceSelector" => %{"matchLabels" => %{"kubernetes.io/metadata.name" => namespace}},
          "podSelector" => %{"matchLabels" => labels}
        }
      ],
      "ports" => ports
    }
  end

  defp deployment(names, settings, digest, type) do
    selector = selector(names)
    probe = &%{"httpGet" => %{"path" => &1, "port" => "http"}, "timeoutSeconds" => 5}

    %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => metadata(names),
      "spec" => %{
        "replicas" => 1,
        "revisionHistoryLimit" => 3,
        "selector" => %{"matchLabels" => selector},
        "template" => %{
          "metadata" => %{
            "labels" => selector,
            # The proxy reads its configuration once: another one is a new pod.
            "annotations" => %{@config_annotation => digest}
          },
          "spec" =>
            %{
              "automountServiceAccountToken" => false,
              "enableServiceLinks" => false,
              "securityContext" => %{
                "runAsNonRoot" => true,
                "runAsUser" => @user,
                "runAsGroup" => @user,
                "fsGroup" => @user,
                "seccompProfile" => %{"type" => "RuntimeDefault"}
              },
              "containers" => [
                %{
                  "name" => "bus-proxy",
                  "image" => settings.image,
                  "env" => [
                    %{"name" => "EHOS_ROLE", "value" => "bus-proxy"},
                    %{
                      "name" => "EHOS_BUS_PROXY_CONFIG",
                      "value" => "#{@config_dir}/#{@config_file}"
                    },
                    %{"name" => "EHOS_BUS_PROXY_PORT", "value" => Integer.to_string(@port)}
                  ],
                  "ports" => [%{"name" => "http", "containerPort" => @port, "protocol" => "TCP"}],
                  # The release takes a while to start on a busy node: liveness waits for it,
                  # up to 180 seconds, as the governance plane's does (#1980).
                  "startupProbe" =>
                    Map.merge(probe.("/health/live"), %{
                      "periodSeconds" => 2,
                      "failureThreshold" => 90
                    }),
                  "readinessProbe" => probe.("/health/ready"),
                  "livenessProbe" => probe.("/health/live"),
                  "resources" => resources(),
                  "securityContext" => %{
                    "allowPrivilegeEscalation" => false,
                    "readOnlyRootFilesystem" => true,
                    "capabilities" => %{"drop" => ["ALL"]}
                  },
                  "volumeMounts" => [
                    %{"name" => "tmp", "mountPath" => "/tmp"},
                    %{"name" => "configuration", "mountPath" => @config_dir, "readOnly" => true}
                  ]
                }
              ],
              "volumes" => [
                %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "64Mi"}},
                %{
                  "name" => "configuration",
                  "secret" => %{"secretName" => name(names), "defaultMode" => @config_mode}
                }
              ]
            }
            |> Map.merge(Environment.image_pull_secrets(settings))
            |> Map.merge(Environment.priority(settings, type))
        }
      }
    }
  end
end
