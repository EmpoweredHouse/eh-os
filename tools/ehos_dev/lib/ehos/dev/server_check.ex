defmodule Ehos.Dev.ServerCheck do
  @moduledoc """
  Checks a server made from nothing, by one command: `mix ehos.server.check` (D-85). It does what
  the installation administrator does (D-109), with the server's and the cluster's own access,
  which also reaches the console's functions as the platform's administrator, with the released
  `ehosctl` this repository pins (`Ehos.Dev.Ehosctl`) and a released EHOS, by version, never a
  checkout, each step timed, so a run can be compared with the 23.4 minutes a person took:

    1. `ehosctl doctor`: the tools the platform plane runs, and the provider's credentials;
    2. the server made from nothing (`ehosctl server up`);
    3. the tunnel to its API server (`ehosctl server tunnel`), and the server's state read back
       (`ehosctl server status`);
    4. EHOS installed by version (`ehosctl install`);
    5. the provider's firewall, from the machine that runs the check, over TCP: SSH, HTTP and
       HTTPS answer, and the API server's port, the kubelet's and the node port of each Service
       there is once EHOS is installed do not;
    6. `ehos-ledger` deployed through the functions the console calls, by the script the Cluster
       job's closing test runs in the governance pod (`Ehos.FirstDeployment`);
    7. ledger serving at its address: a command recorded with a credential EHOS issued;
    8. the governance plane down: a connection to the console fails, a deployment through the API
       among them, ledger still decides with the credentials issued before, and the governance
       plane is put back;
    9. G-23 measured, not asserted: three pods in the environment try the ingress controller's
       plain port directly from their first instant, and how long they got through is recorded;
   10. the server restarted: how long until the console, then ledger, answer again, and an entry
       recorded after it with a fresh credential;
   11. with `:upgrade_to`, EHOS upgraded to that release (`ehosctl upgrade`), ledger still serving
       with the credentials issued before it, and a downgrade back refused.

  A step that fails stops the run, and the steps after it are reported as not run. Removing the
  server is not a step but `down/1`, which a CI job runs whatever happened before (D-85).

  Nothing here asks a question or reads a keychain: every secret comes from the environment or an
  option. The console's steps are the scripts in `test/support/cluster`, read from the
  repository, so this and the Cluster job's closing test deploy the same way.
  """

  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.PortProbeImpl
  alias EhosPlatform.ClockImpl
  alias EhosPlatform.CommandRunner
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.Failure
  alias EhosPlatform.Install
  alias EhosPlatform.Server
  alias EhosPlatform.TmpDir

  # The application Stage 5's closing test deploys (Ehos.FirstDeployment reads it from here): an
  # index for linux/amd64 and arm64, so it runs on Oracle's Ampere and on GCP's x86 alike.
  @ledger_image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"
  @ledger_manifest "test/support/fixtures/manifests/ledger.v2.json"
  @scripts "test/support/cluster"
  @environment "production"
  @env_namespace "ehos-env-production"
  @system_namespace "ehos-system"
  @governance ["-n", @system_namespace, "deployment/ehos-governance"]
  # A bound on each request a short kubectl call makes, so one stuck on a wedged API server or
  # tunnel fails within the run's bounds instead of outlasting them. Not on `rollout status` or
  # `exec`, which last as long as what they wait for or run.
  @request_timeout "--request-timeout=30s"
  # How many TLS alerts in a row ledger's address may answer, while cert-manager issues ledger's
  # certificate and Traefik loads it, before one is taken as the answer: a wrong CA fails in half
  # a minute, not a whole one.
  @tls_alerts 30
  # What SSH says when it exits 255 before a session opened: the address not reached, the
  # connection dropped while the two ends exchange identities, the host key or the login refused.
  @ssh_never_opened [
    "connect to host",
    "kex_exchange_identification",
    "Could not resolve hostname",
    "Permission denied",
    "Host key verification failed",
    "Too many authentication failures",
    "Unable to negotiate",
    "banner exchange",
    "Load key",
    "REMOTE HOST IDENTIFICATION HAS CHANGED"
  ]
  # G-23's target: the ingress controller's plain entrypoint, whichever Traefik runs, which an
  # environment's rules let no pod reach (they admit its TLS port alone) and which no rule of its
  # own closes. The governance plane's ports were the target until it admitted Traefik alone
  # (eh-os#778), which refused every probe from the first attempt and measured nothing.
  @probe_selector "app.kubernetes.io/name=traefik"
  @probe_port 8000
  # What the provider's firewall admits from the machine that runs the check, whose addresses the
  # first `up` admits SSH from: SSH, HTTP and HTTPS. What listens on the node's addresses behind it
  # and must not answer from outside: the API server, reached only through the SSH tunnel, and the
  # kubelet, besides every Service's node port (eh-os#1485). UDP is not tried: a probe cannot tell
  # a closed UDP port from one that does not answer.
  @open_ports [22, 80, 443]
  @closed_ports [6443, 10_250]

  @default_name "check"
  # D-126: a run names its cloud, one `ehosctl server up` takes; the workflow offers oci alone (D-85).
  @providers ~w(oci aws gcp)
  @stage_10_minutes 23.4

  # The steps that, together, take a server from nothing to an application serving.
  @from_nothing ["server", "tunnel", "install", "deploy", "serving"]

  @typedoc "One step of a run: whether it passed, how long it took, and what it found."
  @type step :: %{
          id: String.t(),
          title: String.t(),
          outcome: :passed | :failed | :not_run,
          ms: non_neg_integer() | nil,
          detail: String.t()
        }

  @doc "The image of the application a run deploys, pinned by digest."
  @spec ledger_image() :: String.t()
  def ledger_image, do: @ledger_image

  @doc "The manifest it is deployed with, an `ehos.manifest/v2`, from the repository's root."
  @spec ledger_manifest() :: Path.t()
  def ledger_manifest, do: Ehos.Dev.path(@ledger_manifest)

  @doc "The providers a run may name (D-126)."
  @spec providers() :: [String.t()]
  def providers, do: @providers

  @doc "The installation a run makes unless told another: `#{@default_name}`."
  @spec default_name() :: String.t()
  def default_name, do: @default_name

  @doc """
  Runs every step in order and returns them, with `:ok` when all passed. A step that fails stops
  the run; the server stays until `down/1`.

  ## Options

    * `:version` — the EHOS release to install, `0.6.0` (required).
    * `:upgrade_to` — a later release to upgrade it to, after the checks; none unless given.
    * `:name` — the installation. Defaults to `#{@default_name}`, so a person's own `trial` is
      never touched.
    * `:binary` — the `ehosctl` binary to run, as `Ehos.Dev.Ehosctl.binary/2` downloaded it, or
      a function that downloads it, `{:ok, path}` or `{:error, message}`, when it is needed. It
      takes `EHOS_STATE_PASSPHRASE`, `GHCR_TOKEN`, `GHCR_USERNAME` and the GitHub token that reads
      eh-os's releases from this process's environment.
    * `:provider` — `oci`, `aws` or `gcp` (required, D-126): the `ehosctl` this repository pins
      may predate ehos-tools#343 and make a server on Oracle for a run that names none.
    * `ehosctl server up`'s other options, passed on to it: `:region`, `:aws_profile`,
      `:gcp_project`, `:ssh_key` and `:availability_domain`, never `--replace`. SSH admits the
      machine that runs the check, which the first `up` finds (eh-os#2218).
    * `:ehosctl` — runs `ehosctl` with a list of arguments, `{:ok, output}` or `{:error,
      message}`. Defaults to running `:binary`; for tests.
    * `:env` — reads an environment variable for the `ehosctl` that `:binary` runs. Defaults to
      `System.get_env/1`; for tests.
    * `:mask` — takes the bytes the cluster holds as its pull credential once EHOS is installed,
      and returns `:ok`, so a CI log can hide them; none unless given, and nothing is read then.
    * `:remote` — runs a command on the server over SSH. Defaults to `EhosPlatform.Server`'s; for
      tests.
    * `:runner` and `:progress` — as for `EhosPlatform.Server`.
    * `:sleep` — waits a number of milliseconds between this run's own tries; for tests.
    * `:platform_clock` — the `EhosPlatform.Clock` given to `EhosPlatform.Server` and the install's
      target as their `:clock` (a module, unlike this run's own `:clock`), should a call of theirs
      wait. Defaults to `EhosPlatform.ClockImpl`; for tests.
    * `:home` — where the installation's files are read, `~/.ehos` unless given, which is where
      `ehosctl` writes them; another, for tests.
    * `:http` — makes one HTTPS request from Req's options. Defaults to Req; for tests.
    * `:port_probe` — the `Ehos.Dev.PortProbe` that tries the server's ports from outside.
      Defaults to `Ehos.Dev.PortProbeImpl`.
    * `:budget` — minutes after which no step is started, 35 unless given. A step started before
      then runs to its own bounds.
    * `:clock` — milliseconds from a fixed point; for tests.
  """
  @spec run(keyword()) :: {:ok | :error, [step()]}
  def run(opts) do
    unless opts[:provider] in @providers,
      do:
        raise(ArgumentError,
          message: "a server check names its provider, one of #{Enum.join(@providers, ", ")}"
        )

    steps =
      [
        {"doctor", "The platform plane's tools (`ehosctl doctor`)", &doctor/1},
        {"server", "Server made from nothing (`ehosctl server up`)", &make_server/1},
        {"tunnel", "Tunnel to its API server (`ehosctl server tunnel`)", &open_tunnel/1},
        {"status", "The server read back (`ehosctl server status`)", &status/1},
        {"install", "EHOS #{opts[:version]} installed (`ehosctl install`)", &install/1},
        {"firewall", "The provider's firewall, from outside", &firewall/1},
        {"deploy", "ehos-ledger deployed through the console's functions", &deploy/1},
        {"serving", "ehos-ledger serving at its address", &serving/1},
        {"governance_down", "Governance plane down (P-7, FM-11)", &governance_down/1},
        {"g23", "G-23 measured", &g23/1},
        {"restart", "Server restarted", &restart/1}
      ] ++ upgrade_steps(opts[:upgrade_to])

    ctx = context(opts)
    ctx = Map.put(ctx, :deadline, ctx.clock.() + Keyword.get(opts, :budget, 35) * 60_000)
    {results, _ctx} = Enum.map_reduce(steps, ctx, &run_step/2)
    outcome = if Enum.all?(results, &(&1.outcome == :passed)), do: :ok, else: :error
    {outcome, results}
  end

  defp upgrade_steps(nil), do: []

  defp upgrade_steps(version),
    do: [
      {"upgrade", "EHOS upgraded to #{version} (`ehosctl upgrade`)", &upgrade/1},
      {"upgraded", "ehos-ledger serving after the upgrade, with its credentials", &upgraded/1},
      {"downgrade", "A downgrade refused", &downgrade/1}
    ]

  defp run_step({id, title, _fun}, :stopped) do
    {%{id: id, title: title, outcome: :not_run, ms: nil, detail: "An earlier step failed"},
     :stopped}
  end

  # A step is not started past the run's budget, so a CI step's own bound, a little above it,
  # stops the run between steps rather than in the middle of `tofu apply`.
  defp run_step({id, title, fun}, %{deadline: deadline} = ctx) do
    if ctx.clock.() >= deadline do
      {%{
         id: id,
         title: title,
         outcome: :failed,
         ms: nil,
         detail: "Not started: the run's budget is spent"
       }, :stopped}
    else
      timed_step({id, title, fun}, ctx)
    end
  end

  defp timed_step({id, title, fun}, ctx) do
    started = ctx.clock.()
    ctx.progress.({:step, title})

    {outcome, detail, next} =
      case attempt(fun, ctx) do
        {:ok, detail, ctx} ->
          {:passed, detail, ctx}

        {:error, message} when is_binary(message) or is_struct(message, Failure) ->
          {:failed, to_string(message), :stopped}

        _other ->
          {:failed, "The step returned neither a result nor an error", :stopped}
      end

    {%{id: id, title: title, outcome: outcome, ms: ctx.clock.() - started, detail: detail}, next}
  end

  # A step that raises is a failed step, so the run still ends with its summary.
  # Only the exception's kind is told: its message may hold the step's context, whose options and
  # credentials must not reach CI's log.
  defp attempt(fun, ctx) do
    fun.(ctx)
  rescue
    exception -> {:error, "The step raised #{inspect(exception.__struct__)}"}
  catch
    kind, _reason -> {:error, "The step ended with #{kind}"}
  end

  @doc """
  Removes the installation's server when a run made one: `ehosctl server down --installation
  <name> --yes`, without a question, which `ehosctl` takes only with the name on the command
  line. When nothing was made, no variables were written, it says so and succeeds, so a CI
  job can run it whatever happened before. Once the server is removed, it removes the
  installation's folder too, so the next run makes its server from nothing, as a CI job does.
  Takes `run/1`'s options.
  """
  @spec down(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def down(opts) do
    ctx = context(opts)

    cond do
      not Server.valid_name?(ctx.name) ->
        {:error, Server.name_rule()}

      Server.made?(ctx.server_opts) ->
        ["server", "down", "--installation", ctx.name, "--yes"]
        |> Kernel.++(down_version(ctx))
        |> ctx.ehosctl.()
        |> forget_installation(ctx.dir)

      true ->
        {:ok, "No server ehos-#{ctx.name} was made, so nothing is removed"}
    end
  end

  # From ehosctl 0.68.0 on, `up` admits SSH from the entries an earlier `up` kept in the folder
  # (ehos-tools T-48), which `down` keeps, so a run on another network would admit the last one's
  # addresses and not reach its server. The server is gone, so nothing in the folder is needed;
  # the name was held to the installation's rule before the folder was read.
  # sobelow_skip ["Traversal.FileModule"]
  # ehosctl's own advice about the folder is done once it is gone, which the result says.
  defp forget_installation({:ok, output}, dir) do
    case File.rm_rf(dir) do
      {:ok, _paths} ->
        {:ok,
         output <> "\nThe check removed the folder #{dir}, so ehosctl's advice about it is done."}

      {:error, reason, path} ->
        {:error,
         "The server is removed, but the check could not remove #{path} " <>
           "(#{:file.format_error(reason)}). Remove the folder #{dir} before the next run."}
    end
  end

  defp forget_installation(failed, _dir), do: failed

  # The release whose modules made the server, for a `down` after an `up` cut off before it kept
  # them. With modules kept, ehosctl takes those and refuses another version, so none is given:
  # a server an earlier check left, from another release, is removed with its own.
  defp down_version(ctx) do
    with false <- File.exists?(Path.join([ctx.dir, "release", "release.json"])),
         version when is_binary(version) <- ctx.opts[:version],
         {:ok, _version} <- Version.parse(version) do
      ["--version", version]
    else
      _kept_or_none -> []
    end
  end

  defp context(opts) do
    name = Keyword.get(opts, :name, @default_name)
    server_opts = server_opts(opts, name)

    %{
      opts: opts,
      name: name,
      dir: Server.dir(server_opts),
      server_opts: server_opts,
      runner: Keyword.get(opts, :runner, CommandRunnerImpl),
      progress: Keyword.get(opts, :progress, fn _event -> :ok end),
      sleep: Keyword.get(opts, :sleep, &Process.sleep/1),
      clock: Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end),
      http: Keyword.get(opts, :http, &request/1),
      port_probe: Keyword.get(opts, :port_probe, PortProbeImpl),
      ehosctl: Keyword.get_lazy(opts, :ehosctl, fn -> &run_ehosctl(opts, name, &1) end),
      remote: Keyword.get(opts, :remote, &Server.remote/2)
    }
  end

  # The pinned binary, with what it reads from the environment as this process has it, and its
  # configuration in the installation's directory, so a run never writes a person's own
  # (`EHOSCTL_CONFIG_DIR`) nor follows one they chose (`EHOSCTL_INSTALLATION`). It finds its tools
  # through mise outside this checkout, whose .tool-versions it never reads.
  # The name is held to the installation's rule before its directory is made.
  defp run_ehosctl(opts, name, args) do
    if Server.valid_name?(name),
      do: run_valid_ehosctl(opts, name, args),
      else: {:error, Server.name_rule()}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp run_valid_ehosctl(opts, name, args) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    dir = opts |> Keyword.get(:home, "~/.ehos") |> Path.expand() |> Path.join(name)

    with {:ok, binary} <- binary(Keyword.fetch!(opts, :binary)) do
      File.mkdir_p!(Path.join(dir, "ehosctl"))

      env = [
        {"EHOSCTL_CONFIG_DIR", Path.join(dir, "ehosctl")},
        {"EHOSCTL_INSTALLATION", nil},
        # Unpacked beside the binary, never into the user's application data, where another
        # build of the same version could run instead of the one checked.
        {"EHOSCTL_INSTALL_DIR", Path.join(Path.dirname(binary), "unpacked")}
        | secrets(Keyword.get(opts, :env, &System.get_env/1))
      ]

      ehosctl_output(runner, binary, args, env)
    end
  end

  # EhosPlatform's runner withholds a secret from a program it starts unless the caller sets it:
  # the state's passphrase, which `ehosctl server up` and `down` read, and after 0.29 the token
  # of `GHCR_TOKEN`, which `ehosctl install` and `upgrade` read (#2962). Unset, each stays unset:
  # a name given as nil would unset it all the same.
  defp secrets(env) do
    for name <- ["EHOS_STATE_PASSPHRASE", "GHCR_TOKEN"],
        value = env.(name),
        do: {name, value}
  end

  defp ehosctl_output(runner, binary, args, env) do
    case runner.run_env(binary, args, env) do
      {output, 0} ->
        {:ok, output}

      {output, status} when is_integer(status) ->
        {:error,
         "`ehosctl #{Enum.join(args, " ")}` failed with exit status #{status}:\n" <>
           redact(output)}

      {:error, :not_found} ->
        {:error, "#{binary} is not there to run"}
    end
  rescue
    # A program that cannot start raises with its environment in the stacktrace, secrets included,
    # and `down/1` has no step around it: the kind of the error alone is told.
    exception ->
      {:error, "#{binary} could not be started: #{inspect(exception.__struct__)}"}
  end

  # A path, or a function that downloads the binary when it is first needed, as `down/1` does
  # only when a server was made.
  defp binary(path) when is_binary(path), do: {:ok, path}
  defp binary(download) when is_function(download, 0), do: download.()

  # What EhosPlatform.Server reads, and never `:replace`: a run does not replace a server it finds.
  defp server_opts(opts, name) do
    opts
    |> Keyword.take([
      :home,
      :passphrase,
      :provider,
      :region,
      :aws_profile,
      :gcp_project,
      :ssh_key,
      :availability_domain,
      :oci_config,
      :oci_profile,
      :runner,
      :progress,
      :source
    ])
    |> Keyword.update(:source, Ehos.Dev.source(), &(&1 || Ehos.Dev.source()))
    |> Keyword.put(:name, name)
    |> Keyword.put(:clock, Keyword.get(opts, :platform_clock, ClockImpl))
  end

  ## The steps

  defp doctor(ctx) do
    with {:ok, output} <- ctx.ehosctl.(["doctor"]),
         do: {:ok, "ehosctl #{Ehosctl.version()}: " <> first_line(output), ctx}
  end

  defp make_server(ctx) do
    args =
      ["server", "up", "--installation", ctx.name, "--version", ctx.opts[:version]] ++
        server_flags(ctx.opts)

    with {:ok, output} <- ctx.ehosctl.(args), do: {:ok, last_line(output), ctx}
  end

  # `ehosctl server up`'s flags from the run's options; never `--replace`, so a run does not
  # replace a server it finds.
  defp server_flags(opts) do
    flags =
      for {key, flag} <- [
            provider: "--provider",
            region: "--region",
            aws_profile: "--aws-profile",
            gcp_project: "--gcp-project",
            ssh_key: "--ssh-key",
            availability_domain: "--availability-domain"
          ],
          value = opts[key],
          value not in [nil, ""],
          do: [flag, to_string(value)]

    List.flatten(flags)
  end

  # ehosctl does not keep the key `up` was given: every command that reaches the server over SSH
  # is given it again, or it takes `~/.ssh/ehos_oci`.
  defp key_flag(opts) do
    case opts[:ssh_key] do
      key when is_binary(key) and key != "" -> ["--ssh-key", key]
      _none -> []
    end
  end

  # The server's address, parsed once here: SSH, the URLs and the firewall's probes take the parsed
  # form, so nothing the record carried beside an address reaches them.
  defp open_tunnel(ctx) do
    with {:ok, _output} <-
           ctx.ehosctl.(["server", "tunnel", "--installation", ctx.name] ++ key_flag(ctx.opts)),
         {:ok, recorded} <- read_json_key(Path.join(ctx.dir, "tunnel.json"), "address"),
         {:ok, ip} <- ip_address(recorded, "The tunnel's record names no address") do
      address = ip |> :inet.ntoa() |> to_string()

      {:ok, "The API server answers through the tunnel; the server is at #{address}",
       Map.merge(ctx, %{ip: ip, address: address})}
    end
  end

  defp status(ctx) do
    with {:ok, output} <-
           ctx.ehosctl.(["server", "status", "--installation", ctx.name] ++ key_flag(ctx.opts)),
         do: {:ok, first_line(output), ctx}
  end

  defp install(ctx) do
    version = ctx.opts[:version]

    with {:ok, _output} <-
           ctx.ehosctl.(["install", "--installation", ctx.name, "--version", version]),
         {:ok, host} <- read_json_key(Path.join(ctx.dir, "install.json"), "host"),
         ctx = installed(ctx, host),
         :ok <- mask_pull_credential(ctx, ctx.opts[:mask]) do
      {:ok, "EHOS #{version} answers at https://#{host}", ctx}
    end
  end

  defp installed(ctx, host) do
    target = %Install{
      context: "ehos-#{ctx.name}",
      host: host,
      source: Keyword.fetch!(ctx.server_opts, :source),
      kubeconfig: Path.join(ctx.dir, "kubeconfig"),
      runner: ctx.runner,
      progress: ctx.progress,
      clock: Keyword.fetch!(ctx.server_opts, :clock),
      server_command: "ehosctl server"
    }

    Map.merge(ctx, %{host: host, target: target, ca_file: Path.join(ctx.dir, "ca.crt")})
  end

  # The bytes the cluster holds as its pull credential, and each registry's `auth` in them, given
  # to `:mask`, so CI's log hides them whatever form the released `ehosctl` wrote them in (#2568).
  # Read as JSON: a jsonpath that fails makes kubectl print the whole Secret. No failure says what
  # kubectl printed, which can hold the credential.
  defp mask_pull_credential(_ctx, nil), do: :ok

  defp mask_pull_credential(ctx, mask) do
    args = ["-n", @system_namespace, "get", "secret", "ehos-pull-credential", "-o", "json"]

    with {:ok, output} <- secret_output(kubectl_run(ctx, args)),
         {:ok, held} <- held_credential(json_object_in(output)) do
      Enum.each(credential_forms(held), mask)
    end
  end

  defp secret_output({output, 0}), do: {:ok, output}

  defp secret_output({_output, status}) when is_integer(status),
    do:
      {:error,
       "`kubectl get secret ehos-pull-credential` failed with exit status #{status}; " <>
         "what it printed is not shown, since it can hold the credential"}

  defp secret_output({:error, :not_found} = result), do: kubectl_failed(result)

  defp held_credential({:ok, %{"data" => %{".dockerconfigjson" => held}}})
       when is_binary(held) and held != "",
       do: {:ok, held}

  defp held_credential({:ok, _other}),
    do:
      {:error,
       "#{@system_namespace} holds no .dockerconfigjson in ehos-pull-credential for the log to mask"}

  defp held_credential({:error, _not_json}),
    do:
      {:error,
       "`kubectl get secret ehos-pull-credential` printed no JSON object; " <>
         "what it printed is not shown, since it can hold the credential"}

  # The JSON object kubectl printed, from the first line that starts with `{` to the last that
  # ends with `}`: the runner merges stderr, so a warning can come before or after it.
  defp json_object_in(output) do
    output
    |> String.split("\n")
    |> Enum.drop_while(&(not String.starts_with?(&1, "{")))
    |> Enum.reverse()
    |> Enum.drop_while(&(not String.ends_with?(&1, "}")))
    |> Enum.reverse()
    |> Enum.join("\n")
    |> Jason.decode()
  end

  # The Secret's bytes and each registry's `auth` in the document they encode. A value with a line
  # break is left out: it would end the workflow command, and print the rest of itself.
  defp credential_forms(held) do
    auths =
      with {:ok, json} <- Base.decode64(held),
           {:ok, %{"auths" => %{} = registries}} <- Jason.decode(json) do
        for {_registry, %{"auth" => auth}} when is_binary(auth) <- registries, do: auth
      else
        _not_a_docker_config -> []
      end

    Enum.reject([held | auths], &(&1 == "" or String.contains?(&1, ["\n", "\r"])))
  end

  defp firewall(ctx) do
    with {:ok, node_ports} <- node_ports(ctx) do
      answers = answers(ctx, @open_ports ++ @closed_ports ++ node_ports)

      # The providers' firewalls drop what they refuse, so a refusal comes from the server and the
      # firewall let the connection through. A port that must be closed fails when it is refused:
      # kube-proxy refuses a node port that has no endpoint, though the firewall admits it.
      firewall_outcome(
        reached(answers, @closed_ports ++ node_ports),
        not_open(answers, @open_ports),
        node_ports,
        ctx
      )
    end
  end

  # How each port answers from this machine, 3 seconds at most each.
  defp answers(ctx, ports), do: Map.new(ports, &{&1, ctx.port_probe.answer(ctx.ip, &1, 3_000)})

  defp reached(answers, ports), do: for(p <- ports, answers[p] != :silent, do: {p, answers[p]})
  defp not_open(answers, ports), do: for(p <- ports, answers[p] != :open, do: {p, answers[p]})

  # Every TCP node port of every Service there is once EHOS is installed, the ingress controller's
  # among them, which k3s opens on the node's addresses. A UDP port is not tried: see @open_ports.
  defp node_ports(ctx) do
    args = [
      "get",
      "service",
      "--all-namespaces",
      "-o",
      ~S'jsonpath={.items[*].spec.ports[?(@.protocol=="TCP")].nodePort}'
    ]

    case kubectl_run(ctx, args) do
      {output, 0} -> parse_ports(output)
      result -> kubectl_failed(result)
    end
  end

  # kubectl's warnings, which it merges into the answer, start with "Warning:"; the answer is the
  # line left, empty when no Service has a node port.
  defp parse_ports(output) do
    words =
      output
      |> String.split("\n", trim: true)
      |> Enum.reject(&String.starts_with?(&1, "Warning:"))
      |> List.last("")
      |> String.split()

    Enum.reduce_while(words, {:ok, []}, fn word, {:ok, ports} ->
      case Integer.parse(word) do
        {port, ""} when port in 1..65_535 -> {:cont, {:ok, Enum.uniq(ports ++ [port])}}
        _other -> {:halt, {:error, "A Service's node port is not a port: #{inspect(word)}"}}
      end
    end)
  end

  defp firewall_outcome([], [], node_ports, ctx) do
    {:ok,
     "SSH, HTTP and HTTPS answer; the API server, the kubelet and #{length(node_ports)} node " <>
       "ports do not", ctx}
  end

  defp firewall_outcome(open, closed, _node_ports, _ctx) do
    {:error, [answering(open), silent(closed)] |> Enum.reject(&is_nil/1) |> Enum.join("; ")}
  end

  defp answering([]), do: nil

  defp answering(ports),
    do: "From outside, these ports answer and must not: #{Enum.map_join(ports, ", ", &port/1)}"

  defp silent([]), do: nil

  defp silent(ports),
    do: "From outside, these ports are not open: #{Enum.map_join(ports, ", ", &port/1)}"

  defp port({port, :refused}), do: "#{port} (refused)"
  defp port({port, _open_or_silent}), do: Integer.to_string(port)

  defp first_line(output), do: output |> String.split("\n", trim: true) |> List.first("")
  defp last_line(output), do: output |> String.split("\n", trim: true) |> List.last("")

  # The console's steps, as an administrator: the environment, its database, the deployment, and
  # a clerk and an auditor with a credential each (test/support/cluster/first_deployment.exs).
  defp deploy(ctx) do
    with {:ok, ctx} <- issue_credentials(ctx),
         :ok <-
           await(ctx, "The operator did not make ledger's workload", 300, 5_000, fn ->
             match?({_output, 0}, kubectl_result(ctx, ["get", "deployment", "ledger"]))
           end),
         :ok <-
           kubectl_ok(
             ctx,
             ["-n", @env_namespace, "rollout", "status", "deployment/ledger", "--timeout=6m"],
             :unbounded
           ) do
      {:ok, "#{@ledger_image} rolled out in #{@environment}", ctx}
    end
  end

  # Deploys ledger again on a later call: a new decision whose spec differs only by its id, so
  # nothing rolls out, and two new people with fresh credentials.
  defp issue_credentials(ctx) do
    with {:ok, manifest} <- read_repository_file(@ledger_manifest),
         {:ok, %{"clerk" => %{"token" => clerk}, "auditor" => %{"token" => auditor}}} <-
           governance_eval(
             &kubectl_run(ctx, &1, :unbounded),
             Path.join(@scripts, "first_deployment.exs"),
             "FIRST_DEPLOYMENT",
             manifest: manifest,
             image: @ledger_image,
             run: System.system_time(:millisecond)
           ) do
      {:ok, Map.merge(ctx, %{clerk: clerk, auditor: auditor})}
    else
      # Not shown: what it printed would show the credentials in CI's log.
      {:ok, _other} -> {:error, "first_deployment.exs printed no clerk's and auditor's tokens"}
      error -> error
    end
  end

  defp serving(ctx) do
    case ledger_command(ctx, ctx.clerk) do
      {:ok, 200, _body} -> {:ok, "The clerk's credential recorded an entry", ctx}
      result -> {:error, "ledger did not record the clerk's entry: " <> describe(result)}
    end
  end

  # P-7 and FM-11, as governance_stopped_test.exs and #233 checked them. The governance plane is
  # put back whatever the checks found.
  defp governance_down(ctx) do
    with {:ok, replicas} <-
           kubectl_value(ctx, ["get", "-o", "jsonpath={.spec.replicas}" | @governance]),
         {:ok, selector} <- governance_selector(ctx) do
      checked_and_restored(ctx, replicas, selector)
    end
  end

  defp checked_and_restored(ctx, replicas, selector) do
    checked =
      with :ok <- scale_governance(ctx, 0),
           :ok <- governance_pods_gone(ctx, selector),
           :ok <- console_unavailable(ctx),
           do: ledger_decides(ctx)

    restored =
      with :ok <- scale_governance(ctx, replicas),
           do: kubectl_ok(ctx, ["rollout", "status", "--timeout=5m" | @governance], :unbounded)

    case {checked, restored} do
      {{:ok, detail}, :ok} ->
        {:ok, detail, ctx}

      {{:ok, _detail}, {:error, back}} ->
        {:error, "EHOS did not come back: " <> back}

      {{:error, message}, :ok} ->
        {:error, message}

      {{:error, message}, {:error, back}} ->
        {:error, message <> "\nEHOS did not come back: " <> back}
    end
  end

  defp scale_governance(ctx, replicas),
    do: kubectl_ok(ctx, ["scale", "--replicas=#{replicas}" | @governance])

  # The selector the governance Deployment finds its pods by, read from it, so a label the chart
  # changed cannot make pods that still run look gone. Its `.status.replicas` would not do: a pod
  # being terminated, still serving through its grace period, is no longer counted there.
  defp governance_selector(ctx) do
    with {:ok, json} <-
           kubectl_value(ctx, ["get", "-o", "jsonpath={.spec.selector}" | @governance]) do
      selector_requirements(json)
    end
  end

  defp selector_requirements(json) do
    with {:ok, %{} = selector} <- Jason.decode(json),
         {:ok, [_one | _more] = requirements} <- requirements(selector) do
      {:ok, Enum.join(requirements, ",")}
    else
      _other -> {:error, "The governance Deployment's selector is not one: #{inspect(json)}"}
    end
  end

  # A label selector as `kubectl -l` reads it: its labels, then its expressions.
  defp requirements(selector) do
    labels = for {key, value} <- Map.get(selector, "matchLabels", %{}), do: "#{key}=#{value}"

    selector
    |> Map.get("matchExpressions", [])
    |> Enum.reduce_while({:ok, labels}, fn expression, {:ok, done} ->
      case requirement(expression) do
        {:ok, requirement} -> {:cont, {:ok, done ++ [requirement]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp requirement(%{"key" => key, "operator" => "In", "values" => [_ | _] = values}),
    do: {:ok, "#{key} in (#{Enum.join(values, ",")})"}

  defp requirement(%{"key" => key, "operator" => "NotIn", "values" => [_ | _] = values}),
    do: {:ok, "#{key} notin (#{Enum.join(values, ",")})"}

  defp requirement(%{"key" => key, "operator" => "Exists"}), do: {:ok, key}
  defp requirement(%{"key" => key, "operator" => "DoesNotExist"}), do: {:ok, "!" <> key}
  defp requirement(_other), do: :error

  # Gone when a listing by the Deployment's selector succeeds and names no pod: one that fails is
  # not taken for gone.
  defp governance_pods_gone(ctx, selector) do
    list = ["-n", @system_namespace, "get", "pod", "-l", selector, "-o", "name"]

    await(ctx, "The governance pods did not go", 120, 2_000, fn ->
      case kubectl_result(ctx, list) do
        {output, 0} -> not Enum.any?(String.split(output, "\n"), &pod?/1)
        _failed -> false
      end
    end)
  end

  # kubectl may merge a warning into what it prints; a pod is named `pod/<name>`.
  defp pod?(line), do: String.starts_with?(String.trim(line), "pod/")

  # D-117: the governance plane ends the console's TLS, so with no pod of it nothing answers for its
  # address; Traefik takes a moment to see its endpoints gone.
  defp console_unavailable(ctx) do
    with :ok <-
           await(ctx, "EHOS's address still answered", 30, 1_000, fn ->
             match?({:error, _}, console(ctx, :get, "/"))
           end) do
      deployment_unanswered(ctx)
    end
  end

  defp deployment_unanswered(ctx) do
    case console(ctx, :post, "/api/v1/deployments?environment=#{@environment}") do
      {:error, _} ->
        :ok

      result ->
        {:error, "A deployment through the API was answered: " <> describe(result)}
    end
  end

  defp ledger_decides(ctx) do
    case {ledger_command(ctx, ctx.clerk), ledger_command(ctx, ctx.auditor)} do
      {{:ok, 200, _recorded}, {:ok, 403, _refused}} ->
        {:ok,
         "The console and a deployment through the API did not connect; ledger recorded the clerk's entry " <>
           "and refused the auditor's, its credentials verified locally"}

      {clerk, auditor} ->
        {:error,
         "With EHOS down, ledger answered the clerk with " <>
           describe(clerk) <>
           " (200 expected) and the auditor with " <> describe(auditor) <> " (403 expected)"}
    end
  end

  # G-23: kube-router programs a new pod's rules a moment after the pod starts. Each of three pods
  # tries the ingress controller's plain port directly from its first instant, forty times, 50 ms
  # apart. An attempt gets a second, so a node slow to start bash is not read as a refusal; a
  # dropped connection takes that second, so a probe lasts under a minute.
  defp g23(ctx) do
    with {:ok, address} <-
           kubectl_value(ctx, [
             "get",
             "pod",
             "--all-namespaces",
             "--field-selector=status.phase=Running",
             "-l",
             @probe_selector,
             "-o",
             "jsonpath={.items[0].status.podIP}"
           ]),
         {:ok, image} <-
           kubectl_value(ctx, [
             "-n",
             @system_namespace,
             "get",
             "deployment",
             "ehos-operator",
             "-o",
             "jsonpath={.spec.template.spec.containers[0].image}"
           ]),
         # Written into the probe's shell line: an address and nothing else.
         {:ok, ip} <- ip_address(address),
         # Written back from the parsed address, so nothing the address carried beside it, an
         # IPv6 scope among them, reaches the shell.
         {:ok, windows} <- probe_all(ctx, ip |> :inet.ntoa() |> to_string(), image, 3) do
      {:ok, Enum.join(windows, "; "), ctx}
    end
  end

  defp ip_address(address, refused \\ "The ingress controller's pod address is not one") do
    case :inet.parse_strict_address(String.to_charlist(address)) do
      {:ok, ip} -> {:ok, ip}
      {:error, _einval} -> {:error, "#{refused}: #{inspect(address)}"}
    end
  end

  defp probe_all(ctx, address, image, count) do
    Enum.reduce_while(1..count, {:ok, []}, fn n, {:ok, windows} ->
      case probe(ctx, address, image, n) do
        {:ok, window} -> {:cont, {:ok, windows ++ ["pod #{n} #{window}"]}}
        error -> {:halt, error}
      end
    end)
  end

  defp probe(ctx, address, image, n) do
    pod = "g23-probe-#{n}-#{System.unique_integer([:positive])}"

    script = """
    start=$(date +%s%N)
    for i in $(seq 1 40); do
      at=$(( ($(date +%s%N) - start) / 1000000 ))
      if timeout 1 bash -c '< /dev/tcp/#{address}/#{@probe_port}' 2>/dev/null; then
        echo "$at reached"
      else
        echo "$at refused"
      fi
      sleep 0.05
    done
    """

    TmpDir.with_tmp_dir("ehos-g23", fn dir ->
      path = Path.join(dir, "#{pod}.json")
      :ok = write_new(path, Jason.encode!(probe_pod(pod, image, script)))
      result = run_probe(ctx, pod, path)
      _deleted = kubectl_result(ctx, ["delete", "pod", pod, "--wait=false"])
      result
    end)
  end

  defp run_probe(ctx, pod, path) do
    unfinished = "The probe #{pod} did not finish"

    with :ok <- kubectl_ok(ctx, ["-n", @env_namespace, "create", "-f", path]),
         :ok <- await(ctx, unfinished, 120, 2_000, fn -> probe_finished?(ctx, pod) end),
         {output, 0} <- kubectl_result(ctx, ["logs", pod]) do
      g23_window(output)
    else
      {output, status} when is_integer(status) ->
        {:error, "The probe's log could not be read (exit status #{status}):\n" <> output}

      error ->
        error
    end
  end

  defp probe_finished?(ctx, pod) do
    phase = ["-n", @env_namespace, "get", "pod", pod, "-o", "jsonpath={.status.phase}"]
    match?({:ok, done} when done in ["Succeeded", "Failed"], kubectl_value(ctx, phase))
  end

  # In a directory TmpDir made for this alone.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_new(path, contents), do: File.write(path, contents, [:exclusive])

  # As restricted as an environment's own pods: no service account token, no root, no privilege.
  defp probe_pod(pod, image, script) do
    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod, "labels" => %{"ehos.empowered.house/probe" => "g-23"}},
      "spec" => %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        "imagePullSecrets" => [%{"name" => "ehos-pull"}],
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "probe",
            "image" => image,
            "command" => ["bash", "-c", script],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }
  end

  @doc """
  Reads a G-23 probe's log, one `<ms> reached|refused` line per attempt, and says until when the
  attempts reached their target and from when every one was refused. A probe whose last
  attempt still reached it found the rules not holding at all, which fails.

      iex> Ehos.Dev.ServerCheck.g23_window("1 reached\\n52 reached\\n104 refused\\n156 refused\\n")
      {:ok, "reached it until 52 ms, refused from 104 ms"}

      iex> Ehos.Dev.ServerCheck.g23_window("0 refused\\n51 refused\\n")
      {:ok, "was refused from the first attempt, at 0 ms"}
  """
  @spec g23_window(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def g23_window(log) do
    attempts =
      for line <- String.split(log, "\n", trim: true),
          [at, outcome] <- [String.split(String.trim(line), " ")],
          {ms, ""} <- [Integer.parse(at)],
          outcome in ["reached", "refused"],
          do: {ms, outcome}

    reached = for {ms, "reached"} <- attempts, do: ms

    case {attempts, List.last(reached)} do
      {[], _none} ->
        {:error, "The probe printed no attempt:\n" <> log}

      {[{first, _refused} | _rest], nil} ->
        {:ok, "was refused from the first attempt, at #{first} ms"}

      {_attempts, until} ->
        refused_after(attempts, until)
    end
  end

  defp refused_after(attempts, until) do
    case Enum.find(attempts, fn {ms, outcome} -> ms > until and outcome == "refused" end) do
      nil ->
        {:error,
         "Every attempt until the last, at #{until} ms, reached the ingress controller's plain port: the " <>
           "environment's network rules did not hold"}

      {from, _refused} ->
        {:ok, "reached it until #{until} ms, refused from #{from} ms"}
    end
  end

  # As #233: `systemctl reboot`, then how long until the console and ledger answer again. The
  # boot's id tells the server that came back from one that has not gone down yet.
  defp restart(ctx) do
    with {:ok, boot} <- boot_id(ctx),
         started = ctx.clock.(),
         :ok <- reboot_started(ctx.remote.(remote_opts(ctx), "sudo systemctl reboot")),
         do: reboot(ctx, boot, started)
  end

  # 0, or 255 when SSH loses the server going down under it. SSH's 255 is also a connection that
  # never opened, which means the reboot was never asked for: those are told by what SSH says
  # before a session exists. A session lost under it is not told by one message: closed, reset,
  # a broken pipe, or keepalives unanswered, which `LogLevel=ERROR` does not even print.
  defp reboot_started({:ok, {_output, 0}}), do: :ok

  defp reboot_started({:ok, {output, 255}} = result) do
    if String.contains?(output, @ssh_never_opened), do: reboot_failed(result), else: :ok
  end

  defp reboot_started({:ok, _result} = result), do: reboot_failed(result)
  defp reboot_started(error), do: error

  defp reboot_failed({:ok, {output, status}}),
    do: {:error, "`sudo systemctl reboot` failed with exit status #{status}:\n" <> output}

  defp reboot(ctx, boot, started) do
    back = "The server did not come back"
    console = "The console did not answer"
    ledger = "ledger did not answer"

    # A reboot keeps the public address on every provider (Oracle's ephemeral one stays with the
    # instance; AWS's and GCP's are reserved), so the polls use the one known; the tunnel's, read
    # again after it, is what the requests use.
    with :ok <- await(ctx, back, 600, 10_000, fn -> rebooted?(ctx, boot) end),
         {:ok, ctx} <- tunnel_ctx(open_tunnel(ctx)),
         :ok <- await(ctx, console, 600, 5_000, fn -> console_answers?(ctx) end),
         console_ms = ctx.clock.() - started,
         :ok <- await(ctx, ledger, 600, 5_000, fn -> ledger_answers?(ctx) end),
         ledger_ms = ctx.clock.() - started,
         {:ok, ctx} <- issue_credentials(ctx),
         {:ok, 200, _body} <- ledger_command(ctx, ctx.clerk) do
      {:ok,
       "The console answered #{seconds(console_ms)} s after the restart and ledger " <>
         "#{seconds(ledger_ms)} s after it; a fresh credential recorded an entry", ctx}
    else
      {:error, message} when is_binary(message) or is_struct(message, Failure) ->
        {:error, message}

      result ->
        {:error, "After the restart, ledger did not record an entry: " <> describe(result)}
    end
  end

  defp tunnel_ctx({:ok, _detail, ctx}), do: {:ok, ctx}
  defp tunnel_ctx(error), do: error

  defp rebooted?(ctx, boot), do: match?({:ok, id} when id != boot, boot_id(ctx))

  # EHOS's own answer, not Traefik's 404 before it has read the console's route again.
  defp console_answers?(ctx) do
    case console(ctx, :get, "/") do
      {:ok, %{status: 404, body: "404 page not found" <> _}} -> false
      {:ok, %{status: status}} -> status in 200..499
      _error -> false
    end
  end

  # ledger's own answer to a command without a credential: it is up and deciding.
  defp ledger_answers?(ctx), do: match?({:ok, 401, _body}, ledger_command(ctx, nil, 1))

  # The address the tunnel found, so a poll reaches the server by SSH alone.
  defp remote_opts(ctx), do: Keyword.put(ctx.server_opts, :address, ctx.address)

  defp boot_id(ctx) do
    case ctx.remote.(remote_opts(ctx), "cat /proc/sys/kernel/random/boot_id") do
      {:ok, {output, 0}} -> {:ok, String.trim(output)}
      {:ok, {output, status}} -> {:error, "ssh failed with exit status #{status}:\n" <> output}
      error -> error
    end
  end

  ## The console's functions, in the governance pod

  @doc """
  Runs `script`, a path from the repository's root, in the governance container with
  `bin/ehos eval`, which holds the signing keys and reads `config/runtime.exs` as the server
  does: the console's functions without its forms. Before it come `bindings`, each a variable
  bound to its value, and `#{@scripts}/administrator.exs` and `environment.exs`. The script
  prints one line, `<marker> <json>`, whose JSON is returned decoded.

  `kubectl` runs kubectl, against the cluster EHOS is installed in, with the arguments it is
  given. What a failure prints can reach CI's log, so it is shown as `redact/3` leaves it. This
  check and the Cluster job's tests (`Ehos.ClusterCase`) both run the console's scripts by it.
  """
  @spec governance_eval(
          ([String.t()] -> CommandRunner.result() | {:error, :not_found}),
          Path.t(),
          String.t(),
          keyword()
        ) :: {:ok, term()} | {:error, String.t()}
  def governance_eval(kubectl, script, marker, bindings) do
    prelude =
      for {name, value} <- bindings,
          into: "",
          do: "#{name} = #{inspect(value, limit: :infinity, printable_limit: :infinity)}\n"

    with {:ok, administrator} <- read_repository_file(Path.join(@scripts, "administrator.exs")),
         {:ok, environment} <- read_repository_file(Path.join(@scripts, "environment.exs")),
         {:ok, body} <- read_repository_file(script) do
      line = ~r/^#{Regex.escape(marker)} (.+)$/m

      exec = [
        "-n",
        @system_namespace,
        "exec",
        "deployment/ehos-governance",
        "-c",
        "governance",
        "--",
        "bin/ehos",
        "eval",
        prelude <> administrator <> environment <> body
      ]

      printed(kubectl.(exec), script, marker, line)
    end
  end

  defp printed({output, 0}, script, marker, line) do
    with [json] <- Regex.run(line, output, capture: :all_but_first),
         {:ok, decoded} <- Jason.decode(json) do
      {:ok, decoded}
    else
      _none -> {:error, "#{script} printed no #{marker} line:\n" <> redact(output, line, marker)}
    end
  end

  defp printed({output, status}, script, marker, line) when is_integer(status),
    do: {:error, "#{script} failed (exit status #{status}):\n" <> redact(output, line, marker)}

  defp printed({:error, :not_found}, _script, _marker, _line),
    do: {:error, "`kubectl` is not installed. Run `mix ehos.doctor` to see what is missing"}

  @doc """
  What a console script printed, made safe for a CI log: its result line taken out, and what
  `redact/1` takes out.

      iex> Ehos.Dev.ServerCheck.redact("DONE {}\\n/people/log-in/abc eyJa.eyJb.sig", ~r/^DONE (.+)$/m, "DONE")
      "DONE [redacted]\\n/people/log-in/[token] [credential]"
  """
  @spec redact(String.t(), Regex.t(), String.t()) :: String.t()
  def redact(output, line, marker),
    do: output |> String.replace(line, marker <> " [redacted]") |> redact()

  @doc """
  What a command printed, made safe for a CI log: a credential, a one-time sign-in link, and an
  address with a query, which a sign-in's request and its answer are (they carry its state and its
  code), taken out. The cluster tests show `ehosctl`'s output through it too.

      iex> Ehos.Dev.ServerCheck.redact("https://e.test/people/log-in/abc eyJa.eyJb.sig")
      "https://e.test/people/log-in/[token] [credential]"
      iex> Ehos.Dev.ServerCheck.redact("go to https://e.test/oauth/authorize?state=s, then")
      "go to [address] then"
  """
  @spec redact(String.t()) :: String.t()
  def redact(output) do
    output
    |> String.replace(~r/eyJ[\w-]+\.[\w-]+\.[\w-]+/, "[credential]")
    |> String.replace(~r{/people/log-in/\S+}, "/people/log-in/[token]")
    |> String.replace(~r{\bhttps?://[^\s?]*\?\S*}, "[address]")
  end

  ## Requests at the server's addresses

  # The server's address as a URL's host: an IPv6 address in brackets.
  defp url_host(%{ip: ip, address: address}) when tuple_size(ip) == 8, do: "[#{address}]"
  defp url_host(%{address: address}), do: address

  # The console, at the server's address with the console's name, verified against the
  # installation's CA.
  defp console(ctx, method, path) do
    body = if method == :post, do: [body: "{}"], else: []

    ctx.http.(
      [
        method: method,
        url: "https://#{url_host(ctx)}#{path}",
        headers: [{"host", ctx.host}],
        connect_options: connect_options(ctx, ctx.host)
      ] ++ body
    )
  end

  # A command to ledger at its own address (D-55), `<application>.<environment>.<console's host>`.
  # Traefik answers its own 404 until it has read the route, and 503 while the Service has no
  # ready endpoint, and a handshake fails while it serves its own certificate: those are retried,
  # a second apart, a failed handshake until `@tls_alerts` have come in a row. Any other answer is
  # not, since ledger may have decided the command.
  defp ledger_command(ctx, token, attempts \\ 60) do
    host = "ledger.#{@environment}.#{ctx.host}"
    auth = if token, do: [{"authorization", "Bearer #{token}"}], else: []

    request = [
      method: :post,
      url: "https://#{url_host(ctx)}/api/commands/ledger.record_entry",
      headers: [{"host", host} | auth],
      json: %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100},
      connect_options: connect_options(ctx, host)
    ]

    {answer, _alerts} =
      Enum.reduce_while(1..attempts, {nil, 0}, fn attempt, {_last, alerts} ->
        if attempt > 1, do: ctx.sleep.(1_000)
        result = ctx.http.(request)
        alerts = if tls_alert?(result), do: alerts + 1, else: 0

        answer =
          case result do
            {:ok, %{status: status, body: body}} -> {:ok, status, body}
            error -> error
          end

        if before_ledger?(result, alerts),
          do: {:cont, {answer, alerts}},
          else: {:halt, {answer, alerts}}
      end)

    answer
  end

  defp before_ledger?({:ok, %{status: 404, body: "404 page not found" <> _}}, _alerts), do: true

  defp before_ledger?({:ok, %{status: 503, body: body}}, _alerts) when is_binary(body),
    do: String.starts_with?(body, ["Service Unavailable", "no available server"])

  defp before_ledger?({:error, %{reason: :econnrefused}}, _alerts), do: true

  # Traefik's own certificate is served for a moment, until it has loaded ledger's; past that, an
  # alert is the answer, a CA that does not match among them.
  defp before_ledger?({:error, %{reason: {:tls_alert, _alert}}}, alerts),
    do: alerts < @tls_alerts

  defp before_ledger?(_other, _alerts), do: false

  defp tls_alert?(result), do: match?({:error, %{reason: {:tls_alert, _alert}}}, result)

  # The name the certificate must carry, verified against the installation's CA, and a bound on
  # connecting: options given here replace Req's own, its timeout included.
  defp connect_options(ctx, host),
    do: [hostname: host, timeout: 5_000, transport_opts: [cacertfile: ctx.ca_file]]

  # Req, with no retry of its own, each caller saying what it waits for, and no redirect: the
  # console's own answer is what is checked, not the sign-in page it sends a browser to.
  defp request(options) do
    {:ok, _apps} = Application.ensure_all_started(:req)
    Req.request([retry: false, redirect: false, receive_timeout: 10_000] ++ options)
  end

  ## Stage 13's closing test: the upgrade

  # `ehosctl upgrade` asks before a release that migrates, which `--yes` answers, as a person who
  # read the notes would; what runs afterwards is read from the cluster, as `upgrade` records it.
  defp upgrade(ctx) do
    to = ctx.opts[:upgrade_to]

    with {:ok, _output} <-
           ctx.ehosctl.(["upgrade", "--installation", ctx.name, "--to", to, "--yes"]),
         {:ok, running} <- running(ctx) do
      if running == to,
        do: {:ok, "EHOS #{ctx.opts[:version]} upgraded to #{to}", ctx},
        else: {:error, "After the upgrade the cluster says EHOS #{running} runs, not #{to}"}
    end
  end

  # What runs alone, which reads no revision after the deployed one: a later failed revision
  # that cannot be read does not fail the step (ehos_platform 0.30.0).
  defp running(ctx) do
    installed =
      Install.what_runs(
        name: ctx.name,
        home: Path.dirname(ctx.dir),
        runner: ctx.runner,
        server_command: "ehosctl server"
      )

    case installed do
      {:ok, %{running: %{"version" => version}}} ->
        {:ok, version}

      {:ok, other} ->
        {:error, "The cluster records no version of EHOS: #{inspect(other.running)}"}

      {:error, message} ->
        {:error, message}
    end
  end

  # The credentials issued before the upgrade still verify: the signing keys, in the governance
  # database, came through its migrations; and the console answers.
  defp upgraded(ctx) do
    case {console(ctx, :get, "/"), ledger_command(ctx, ctx.clerk)} do
      {{:ok, %{status: 200}}, {:ok, 200, _body}} ->
        {:ok, "The console answers, and the clerk's credential from before recorded an entry",
         ctx}

      {console, ledger} ->
        {:error,
         "After the upgrade the console answered " <>
           describe_console(console) <>
           " (200 expected) and ledger the clerk with " <> describe(ledger) <> " (200 expected)"}
    end
  end

  defp describe_console({:ok, %{status: status}}), do: "#{status}"
  defp describe_console(other), do: describe(other)

  # Back to the release the run started from, refused without --allow-downgrade, and nothing
  # changed.
  defp downgrade(ctx) do
    from = ctx.opts[:version]

    # `--yes`, so that a refusal that regressed asks nothing it would wait for an answer to; the
    # downgrade it would then make is to a server the run removes.
    case ctx.ehosctl.(["upgrade", "--installation", ctx.name, "--to", from, "--yes"]) do
      {:ok, _output} ->
        {:error, "`ehosctl upgrade --to #{from}` was not refused"}

      {:error, message} ->
        downgrade_refused(ctx, message)
    end
  end

  defp downgrade_refused(ctx, message) do
    with true <-
           message =~ "is older" || {:error, "The downgrade failed otherwise:\n" <> message},
         {:ok, running} <- running(ctx),
         true <- running == ctx.opts[:upgrade_to] || {:error, "EHOS #{running} runs after it"} do
      {:ok, "Refused: " <> (message |> String.split("\n") |> Enum.at(1, "") |> String.trim()),
       ctx}
    end
  end

  ## Credentials without a person

  @oci_env ~w(OCI_TENANCY_OCID OCI_USER_OCID OCI_FINGERPRINT OCI_REGION OCI_PRIVATE_KEY)

  @doc """
  Whether a run, or a `down`, acts on Oracle, and so needs `oci_credentials/1`: a run that names
  `oci`, or a `down` of an installation recorded there, an Oracle one made before D-83 included.
  Another provider's run or `down` never has Oracle's key written to the disk (#740), and a `down`
  of what was never made, or of an installation whose record cannot be read, needs none: it
  removes nothing, or `ehosctl` refuses it.

  `opts` are `run/1`'s: `:provider` for a run, `:name` and `:home` for a `down`.
  """
  @spec oracle?(:run | :down, keyword()) :: boolean()
  def oracle?(:run, opts), do: opts[:provider] == "oci"

  def oracle?(:down, opts) do
    ctx = context(opts)

    Server.valid_name?(ctx.name) and
      match?({:ok, %{"provider" => "oci"}}, Server.description(ctx.dir, ctx.name))
  end

  @doc """
  Writes Oracle's API key where OpenTofu's provider and `EhosPlatform.Server` read it, `~/.oci/config`
  and a key file beside it, from #{Enum.join(@oci_env, ", ")}: a CI job's secrets (D-85). With
  none of them set it does nothing, and the configuration a person keeps is read as it is. A file
  already there is never overwritten: one with the same contents, as an earlier step of the same
  job wrote it, is kept, and one that differs is refused.

  ## Options

    * `:oci_dir` — where the files go. Defaults to `~/.oci`.
    * `:env` — reads an environment variable. Defaults to `System.get_env/1`; for tests.
  """
  @spec oci_credentials(keyword()) :: :ok | {:error, String.t()}
  def oci_credentials(opts \\ []) do
    env = Keyword.get(opts, :env, &System.get_env/1)
    values = Map.new(@oci_env, fn name -> {name, present(env.(name))} end)

    case Enum.filter(@oci_env, &is_nil(values[&1])) do
      @oci_env ->
        :ok

      [] ->
        dir = opts |> Keyword.get(:oci_dir, "~/.oci") |> Path.expand()
        write_oci_config(dir, values)

      missing ->
        {:error,
         "Set all of #{Enum.join(@oci_env, ", ")}, or none; #{Enum.join(missing, ", ")} unset"}
    end
  end

  defp write_oci_config(dir, values) do
    key_file = Path.join(dir, "ehos-ci-api-key.pem")
    key = String.trim(values["OCI_PRIVATE_KEY"]) <> "\n"

    config = """
    [DEFAULT]
    user=#{values["OCI_USER_OCID"]}
    fingerprint=#{values["OCI_FINGERPRINT"]}
    tenancy=#{values["OCI_TENANCY_OCID"]}
    region=#{values["OCI_REGION"]}
    key_file=#{key_file}
    """

    with :ok <- private_dir(dir),
         :ok <- write_private(key_file, key),
         do: write_private(Path.join(dir, "config"), config)
  end

  @doc """
  The SSH key a run logs in with: `path`, made with `ssh-keygen` (ed25519, no passphrase, for
  this run's server alone) when it does not exist yet, as on a CI runner, which starts with none.
  """
  @spec ssh_key(Path.t(), module()) :: {:ok, Path.t()} | {:error, String.t()}
  def ssh_key(path, runner \\ CommandRunnerImpl) do
    path = Path.expand(path)

    if File.exists?(path), do: {:ok, path}, else: make_key(path, runner)
  end

  defp make_key(path, runner) do
    args = ["-t", "ed25519", "-N", "", "-q", "-C", "ehos-server-check", "-f", path]

    with :ok <- private_dir(Path.dirname(path)) do
      generated_key(path, runner, args)
    end
  end

  defp generated_key(path, runner, args) do
    case runner.run("ssh-keygen", args) do
      {_output, 0} ->
        {:ok, path}

      {:error, :not_found} ->
        {:error, "`ssh-keygen` is not installed"}

      {output, status} ->
        {:error, "`ssh-keygen` failed with exit status #{status}:\n" <> output}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp private_dir(dir) do
    with :ok <- File.mkdir_p(dir), :ok <- File.chmod(dir, 0o700) do
      :ok
    else
      {:error, reason} -> {:error, "#{dir} cannot be made: #{:file.format_error(reason)}"}
    end
  end

  # The same contents already there are kept.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_private(path, contents) do
    case File.read(path) do
      {:ok, ^contents} ->
        :ok

      {:ok, _other} ->
        {:error,
         "#{path} exists and differs from the one the secrets give; it was not overwritten"}

      {:error, :enoent} ->
        write_new_private(path, contents)

      {:error, reason} ->
        {:error, "#{path} cannot be read: #{:file.format_error(reason)}"}
    end
  end

  # Made exclusively, empty, and closed to everyone else before the secret goes in.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_new_private(path, contents) do
    with :ok <- File.write(path, "", [:exclusive]),
         :ok <- File.chmod(path, 0o600),
         :ok <- File.write(path, contents) do
      :ok
    else
      {:error, reason} -> {:error, "#{path} cannot be written: #{:file.format_error(reason)}"}
    end
  end

  defp present(nil), do: nil

  defp present(value) do
    if String.trim(value) == "", do: nil, else: value
  end

  ## Summary

  @doc """
  The run as Markdown, for a CI job's summary (`GITHUB_STEP_SUMMARY`): each step with its outcome
  and time, and the time from nothing to the application serving beside Stage 10's. With
  `:version`, `:upgrade_to` and `:provider`, it names what ran, as evidence must (TESTING.md).
  """
  @spec summary([step()], keyword()) :: String.t()
  def summary(steps, opts \\ []) do
    rows =
      for step <- steps do
        note = step.detail |> String.split("\n") |> hd() |> String.replace("|", "\\|")
        "| #{step.title} | #{outcome(step.outcome)} | #{duration(step.ms)} | #{note} |"
      end

    """
    ## A server from nothing, with Stage 10's checks

    EHOS #{version_said(opts)}#{provider_said(opts[:provider])}, with \
    `ehosctl` #{Ehosctl.version()} and `#{@ledger_image}`.

    | Step | Outcome | Time | Notes |
    | --- | --- | --- | --- |
    #{Enum.join(rows, "\n")}

    #{from_nothing(steps)}
    """
  end

  # A run always names its provider; a summary built without one claims none.
  defp provider_said(nil), do: ""
  defp provider_said(provider), do: " on `#{provider}`"

  defp version_said(opts) do
    case {Keyword.get(opts, :version, "?"), Keyword.get(opts, :upgrade_to)} do
      {version, nil} -> "`#{version}`"
      {version, to} -> "`#{version}`, upgraded to `#{to}`,"
    end
  end

  defp from_nothing(steps) do
    made = Enum.filter(steps, &(&1.id in @from_nothing))

    if length(made) == length(@from_nothing) and Enum.all?(made, &(&1.outcome == :passed)) do
      ms = made |> Enum.map(& &1.ms) |> Enum.sum()

      "**From nothing to the application serving: #{Float.round(ms / 60_000, 1)} min**, " <>
        "against #{@stage_10_minutes} min in Stage 10, where a person took the console's steps " <>
        "by hand and the machine about 8 of them (docs/evidence/stage-10.md)."
    else
      "The application never served, so there is no time from nothing to compare with " <>
        "Stage 10's #{@stage_10_minutes} min."
    end
  end

  defp outcome(:passed), do: "passed"
  defp outcome(:failed), do: "**failed**"
  defp outcome(:not_run), do: "not run"

  defp duration(nil), do: "—"
  defp duration(ms) when ms < 60_000, do: "#{seconds(ms)} s"
  defp duration(ms), do: "#{div(ms, 60_000)} min #{rem(seconds(ms), 60)} s"

  defp seconds(ms), do: div(ms, 1000)

  ## Helpers

  # Every kubectl call against the installation goes through here, bound by `@request_timeout`.
  # Only `rollout status` and the console script's `exec` are `:unbounded`: they last as long as
  # what they wait for or run, and `rollout status` has a `--timeout` of its own.
  defp kubectl_run(ctx, args, bound \\ :bounded)

  defp kubectl_run(ctx, args, :bounded),
    do: ctx.runner.run("kubectl", Install.kubectl_args(ctx.target, [@request_timeout | args]))

  defp kubectl_run(ctx, args, :unbounded),
    do: ctx.runner.run("kubectl", Install.kubectl_args(ctx.target, args))

  # Arguments that name no namespace are about ledger's own objects, in its environment's.
  defp kubectl_result(ctx, ["-n" | _rest] = args), do: kubectl_run(ctx, args)
  defp kubectl_result(ctx, args), do: kubectl_result(ctx, ["-n", @env_namespace | args])

  # `args` name their namespace.
  defp kubectl_ok(ctx, args, bound \\ :bounded) do
    case kubectl_run(ctx, args, bound) do
      {_output, 0} -> :ok
      result -> kubectl_failed(result)
    end
  end

  # The last line of what kubectl printed, which comes after any warning it merges in. `args`
  # name their namespace.
  defp kubectl_value(ctx, args) do
    case kubectl_run(ctx, args) do
      {output, 0} ->
        last_line(output, args)

      result ->
        kubectl_failed(result)
    end
  end

  defp last_line(output, args) do
    case output |> String.split("\n", trim: true) |> List.last() do
      nil -> {:error, "`kubectl #{Enum.join(args, " ")}` printed nothing"}
      value -> {:ok, String.trim(value)}
    end
  end

  defp kubectl_failed({output, status}) when is_integer(status),
    do: {:error, "`kubectl` failed with exit status #{status}:\n" <> output}

  defp kubectl_failed({:error, :not_found}),
    do: {:error, "`kubectl` is not installed. Run `mix ehos.doctor` to see what is missing"}

  # Tries `fun`, `interval` milliseconds apart, until it is true or `seconds` have passed by the
  # clock: a try that itself takes long, an SSH or HTTPS timeout, counts against the bound.
  # No wait outlasts the run's budget by more than fifteen minutes; a step's other calls have
  # bounds of their own (kubectl's request and rollout timeouts, ledger's retries), though not
  # every one of them is short (#290).
  # `failure` says what did not happen; the time waited, and whether the budget cut the wait
  # short, are added to it.
  defp await(ctx, failure, seconds, interval, fun) do
    started = ctx.clock.()
    bound = started + seconds * 1_000
    cap = ctx.deadline + 15 * 60_000

    case await_until(ctx, min(bound, cap), interval, fun) do
      :ok ->
        :ok

      {:timeout, _now} when cap <= started ->
        {:error, "#{failure}: the run's budget left no time to wait for it"}

      {:timeout, now} when cap < bound ->
        {:error,
         "#{failure} within #{span(now - started)}: the run's budget left no more of the " <>
           "#{span(seconds * 1_000)} it waits"}

      {:timeout, now} ->
        {:error, "#{failure} within #{span(now - started)}"}
    end
  end

  defp await_until(ctx, deadline, interval, fun) do
    if fun.() do
      :ok
    else
      now = ctx.clock.()

      if now >= deadline do
        {:timeout, now}
      else
        ctx.sleep.(interval)
        await_until(ctx, deadline, interval, fun)
      end
    end
  end

  defp span(ms) when ms < 120_000, do: "#{div(ms, 1_000)} seconds"

  defp span(ms) do
    case {div(ms, 60_000), div(rem(ms, 60_000), 1_000)} do
      {minutes, 0} -> "#{minutes} minutes"
      {minutes, seconds} -> "#{minutes} min #{seconds} s"
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read_json_key(path, key) do
    with {:ok, contents} <- File.read(path),
         {:ok, %{^key => value}} when is_binary(value) <- Jason.decode(contents) do
      {:ok, value}
    else
      _none -> {:error, "#{path} does not say the #{key}"}
    end
  end

  # The scripts and the manifest are the repository's own: fixed paths here, and literal ones from
  # the callers of `governance_eval/4`, this module and the Cluster job's tests.
  # sobelow_skip ["Traversal.FileModule"]
  defp read_repository_file(path) do
    case path |> Ehos.Dev.path() |> File.read() do
      {:ok, contents} -> {:ok, contents}
      {:error, reason} -> {:error, "#{path} cannot be read: #{:file.format_error(reason)}"}
    end
  end

  defp describe({:ok, status, body}), do: "#{status} #{inspect(body, limit: 5)}"
  defp describe({:ok, %{status: status}}), do: "#{status}"
  defp describe({:error, %{__exception__: true} = error}), do: Exception.message(error)
  defp describe({:error, reason}) when is_binary(reason), do: reason
  defp describe(other), do: inspect(other, limit: 5)
end
