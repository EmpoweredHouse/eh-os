defmodule Ehos.Operator.EgressProxy do
  @moduledoc """
  Writes the configuration of an egress proxy, Squid, for the hosts it admits (D-125, D-135).

  The governance plane's proxy and each application's are the same Squid, from EHOS's own image,
  and the same configuration: the chart writes the governance plane's
  (`ehos.egressProxyConfig` in `deploy/charts/ehos/templates/_helpers.tpl`), the operator each
  application's from this module, and a test holds the two equal for the governance plane's host.

  Each host is admitted on its own port alone. A `CONNECT` is admitted only to a host and port
  named, by the name in its line, matched with no reverse lookup (`-n`), so an address written as a
  number is refused. In each tunnel Squid then peeks at the TLS client hello and splices it only
  when the hello names that same host: a tunnel opened to an admitted host cannot carry TLS for
  another on the same front end. A hello that names no server would match the `CONNECT`
  line's name, which `ssl::server_name --client-requested` falls back to, so a helper,
  `sni_given/0`, refuses it first; Squid hands the helper the name URL-quoted (`%#`), so a name that
  carries a line break cannot write an answer of its own, and the helper's queue is longer than the
  file descriptors Squid may hold, so a lookup is always answered: one left unanswered would be
  spliced. Squid peeks only on a port with a certificate, which the pod makes at start and never
  shows to a client whose tunnel it splices; a refused `CONNECT` is answered inside TLS under it,
  which no client trusts. Everything else is refused, plain HTTP among it. It caches nothing, writes
  a line to standard output for what is asked of it and keeps its pid in /tmp, on a read-only root; its file descriptors are capped
  at 1024, which its memory limit holds, since Squid would otherwise size its tables from the
  container's limit; and the helper's answers are kept for at most 1024 names, so a client cannot
  fill the proxy's memory with names of its own.

  The applications' log collector keeps an application's proxy's lines in that application's logs
  (#1390), by the labels of the proxy's pod.
  """

  alias Ehos.Operator.{Environment, Workload}

  @typedoc "A host the proxy admits, on the port it is admitted on."
  @type host :: {String.t(), 1..65_535}

  @user 65_534
  @config_dir "/etc/squid/ehos"

  # D-125's ranges, which a proxy's rule leaves out of every public address; the chart's admission
  # policy refuses a rule that leaves out fewer (`ehos.publicAddresses`).
  @private ~w(0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
              192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24
              203.0.113.0/24 224.0.0.0/3)

  @doc """
  The objects of `workload`'s egress proxy in `ehos-egress` (D-135), for the hosts it admits, in the
  order they are applied: its configuration, its address, its rule and the proxy itself. None when
  it admits no host.

  The rule admits in only the workload's own pods in its environment, on the proxy's port, and out
  only DNS and the declared ports of public addresses, so a name that resolves inside the
  installation is refused whatever it is (#894). Squid resolves each name as given, with no search
  list (its `dns_defnames` is off), so a name such as `kubernetes.default` is never a Service's.
  The proxy runs EHOS's own image, which the chart's admission holds it to, with no service account
  token and only its configuration and a scratch directory mounted; its configuration's digest is
  on its pods, so a change of hosts is a new pod.
  """
  @spec objects(Workload.t(), Environment.t()) :: [map()]
  def objects(%Workload{egress: []}, _settings), do: []

  def objects(%Workload{egress: hosts} = workload, settings) do
    config = config(hosts)
    helper = sni_given()
    digest = :crypto.hash(:sha256, config <> helper) |> Base.encode16(case: :lower)

    [
      configmap(workload, config, helper),
      service(workload),
      rule(workload, settings),
      deployment(workload, settings, digest)
    ]
  end

  @doc """
  The pull credential's copy in `namespace`, `ehos-egress` unless given, `ehos-pull`, which every
  proxy's pods there name, from the installation's `.dockerconfigjson` document.
  """
  @spec pull_secret(binary(), String.t()) :: map()
  def pull_secret(dockerconfigjson, namespace \\ Workload.egress_namespace()) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/dockerconfigjson",
      "metadata" => %{
        "name" => Environment.pull_secret_name(),
        "namespace" => namespace,
        "labels" => %{elem(Environment.managed_by(), 0) => elem(Environment.managed_by(), 1)}
      },
      "data" => %{".dockerconfigjson" => Base.encode64(dockerconfigjson)}
    }
  end

  @doc """
  The container `resources` of every egress proxy: Squid, which caches nothing. No CPU limit
  (D-241). The reference installation's application reaches no host outside, so no workload's proxy
  was measured; the chart's own Squid, the governance plane's, used 16 MiB at its peak. The memory
  limit is 128Mi above the request.
  """
  @spec resources() :: %{String.t() => %{String.t() => String.t()}}
  def resources do
    %{
      "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
      "limits" => %{"memory" => "160Mi", "ephemeral-storage" => "64Mi"}
    }
  end

  @doc "The kinds of object a proxy is made of, as `{apiVersion, kind}`, for finding them again."
  @spec kinds() :: [{String.t(), String.t()}]
  def kinds do
    [
      {"apps/v1", "Deployment"},
      {"networking.k8s.io/v1", "NetworkPolicy"},
      {"v1", "Service"},
      {"v1", "ConfigMap"}
    ]
  end

  defp metadata(workload) do
    %{
      "name" => Workload.proxy_name(workload),
      "namespace" => Workload.egress_namespace(),
      "labels" => Map.merge(Workload.labels(workload), Workload.proxy_selector(workload))
    }
  end

  defp configmap(workload, config, helper) do
    %{
      "apiVersion" => "v1",
      "kind" => "ConfigMap",
      "metadata" => metadata(workload),
      "data" => %{"squid.conf" => config, "sni-given.sh" => helper}
    }
  end

  defp service(workload) do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => metadata(workload),
      "spec" => %{
        "selector" => Workload.proxy_selector(workload),
        "ports" => [
          %{
            "name" => "proxy",
            "port" => Workload.proxy_port(),
            "targetPort" => "proxy",
            "protocol" => "TCP"
          }
        ]
      }
    }
  end

  defp rule(%Workload{egress: hosts} = workload, settings) do
    %{"namespace" => dns_namespace, "podLabels" => dns_labels, "ports" => dns_ports} =
      settings.dns

    ports =
      hosts
      |> Enum.map(fn {_host, port} -> port end)
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.map(&%{"port" => &1, "protocol" => "TCP"})

    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(workload),
      "spec" => %{
        "podSelector" => %{"matchLabels" => Workload.proxy_selector(workload)},
        "policyTypes" => ["Ingress", "Egress"],
        "ingress" => [
          %{
            "from" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{
                    "kubernetes.io/metadata.name" => Workload.namespace(workload)
                  }
                },
                "podSelector" => %{"matchLabels" => Workload.selector(workload)}
              }
            ],
            "ports" => [%{"port" => Workload.proxy_port(), "protocol" => "TCP"}]
          }
        ],
        "egress" => [
          %{
            "to" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{"kubernetes.io/metadata.name" => dns_namespace}
                },
                "podSelector" => %{"matchLabels" => dns_labels}
              }
            ],
            "ports" => dns_ports
          },
          %{
            "to" => [%{"ipBlock" => %{"cidr" => "0.0.0.0/0", "except" => @private}}],
            "ports" => ports
          }
        ]
      }
    }
  end

  defp deployment(workload, settings, digest) do
    selector = Workload.proxy_selector(workload)
    probe = %{"tcpSocket" => %{"port" => "proxy"}, "timeoutSeconds" => 5}

    %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => metadata(workload),
      "spec" => %{
        "replicas" => 1,
        "revisionHistoryLimit" => 3,
        "selector" => %{"matchLabels" => selector},
        "template" => %{
          "metadata" => %{
            "labels" => selector,
            # Squid reads its configuration once: other hosts are a new pod.
            "annotations" => %{"ehos.empowered.house/config" => digest}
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
                  "name" => "squid",
                  "image" => settings.image,
                  # The key and certificate the peeking port needs, made in /tmp each start and
                  # never shown to a client whose tunnel is spliced; then Squid in the foreground.
                  "command" => [
                    "sh",
                    "-c",
                    "openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes " <>
                      "-days 3650 -subj /CN=ehos-egress-proxy -keyout /tmp/proxy.pem " <>
                      "-out /tmp/proxy.pem && exec squid -N -f #{@config_dir}/squid.conf"
                  ],
                  "ports" => [
                    %{
                      "name" => "proxy",
                      "containerPort" => Workload.proxy_port(),
                      "protocol" => "TCP"
                    }
                  ],
                  "readinessProbe" => probe,
                  "livenessProbe" => probe,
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
                  "configMap" => %{"name" => Workload.proxy_name(workload)}
                }
              ]
            }
            |> Map.merge(Environment.image_pull_secrets(settings))
            |> Map.merge(Environment.priority(settings, workload.environment_type))
        }
      }
    }
  end

  @doc """
  Squid's configuration for `hosts`, in the order given, each admitted on its own port alone.
  """
  @spec config([host(), ...]) :: String.t()
  def config([_ | _] = hosts) do
    numbered = Enum.with_index(hosts, 1)

    acls =
      for {{host, port}, n} <- numbered do
        [
          "acl host_#{n} dstdomain -n #{host}",
          "acl port_#{n} port #{port}",
          "acl name_#{n} ssl::server_name --client-requested #{host}"
        ]
      end

    Enum.join(
      # #692: a tunnel to an admitted host carries TLS for that host alone, never for another
      # on the same front end.
      [
        "http_port #{Workload.proxy_port()} ssl-bump tls-cert=/tmp/proxy.pem " <>
          "generate-host-certificates=off",
        "acl client_hello at_step SslBump1",
        "external_acl_type sni_given ttl=3600 negative_ttl=3600 cache=1024 children-max=1 " <>
          "concurrency=1000 queue-size=8192 %#ssl::>sni /bin/sh #{@config_dir}/sni-given.sh",
        "acl names_a_server external sni_given"
      ] ++
        List.flatten(acls) ++
        ["http_access deny !CONNECT"] ++
        for({_host, n} <- numbered, do: "http_access allow CONNECT host_#{n} port_#{n}") ++
        [
          "http_access deny all",
          "ssl_bump peek client_hello",
          "ssl_bump terminate !names_a_server"
        ] ++
        for({_host, n} <- numbered, do: "ssl_bump splice host_#{n} port_#{n} name_#{n}") ++
        [
          "ssl_bump terminate all",
          "cache deny all",
          "cache_mem 0",
          # #1390: the host and port asked for, never a path or a query, the hello's name, what
          # the check of that name decided (`splice`, or `terminate`, which has no other sign),
          # the address reached and the bytes each way. The name is cut: a workload can send 60
          # KB. A connection that asks nothing, a probe's, has no line.
          "logformat egress %Ss/%03>Hs %rm %#>rd:%>rP sni=%#.255ssl::>sni " <>
            "tls=%ssl::bump_mode from=%>a to=%<a:%<p sent=%>st received=%<st ms=%tr",
          "acl asked has request",
          "access_log stdio:/dev/stdout logformat=egress asked",
          "cache_log stdio:/dev/stderr",
          "pid_filename /tmp/squid.pid",
          "coredump_dir /tmp",
          "pinger_enable off",
          "max_filedescriptors 1024",
          "shutdown_lifetime 1 seconds"
        ],
      "\n"
    ) <> "\n"
  end

  @doc """
  Squid's external ACL helper. Each line is a lookup's channel, then the client hello's server name,
  URL-quoted, `-` when the hello names none; the answer is the channel and OK when it names one,
  ERR otherwise.
  """
  @spec sni_given() :: String.t()
  def sni_given do
    """
    #!/bin/sh
    while read -r channel name _rest; do
      if [ "$name" = "-" ]; then echo "$channel ERR"; else echo "$channel OK"; fi
    done
    """
  end
end
