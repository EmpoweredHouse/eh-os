defmodule Ehos.ClusterAcme do
  @moduledoc """
  What the cluster tests of public certificates (D-158) run in place of Let's Encrypt and the
  company's DNS, in a namespace of the test's own: Pebble, Let's Encrypt's test server, under a CA
  of the test's own; and Unbound, which holds the company's records for each host as a zone and
  follows the CNAME of the console's challenge into acme-dns's zone, which a stub zone sends to
  acme-dns. CoreDNS sends the two names its own rule leaves out of each host to Unbound, as a
  server's resolver would send them to the internet. Pebble does not check CAA records.

  It also holds what those tests do around them: the chart's values for public certificates
  against Pebble, the installer as it runs against the cluster, the issuer of a certificate, a wait
  until Traefik serves one, and the steps that put the cluster back.

  For a domain the company maps to an application (D-155), Unbound also holds the company's zone
  of that domain, and a second Unbound, `authority!/3`, answers as the zones' authoritative name
  server, which the governance plane's DNS check asks with no recursion.

  test/cluster/public_certificates_test.exs, mapped_domains_test.exs, mapped_domain_flow_test.exs
  and move_test.exs share it, with `Ehos.ClusterRelease` for the release and `Ehos.ClusterBrowser`
  for a person's requests (#1311). Nothing here prints a key or a credential.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase,
    only: [await: 3, cluster: 0, kubectl: 1, kubectl!: 1, namespace: 0, write!: 2]

  import ExUnit.Assertions, only: [assert: 2, flunk: 1]

  alias EhosPlatform.Install
  alias EhosPlatform.PublicCertificates

  @pebble "ghcr.io/letsencrypt/pebble:2.10.1@sha256:ddf230642b1a584f519f32e347de1b05a6e4c1f6c35c1863b33effeab5f78199"
  # Unbound 1.26.2, by the digest of its index of 21 October 2026.
  @unbound "klutchell/unbound@sha256:50cbeb32b5838a829a7226b19cb151f9535bd7f9f3190f950780f452fe807478"
  @curl "curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777"
  @acme_dns_namespace "ehos-acme-dns"
  @dns_ports [
    %{"name" => "dns-udp", "port" => 53, "protocol" => "UDP"},
    %{"name" => "dns-tcp", "port" => 53, "protocol" => "TCP"}
  ]
  # cert-manager v1.21.2's, which the chart's policy holds the solver's pod to.
  @solver "quay.io/jetstack/cert-manager-acmesolver@sha256:699b40d622211ab7accad8a21b04c5fbaa1841ef7a12621e8de492dbe27b2503"
  @console_issuer "ehos-acme-console"
  @addresses_issuer "ehos-acme-addresses"
  @console_tls "ehos-governance-tls"

  @typedoc "The cluster addresses of acme-dns, Unbound and Traefik, which the zones name."
  @type ips :: %{acme_dns: String.t(), unbound: String.t(), traefik: String.t()}

  @doc "Pebble's address in the cluster, in `namespace`."
  @spec pebble_host(String.t()) :: String.t()
  def pebble_host(namespace), do: "pebble.#{namespace}.svc.cluster.local"

  @doc "The URL of Pebble's ACME directory in `namespace`, as cert-manager reaches it."
  @spec directory(String.t()) :: String.t()
  def directory(namespace), do: "https://#{pebble_host(namespace)}:14000/dir"

  @doc "The image of cert-manager's HTTP-01 solver that the chart's policy admits."
  @spec solver_image() :: String.t()
  def solver_image, do: @solver

  @doc "Where `root!/2` writes Pebble's root in `dir`."
  @spec root_file(Path.t()) :: Path.t()
  def root_file(dir), do: Path.join(dir, "pebble-root.pem")

  @doc """
  What the installer gives the chart for public certificates against Pebble in `namespace`, under
  the listener's CA `pebble_ca`, each certificate from its ACME account, and with Pebble's root,
  which `root!/2` wrote in `dir`, as what workloads trust: helm's flags, over the values the release
  has.
  """
  @spec chart_values(String.t(), Path.t(), Path.t()) :: [String.t()]
  def chart_values(namespace, pebble_ca, dir) do
    PublicCertificates.chart_values(
      server: directory(namespace),
      ca_bundle: pebble_ca,
      solver_image: @solver
    ) ++
      [
        "--set",
        "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@console_issuer}",
        "--set",
        "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@addresses_issuer}",
        "--set-file",
        "environments.caCertificate=#{root_file(dir)}"
      ]
  end

  @doc "The installer as it runs against the test cluster, for the console at `host`."
  @spec installer(String.t()) :: Install.t()
  def installer(host) do
    %Install{
      context: Ehos.ClusterRelease.context(),
      host: host,
      source: EhosPlatform.Source.checkout(File.cwd!()),
      runner: EhosPlatform.CommandRunnerImpl,
      server_command: "mix ehos.cluster"
    }
  end

  @doc """
  Waits up to three minutes for each of `namespaces` to be gone: a run soon after another finds
  them still going. Fails the test with kubectl's output otherwise.
  """
  @spec await_gone!([String.t()]) :: :ok
  def await_gone!(namespaces) do
    for namespace <- namespaces do
      case kubectl(["wait", "--for=delete", "namespace/#{namespace}", "--timeout=3m"]) do
        {_output, 0} -> :ok
        {output, _status} -> flunk("#{namespace} from an earlier run is still going:\n#{output}")
      end
    end

    :ok
  end

  @doc """
  The issuer cert-manager names on the Secret `name` in `namespace`, the one that issued the
  certificate it holds; `nil` when there is no such Secret.
  """
  @spec secret_issuer(String.t(), String.t()) :: String.t() | nil
  def secret_issuer(namespace, name) do
    case kubectl([
           "-n",
           namespace,
           "get",
           "secret",
           name,
           "-o",
           ~S'jsonpath={.metadata.annotations.cert-manager\.io/issuer-name}'
         ]) do
      {issuer, 0} -> issuer
      _missing -> nil
    end
  end

  @doc "Whether the console's Certificate is ready and its Secret holds one `issuer` issued."
  @spec console_issued_by?(String.t()) :: boolean()
  def console_issued_by?(issuer) do
    secret_issuer(namespace(), @console_tls) == issuer and
      kubectl([
        "-n",
        namespace(),
        "get",
        "certificate",
        @console_tls,
        "-o",
        ~S'jsonpath={.status.conditions[?(@.type=="Ready")].status}'
      ]) == {"True", 0}
  end

  @doc """
  The handshake for `host` verified with `cacerts`, as `handshake/2` makes it, retried each second
  until it verifies or `timeout` milliseconds (two minutes by default) have passed; the last answer
  when none verified. A Certificate ready, Traefik serves its own default certificate for the host
  until it loads the Secret cert-manager wrote (#1348). The bound is a deadline, not a count of
  attempts: a handshake that stalls takes its own 10 s each time.
  """
  @spec await_served(String.t(), String.t(), pos_integer()) :: {:ok, binary()} | {:error, term()}
  def await_served(host, cacerts, timeout \\ :timer.minutes(2)) do
    served_by(host, cacerts, System.monotonic_time(:millisecond) + timeout)
  end

  defp served_by(host, cacerts, deadline) do
    answer = handshake(host, cacerts)

    if match?({:ok, _certificate}, answer) or System.monotonic_time(:millisecond) >= deadline do
      answer
    else
      Process.sleep(1_000)
      served_by(host, cacerts, deadline)
    end
  end

  @typedoc "A step of a test's restore: what it does, and what it printed with its exit status."
  @type step :: {String.t(), {String.t(), non_neg_integer()}}

  @doc """
  The steps that take the server block `<key>.server` and the rules `<key>.override`, which
  `coredns!/4` wrote, out of CoreDNS's custom configuration, and restart CoreDNS so it reads that.
  """
  @spec coredns_removed(String.t()) :: [step()]
  def coredns_removed(key) do
    [
      {"CoreDNS's server block and rules removed",
       kubectl([
         "-n",
         "kube-system",
         "patch",
         "configmap",
         "coredns-custom",
         "--type=merge",
         "-p",
         Jason.encode!(%{"data" => %{"#{key}.server" => nil, "#{key}.override" => nil}})
       ])},
      {"CoreDNS restarted",
       kubectl(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])},
      {"CoreDNS rolled out",
       kubectl(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])}
    ]
  end

  @doc """
  The steps that remove what the installer made for public certificates: the Secrets of the two
  ACME accounts and of acme-dns's, the two ACME ClusterIssuers with the objects in `also` (each
  `kind/name`), and the namespaces of acme-dns and of the test's own stand-ins, `namespace`.
  """
  @spec accounts_removed(String.t(), [String.t()]) :: [step()]
  def accounts_removed(namespace, also \\ []) do
    [
      {"the accounts' Secrets removed",
       kubectl([
         "-n",
         "cert-manager",
         "delete",
         "secret",
         @console_issuer,
         @addresses_issuer,
         "ehos-acme-dns",
         "--ignore-not-found"
       ])},
      {"the ACME ClusterIssuers removed",
       kubectl(
         [
           "delete",
           "clusterissuer/#{@console_issuer}",
           "clusterissuer/#{@addresses_issuer}"
           | also
         ] ++ ["--ignore-not-found"]
       )},
      {"#{namespace} removed", kubectl(["delete", "namespace", namespace, "--wait=false"])},
      {"#{@acme_dns_namespace} removed",
       kubectl(["delete", "namespace", @acme_dns_namespace, "--wait=false"])}
    ]
  end

  # A restore's worst case: a helm rollback of up to ten minutes, CoreDNS's rollout of up to two,
  # and a wait of up to five for the console's certificate, with room for the steps between.
  @restore_timeout :timer.minutes(20)

  @doc """
  The bound, in milliseconds, that the run must give a module's `on_exit` callbacks, in which each
  module restores the cluster: ExUnit runs them under the run's `timeout`, not the module's
  `@moduletag timeout`, and that is 60 s unless `mix test --timeout` says otherwise, or none under
  `--trace` (#1447).
  """
  @spec restore_timeout() :: pos_integer()
  def restore_timeout, do: @restore_timeout

  @doc """
  Fails the module, before it changes the cluster, when the run gives its restore less than
  `restore_timeout/0`: ExUnit would stop the restore partway and leave the cluster changed for the
  next module.
  """
  @spec assert_restore_time!() :: :ok
  def assert_restore_time! do
    config = ExUnit.configuration()

    assert restore_time?(config),
           "a restore can take #{div(restore_timeout(), 60_000)} minutes and the run gives it " <>
             "#{config[:timeout]} ms: run " <>
             "`mix test --only public_certificates --timeout #{restore_timeout()}`"

    :ok
  end

  @doc false
  # Whether a run with ExUnit's `config` gives a restore `restore_timeout/0`. Under `--trace`
  # ExUnit runs every callback with no bound, whatever `:timeout` says. Public for its test only.
  @spec restore_time?(keyword()) :: boolean()
  def restore_time?(config) do
    config[:trace] == true or config[:timeout] == :infinity or
      config[:timeout] >= restore_timeout()
  end

  @doc "What each of `steps` that failed printed, under what it does."
  @spec failures([step()]) :: [String.t()]
  def failures(steps),
    do: for({what, {output, status}} <- steps, status != 0, do: "#{what}:\n#{output}")

  @doc """
  Fails the test with `failures` when there are any, after every step has run, so the cluster is
  never left changed unsaid.
  """
  @spec assert_restored!([String.t()]) :: :ok
  def assert_restored!(failures) do
    assert failures == [], "the cluster was not restored:\n" <> Enum.join(failures, "\n")
    :ok
  end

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
    unbound = service!(namespace, "unbound", @dns_ports, dir)

    _pebble =
      service!(
        namespace,
        "pebble",
        [
          %{"name" => "acme", "port" => 14_000, "protocol" => "TCP"},
          %{"name" => "management", "port" => 15_000, "protocol" => "TCP"}
        ],
        dir
      )

    %{
      acme_dns: cluster_ip(@acme_dns_namespace, "acme-dns"),
      unbound: unbound,
      traefik: cluster_ip("ehos-ingress", "traefik")
    }
  end

  @doc """
  The Service of the authoritative name server `authority!/3` runs in `namespace`, before it runs,
  since the zones it answers name its address: returns that address.
  """
  @spec authority_service!(String.t(), Path.t()) :: String.t()
  def authority_service!(namespace, dir), do: service!(namespace, "authority", @dns_ports, dir)

  defp service!(namespace, name, ports, dir) do
    service = %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => name, "namespace" => namespace},
      "spec" => %{"selector" => %{"app" => name}, "ports" => ports}
    }

    _ = kubectl!(["apply", "-f", write!(service, dir)])
    cluster_ip(namespace, name)
  end

  defp cluster_ip(namespace, name),
    do: kubectl!(["-n", namespace, "get", "service", name, "-o", "jsonpath={.spec.clusterIP}"])

  @doc """
  Unbound in `namespace`, with the company's records for each host of `zones`, a map of each host
  to acme-dns's name for its challenge: the two A records point at Traefik, since inside the
  cluster that is where the server's address leads. `domains` maps each other zone of the
  company's, such as the domain a mapping is under, to its zone file, which Unbound resolves
  through as it does the hosts'.
  """
  @spec unbound!(String.t(), ips(), %{String.t() => String.t()}, Path.t(), %{
          String.t() => String.t()
        }) :: :ok
  def unbound!(namespace, ips, zones, dir, domains \\ %{}) do
    host_files =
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
      for name <- Map.keys(zones) ++ Map.keys(domains), into: "" do
        """
          domain-insecure: "#{name}."
        """
      end

    authorities =
      for {host, _challenge} <- zones, into: "" do
        auth_zone(host, upstream: true) <>
          """
          stub-zone:
            name: "_acme-dns.#{host}."
            stub-addr: #{ips.acme_dns}
          """
      end

    domain_zones = Enum.map_join(Map.keys(domains), &auth_zone(&1, upstream: true))
    files = Map.merge(host_files, Map.new(domains, fn {name, zone} -> {"#{name}.zone", zone} end))
    config = unbound_server("allow", Map.keys(domains)) <> hosts <> authorities <> domain_zones

    configmap!(namespace, "unbound", Map.put(files, "unbound.conf", config))

    unbound_deployment!(namespace, "unbound", dir)
  end

  @doc """
  A second Unbound in `namespace`, at the Service `authority_service!/2` made: the authoritative
  name server of each zone of `zones`, a map of each zone's name to its file. It answers questions
  with no recursion, as a DNS provider's name servers do, and resolves nothing.
  """
  @spec authority!(String.t(), %{String.t() => String.t()}, Path.t()) :: :ok
  def authority!(namespace, zones, dir) do
    files = Map.new(zones, fn {name, zone} -> {"#{name}.zone", zone} end)

    config =
      unbound_server("allow_snoop", Map.keys(zones)) <>
        Enum.map_join(Map.keys(zones), &auth_zone(&1, upstream: false))

    configmap!(namespace, "authority", Map.put(files, "unbound.conf", config))
    unbound_deployment!(namespace, "authority", dir)
  end

  # Unbound leaves out of DNS the names RFC 6761 reserves, `localhost.` and `test.` among them,
  # unless told otherwise for each.
  defp unbound_server(access, names) do
    reserved =
      names
      |> Enum.map(&(&1 |> String.split(".") |> List.last()))
      |> Enum.concat(["localhost"])
      |> Enum.uniq()
      |> Enum.map_join(&"  local-zone: \"#{&1}.\" nodefault\n")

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
      access-control: 0.0.0.0/0 #{access}
      do-ip6: no
      qname-minimisation: no
      module-config: "iterator"
      cache-max-negative-ttl: 1
    """ <> reserved
  end

  # A zone Unbound holds: for its own resolution (`upstream: true`), following a CNAME out of it as
  # a resolver would, or for the questions it is asked, as the zone's authoritative name server.
  defp auth_zone(name, upstream: upstream?) do
    """
    auth-zone:
      name: "#{name}."
      zonefile: "/etc/unbound/#{name}.zone"
      for-downstream: #{if upstream?, do: "no", else: "yes"}
      for-upstream: #{if upstream?, do: "yes", else: "no"}
      fallback-enabled: no
    """
  end

  defp unbound_deployment!(namespace, name, dir) do
    deployment!(
      namespace,
      name,
      %{
        "image" => @unbound,
        "args" => ["-d", "-c", "/etc/unbound/unbound.conf"],
        "volumeMounts" => [%{"name" => "config", "mountPath" => "/etc/unbound"}]
      },
      [%{"name" => "config", "configMap" => %{"name" => name}}],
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

    File.write!(root_file(dir), root)
    root
  end

  @doc """
  The server's resolver, for the two names CoreDNS's rule leaves to it under each of `hosts`: a
  server block `<key>.server` in CoreDNS's custom configuration that sends them to Unbound.
  CoreDNS reads it at start, so it is restarted.

  Options, for a domain the company maps to an application (D-155):

    * `domains:` — zones of the company's sent to Unbound whole, as the internet's DNS answers
      them;
    * `above:` — `{zone, name_server}`: the zone that holds the console's host, whose `SOA` and
      `NS` records CoreDNS answers itself, naming `name_server`, in rules `<key>.override` of its
      own server block. CoreDNS's rule sends every name under the host to Traefik, so the zone
      above it is where the DNS check of a mapped domain finds the name servers of
      `edge.<host>`, as it would on a server (`Ehos.Installation.Domain.Check`).
  """
  @spec coredns!(String.t(), [String.t()], ips(), keyword()) :: :ok
  def coredns!(key, hosts, ips, opts \\ []) do
    zones =
      Enum.map(hosts, &"_acme-challenge.#{&1}:53 _acme-dns.#{&1}:53") ++
        Enum.map(Keyword.get(opts, :domains, []), &"#{&1}:53")

    server = """
    #{Enum.join(zones, " ")} {
        forward . #{ips.unbound}
    }
    """

    data =
      case Keyword.get(opts, :above) do
        nil ->
          %{"#{key}.server" => server}

        {zone, name_server} ->
          %{"#{key}.server" => server, "#{key}.override" => above(zone, name_server)}
      end

    _ =
      kubectl!([
        "-n",
        "kube-system",
        "patch",
        "configmap",
        "coredns-custom",
        "--type=merge",
        "-p",
        Jason.encode!(%{"data" => data})
      ])

    _ = kubectl!(["-n", "kube-system", "rollout", "restart", "deployment/coredns"])
    _ = kubectl!(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])
    :ok
  end

  # The zone's own SOA and NS records, and nothing else: every other name, and every other question
  # at the zone, falls through to the rest of the server block.
  defp above(zone, name_server) do
    # `[.]`, since the Corefile's quotes would take a backslash for an escape.
    pattern = "^" <> String.replace(zone, ".", "[.]") <> "[.]$"

    for {type, data} <- [
          {"SOA", "#{name_server}. hostmaster.#{zone}. 1 3600 600 86400 60"},
          {"NS", "#{name_server}."}
        ],
        into: "" do
      """
      template IN #{type} #{zone} {
          match "#{pattern}"
          answer "#{zone}. 60 IN #{type} #{data}"
          fallthrough
      }
      """
    end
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
