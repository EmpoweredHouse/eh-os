defmodule Ehos.Dev.Cluster do
  @moduledoc """
  A local Kubernetes cluster with EHOS installed from its distribution chart (D-27).

  The cluster is k3d's, described by `deploy/k3d/ehos.yaml`: its name, the port the ingress is
  published on and the registry the image is pushed to are read from that file, so there is one
  place to change them. Everything runs through `Ehos.Dev.CommandRunner`, and every `helm` and
  `kubectl` call names the cluster's context, so no other cluster is ever touched.

  EHOS answers on `https://ehos.localhost`, on this machine and inside the cluster (D-45), and each
  application at `https://<name>.<environment>.ehos.localhost` (D-55). Their certificates come
  from cert-manager and a CA of the cluster's own, and a CoreDNS rule gives pods the same names
  (D-62).

    * `up/1` creates the cluster (after checking its ports are free), installs the CloudNativePG
      operator EHOS needs (D-30), installs cert-manager with the cluster's CA and the CoreDNS rule
      (D-45), and trust-manager, which copies CA certificates into environments (D-59), then
      deploys;
    * `deploy/1` builds the image, pushes it to the cluster's registry, writes the CA's
      certificate to `_build/k3d/ca.crt`, and installs the packaged chart with that image's digest
      and that certificate for environments, waiting until everything is ready and the console's
      certificate is issued. When `ehos-system` holds the Secret `ehos-pull-credential`, which the
      developer creates, the chart gives it to environments as their pull credential (D-55);
    * `down/1` deletes the cluster and its registry;
    * `status/1` shows EHOS's pods.

  Each returns `{:ok, message}` or `{:error, message}`, where the message says what to do next.
  """

  alias Ehos.Dev.CommandRunner
  alias Ehos.Dev.TmpDir

  @config_file "deploy/k3d/ehos.yaml"
  @local_ca "deploy/k3d/local-ca.yaml"
  @coredns_custom "deploy/k3d/coredns-custom.yaml"
  @ca_file "_build/k3d/ca.crt"
  @secret_dir "_build/ehos-build"
  @chart "deploy/charts/ehos"
  @host "ehos.localhost"
  @namespace "ehos-system"

  # D-30: CloudNativePG is a prerequisite release, pinned here.
  @cnpg_repo "https://cloudnative-pg.github.io/charts"
  @cnpg_version "0.29.1"

  # D-45: cert-manager is a prerequisite of the local cluster, not of the chart. Its chart is pulled
  # by the digest of v1.21.2's OCI artifact, so what installs is exactly what was checked.
  @cert_manager_version "v1.21.2"
  @cert_manager_chart "oci://quay.io/jetstack/charts/cert-manager@sha256:634dce9c13b56677a2c05e2ab76c312d0be2664022d5dd05815da67e1fd5f610"
  @cert_manager_namespace "cert-manager"

  # D-59: trust-manager copies the data CA's certificate, and EHOS's, into every environment's
  # namespace. Its trust namespace is cert-manager's, where the data CA's key is kept; it writes
  # ConfigMaps only, and installs no public trust bundle, which nothing here uses.
  @trust_manager_version "v0.25.0"
  @trust_manager_chart "oci://quay.io/jetstack/charts/trust-manager@sha256:ef4540d4c3b7eb8cd498e3420aa5171ccc7434b7fa5e3168f1218d22906dbecb"
  # D-62: the CA's Certificate and Secret, in cert-manager's namespace, and the ClusterIssuer that
  # signs from it (deploy/k3d/local-ca.yaml).
  @ca_name "ehos-local-ca"
  # The pull credential a developer may create in EHOS's namespace for a private registry.
  @pull_credential "ehos-pull-credential"
  # The Secret cert-manager issues the console's certificate into, named in the Ingress.
  @tls_secret "ehos-governance-tls"

  @enforce_keys [:name, :https_port, :registry, :registry_port]
  defstruct @enforce_keys

  @typedoc "What `deploy/k3d/ehos.yaml` says about the cluster."
  @type t :: %__MODULE__{
          name: String.t(),
          https_port: pos_integer(),
          registry: String.t(),
          registry_port: pos_integer()
        }

  @typedoc "The outcome of a command, with a sentence a developer can act on."
  @type result :: {:ok | :error, String.t()}

  @doc """
  Reads a k3d configuration: the cluster's name, the host port of the load balancer's HTTPS
  mapping, and the registry it creates.

      iex> Ehos.Dev.Cluster.parse_config(\"""
      ...> metadata: {name: ehos}
      ...> ports: [{port: "443:443", nodeFilters: [loadbalancer]}]
      ...> registries: {create: {name: k3d-ehos-registry.localhost, hostPort: "5111"}}
      ...> \""")
      %Ehos.Dev.Cluster{name: "ehos", https_port: 443, registry: "k3d-ehos-registry.localhost", registry_port: 5111}
  """
  @spec parse_config(String.t()) :: t()
  def parse_config(contents) do
    config = YamlElixir.read_from_string!(contents)

    %__MODULE__{
      name: string!(config, ["metadata", "name"]),
      https_port: https_port!(config),
      registry: string!(config, ["registries", "create", "name"]),
      registry_port: port!(config, ["registries", "create", "hostPort"])
    }
  end

  # A mistake in the file is reported with the field it is in, not as a MatchError. D-45: the
  # host's port is 443 because pods reach Traefik on 443, and the issuer's URL must be the same
  # string on this machine and in the cluster.
  defp https_port!(config) do
    mappings =
      for %{"port" => mapping, "nodeFilters" => filters} <- List.wrap(config["ports"]),
          "loadbalancer" in List.wrap(filters),
          [host, "443"] <- [String.split(to_string(mapping), ":")],
          do: host

    case mappings do
      ["443"] ->
        443

      _other ->
        invalid!(
          "ports",
          "one load balancer mapping, 443:443, so that https://#{@host} is the same URL in the " <>
            "cluster (D-45)"
        )
    end
  end

  defp string!(config, path) do
    case get_in(config, path) do
      value when is_binary(value) and value != "" -> value
      _other -> invalid!(Enum.join(path, "."), "a name")
    end
  end

  defp port!(config, path) when is_list(path),
    do: port!(get_in(config, path), Enum.join(path, "."))

  defp port!(port, _field) when is_integer(port) and port in 1..65_535, do: port

  defp port!(port, field) when is_binary(port) do
    case Integer.parse(port) do
      {number, ""} -> port!(number, field)
      _other -> invalid!(field, "a port number")
    end
  end

  defp port!(_port, field), do: invalid!(field, "a port number")

  @spec invalid!(String.t(), String.t()) :: no_return()
  defp invalid!(field, expected),
    do: raise(ArgumentError, "#{@config_file}: `#{field}` must be #{expected}")

  @doc "The cluster `#{@config_file}` describes."
  @spec read_config() :: t()
  def read_config, do: parse_config(File.read!(@config_file))

  @doc "The host name the console answers on through the cluster's ingress."
  @spec host() :: String.t()
  def host, do: @host

  @doc "The kubeconfig context k3d gives the cluster."
  @spec context(t()) :: String.t()
  def context(cluster), do: "k3d-" <> cluster.name

  @doc """
  The address EHOS answers on once `up/1` or `deploy/1` has finished, on this machine and inside
  the cluster. It is also the issuer of every credential EHOS signs there.
  """
  @spec url(t()) :: String.t()
  def url(%__MODULE__{https_port: 443}), do: "https://#{@host}"

  @doc "The k3d configuration that describes the cluster."
  @spec config_file() :: Path.t()
  def config_file, do: @config_file

  @doc "Where `deploy/1` writes the certificate of the cluster's CA."
  @spec ca_file() :: Path.t()
  def ca_file, do: @ca_file

  @doc """
  The certificate of the cluster's CA, in PEM, read from the cluster. Its key is never read.

  Options: `:runner` and `:config`, as for `up/1`.
  """
  @spec ca_certificate(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def ca_certificate(opts \\ []) do
    {cluster, runner, _progress} = setup(opts)
    read_ca_certificate(cluster, runner)
  end

  @doc """
  Creates the cluster unless it exists, installs CloudNativePG, and deploys EHOS.

  ## Options

    * `:runner` — the `Ehos.Dev.CommandRunner` to use. Defaults to running real programs.
    * `:config` — the contents of the k3d configuration. Defaults to reading `#{@config_file}`.
    * `:port_free?` — a function telling whether a TCP port on this machine is free. Defaults to
      `port_free?/2` with its defaults, which for a privileged port such as 443 can only see
      listeners reachable on loopback.
    * `:progress` — a function called with a line describing each step before it runs.
    * `:ca_file` — where `deploy/1` writes the CA's certificate. Defaults to `#{@ca_file}`.
    * `:github_token` — a GitHub token that may read EmpoweredHouse/ehos-tools, which the image's
      build fetches `ehos_design` from (D-72). Defaults to `GITHUB_TOKEN`; without either, the
      token of the GitHub CLI, from `gh auth token`.
    * `:secret_dir` — where the token is written for `docker build`, while it runs. Defaults to
      `#{@secret_dir}`.
  """
  @spec up(keyword()) :: result()
  def up(opts \\ []) do
    {cluster, runner, progress} = setup(opts)
    port_free? = Keyword.get(opts, :port_free?, &port_free?/1)

    # The token is looked up first, so that its absence is said before minutes of installing.
    with {:ok, token} <- github_token(opts, runner),
         :ok <- create(cluster, runner, progress, port_free?),
         :ok <- install_cloudnativepg(cluster, runner, progress),
         :ok <- install_cert_manager(cluster, runner, progress),
         :ok <- install_trust_manager(cluster, runner, progress),
         :ok <- create_local_ca(cluster, runner, progress),
         :ok <- name_ehos_in_cluster(cluster, runner, progress) do
      deploy(Keyword.put(opts, :github_token, token))
    end
  end

  @doc """
  Builds the image, pushes it to the cluster's registry, and installs or upgrades EHOS with it.

  Same options as `up/1`.
  """
  @spec deploy(keyword()) :: result()
  def deploy(opts \\ []) do
    {cluster, runner, progress} = setup(opts)

    ca_file = Keyword.get(opts, :ca_file, @ca_file)

    with :ok <- require_cluster(cluster, runner),
         {:ok, token} <- github_token(opts, runner),
         {:ok, digest} <-
           build_ehos(
             cluster,
             runner,
             progress,
             token,
             Keyword.get(opts, :secret_dir, @secret_dir)
           ),
         # D-59: the chart gives environments the CA's certificate, so it is read first.
         :ok <- write_ca_certificate(cluster, runner, ca_file),
         pull? = pull_credential?(cluster, runner),
         :ok <- install_ehos(cluster, runner, progress, digest, ca_file, pull?),
         :ok <- wait_for_certificate(cluster, runner, progress, @namespace, @tls_secret) do
      {:ok,
       "EHOS is running at #{url(cluster)} (image #{digest}). Its certificate is signed by the " <>
         "cluster's CA, in #{ca_file}"}
    end
  end

  @doc """
  `:ok` when the cluster exists and serves `https://ehos.localhost` (D-45), or what to do instead.
  Same options as `up/1`.
  """
  @spec require_cluster(keyword()) :: :ok | {:error, String.t()}
  def require_cluster(opts) do
    {cluster, runner, _progress} = setup(opts)
    require_cluster(cluster, runner)
  end

  @doc "Deletes the cluster and its registry. Same options as `up/1`."
  @spec down(keyword()) :: result()
  def down(opts \\ []) do
    {cluster, runner, progress} = setup(opts)
    progress.("Deleting the cluster #{cluster.name}")

    with :ok <- run(runner, "k3d", ["cluster", "delete", "--config", @config_file]) do
      {:ok, "The cluster #{cluster.name} and its registry are deleted"}
    end
  end

  @doc "Shows EHOS's pods, or says that there is no cluster. Same options as `up/1`."
  @spec status(keyword()) :: result()
  def status(opts \\ []) do
    {cluster, runner, _progress} = setup(opts)

    if exists?(cluster, runner) do
      case runner.run("kubectl", ["--context", context(cluster), "get", "pods", "-n", @namespace]) do
        {output, 0} -> {:ok, "#{url(cluster)}\n" <> output}
        result -> failure("kubectl", result)
      end
    else
      {:ok, "There is no cluster #{cluster.name}. Run `mix ehos.cluster up`"}
    end
  end

  @doc """
  Whether nothing on this machine listens on TCP `port`, on any IPv4 or IPv6 address.

  The cluster publishes its ports on every address, so a listener anywhere would make k3d fail
  later and less clearly.

  A port below 1024, such as 443 (D-45), may be one this user is not allowed to listen on, as on
  Linux without privileges, while Docker's daemon, which publishes it, is. Whether something
  listens there is then asked by connecting to the loopback addresses, which finds a listener on
  every address or on loopback, but not one bound only to another interface. Only a refused
  connection counts as free; a timeout or any other error counts as taken.

  `listen` is `:gen_tcp.listen/2` unless a test gives another, as `connect` is
  `:gen_tcp.connect/4`.
  """
  @spec port_free?(:inet.port_number(), keyword()) :: boolean()
  def port_free?(port, opts \\ []) do
    listen = Keyword.get(opts, :listen, &:gen_tcp.listen/2)
    connect = Keyword.get(opts, :connect, &:gen_tcp.connect/4)

    free_on?(port, :inet, listen, connect) and free_on?(port, :inet6, listen, connect)
  end

  # Loopback answers in well under a millisecond; this only bounds a probe that nothing answers.
  @probe_timeout 250

  defp free_on?(port, family, listen, connect) do
    case listen.(port, listen_options(family)) do
      {:ok, socket} ->
        :ok = :gen_tcp.close(socket)
        true

      {:error, :eacces} ->
        probe(family, connect.(loopback(family), port, [family, active: false], @probe_timeout))

      # A machine without IPv6 has nothing listening on it.
      {:error, reason} when family == :inet6 and reason in [:eafnosupport, :eaddrnotavail] ->
        true

      {:error, _reason} ->
        false
    end
  end

  defp listen_options(:inet), do: [:inet, ip: {0, 0, 0, 0}, reuseaddr: false]

  defp listen_options(:inet6),
    do: [:inet6, ip: {0, 0, 0, 0, 0, 0, 0, 0}, ipv6_v6only: true, reuseaddr: false]

  defp loopback(:inet), do: {127, 0, 0, 1}
  defp loopback(:inet6), do: {0, 0, 0, 0, 0, 0, 0, 1}

  # Only a refused connection shows that nothing listens. For IPv6, a loopback address the machine
  # does not have shows it too; anything else, a timeout included, cannot tell and counts as taken.
  defp probe(_family, {:error, :econnrefused}), do: true

  defp probe(:inet6, {:error, reason})
       when reason in [:enetunreach, :eaddrnotavail, :ehostunreach, :eafnosupport],
       do: true

  defp probe(_family, {:error, _unknown}), do: false

  defp probe(_family, {:ok, socket}) do
    :ok = :gen_tcp.close(socket)
    false
  end

  defp setup(opts) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(@config_file) end)
      |> parse_config()

    runner = Keyword.get(opts, :runner, CommandRunner.System)
    progress = Keyword.get(opts, :progress, fn _line -> :ok end)
    {cluster, runner, progress}
  end

  defp create(cluster, runner, progress, port_free?) do
    if exists?(cluster, runner) do
      progress.("The cluster #{cluster.name} exists; keeping it")
      require_https(cluster, runner)
    else
      case Enum.reject([cluster.https_port, cluster.registry_port], port_free?) do
        [] ->
          progress.("Creating the cluster #{cluster.name} (#{@config_file})")
          run(runner, "k3d", ["cluster", "create", "--config", @config_file])

        [taken | _] ->
          {:error,
           "Port #{taken} is in use, or could not be checked, and the cluster needs it " <>
             "(#{@config_file}). Stop whatever listens on it, then run this again"}
      end
    end
  end

  defp install_cloudnativepg(cluster, runner, progress) do
    progress.("Installing CloudNativePG (chart #{@cnpg_version})")

    run(runner, "helm", [
      "upgrade",
      "--install",
      "cnpg",
      "cloudnative-pg",
      "--repo",
      @cnpg_repo,
      "--version",
      @cnpg_version,
      "--namespace",
      "cnpg-system",
      "--create-namespace",
      "--wait",
      "--kube-context",
      context(cluster)
    ])
  end

  defp install_cert_manager(cluster, runner, progress) do
    progress.("Installing cert-manager (chart #{@cert_manager_version})")

    run(runner, "helm", [
      "upgrade",
      "--install",
      "cert-manager",
      @cert_manager_chart,
      "--namespace",
      @cert_manager_namespace,
      "--create-namespace",
      "--set",
      "crds.enabled=true",
      # D-62: a certificate's Secret belongs to its Certificate, which an Ingress's belongs to, so
      # a route removed takes its key with it, whoever removes it.
      "--set",
      "enableCertificateOwnerRef=true",
      "--wait",
      "--kube-context",
      context(cluster)
    ])
  end

  defp install_trust_manager(cluster, runner, progress) do
    progress.("Installing trust-manager (chart #{@trust_manager_version})")

    run(runner, "helm", [
      "upgrade",
      "--install",
      "trust-manager",
      @trust_manager_chart,
      "--namespace",
      @cert_manager_namespace,
      "--set",
      "app.trust.namespace=#{@cert_manager_namespace}",
      "--set",
      "secretTargets.enabled=false",
      "--set",
      "defaultPackage.enabled=false",
      "--wait",
      "--kube-context",
      context(cluster)
    ])
  end

  defp create_local_ca(cluster, runner, progress) do
    progress.("Creating the cluster's CA (#{@local_ca})")

    with :ok <- kubectl(cluster, runner, ["apply", "-f", @local_ca]),
         :ok <- wait_for_certificate(cluster, runner, progress, @cert_manager_namespace, @ca_name) do
      # D-62: a cluster made before kept its CA in ehos-system, behind namespaced issuers.
      kubectl(cluster, runner, [
        "delete",
        "issuer/#{@ca_name}",
        "issuer/ehos-local-selfsigned",
        "certificate/#{@ca_name}",
        "secret/#{@ca_name}",
        "-n",
        @namespace,
        "--ignore-not-found"
      ])
    end
  end

  # D-45: CoreDNS reads the imported file at start, so it is restarted to take the rule.
  defp name_ehos_in_cluster(cluster, runner, progress) do
    progress.("Giving pods the name #{@host} (#{@coredns_custom})")
    coredns = ["-n", "kube-system", "deployment/coredns"]

    with :ok <- kubectl(cluster, runner, ["apply", "-f", @coredns_custom]),
         :ok <- kubectl(cluster, runner, ["rollout", "restart" | coredns]) do
      kubectl(cluster, runner, ["rollout", "status", "--timeout=2m" | coredns])
    end
  end

  defp wait_for_certificate(cluster, runner, progress, namespace, name) do
    progress.("Waiting for the certificate #{namespace}/#{name}")

    kubectl(cluster, runner, [
      "wait",
      "--for=condition=Ready",
      "certificate/#{name}",
      "-n",
      namespace,
      "--timeout=2m"
    ])
  end

  # The path is `_build/k3d/ca.crt` or the `:ca_file` a caller of this module passes, never
  # input from a request; this module runs only in `mix ehos.cluster` and its tests.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_ca_certificate(cluster, runner, path) do
    with {:ok, pem} <- read_ca_certificate(cluster, runner) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, pem)
    end
  end

  # Only the certificate: the Secret's `tls.key` is the CA's key, and it stays in the cluster.
  defp read_ca_certificate(cluster, runner) do
    args = [
      "--context",
      context(cluster),
      "get",
      "secret",
      @ca_name,
      "-n",
      @cert_manager_namespace,
      "-o",
      "jsonpath={.data.ca\\.crt}"
    ]

    # The runner merges stderr into the output, and kubectl prints its warnings before the value,
    # so the value is the last line.
    with {output, 0} <- runner.run("kubectl", args),
         {:ok, pem} <-
           output |> String.split("\n", trim: true) |> List.last("") |> Base.decode64(),
         true <- String.starts_with?(pem, "-----BEGIN CERTIFICATE-----") do
      {:ok, pem}
    else
      # A failed command, or `{:error, :not_found}` when kubectl is missing.
      # D-62: a cluster made before keeps its CA in ehos-system, and only `up` moves it.
      {output, status} = result when is_integer(status) ->
        if output =~ ~s(secrets "#{@ca_name}" not found),
          do:
            {:error,
             "The CA's secret #{@ca_name} is not in #{@cert_manager_namespace}: a cluster made " <>
               "before D-62 keeps it in #{@namespace}. Run `mix ehos.cluster up` once, then " <>
               "trust the new #{@ca_file}"},
          else: failure("kubectl", result)

      {:error, :not_found} = result ->
        failure("kubectl", result)

      _not_a_certificate ->
        {:error, "The secret #{@ca_name} holds no CA certificate"}
    end
  end

  # D-72: the Dockerfile reads the token from the build secret `github_token`. It is handed to
  # `docker build` as a file only this user may read, never as an argument, and deleted after the
  # build. The file is in the project's `_build`, which is this user's and outside the image's
  # build context: in a shared temporary directory, another user could name the path first.
  # The token is taken out of whatever the build printed, which a failure shows.
  # sobelow_skip ["Traversal.FileModule"]
  defp build_ehos(cluster, runner, progress, token, dir) do
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o700)
    secret = Path.join(dir, "github_token")
    _ = File.rm(secret)
    File.touch!(secret)
    File.chmod!(secret, 0o600)
    File.write!(secret, token)

    try do
      case build_and_push(cluster, "ehos", ".",
             runner: runner,
             progress: progress,
             secrets: ["id=github_token,src=#{secret}"]
           ) do
        {:error, message} -> {:error, String.replace(message, token, "[the GitHub token]")}
        ok -> ok
      end
    after
      _ = File.rm(secret)
    end
  end

  defp github_token(opts, runner) do
    token =
      case Keyword.get_lazy(opts, :github_token, fn -> System.get_env("GITHUB_TOKEN") end) do
        nil -> gh_token(runner)
        # A value from a file of variables may end with a newline, which the build would send.
        token -> if String.trim(token) == "", do: gh_token(runner), else: String.trim(token)
      end

    if token,
      do: {:ok, token},
      else:
        {:error,
         "Building EHOS's image needs a GitHub token that may read EmpoweredHouse/ehos-tools, " <>
           "where ehos_design comes from (D-72). Set GITHUB_TOKEN, or sign in with `gh auth login`"}
  end

  # The runner merges stderr into the output, so a warning of gh's may come before or after the
  # token: the token is the last line that looks like one.
  defp gh_token(runner) do
    case runner.run("gh", ["auth", "token"]) do
      {output, 0} ->
        output
        |> String.split("\n")
        |> Enum.map(&String.trim/1)
        |> Enum.filter(&(&1 =~ ~r/\A[A-Za-z0-9_]+\z/))
        |> List.last()

      _no_token ->
        nil
    end
  end

  @doc """
  Builds the image `name` from the Docker build context `context` and pushes it to the cluster's
  registry. Returns its digest, by which the cluster pulls it as
  `<registry>:<port>/<name>@<digest>`.

  Options: `:runner` and `:progress`, as for `up/1`, and `:secrets`, each passed to `docker build`
  as a `--secret`.
  """
  @spec build_and_push(t(), String.t(), Path.t(), keyword()) ::
          {:ok, String.t()} | {:error, String.t()}
  def build_and_push(%__MODULE__{} = cluster, name, context, opts) do
    runner = Keyword.get(opts, :runner, CommandRunner.System)
    progress = Keyword.get(opts, :progress, fn _line -> :ok end)

    # Pushed through the registry's port on this machine; the cluster pulls it by the registry's
    # own name (deploy/k3d/ehos.yaml).
    tag = "localhost:#{cluster.registry_port}/#{name}:dev"
    progress.("Building the image #{tag}")

    secrets = opts |> Keyword.get(:secrets, []) |> Enum.flat_map(&["--secret", &1])

    with :ok <- run(runner, "docker", ["build", "--tag", tag | secrets] ++ [context]) do
      progress.("Pushing it to the cluster's registry")

      case runner.run("docker", ["push", tag]) do
        {output, 0} -> digest(output)
        result -> failure("docker", result)
      end
    end
  end

  defp digest(push_output) do
    case Regex.run(~r/digest: (sha256:[0-9a-f]{64})/, push_output, capture: :all_but_first) do
      [digest] -> {:ok, digest}
      nil -> {:error, "`docker push` did not report a digest:\n" <> push_output}
    end
  end

  # D-55: whether the developer made a pull credential for a private registry, which the chart then
  # mounts into the operator. Anything but a clean answer means none.
  defp pull_credential?(cluster, runner) do
    args = [
      "--context",
      context(cluster),
      "get",
      "secret",
      @pull_credential,
      "-n",
      @namespace,
      "-o",
      "name"
    ]

    match?({_output, 0}, runner.run("kubectl", args))
  end

  defp install_ehos(cluster, runner, progress, digest, ca_file, pull?) do
    TmpDir.with_tmp_dir("ehos-cluster", fn dir ->
      # Installed from the packaged chart, as a distribution is, not from the source directory.
      with {:ok, package} <- package(runner, dir) do
        progress.("Installing EHOS and waiting until it is ready")

        run(runner, "helm", [
          "upgrade",
          "--install",
          "ehos",
          package,
          "--namespace",
          @namespace,
          "--create-namespace",
          "--wait",
          "--timeout",
          "10m",
          "--kube-context",
          context(cluster),
          "--set",
          "image.repository=#{cluster.registry}:#{cluster.registry_port}/ehos",
          "--set",
          "image.digest=#{digest}",
          "--set",
          "governance.host=#{@host}",
          # D-45: cert-manager issues the console's certificate from the cluster's CA. The chart's
          # defaults for the console's URL, https on 443, are what the cluster serves.
          "--set",
          "governance.ingress.tls.secretName=#{@tls_secret}",
          "--set",
          "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@ca_name}",
          # D-62: every application's address gets a certificate of its own from the same CA.
          "--set",
          "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=#{@ca_name}",
          "--set",
          "environments.ingress.tls=true",
          # D-55: a pod in an environment runs images from the cluster's own registry, where the
          # build is pushed, as well as from EmpoweredHouse's.
          "--set",
          "environments.allowedImagePrefixes={#{cluster.registry}:#{cluster.registry_port}/,ghcr.io/empoweredhouse/}",
          # D-59: the cluster's CA certifies ehos.localhost, so environments are given it.
          "--set-file",
          "environments.caCertificate=#{ca_file}"
          | if(pull?, do: ["--set", "environments.imagePullSecret=#{@pull_credential}"], else: [])
        ])
      end
    end)
  end

  defp package(runner, dir) do
    case runner.run("helm", ["package", @chart, "--destination", dir]) do
      {output, 0} ->
        case Regex.run(~r/saved it to: (\S+\.tgz)/, output, capture: :all_but_first) do
          [path] -> {:ok, path}
          nil -> {:error, "`helm package` did not say where it saved the chart:\n" <> output}
        end

      result ->
        failure("helm", result)
    end
  end

  # Checked before building, which takes minutes, rather than discovered when the push fails.
  defp require_cluster(cluster, runner) do
    if exists?(cluster, runner),
      do: require_https(cluster, runner),
      else: {:error, "There is no cluster #{cluster.name}. Run `mix ehos.cluster up`"}
  end

  # A cluster created before D-45 publishes 8080 and not 443, and k3d cannot add a port to a
  # cluster that exists, so it is refused rather than reported as serving https://ehos.localhost.
  defp require_https(cluster, runner) do
    case runner.run("k3d", ["cluster", "get", cluster.name, "--output", "json"]) do
      {output, 0} ->
        case published_ports(output) do
          {:ok, ports} -> require_port(cluster, ports)
          :error -> {:error, "`k3d cluster get` did not describe a load balancer:\n" <> output}
        end

      result ->
        failure("k3d", result)
    end
  end

  defp require_port(%__MODULE__{https_port: port} = cluster, ports) do
    if port in ports,
      do: :ok,
      else:
        {:error,
         "The cluster #{cluster.name} does not publish port #{port}: it was created before EHOS " <>
           "was served at #{url(cluster)} (D-45). Run `mix ehos.cluster down`, then " <>
           "`mix ehos.cluster up`"}
  end

  # k3d's own description of the cluster: its load balancer's port mappings name the host's ports.
  # The runner merges stderr into the output, so the JSON starts at the first line that opens it.
  # Anything else is an error, not a cluster that publishes nothing.
  defp published_ports(output) do
    json =
      output
      |> String.split("\n")
      |> Enum.drop_while(&(not String.starts_with?(&1, "[")))
      |> Enum.join("\n")

    with {:ok, [_ | _] = clusters} <- Jason.decode(json),
         [_ | _] = balancers <-
           for(
             %{"nodes" => nodes} <- clusters,
             %{"role" => "loadbalancer"} = node <- nodes,
             do: node["portMappings"] || %{}
           ) do
      {:ok,
       for(
         mappings <- balancers,
         {_container, hosts} <- mappings,
         %{"HostPort" => host_port} <- List.wrap(hosts),
         {port, ""} <- [Integer.parse(host_port)],
         do: port
       )}
    else
      _unreadable -> :error
    end
  end

  defp exists?(cluster, runner),
    do: match?({_, 0}, runner.run("k3d", ["cluster", "get", cluster.name]))

  @doc """
  Runs `kubectl` against the cluster's own context with `args`, through `runner`. `:ok`, or the
  error with kubectl's output.
  """
  @spec kubectl(t(), module(), [String.t()]) :: :ok | {:error, String.t()}
  def kubectl(%__MODULE__{} = cluster, runner, args),
    do: run(runner, "kubectl", ["--context", context(cluster) | args])

  defp run(runner, program, args) do
    case runner.run(program, args) do
      {_output, 0} -> :ok
      result -> failure(program, result)
    end
  end

  defp failure(program, {:error, :not_found}),
    do: {:error, "`#{program}` is not installed. Run `mix ehos.doctor` to see what is missing"}

  defp failure(program, {output, status}),
    do: {:error, "`#{program}` failed with exit status #{status}:\n" <> output}
end
