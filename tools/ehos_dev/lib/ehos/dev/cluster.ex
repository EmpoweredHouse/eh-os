defmodule Ehos.Dev.Cluster do
  @moduledoc """
  Makes a local Kubernetes cluster, installs EHOS on it from its distribution chart, and deletes
  it again (D-27).

  The cluster is k3d's `ehos`, which `EhosPlatform.K3d.Cluster.ehos/1` describes and
  `EhosPlatform.K3d` makes, starts, checks and deletes: the code `ehosctl local` makes its own
  cluster with (D-268). Its k3d configuration is written to `_build/k3d/ehos.yaml`, and every port
  it publishes, the Kubernetes API's included, is on 127.0.0.1 alone. Everything runs through
  `EhosPlatform.CommandRunner`, and every `helm` and `kubectl` call names the cluster's context, so
  no other cluster is ever touched.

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
      everything is ready and the console's certificate is issued. It turns on the role `ei` at
      `https://ei.ehos.localhost/`, whose keys the chart makes. When `ehos-system` holds the Secret
      `ehos-pull-credential`, which the developer creates, the chart gives it to environments as
      their pull credential;
    * `start/1` starts a stopped cluster again. When the API server came back at another address
      than the chart's network policies name, as k3d can give it, it installs the chart again with
      the image that runs, so EHOS's pods reach the API server again;
    * `down/1` deletes the cluster and its registry, once `:confirm` agrees;
    * `status/1` shows EHOS's pods.

  A cluster made with an earlier definition of `EhosPlatform.K3d.Definition` keeps what it was made
  with, since k3d cannot change a cluster that exists: `up/1`, `deploy/1` and `start/1` warn of
  what it lacks, and `mix ehos.cluster down`, then `up`, make it again.

  `Ehos.Dev.OutsideDatabase` adds a PostgreSQL server that stands for a cloud's, listed as a
  database outside the installation; `deploy/1` keeps its entry, and `down/1` deletes it.

  Each returns `{:ok, message}` or `{:error, message}`, where the message says what to do next.
  """

  alias Ehos.Dev.OutsideDatabase
  alias Ehos.Dev.Release
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.Install
  alias EhosPlatform.K3d
  alias EhosPlatform.K3d.Definition

  @config_file "_build/k3d/ehos.yaml"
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
  # amount; an installation's request stays the chart's.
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

  @typedoc "The developer's cluster, as `EhosPlatform.K3d` makes it (D-268)."
  @type t :: K3d.Cluster.t()

  @typedoc """
  The outcome of a command, with a sentence a developer can act on; a failed program's error is an
  `EhosPlatform.Failure`, with what the program printed apart.
  """
  @type result :: {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}

  @doc """
  The developer's cluster, `ehos`: `EhosPlatform.K3d.Cluster.ehos/1`, its k3d configuration written
  to `#{@config_file}`.

  Options: `:config_file`, where the configuration is written, and `:k3s`, a k3s as rancher/k3s
  tags it, such as `v1.36.4-k3s1`, instead of the one `EhosPlatform.K3d.Definition.k3s/0` pins,
  which raises an `ArgumentError` when it is not one. CI's Cluster job runs the oldest Kubernetes
  a release names so (D-268).

      iex> cluster = Ehos.Dev.Cluster.cluster(config_file: "/tmp/k3d.yaml")
      iex> {cluster.name, cluster.context, cluster.registry, cluster.registry_port, cluster.https_port}
      {"ehos", "k3d-ehos", "k3d-ehos-registry.localhost", 5111, 443}
  """
  @spec cluster(keyword()) :: t()
  def cluster(opts \\ []) do
    K3d.Cluster.ehos(
      config_file: Keyword.get_lazy(opts, :config_file, fn -> Ehos.Dev.path(@config_file) end),
      k3s: Keyword.get_lazy(opts, :k3s, &Definition.k3s/0)
    )
  end

  @doc "The host name the console answers on through the cluster's ingress."
  @spec host() :: String.t()
  def host, do: @host

  @doc "The kubeconfig context of the cluster."
  @spec context(t()) :: String.t()
  def context(%K3d.Cluster{context: context}), do: context

  @doc """
  The address EHOS answers on once `up/1` or `deploy/1` has finished, on this machine and inside
  the cluster. It is also the issuer of every credential EHOS signs there.
  """
  @spec url(t()) :: String.t()
  def url(cluster), do: K3d.Cluster.url(cluster)

  @doc "Where `deploy/1` writes the certificate of the cluster's CA."
  @spec ca_file() :: Path.t()
  def ca_file, do: Ehos.Dev.path(@ca_file)

  @doc """
  The certificate of the cluster's CA, in PEM, read from the cluster. Its key is never read.

  Options: `:runner`, as for `up/1`.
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
    * `:config_file`, `:k3s` — as for `cluster/1`. Only `up/1` takes `:k3s`: the other commands
      check the cluster against the pinned k3s.
    * `:loopback` — the `EhosPlatform.K3d.Loopback` that asks whether a port the cluster publishes
      is free at 127.0.0.1. Defaults to `EhosPlatform.K3d.LoopbackImpl`.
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
    {cluster, runner, progress} = setup(opts, [:config_file, :k3s])

    # D-79: what follows creating k3d is the installation every cluster gets.
    target = target(cluster, runner, progress)

    with {:ok, release} <- from_release(opts, runner),
         {:ok, _created_or_kept} <- K3d.create(cluster, k3d_opts(opts)),
         :ok <- warn_definition(cluster, runner, progress),
         :ok <- new_for_release(release, target),
         :ok <- own_traefik(cluster, target),
         :ok <- K3d.check(cluster, runner: runner),
         :ok <- Install.prerequisites(target),
         :ok <- Install.certificate_authority(target),
         :ok <- Install.name_in_cluster(target),
         :ok <- install_release(release, cluster, target, opts) do
      # Said once, above.
      deploy_on(cluster, opts, _warn? = false)
    end
  end

  # The release `--from-release` names, and the credential it is pulled with, read before the
  # cluster is made, so a missing token or release is said before minutes of installing. The
  # release is read with `EHOS_RELEASE_TOKEN`, else `GITHUB_TOKEN`, else the GitHub CLI's token,
  # since GitHub limits requests without one, and pulled with GHCR_TOKEN alone: the pull
  # credential goes into every environment (D-55), so it needs `read:packages` and nothing more.
  # CI's Cluster job gives it its job token, which reads the repository and its packages, and
  # writes nothing.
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
         "--from-release reads EHOS's release from EmpoweredHouse/eh-os with a token. " <>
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
    {cluster, _runner, _progress} = setup(opts)
    deploy_on(cluster, opts, _warn? = true)
  end

  # The cluster `up/1` made, on the k3s it was asked for, or the pinned one's.
  defp deploy_on(cluster, opts, warn?) do
    {runner, progress} = {runner(opts), progress(opts)}

    with :ok <- require_cluster(cluster, runner, progress, warn?),
         {:ok, digest} <- build_ehos(cluster, runner, progress) do
      install(cluster, runner, progress, digest, opts)
    end
  end

  # The chart, with the image `digest` from the cluster's registry.
  defp install(cluster, runner, progress, digest, opts) do
    ca_file = Keyword.get_lazy(opts, :ca_file, &ca_file/0)

    # D-59: the chart gives environments the CA's certificate, so it is read first.
    with :ok <- write_ca_certificate(cluster, runner, ca_file),
         target = target(cluster, runner, progress),
         # A cluster that cannot say stops the deploy, rather than leaving environments without
         # the credential (ehos-tools#174).
         {:ok, pull_credential?} <- Install.pull_credential(target),
         values_file = Keyword.get_lazy(opts, :values_file, fn -> Ehos.Dev.path(@values_file) end),
         :ok <- write_values(values_file, runner, outside_dir(opts)),
         :ok <- nats_claims_current(target),
         :ok <-
           Install.chart(target,
             repository: K3d.Cluster.image_prefix(cluster) <> "ehos",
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
  (D-117) and no older k3s than `EhosPlatform.K3d.Definition` pins (D-148), or what to do instead;
  what kubectl answers when it cannot ask the cluster. It warns of what a cluster made with an
  earlier definition lacks. Same options as `up/1`.
  """
  @spec require_cluster(keyword()) :: :ok | {:error, EhosPlatform.Failure.message()}
  def require_cluster(opts) do
    {cluster, runner, progress} = setup(opts)
    require_cluster(cluster, runner, progress, _warn? = true)
  end

  @doc """
  Starts the stopped cluster again and waits until its API server answers, with
  `EhosPlatform.K3d.start/2`.

  The chart's network policies name the API server's addresses as the chart read them when it was
  installed, and the node can come back at another address. If a policy does not admit the
  node's new address, EHOS's pods cannot reach the API server, and its databases do not come
  back: the chart is installed again, after the checks `deploy/1` makes, with the checkout's chart
  and the EHOS image that runs, which reads the new address; no image is built. Same options as
  `up/1`.
  """
  @spec start(keyword()) :: result()
  def start(opts \\ []) do
    {cluster, runner, progress} = setup(opts)

    case K3d.start(cluster, k3d_opts(opts)) do
      {:ok, :current} ->
        running(cluster, runner, progress)

      {:ok, {:moved, addresses}} ->
        mend(cluster, runner, progress, addresses, opts)

      {:error, _message} = error ->
        error
    end
  end

  defp running(cluster, runner, progress) do
    with :ok <- warn_definition(cluster, runner, progress),
         do: {:ok, "The cluster #{cluster.name} is running. EHOS is at #{url(cluster)}"}
  end

  defp mend(cluster, runner, progress, addresses, opts) do
    progress.(
      {:step,
       "The API server is now at #{Enum.join(addresses, ", ")}, which EHOS's network " <>
         "policies do not name. Installing the chart again with the image that runs"}
    )

    with :ok <- require_cluster(cluster, runner, progress, _warn? = true),
         {:ok, digest} <- running_digest(cluster, runner),
         do: install(cluster, runner, progress, digest, opts)
  end

  # The digest of the EHOS image governance runs, when it is one from the cluster's registry.
  defp running_digest(cluster, runner) do
    args =
      Install.kubectl_args(target(cluster, runner, &Install.quiet/1), [
        "-n",
        @namespace,
        "get",
        "deployment",
        "ehos-governance",
        "--output",
        ~S|jsonpath={.spec.template.spec.containers[?(@.name=="governance")].image}|
      ])

    repository = K3d.Cluster.image_prefix(cluster) <> "ehos@"

    case runner.run("kubectl", args) do
      {output, 0} -> registry_digest(output, repository)
      result -> failure("kubectl", result)
    end
  end

  defp registry_digest(image, repository) do
    pattern = ~r/\A#{Regex.escape(repository)}(sha256:[0-9a-f]{64})\z/

    case Enum.find_value(String.split(image, "\n"), &Regex.run(pattern, String.trim(&1))) do
      [_image, digest] ->
        {:ok, digest}

      nil ->
        {:error,
         "EHOS runs an image that is not from the cluster's registry. Run " <>
           "`mix ehos.cluster deploy` to install the chart again with an image built here"}
    end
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

    case K3d.presence(cluster, runner: runner) do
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
    # Its stand-in for a database outside the installation is on the cluster's network.
    with :ok <- OutsideDatabase.remove(runner),
         {:ok, _deleted_or_absent} <- K3d.delete(cluster, runner: runner, progress: progress),
         :ok <- OutsideDatabase.forget(outside_dir) do
      {:ok, "The cluster #{cluster.name} and its registry are deleted"}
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

    case K3d.presence(cluster, runner: runner) do
      :present -> pods(cluster, runner)
      :absent -> {:ok, "There is no cluster #{cluster.name}. Run `mix ehos.cluster up`"}
      {:error, _message} = error -> error
    end
  end

  defp pods(cluster, runner) do
    case runner.run("kubectl", K3d.kubectl_args(cluster, ["get", "pods", "-n", @namespace])) do
      {output, 0} -> {:ok, "#{url(cluster)}\n" <> output}
      result -> failure("kubectl", result)
    end
  end

  # D-268: only `up/1` takes `:k3s`; every other command holds the cluster to the pin.
  defp setup(opts, keys \\ [:config_file]) do
    {cluster(Keyword.take(opts, keys)), runner(opts), progress(opts)}
  end

  defp k3d_opts(opts), do: Keyword.take(opts, [:runner, :progress, :clock, :loopback])

  defp runner(opts), do: Keyword.get(opts, :runner, CommandRunnerImpl)
  defp progress(opts), do: Keyword.get(opts, :progress, fn _event -> :ok end)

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
      # whose built-in client the chart leaves off. #2665: no license server, so a developer never
      # registers a local cluster with EmpoweredHouse's, which the chart names by default.
      "governance" => %{
        "assistants" => %{"mcpInspector" => true},
        "license" => %{"serverUrl" => ""}
      },
      # D-EI: the role ei, which the chart leaves off, is on, so the cluster tests and the local
      # check reach it at https://ei.ehos.localhost/.
      "ei" => %{"enabled" => true},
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
      progress: progress,
      # What a refusal tells the developer to run: the local cluster's own task.
      server_command: "mix ehos.cluster"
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
  registry with `EhosPlatform.K3d.push/4`. Returns its digest, by which the cluster pulls it as
  `<registry>:<port>/<name>@<digest>`.

  Options: `:runner` and `:progress`, as for `up/1`, and `:build_args`, each `NAME=value` passed
  as a `--build-arg`.
  """
  @spec build_and_push(t(), String.t(), Path.t(), keyword()) ::
          {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}
  def build_and_push(%K3d.Cluster{} = cluster, name, context, opts) do
    runner = runner(opts)
    progress = progress(opts)

    # Built under the tag it is pushed by, through the registry's port on this machine, which
    # `EhosPlatform.K3d.push/4` gives it again before it pushes.
    tag = "localhost:#{cluster.registry_port}/#{name}:dev"
    progress.({:step, "Building the image #{tag}"})

    build_args = opts |> Keyword.get(:build_args, []) |> Enum.flat_map(&["--build-arg", &1])

    with :ok <- run(runner, "docker", ["build", "--tag", tag | build_args] ++ [context]) do
      progress.({:step, "Pushing it to the cluster's registry"})
      push_image(cluster, name, tag, runner: runner)
    end
  end

  @doc """
  Pushes the image `source`, which this machine's Docker holds, to the cluster's registry as
  `name`, with `EhosPlatform.K3d.push/4`. Returns its digest, by which the cluster pulls it as
  `<registry>:<port>/<name>@<digest>`.

  Options: `:runner`, as for `up/1`.
  """
  @spec push_image(t(), String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}
  def push_image(%K3d.Cluster{} = cluster, name, source, opts) do
    with {:ok, %{digest: digest}} <- K3d.push(cluster, name, source, runner: runner(opts)),
         do: {:ok, digest}
  end

  # Checked before building, which takes minutes, rather than discovered when the push fails.
  defp require_cluster(cluster, runner, progress, warn?) do
    case K3d.presence(cluster, runner: runner) do
      :present ->
        check_present(cluster, runner, progress, warn?)

      :absent ->
        {:error, "There is no cluster #{cluster.name}. Run `mix ehos.cluster up`"}

      {:error, _message} = error ->
        error
    end
  end

  defp check_present(cluster, runner, progress, warn?) do
    with :ok <- K3d.check(cluster, runner: runner),
         :ok <- own_traefik(cluster, target(cluster, runner, &Install.quiet/1)) do
      if warn?, do: warn_definition(cluster, runner, progress), else: :ok
    end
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

  # D-268: k3d cannot change a cluster that exists, so one made with an earlier definition keeps
  # what it lacks until it is made again, as #2886's Kubernetes API on every address of the
  # machine. It is said, and the command goes on: the cluster still runs EHOS.
  defp warn_definition(cluster, runner, progress) do
    with {:ok, number} <- K3d.definition(cluster, runner: runner),
         do: say_lacks(cluster, Definition.lacks(number), progress)
  end

  defp say_lacks(_cluster, [] = _lacks, _progress), do: :ok

  defp say_lacks(cluster, lacks, progress) do
    progress.(
      {:warning, "The cluster #{cluster.name} was made with an earlier definition",
       "It lacks #{Enum.join(lacks, "; ")}. Run `mix ehos.cluster down`, then " <>
         "`mix ehos.cluster up`, to make it again: that deletes what it holds."}
    )

    :ok
  end

  @doc """
  Runs `kubectl` against the cluster's own context with `args`, through `runner`. `:ok`, or the
  error with kubectl's output.
  """
  @spec kubectl(t(), module(), [String.t()]) :: :ok | {:error, EhosPlatform.Failure.message()}
  def kubectl(%K3d.Cluster{} = cluster, runner, args),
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
