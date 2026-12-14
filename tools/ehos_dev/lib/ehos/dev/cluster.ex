defmodule Ehos.Dev.Cluster do
  @moduledoc """
  Makes a local Kubernetes cluster, installs EHOS on it from its distribution chart, and deletes
  it again (D-27).

  The cluster is k3d's, described by `deploy/k3d/ehos.yaml`: its name, the port the ingress is
  published on and the registry the image is pushed to are read from that file, so there is one
  place to change them. Everything runs through `EhosPlatform.CommandRunner`, and every `helm` and
  `kubectl` call names the cluster's context, so no other cluster is ever touched.

  EHOS answers on `https://ehos.localhost`, on this machine and inside the cluster (D-45), and each
  application at `https://<name>.<environment>.ehos.localhost`. Their certificates come from
  cert-manager and a CA of the cluster's own, and a CoreDNS rule gives pods the same names.

    * `up/1` creates the cluster (after checking its ports are free), installs the CloudNativePG
      operator EHOS needs, installs cert-manager with the cluster's CA and the CoreDNS rule, and
      trust-manager, which copies CA certificates into environments, then deploys; with
      `:from_release`, it first installs that EHOS release from GHCR, so the deploy upgrades it, as
      CI's Cluster job does;
    * `deploy/1` builds the image, naming the checkout's commit in it as CI does (`EHOS_COMMIT`)
      unless the checkout has changes, pushes it to the cluster's registry, writes the CA's
      certificate to `_build/k3d/ca.crt`, and installs the packaged chart with that image's digest
      and that certificate for environments, with more connections and memory for the PostgreSQL
      instance `shared` than the chart gives, a smaller CPU request for the keeper, the data gateway
      and an environment's container that names none, for the cluster tests, and waits until
      everything is ready and the console's certificate is issued. When `ehos-system` holds the
      Secret `ehos-pull-credential`, which the developer creates, the chart gives it to environments
      as their pull credential;
    * `down/1` deletes the cluster and its registry, once `:confirm` agrees;
    * `status/1` shows EHOS's pods.

  `Ehos.Dev.OutsideDatabase` adds a PostgreSQL server that stands for a cloud's, listed as a
  database outside the installation; `deploy/1` keeps its entry, and `down/1` deletes it.

  Each returns `{:ok, message}` or `{:error, message}`, where the message says what to do next.
  """

  alias Ehos.Dev.OutsideDatabase
  alias Ehos.Dev.Release
  alias EhosPlatform.ClockImpl
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.Install

  @config_file "deploy/k3d/ehos.yaml"
  @ca_file "_build/k3d/ca.crt"
  @values_file "_build/k3d/values.json"
  @chart_values "deploy/charts/ehos/values.yaml"

  # #1158: the cluster tests leave about eight applications running on `shared`, each holding its
  # pool, and the chart's defaults leave 57 slots to a role that may not take the reserved ones
  # (D-149), so a person's session role found none late in the suite. The local cluster alone
  # gives `shared` more connections, and the memory the filler test needs to take them all; an
  # installation keeps the chart's numbers. D-177 (#1606): its sessions' share holds the 50 data
  # sessions the cluster test opens together, each counted at its role's 3 connections.
  @shared_parameters %{"max_connections" => "230"}
  @shared_sessions 160
  @shared_memory "1536Mi"
  # #1609: CI's one node has no CPU to spare (#919); since the keeper's 20m joined it, a grants
  # Job late in the suite found none. The local cluster alone asks for the keeper's CPU a token
  # amount; its limit, and an installation's request, stay the chart's.
  @keeper_cpu "1m"
  # #1984: the chart asks 100m for each of the 2 gateway pods, so a gateway boots on a busy node.
  # CI's one node has no CPU to spare for it; the local cluster alone keeps the gateway's 10m.
  @gateway_cpu "10m"
  # #919: every environment's container that asks for no CPU gets the LimitRange's request, 100m
  # in the chart. The cluster tests leave about ten applications running on CI's one node, most
  # asking for none, and the node ran out. The local cluster alone gives such a container this.
  @environment_cpu "10m"
  @host "ehos.localhost"
  @namespace "ehos-system"
  # The chart's NATS server's StatefulSet (D-206).
  @nats "ehos-nats"
  # The address the cluster tests act as the platform's administrator with
  # (test/support/cluster/administrator.exs).
  @administrator "administrator@ledger.test"

  # D-62: the installation's CA and its Secret, kept in cert-manager's namespace
  # (EhosPlatform.Install).
  @cert_manager_namespace "cert-manager"

  @enforce_keys [:name, :https_port, :registry, :registry_port]
  defstruct @enforce_keys ++ [k3s: nil]

  @typedoc "What `deploy/k3d/ehos.yaml` says about the cluster."
  @type t :: %__MODULE__{
          name: String.t(),
          https_port: pos_integer(),
          registry: String.t(),
          registry_port: pos_integer(),
          k3s: String.t() | nil
        }

  @typedoc """
  The outcome of a command, with a sentence a developer can act on; a failed program's error is an
  `EhosPlatform.Failure`, with what the program printed apart.
  """
  @type result :: {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}

  @doc """
  Reads a k3d configuration: the cluster's name, the host port of the load balancer's HTTPS
  mapping, the registry it creates, and the k3s release its image pins, when it names one.

      iex> Ehos.Dev.Cluster.parse_config(\"""
      ...> metadata: {name: ehos}
      ...> ports: [{port: "127.0.0.1:443:443", nodeFilters: [loadbalancer]}]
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
      registry_port: port!(config, ["registries", "create", "hostPort"]),
      k3s: k3s_release(config["image"])
    }
  end

  # `rancher/k3s:v1.37.1-k3s1` is k3s release `v1.37.1+k3s1`: an image tag cannot hold a `+`. An
  # image named some other way is refused, rather than leaving the cluster's k3s unchecked (D-148).
  defp k3s_release(nil), do: nil

  defp k3s_release(image) do
    with "rancher/k3s:" <> tag <- image,
         release = String.replace(tag, "-k3s", "+k3s"),
         {:ok, _version} <- kubernetes_version(release) do
      release
    else
      _other -> invalid!("image", "rancher/k3s:v<major>.<minor>.<patch>-k3s<n>")
    end
  end

  # A mistake in the file is reported with the field it is in, not as a MatchError. D-45: the
  # host's port is 443 because pods reach Traefik on 443, and the issuer's URL must be the same
  # string on this machine and in the cluster. #2512: published on 127.0.0.1 alone, where the URL
  # resolves, so that a listener on another address, as a CI runner's proxy on 127.0.0.2:443, does
  # not take the port, and the network does not reach port 443.
  defp https_port!(config) do
    mappings =
      for %{"port" => mapping, "nodeFilters" => filters} <- List.wrap(config["ports"]),
          "loadbalancer" in List.wrap(filters),
          parts = String.split(to_string(mapping), ":"),
          List.last(parts) == "443",
          do: Enum.drop(parts, -1)

    case mappings do
      [["127.0.0.1", "443"]] ->
        443

      _other ->
        invalid!(
          "ports",
          "one load balancer mapping, 127.0.0.1:443:443, so that https://#{@host} is the same " <>
            "URL in the cluster (D-45), and only this machine reaches it"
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
  # The checkout's own k3d configuration, at a path fixed in this module.
  # sobelow_skip ["Traversal.FileModule"]
  def read_config, do: parse_config(File.read!(config_file()))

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
  def config_file, do: Ehos.Dev.path(@config_file)

  @doc "Where `deploy/1` writes the certificate of the cluster's CA."
  @spec ca_file() :: Path.t()
  def ca_file, do: Ehos.Dev.path(@ca_file)

  @doc """
  The certificate of the cluster's CA, in PEM, read from the cluster. Its key is never read.

  Options: `:runner` and `:config`, as for `up/1`.
  """
  @spec ca_certificate(keyword()) :: {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}
  def ca_certificate(opts \\ []) do
    {cluster, runner, _progress} = setup(opts)
    read_ca_certificate(cluster, runner)
  end

  @doc """
  Creates the cluster unless it exists, installs CloudNativePG, and deploys EHOS.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:config` — the contents of the k3d configuration. Defaults to reading `#{@config_file}`.
    * `:port_free?` — a function telling whether a TCP port on this machine is free. Defaults to
      `port_free?/2` with its defaults, which for a privileged port such as 443 can only see
      listeners reachable on loopback.
    * `:progress` — a function called with each `t:EhosPlatform.Report.event/0`: a step before
      it runs, a wait, a warning, or what another program printed. `Ehos.Dev.Progress.print/1`
      prints them.
    * `:clock` — the `EhosPlatform.Clock` that waits before k3d tries again to make a cluster
      whose port was taken while it started. Defaults to `EhosPlatform.ClockImpl`.
    * `:ca_file` — where `deploy/1` writes the CA's certificate. Defaults to `#{@ca_file}`.
    * `:outside_database_dir` — where `Ehos.Dev.OutsideDatabase` keeps the stand-in's entry, which
      `deploy/1` adds to its values and `down/1` deletes. Defaults to its `dir/0`.
    * `:values_file` — where `deploy/1` writes the chart values that size the instance `shared`
      and the CPU requests of the keeper and of environments' containers for the cluster tests.
      Defaults to `#{@values_file}`.
    * `:from_release` — an EHOS release, `"newest"` or a version, installed before the build, so
      that `deploy/1` upgrades it and its migrations run over that release's data (D-92, #422).
      Its `release.json` is read from EmpoweredHouse/eh-os with `EHOS_RELEASE_TOKEN`, else
      `GITHUB_TOKEN`, else the token of the GitHub CLI, from `gh auth token`. Its image and chart
      are pulled from GHCR with `GHCR_USERNAME` and `GHCR_TOKEN`, `read:packages` alone, which
      goes into every environment as their pull credential; the person it invites as the
      platform's administrator is `#{@administrator}`, whom the cluster tests act as. Only for a
      new cluster: one where EHOS is installed is refused, since installing a release over it
      could go down.
  """
  @spec up(keyword()) :: result()
  def up(opts \\ []) do
    {cluster, runner, progress} = setup(opts)
    port_free? = Keyword.get(opts, :port_free?, &port_free?/1)
    clock = Keyword.get(opts, :clock, ClockImpl)

    # D-79: what follows creating k3d is the installation every cluster gets.
    target = target(cluster, runner, progress)

    with {:ok, release} <- from_release(opts, runner),
         :ok <- create(cluster, runner, progress, port_free?, clock),
         :ok <- new_for_release(release, target),
         :ok <- own_traefik(cluster, target),
         :ok <- current_k3s(cluster, runner),
         :ok <- Install.prerequisites(target),
         :ok <- Install.certificate_authority(target),
         :ok <- Install.name_in_cluster(target),
         :ok <- install_release(release, cluster, target, opts) do
      deploy(opts)
    end
  end

  # The release `--from-release` names, and the credential it is pulled with, read before the
  # cluster is made, so a missing token or release is said before minutes of installing. The
  # release is read with `EHOS_RELEASE_TOKEN`, else `GITHUB_TOKEN`, else the GitHub CLI's token,
  # since eh-os is private, and pulled with GHCR_TOKEN alone: the pull credential goes into every
  # environment (D-55), so it needs `read:packages` and nothing more. CI's Cluster job gives it
  # its job token, which also holds `actions: write` (D-197).
  defp from_release(opts, runner) do
    case Keyword.get(opts, :from_release) do
      nil ->
        {:ok, nil}

      version ->
        release_and_credential(version, opts, runner)
    end
  end

  defp release_and_credential(version, opts, runner) do
    env = Keyword.get(opts, :env, &System.get_env/1)

    # ehos_platform 0.10.0's Traefik reads no route an EHOS before 0.17.0 keeps (#846), so
    # such a release is refused here, before anything is installed.
    with {:ok, credential} <- ghcr_credential(env),
         {:ok, release_token} <- release_token(env, runner),
         {:ok, release} <- find_release(version, release_token, opts),
         :ok <- EhosPlatform.Install.traefik_serves(%{"version" => release.version}),
         do: {:ok, {release, credential}}
  end

  defp find_release(version, token, opts) do
    case Release.find(version, token, Keyword.take(opts, [:req_options])) do
      {:error, :not_a_version} ->
        {:error, "--from-release takes a version, such as 0.18.0, or newest"}

      result ->
        result
    end
  end

  defp release_token(env, runner) do
    token =
      present(env.("EHOS_RELEASE_TOKEN")) || present(env.("GITHUB_TOKEN")) || gh_token(runner)

    if token,
      do: {:ok, token},
      else:
        {:error,
         "--from-release reads EHOS's release from EmpoweredHouse/eh-os, which is private. " <>
           "Set EHOS_RELEASE_TOKEN to a GitHub token that reads it, or sign in with " <>
           "`gh auth login`"}
  end

  defp ghcr_credential(env) do
    case {present(env.("GHCR_USERNAME")), present(env.("GHCR_TOKEN"))} do
      {username, token} when is_binary(username) and is_binary(token) ->
        {:ok, {username, token}}

      _missing ->
        {:error,
         "--from-release pulls EHOS's release from GHCR: set GHCR_USERNAME and GHCR_TOKEN to " <>
           "your GitHub user and a classic token with read:packages alone (#218)"}
    end
  end

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil

  # Only an answer that it is not there counts as absent: an API that does not answer could hide
  # a later build, which the release would replace by going down.
  defp new_for_release(nil, _target), do: :ok

  defp new_for_release(_release, target) do
    args = Install.kubectl_args(target, ["-n", @namespace, "get", "deployment/ehos-governance"])

    case target.runner.run("kubectl", args) do
      {_output, 0} ->
        {:error,
         "EHOS is installed in the cluster: --from-release starts from a new one, since " <>
           "installing a release over a later build would go down. Run `mix ehos.cluster down` " <>
           "first"}

      {output, _status} when is_binary(output) ->
        if output =~ "NotFound",
          do: :ok,
          else: {:error, "kubectl could not say whether EHOS is installed:\n" <> output}

      result ->
        failure("kubectl", result)
    end
  end

  # D-92, #422: the release, from GHCR by digest, as `ehosctl install` installs it, with a person
  # invited, so the build's migrations then run over a database that holds one.
  defp install_release(nil, _cluster, _target, _opts), do: :ok

  defp install_release({release, {username, token}}, cluster, target, opts) do
    ca_file = Keyword.get_lazy(opts, :ca_file, &ca_file/0)
    target.progress.({:step, "Installing EHOS #{release.version}, which the build will upgrade"})

    values_file = Keyword.get_lazy(opts, :values_file, fn -> Ehos.Dev.path(@values_file) end)

    # The release is given the same values as the build, so the upgrade does not restart `shared`.
    with :ok <- Install.write_pull_credential(target, "ghcr.io", username, token),
         :ok <- write_ca_certificate(cluster, target.runner, ca_file),
         :ok <- write_values(values_file, target.runner, outside_dir(opts)),
         # The release's chart; the modules stay the checkout's, which nothing here reads.
         :ok <-
           Install.chart(%{target | source: %{target.source | chart: {:oci, release.chart}}},
             repository: "ghcr.io/empoweredhouse/ehos",
             digest: release.digest,
             ca_file: ca_file,
             allowed_image_prefixes: allowed_image_prefixes(cluster),
             pull_credential?: true,
             own_pull_credential?: true,
             installation: %{"name" => cluster.name, "provider" => "k3d"},
             installed: %{
               "version" => release.version,
               "image" => release.image,
               "chart" => release.chart
             },
             registry_auth: {username, token},
             values_files: [values_file]
           ) do
      invite_administrator(target)
    end
  end

  # With the release command, `Ehos.Release.invite/1`, as an installation administrator invites the
  # first person, with the one-time link it prints kept out of the output, which a failure would
  # show in CI's log.
  defp invite_administrator(target) do
    target.progress.({:step, "Inviting #{@administrator} into it"})

    script = """
    {:ok, discarded} = StringIO.open("")
    Process.group_leader(self(), discarded)
    :ok = Ehos.Release.invite("#{@administrator}")
    """

    Install.kubectl(target, [
      "-n",
      @namespace,
      "exec",
      "deployment/ehos-governance",
      "--container",
      "governance",
      "--",
      "/app/bin/ehos",
      "eval",
      script
    ])
  end

  @doc """
  Builds the image, pushes it to the cluster's registry, and installs or upgrades EHOS with it.

  Same options as `up/1`.
  """
  @spec deploy(keyword()) :: result()
  def deploy(opts \\ []) do
    {cluster, runner, progress} = setup(opts)

    ca_file = Keyword.get_lazy(opts, :ca_file, &ca_file/0)

    with :ok <- require_cluster(cluster, runner),
         {:ok, digest} <- build_ehos(cluster, runner, progress),
         # D-59: the chart gives environments the CA's certificate, so it is read first.
         :ok <- write_ca_certificate(cluster, runner, ca_file),
         target = target(cluster, runner, progress),
         # A cluster that cannot say stops the deploy, rather than leaving environments without
         # the credential (ehos-tools#174).
         {:ok, pull_credential?} <- Install.pull_credential(target),
         values_file = Keyword.get_lazy(opts, :values_file, fn -> Ehos.Dev.path(@values_file) end),
         :ok <- write_values(values_file, runner, outside_dir(opts)),
         :ok <- nats_claims_current(target),
         :ok <-
           Install.chart(target,
             repository: "#{cluster.registry}:#{cluster.registry_port}/ehos",
             digest: digest,
             ca_file: ca_file,
             allowed_image_prefixes: allowed_image_prefixes(cluster),
             pull_credential?: pull_credential?,
             # D-90: the local cluster is an installation too, on k3d, sized by the machine.
             installation: %{"name" => cluster.name, "provider" => "k3d"},
             # D-128: off unless turned on. The local cluster has it on at every deploy, whatever an
             # upgrade by hand set, since the cluster test of promotion proves the second person.
             four_eyes: true,
             values_files: [values_file]
           ) do
      {:ok,
       "EHOS is running at #{url(cluster)} (image #{digest}). Its certificate is signed by the " <>
         "cluster's CA, in #{ca_file}"}
    end
  end

  # #1976: EHOS 0.33.0 labelled the NATS server's claim template with the chart's version, which
  # Kubernetes refuses to change, so no upgrade from it went through. The StatefulSet is deleted
  # with its pods and volumes kept, and the chart makes it again with a template that keeps.
  defp nats_claims_current(target) do
    args =
      Install.kubectl_args(target, [
        "-n",
        @namespace,
        "get",
        "statefulset",
        @nats,
        "--ignore-not-found",
        "--output",
        ~S(jsonpath=template-version={.spec.volumeClaimTemplates[0].metadata.labels.app\.kubernetes\.io/version})
      ])

    # kubectl's warnings share the output, so only the line it was asked for decides.
    case target.runner.run("kubectl", args) do
      {output, 0} -> if versioned?(output), do: nats_orphaned(target), else: :ok
      answer -> failure("kubectl", answer)
    end
  end

  defp versioned?(output),
    do: Enum.any?(String.split(output, "\n"), &String.match?(&1, ~r/\Atemplate-version=\S/))

  defp nats_orphaned(target) do
    target.progress.({:step, "Making #{@nats} again, its pods and volumes kept (#1976)"})

    args =
      Install.kubectl_args(target, [
        "-n",
        @namespace,
        "delete",
        "statefulset",
        @nats,
        "--cascade=orphan",
        "--ignore-not-found"
      ])

    case target.runner.run("kubectl", args) do
      {_output, 0} -> :ok
      answer -> failure("kubectl", answer)
    end
  end

  @doc """
  `:ok` when the cluster exists, serves `https://ehos.localhost` (D-45), runs no k3s Traefik
  (D-117) and no older k3s than `deploy/k3d/ehos.yaml` pins (D-148), or what to do instead; what kubectl answers when it cannot ask the cluster.
  Same options as `up/1`.
  """
  @spec require_cluster(keyword()) :: :ok | {:error, EhosPlatform.Failure.message()}
  def require_cluster(opts) do
    {cluster, runner, _progress} = setup(opts)
    require_cluster(cluster, runner)
  end

  @doc """
  Deletes the cluster and its registry, once `:confirm` (a function given what would be lost)
  returns `true`; with no cluster it asks nothing and deletes nothing, and when k3d cannot list its
  clusters, as with Docker stopped, it says why. Without `:confirm`, a cluster is kept. Otherwise
  the same options as `up/1`.
  """
  @spec down(keyword()) :: result()
  def down(opts \\ []) do
    {cluster, runner, progress} = setup(opts)
    confirm = Keyword.get(opts, :confirm, fn _consequences -> false end)

    case presence(cluster, runner) do
      :absent ->
        {:ok, "There is no cluster #{cluster.name}; nothing is deleted"}

      :present ->
        if confirm.(consequences(cluster)),
          do: delete(cluster, runner, progress, outside_dir(opts)),
          else:
            {:error,
             "The cluster #{cluster.name} is kept. Run `mix ehos.cluster down --yes` to delete " <>
               "it without being asked"}

      {:error, _message} = error ->
        error
    end
  end

  defp delete(cluster, runner, progress, outside_dir) do
    progress.({:step, "Deleting the cluster #{cluster.name}"})
    # Its stand-in for a database outside the installation is on the cluster's network.
    with :ok <- OutsideDatabase.remove(runner),
         :ok <- run(runner, "k3d", ["cluster", "delete", "--config", config_file()]),
         :ok <- OutsideDatabase.forget(outside_dir) do
      {:ok, "The cluster #{cluster.name} and its registry are deleted"}
    end
  end

  # Whether k3d lists the cluster. Only a list k3d gave says it is not there: with Docker stopped,
  # `k3d cluster get` also says it found no nodes, while `list` fails.
  defp presence(cluster, runner) do
    with {:ok, clusters} <- list(runner) do
      if Enum.any?(clusters, &match?(%{"name" => name} when name == cluster.name, &1)),
        do: :present,
        else: :absent
    end
  end

  defp list(runner) do
    case runner.run("k3d", ["cluster", "list", "--output", "json"]) do
      {output, 0} -> clusters(output)
      result -> failure("k3d", result)
    end
  end

  defp clusters(output) do
    case Jason.decode(json(output)) do
      {:ok, clusters} when is_list(clusters) -> {:ok, clusters}
      _other -> {:error, "k3d listed its clusters in a form this does not read:\n#{output}"}
    end
  end

  defp consequences(cluster) do
    "This deletes the cluster #{cluster.name} and its registry #{cluster.registry}, and with " <>
      "them EHOS's database, every application deployed there with its data, and every image " <>
      "pushed to the registry. They cannot be brought back; `mix ehos.cluster up` starts " <>
      "again from nothing. Nothing outside this machine is touched."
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

  The cluster publishes 443 and its registry on 127.0.0.1. A listener on every address, or on
  127.0.0.1, would make k3d fail later and less clearly. A listener only at another address is
  reported taken when this user can listen on the port, though k3d would not meet it.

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

  # The configuration a caller passes, or the checkout's own, at a path fixed in this module.
  # sobelow_skip ["Traversal.FileModule"]
  defp setup(opts) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(config_file()) end)
      |> parse_config()

    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)
    {cluster, runner, progress}
  end

  defp create(cluster, runner, progress, port_free?, clock) do
    if exists?(cluster, runner) do
      progress.({:step, "The cluster #{cluster.name} exists; keeping it"})
      require_https(cluster, runner)
    else
      case Enum.reject([cluster.https_port, cluster.registry_port], port_free?) do
        [] ->
          progress.({:step, "Creating the cluster #{cluster.name} (#{@config_file})"})
          create_cluster(runner, progress, clock, 1)

        [taken | _] ->
          {:error,
           "Port #{taken} is in use, or could not be checked, and the cluster needs it " <>
             "(#{@config_file}). Stop whatever listens on it, then run this again"}
      end
    end
  end

  # #2420: a port free when it was checked can be taken before k3d's load balancer binds it, as on
  # a CI runner. When k3d then says it rolled back the cluster it could not start, the cluster is
  # made again after a wait, a few times, before the failure is said. A rollback that failed leaves
  # what k3d made, so that failure is said at once.
  @create_attempts 3
  @create_wait 10_000

  defp create_cluster(runner, progress, clock, attempt) do
    runner.run("k3d", ["cluster", "create", "--config", config_file()])
    |> created(runner, progress, clock, attempt)
  end

  defp created({_output, 0}, _runner, _progress, _clock, _attempt), do: :ok

  defp created({output, status}, runner, progress, clock, attempt)
       when is_binary(output) and attempt < @create_attempts do
    if output =~ "address already in use" and output =~ "all changes have been rolled back" do
      progress.(
        {:warning, "A port the cluster needs was taken while k3d started it",
         "k3d removed what it made. Trying again in #{div(@create_wait, 1000)} seconds " <>
           "(attempt #{attempt + 1} of #{@create_attempts})."}
      )

      :ok = clock.sleep(@create_wait)
      create_cluster(runner, progress, clock, attempt + 1)
    else
      k3d_failure({output, status})
    end
  end

  defp created(result, _runner, _progress, _clock, _attempt), do: k3d_failure(result)

  defp k3d_failure({output, _status} = result) when is_binary(output) do
    {:error, message} = failure("k3d", result)

    {:error,
     message <>
       port_hint(
         output =~ "address already in use",
         output =~ "all changes have been rolled back"
       )}
  end

  defp k3d_failure(result), do: failure("k3d", result)

  defp port_hint(true = _port_taken?, true = _rolled_back?),
    do:
      "\nA port the cluster needs (#{@config_file}) was taken while k3d started it. " <>
        "Stop whatever listens on it, then run this again"

  # What k3d could not remove would be kept as a cluster that exists.
  defp port_hint(true, false),
    do:
      "\nA port the cluster needs (#{@config_file}) was taken while k3d started it, and k3d " <>
        "could not remove what it made. Run `mix ehos.cluster down`, stop whatever listens on " <>
        "the port, then run this again"

  defp port_hint(false, _rolled_back?), do: ""

  # The chart's PostgreSQL instances, as its values.yaml lists them, with `shared` sized for the
  # cluster tests, the keeper's and the data gateway's CPU requests, and the CPU an environment's
  # container gets when it asks for none. Helm replaces a list whole, so the file repeats every
  # instance and every LimitRange item, read from the checkout's chart, whose images Renovate
  # keeps; it merges a map, so the keeper's and the gateway's other resources and the environments'
  # other settings stay the chart's. It is JSON, which Helm reads as YAML. The path is
  # `_build/k3d/values.json` or the `:values_file` a caller of this module passes, never input from
  # a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_values(path, runner, outside_dir) do
    # D-170: the stand-in for a database outside the installation stays listed once
    # `mix ehos.cluster outside-database` listed it, since Helm replaces the list whole.
    with {:ok, listed} <- OutsideDatabase.listed_values(runner, outside_dir) do
      write_values(path, get_in(listed || %{}, ["dataResources"]) || %{})
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp write_values(path, outside) do
    chart = Ehos.Dev.path(@chart_values) |> YamlElixir.read_from_file!()

    instances =
      chart
      |> get_in(["dataResources", "postgres"])
      |> Enum.map(&sized_for_tests/1)

    File.mkdir_p!(Path.dirname(path))

    values = %{
      "dataResources" => Map.put(outside, "postgres", instances),
      "keeper" => %{"resources" => %{"requests" => %{"cpu" => @keeper_cpu}}},
      "gateway" => %{"resources" => %{"requests" => %{"cpu" => @gateway_cpu}}},
      # The NATS tests run `bin/ehos eval` in the operator's container, a second VM beside the
      # operator's, which together passed the chart's 256 MiB and had the container killed (#1951).
      "operator" => %{"resources" => %{"limits" => %{"memory" => "512Mi"}}},
      # D-214: a developer tests what an application opens to assistants with the MCP Inspector,
      # whose built-in client the chart leaves off.
      "governance" => %{"assistants" => %{"mcpInspector" => true}},
      # D-206: the cluster tests run the NATS server, on by default, on a volume smaller than the
      # chart's, with streams of 8 MiB, so the many ephemeral environments the tests make at once
      # fit it.
      "events" => %{
        "enabled" => true,
        "nats" => %{"storageSize" => "1Gi"},
        "streams" => %{"maxBytes" => 8_388_608}
      },
      "environments" => %{
        "limits" => small_requests(get_in(chart, ["environments", "limits"])),
        "ephemeral" => %{
          "limits" => small_requests(get_in(chart, ["environments", "ephemeral", "limits"]))
        }
      }
    }

    File.write!(path, Jason.encode!(values))
  end

  defp outside_dir(opts),
    do: Keyword.get_lazy(opts, :outside_database_dir, &OutsideDatabase.dir/0)

  # A LimitRange's items, as the chart gives them, with a container's default CPU request made
  # small; Helm replaces a list whole, so each item is repeated.
  defp small_requests(limits) do
    Enum.map(limits, fn item ->
      put_in(item, [Access.key("defaultRequest", %{}), "cpu"], @environment_cpu)
    end)
  end

  defp sized_for_tests(%{"name" => "shared"} = instance) do
    instance
    |> Map.update("parameters", @shared_parameters, &Map.merge(&1, @shared_parameters))
    |> Map.put("sessionConnections", @shared_sessions)
    |> put_in([Access.key("resources", %{}), Access.key("limits", %{}), "memory"], @shared_memory)
  end

  defp sized_for_tests(instance), do: instance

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
    case Install.ca_certificate(target(cluster, runner, &Install.quiet/1)) do
      # D-62: a cluster made before keeps its CA in ehos-system, and only `up` moves it.
      {:error, {output, status}} ->
        if output =~ ~s(secrets "#{Install.ca_name()}" not found),
          do:
            {:error,
             "The CA's secret #{Install.ca_name()} is not in #{@cert_manager_namespace}: a cluster made " <>
               "before D-62 keeps it in #{@namespace}. Run `mix ehos.cluster up` once, then " <>
               "trust the new #{@ca_file}"},
          else: failure("kubectl", {output, status})

      result ->
        result
    end
  end

  # D-55: a pod in an environment runs images from the cluster's own registry, where the build is
  # pushed, as well as from EmpoweredHouse's.
  defp allowed_image_prefixes(cluster),
    do: ["#{cluster.registry}:#{cluster.registry_port}/", "ghcr.io/empoweredhouse/"]

  # D-79: the local cluster as an installation's target, its console at ehos.localhost.
  defp target(cluster, runner, progress),
    do: %Install{
      context: context(cluster),
      host: @host,
      source: Ehos.Dev.source(),
      runner: runner,
      progress: progress
    }

  defp build_ehos(cluster, runner, progress) do
    build_and_push(cluster, "ehos", Ehos.Dev.path("."),
      runner: runner,
      progress: progress,
      build_args: commit_args(runner, progress)
    )
  end

  # D-91: the image says the commit it is built from, as CI's images do, so `GET /api/v1` and
  # `ehosctl versions` can tell one local build from another. A checkout with changes is no
  # commit, and its image names none rather than one it was not built from.
  # Untracked files are listed whatever `status.showUntrackedFiles` says: a new file under `lib/`
  # is built into the image as well.
  defp commit_args(runner, progress) do
    with {:head, {head, 0}} <- {:head, runner.run("git", ["rev-parse", "HEAD"])},
         head = String.trim(head),
         {:head, true} <- {:head, head =~ ~r/\A[0-9a-f]{40}\z/},
         {:status, {"", 0}} <-
           {:status, runner.run("git", ["status", "--porcelain", "--untracked-files=all"])} do
      ["EHOS_COMMIT=#{head}"]
    else
      {:status, {_changes, 0}} ->
        progress.({:step, "The checkout has changes, so the image names no commit"})
        []

      _git_failed ->
        progress.(
          {:step, "git did not say which commit the checkout is, so the image names no commit"}
        )

        []
    end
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

  Options: `:runner` and `:progress`, as for `up/1`, and `:build_args`, each `NAME=value` passed
  as a `--build-arg`.
  """
  @spec build_and_push(t(), String.t(), Path.t(), keyword()) ::
          {:ok, String.t()} | {:error, String.t()}
  def build_and_push(%__MODULE__{} = cluster, name, context, opts) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)

    # Pushed through the registry's port on this machine; the cluster pulls it by the registry's
    # own name (deploy/k3d/ehos.yaml).
    tag = "localhost:#{cluster.registry_port}/#{name}:dev"
    progress.({:step, "Building the image #{tag}"})

    build_args = opts |> Keyword.get(:build_args, []) |> Enum.flat_map(&["--build-arg", &1])

    with :ok <-
           run(runner, "docker", ["build", "--tag", tag | build_args] ++ [context]) do
      progress.({:step, "Pushing it to the cluster's registry"})
      pushed_digest(runner, tag)
    end
  end

  @doc """
  Pushes the image `source`, which this machine's Docker holds, to the cluster's registry as
  `name`. Returns its digest, by which the cluster pulls it as `<registry>:<port>/<name>@<digest>`.

  Options: `:runner`, as for `up/1`.
  """
  @spec push_image(t(), String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, String.t()}
  def push_image(%__MODULE__{} = cluster, name, source, opts) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    tag = "localhost:#{cluster.registry_port}/#{name}:dev"

    with :ok <- run(runner, "docker", ["tag", source, tag]), do: pushed_digest(runner, tag)
  end

  defp pushed_digest(runner, tag) do
    case runner.run("docker", ["push", tag]) do
      {output, 0} -> digest(output)
      result -> failure("docker", result)
    end
  end

  defp digest(push_output) do
    case Regex.run(~r/digest: (sha256:[0-9a-f]{64})/, push_output, capture: :all_but_first) do
      [digest] -> {:ok, digest}
      nil -> {:error, "`docker push` did not report a digest:\n" <> push_output}
    end
  end

  # Checked before building, which takes minutes, rather than discovered when the push fails.
  defp require_cluster(cluster, runner) do
    if exists?(cluster, runner),
      do:
        with(
          :ok <- require_https(cluster, runner),
          :ok <- own_traefik(cluster, target(cluster, runner, &Install.quiet/1)),
          do: current_k3s(cluster, runner)
        ),
      else: {:error, "There is no cluster #{cluster.name}. Run `mix ehos.cluster up`"}
  end

  # D-117 (#762): a cluster created before EHOS installed its own Traefik runs k3s's, which k3d
  # cannot take out of a cluster that exists; deployed to, its applications would admit a Traefik
  # in `ehos-ingress` that is not there. Refused, with what to do.
  defp own_traefik(cluster, target) do
    case Install.no_bundled_traefik(target) do
      :ok ->
        :ok

      {:error, "k3s's bundled Traefik" <> _} ->
        {:error,
         "The cluster #{cluster.name} runs k3s's Traefik: it was created before EHOS installed " <>
           "its own (D-117). Run `mix ehos.cluster down`, then `mix ehos.cluster up`"}

      error ->
        error
    end
  end

  # D-148 (#923): a cluster created on an older k3s keeps it, since k3d cannot move a cluster that
  # exists to another image; on Kubernetes 1.36 a policy made again refuses every new environment's
  # pods until the API server restarts. Refused, with what to do; a newer k3s is left alone.
  defp current_k3s(%__MODULE__{k3s: nil}, _runner), do: :ok

  defp current_k3s(cluster, runner) do
    args = ["get", "nodes", "--output", "jsonpath={.items[*].status.nodeInfo.kubeletVersion}"]

    case runner.run("kubectl", ["--context", context(cluster) | args]) do
      {output, 0} -> node_k3s(cluster, String.split(output))
      {output, _status} -> {:error, "kubectl could not list the cluster's nodes:\n" <> output}
    end
  end

  # Each node's release must be read, and none older than the pin; an answer that names no release,
  # or one that cannot be read, is refused rather than taken for a cluster that passes.
  defp node_k3s(cluster, []),
    do: {:error, "No node of the cluster #{cluster.name} said which k3s it runs"}

  defp node_k3s(cluster, running) do
    {:ok, pinned} = kubernetes_version(cluster.k3s)

    case Enum.find(running, &(kubernetes_version(&1) == :error)) do
      nil ->
        none_older(cluster, running, pinned)

      unread ->
        {:error,
         "A node of the cluster #{cluster.name} runs k3s #{inspect(unread)}, which is not a release"}
    end
  end

  defp none_older(cluster, running, pinned) do
    case Enum.find(
           running,
           &(Version.compare(elem(kubernetes_version(&1), 1), pinned) == :lt)
         ) do
      nil -> :ok
      older -> {:error, older_k3s(cluster, older)}
    end
  end

  defp older_k3s(cluster, running) do
    "The cluster #{cluster.name} runs k3s #{running}, older than the #{cluster.k3s} " <>
      "deploy/k3d/ehos.yaml pins, on which a policy made again refuses every new " <>
      "environment's pods (D-148, #923). Run `mix ehos.cluster down`, then " <>
      "`mix ehos.cluster up`"
  end

  # `v1.37.1+k3s1` is Kubernetes 1.37.1; k3s's own revision after the `+` is not compared.
  defp kubernetes_version("v" <> version),
    do: version |> String.split("+") |> hd() |> Version.parse()

  defp kubernetes_version(_other), do: :error

  # A cluster created before D-45 publishes 8080 and not 443, and k3d cannot add a port to a
  # cluster that exists, so it is refused rather than reported as serving https://ehos.localhost.
  defp require_https(cluster, runner) do
    case runner.run("k3d", ["cluster", "get", cluster.name, "--output", "json"]) do
      {output, 0} ->
        require_published_port(cluster, output)

      result ->
        failure("k3d", result)
    end
  end

  defp require_published_port(cluster, output) do
    case published_ports(output) do
      {:ok, ports} -> require_port(cluster, ports)
      :error -> {:error, "`k3d cluster get` did not describe a load balancer:\n" <> output}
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
  # Anything else is an error, not a cluster that publishes nothing.
  defp published_ports(output) do
    with {:ok, [_ | _] = clusters} <- Jason.decode(json(output)),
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

  # The runner merges stderr into the output, so k3d's JSON starts at the first line that opens it.
  defp json(output) do
    output
    |> String.split("\n")
    |> Enum.drop_while(&(not String.starts_with?(&1, "[")))
    |> Enum.join("\n")
  end

  defp exists?(cluster, runner),
    do: match?({_, 0}, runner.run("k3d", ["cluster", "get", cluster.name]))

  @doc """
  Runs `kubectl` against the cluster's own context with `args`, through `runner`. `:ok`, or the
  error with kubectl's output.
  """
  @spec kubectl(t(), module(), [String.t()]) :: :ok | {:error, EhosPlatform.Failure.message()}
  def kubectl(%__MODULE__{} = cluster, runner, args),
    do: Install.kubectl(target(cluster, runner, &Install.quiet/1), args)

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
