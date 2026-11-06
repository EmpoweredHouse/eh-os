defmodule Ehos.ClusterAcme do
  @moduledoc """
  What the cluster tests of public certificates (D-158) run in place of Let's Encrypt and the
  company's DNS, in a namespace of the test's own: Pebble, Let's Encrypt's test server, under a CA
  of the test's own; and Unbound, which holds the company's records for each host as a zone and
  follows the CNAME of the console's challenge into acme-dns's zone, which a stub zone sends to
  acme-dns. CoreDNS sends the two names its own rule leaves out of each host to Unbound, as a
  server's resolver would send them to the internet. Pebble does not check CAA records.

  test/cluster/public_certificates_test.exs and test/cluster/move_test.exs share it. Nothing here
  prints a key or a credential.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase, only: [await: 3, cluster: 0, kubectl!: 1, write!: 2]
  import ExUnit.Assertions, only: [assert: 2]

  @pebble "ghcr.io/letsencrypt/pebble:2.10.1@sha256:ddf230642b1a584f519f32e347de1b05a6e4c1f6c35c1863b33effeab5f78199"
  # Unbound 1.26.2, by the digest of its index of 21 October 2026.
  @unbound "klutchell/unbound@sha256:50cbeb32b5838a829a7226b19cb151f9535bd7f9f3190f950780f452fe807478"
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"
  @acme_dns_namespace "ehos-acme-dns"

  @typedoc "The cluster addresses of acme-dns, Unbound and Traefik, which the zones name."
  @type ips :: %{acme_dns: String.t(), unbound: String.t(), traefik: String.t()}

  @doc "Pebble's address in the cluster, in `namespace`."
  @spec pebble_host(String.t()) :: String.t()
  def pebble_host(namespace), do: "pebble.#{namespace}.svc.cluster.local"

  @doc "The URL of Pebble's ACME directory in `namespace`, as cert-manager reaches it."
  @spec directory(String.t()) :: String.t()
  def directory(namespace), do: "https://#{pebble_host(namespace)}:14000/dir"

  @doc """
  Pebble's ACME directory over HTTPS, under a CA of the test's own, which the chart gives
  cert-manager as `publicCertificates.caBundle`: the listener's key and certificate as a Secret in
  `namespace`. Returns the path of the CA's certificate in `dir`.
  """
  @spec listener_certificate!(String.t(), Path.t()) :: Path.t()
  def listener_certificate!(namespace, dir) do
    [ca_key, ca, key, csr, cert, ext] =
      for name <- ~w(ca.key ca.crt pebble.key pebble.csr pebble.crt pebble.ext),
          do: Path.join(dir, name)

    host = pebble_host(namespace)
    _ = openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{ca_key}))

    _ =
      openssl!(
        ~w(req -x509 -new -key #{ca_key} -subj /CN=pebble-listener-ca -days 2 -out #{ca}) ++
          ["-addext", "basicConstraints=critical,CA:TRUE"]
      )

    _ = openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{key}))
    _ = openssl!(~w(req -new -key #{key} -subj /CN=#{host} -out #{csr}))
    File.write!(ext, "subjectAltName=DNS:#{host}\n")

    _ =
      openssl!(
        ~w(x509 -req -in #{csr} -CA #{ca} -CAkey #{ca_key} -CAcreateserial -days 2 -out #{cert}) ++
          ["-extfile", ext]
      )

    _ =
      kubectl!([
        "-n",
        namespace,
        "create",
        "secret",
        "generic",
        "pebble-listener",
        "--from-file=tls.crt=#{cert}",
        "--from-file=tls.key=#{key}",
        "--from-file=ca.crt=#{ca}"
      ])

    ca
  end

  @doc "Runs openssl with `args`, failing the test with its output when it fails."
  @spec openssl!([String.t()]) :: true
  def openssl!(args) do
    {output, status} = System.cmd("openssl", args, stderr_to_stdout: true)
    assert status == 0, "openssl #{Enum.join(args, " ")} exited #{status}:\n#{output}"
  end

  @doc """
  The Services of Unbound and Pebble in `namespace`, before either runs, since Unbound's zone and
  Pebble's resolver name their addresses; returns those addresses, acme-dns's and Traefik's.
  """
  @spec services!(String.t(), Path.t()) :: ips()
  def services!(namespace, dir) do
    for {name, ports} <- [
          {"unbound",
           [
             %{"name" => "dns-udp", "port" => 53, "protocol" => "UDP"},
             %{"name" => "dns-tcp", "port" => 53, "protocol" => "TCP"}
           ]},
          {"pebble",
           [
             %{"name" => "acme", "port" => 14_000, "protocol" => "TCP"},
             %{"name" => "management", "port" => 15_000, "protocol" => "TCP"}
           ]}
        ] do
      service = %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{"name" => name, "namespace" => namespace},
        "spec" => %{"selector" => %{"app" => name}, "ports" => ports}
      }

      _ = kubectl!(["apply", "-f", write!(service, dir)])
    end

    ip = fn ns, name ->
      kubectl!(["-n", ns, "get", "service", name, "-o", "jsonpath={.spec.clusterIP}"])
    end

    %{
      acme_dns: ip.(@acme_dns_namespace, "acme-dns"),
      unbound: ip.(namespace, "unbound"),
      traefik: ip.("ehos-ingress", "traefik")
    }
  end

  @doc """
  Unbound in `namespace`, with the company's records for each host of `zones`, a map of each host
  to acme-dns's name for its challenge: the two A records point at Traefik, since inside the
  cluster that is where the server's address leads.
  """
  @spec unbound!(String.t(), ips(), %{String.t() => String.t()}, Path.t()) :: :ok
  def unbound!(namespace, ips, zones, dir) do
    files =
      for {host, challenge} <- zones, into: %{} do
        {"#{host}.zone",
         """
         $ORIGIN #{host}.
         @ 3600 IN SOA ns.#{host}. admin.#{host}. 1 3600 600 86400 60
         @ 3600 IN NS ns.#{host}.
         ns 60 IN A #{ips.unbound}
         @ 60 IN A #{ips.traefik}
         * 60 IN A #{ips.traefik}
         _acme-dns 60 IN NS #{host}.
         _acme-challenge 60 IN CNAME #{challenge}.
         """}
      end

    hosts =
      for {host, _challenge} <- zones, into: "" do
        """
          domain-insecure: "#{host}."
        """
      end

    authorities =
      for {host, _challenge} <- zones, into: "" do
        """
        auth-zone:
          name: "#{host}."
          zonefile: "/etc/unbound/#{host}.zone"
          for-downstream: no
          for-upstream: yes
          fallback-enabled: no
        stub-zone:
          name: "_acme-dns.#{host}."
          stub-addr: #{ips.acme_dns}
        """
      end

    config =
      """
      server:
        interface: 0.0.0.0
        port: 53
        do-daemonize: no
        username: ""
        chroot: ""
        directory: "/"
        use-syslog: no
        logfile: ""
        verbosity: 1
        so-sndbuf: 0
        access-control: 0.0.0.0/0 allow
        do-ip6: no
        qname-minimisation: no
        module-config: "iterator"
        local-zone: "localhost." nodefault
        cache-max-negative-ttl: 1
      """ <> hosts <> authorities

    configmap!(namespace, "unbound", Map.put(files, "unbound.conf", config))

    deployment!(
      namespace,
      "unbound",
      %{
        "image" => @unbound,
        "args" => ["-d", "-c", "/etc/unbound/unbound.conf"],
        "volumeMounts" => [%{"name" => "config", "mountPath" => "/etc/unbound"}]
      },
      [%{"name" => "config", "configMap" => %{"name" => "unbound"}}],
      dir
    )
  end

  @doc "Pebble in `namespace`, which asks Unbound for every name it validates."
  @spec pebble!(String.t(), ips(), Path.t()) :: :ok
  def pebble!(namespace, ips, dir) do
    config = %{
      "pebble" => %{
        "listenAddress" => "0.0.0.0:14000",
        "managementListenAddress" => "0.0.0.0:15000",
        "certificate" => "/etc/pebble/tls.crt",
        "privateKey" => "/etc/pebble/tls.key",
        "httpPort" => 80,
        "tlsPort" => 443,
        "ocspResponderURL" => "",
        "externalAccountBindingRequired" => false
      }
    }

    configmap!(namespace, "pebble", %{"pebble.json" => Jason.encode!(config)})

    deployment!(
      namespace,
      "pebble",
      %{
        "image" => @pebble,
        "args" => ["-config", "/etc/pebble-config/pebble.json", "-dnsserver", "#{ips.unbound}:53"],
        # No wait before a validation, and no nonce refused at random, so the test is not slowed
        # by what Pebble does to exercise clients.
        "env" => [
          %{"name" => "PEBBLE_VA_NOSLEEP", "value" => "1"},
          %{"name" => "PEBBLE_WFE_NONCEREJECT", "value" => "0"}
        ],
        "volumeMounts" => [
          %{"name" => "tls", "mountPath" => "/etc/pebble", "readOnly" => true},
          %{"name" => "config", "mountPath" => "/etc/pebble-config", "readOnly" => true}
        ]
      },
      [
        %{"name" => "tls", "secret" => %{"secretName" => "pebble-listener"}},
        %{"name" => "config", "configMap" => %{"name" => "pebble"}}
      ],
      dir
    )
  end

  @doc """
  The root Pebble's chains end at now, since Pebble makes a new one each time it starts, also
  written to `dir/pebble-root.pem`. Asked up to 10 times, while Pebble starts to listen.
  """
  @spec root!(String.t(), Path.t()) :: String.t() | term()
  def root!(namespace, dir) do
    configmap!(namespace, "pebble-listener-ca", %{
      "ca.crt" => File.read!(Path.join(dir, "ca.crt"))
    })

    # Pebble has no readiness probe: its pod is ready before it listens, so it is asked again.
    root =
      await("Pebble did not answer for its root", 10, fn ->
        case curl(
               namespace,
               "pebble-root",
               nil,
               [
                 "--cacert",
                 "/etc/ehos/ca.crt",
                 "https://#{pebble_host(namespace)}:15000/roots/0"
               ],
               "pebble-listener-ca"
             ) do
          {0, root} -> root
          _not_yet -> nil
        end
      end)

    File.write!(Path.join(dir, "pebble-root.pem"), root)
    root
  end

  @doc """
  The server's resolver, for the two names CoreDNS's rule leaves to it under each of `hosts`: a
  server block `<key>.server` in CoreDNS's custom configuration that sends them to Unbound.
  CoreDNS reads it at start, so it is restarted.
  """
  @spec coredns!(String.t(), [String.t()], ips()) :: :ok
  def coredns!(key, hosts, ips) do
    zones = Enum.map_join(hosts, " ", &"_acme-challenge.#{&1}:53 _acme-dns.#{&1}:53")

    server = """
    #{zones} {
        forward . #{ips.unbound}
    }
    """

    _ =
      kubectl!([
        "-n",
        "kube-system",
        "patch",
        "configmap",
        "coredns-custom",
        "--type=merge",
        "-p",
        Jason.encode!(%{"data" => %{"#{key}.server" => server}})
      ])

    _ = kubectl!(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])
    _ = kubectl!(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])
    :ok
  end

  @doc """
  A TLS handshake with this machine's port 443 for `host`, verified against `cacerts`, a PEM or a
  file: the peer's certificate, or why it failed.
  """
  @spec handshake(String.t(), String.t()) :: {:ok, binary()} | {:error, term()}
  def handshake(host, cacerts) do
    trust =
      if File.exists?(cacerts),
        do: [cacertfile: String.to_charlist(cacerts)],
        else: [cacerts: ders(cacerts)]

    case :ssl.connect(
           ~c"127.0.0.1",
           cluster().https_port,
           [
             verify: :verify_peer,
             server_name_indication: String.to_charlist(host),
             customize_hostname_check: [
               match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
             ]
           ] ++ trust,
           10_000
         ) do
      {:ok, socket} ->
        {:ok, certificate} = :ssl.peercert(socket)
        _ = :ssl.close(socket)
        {:ok, certificate}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "The DER of each certificate in `pem`."
  @spec ders(String.t()) :: [binary()]
  def ders(pem), do: for({:Certificate, der, _} <- :public_key.pem_decode(pem), do: der)

  @doc "A ConfigMap `name` in `namespace` with `data`, applied."
  @spec configmap!(String.t(), String.t(), map()) :: :ok
  def configmap!(namespace, name, data) do
    manifest = %{
      "apiVersion" => "v1",
      "kind" => "ConfigMap",
      "metadata" => %{"name" => name, "namespace" => namespace},
      "data" => data
    }

    path =
      Path.join(
        System.tmp_dir!(),
        "#{namespace}-#{name}-#{System.unique_integer([:positive])}.json"
      )

    File.write!(path, Jason.encode!(manifest))
    _ = kubectl!(["apply", "-f", path])
    _ = File.rm(path)
    :ok
  end

  @doc "A Deployment of one `container` in `namespace`, applied and rolled out."
  @spec deployment!(String.t(), String.t(), map(), [map()], Path.t()) :: :ok
  def deployment!(namespace, name, container, volumes, dir) do
    manifest = %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => %{"name" => name, "namespace" => namespace},
      "spec" => %{
        "selector" => %{"matchLabels" => %{"app" => name}},
        "template" => %{
          "metadata" => %{"labels" => %{"app" => name}},
          "spec" => %{
            "automountServiceAccountToken" => false,
            "containers" => [Map.put(container, "name", name)],
            "volumes" => volumes
          }
        }
      }
    }

    _ = kubectl!(["apply", "-f", write!(manifest, dir)])
    _ = kubectl!(["-n", namespace, "rollout", "status", "deployment/#{name}", "--timeout=3m"])
    :ok
  end

  @doc """
  Runs curl once in a pod of `namespace`, with the ConfigMap `ca` at /etc/ehos, and returns its
  exit status and what it printed. A `host` under `*.localhost`, which curl would send to loopback
  itself (RFC 6761), is resolved by the pod's resolver first and curl sent there.
  """
  @spec curl(String.t(), String.t(), String.t() | nil, [String.t()], String.t()) ::
          {non_neg_integer(), String.t()}
  def curl(namespace, name, host, args, ca \\ "ehos-ca") do
    pod = "#{name}-#{System.unique_integer([:positive])}"

    connect =
      if host,
        do:
          "ip=$(getent hosts #{host} | cut -d ' ' -f 1); " <>
            ~s(set -- --connect-to "#{host}:443:$ip:443" "$@";),
        else: ""

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod, "namespace" => namespace},
      "spec" => %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 100,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "curl",
            "image" => @curl,
            "command" => [
              "sh",
              "-c",
              connect <> ~S( exec curl --silent --show-error --fail --max-time 20 "$@"),
              "probe" | args
            ],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "readOnlyRootFilesystem" => true,
              "capabilities" => %{"drop" => ["ALL"]}
            },
            "volumeMounts" => [%{"name" => "ca", "mountPath" => "/etc/ehos", "readOnly" => true}]
          }
        ],
        "volumes" => [%{"name" => "ca", "configMap" => %{"name" => ca, "optional" => true}}]
      }
    }

    path = Path.join(System.tmp_dir!(), "#{namespace}-#{pod}.json")
    File.write!(path, Jason.encode!(manifest))
    _ = kubectl!(["apply", "-f", path])
    _ = File.rm(path)

    _ =
      kubectl!([
        "-n",
        namespace,
        "wait",
        "pod/#{pod}",
        "--for=jsonpath={.status.containerStatuses[0].state.terminated.reason}",
        "--timeout=3m"
      ])

    status =
      kubectl!([
        "-n",
        namespace,
        "get",
        "pod",
        pod,
        "-o",
        "jsonpath={.status.containerStatuses[0].state.terminated.exitCode}"
      ])

    output = kubectl!(["-n", namespace, "logs", pod])
    _ = Ehos.ClusterCase.kubectl(["-n", namespace, "delete", "pod", pod, "--wait=false"])
    {String.to_integer(status), output}
  end
end
