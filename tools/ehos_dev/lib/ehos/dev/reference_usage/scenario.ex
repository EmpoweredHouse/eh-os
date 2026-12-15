defmodule Ehos.Dev.ReferenceUsage.Scenario do
  @moduledoc """
  Builds the reference installation of `Ehos.Dev.ReferenceUsage` on its new cluster and runs the
  scenario on it while the node is sampled (#952, decisions 2, 3 and 9).

  The installation: EHOS from this checkout's chart with its defaults, every feature on, and
  ehos-ledger in production from its own manifest, as its CI published it. Two of ledger's images
  are deployed, the older first; the newer adds a migration
  (`20261124120000_upgrade_ehos_contract_to_v7`), which the rollout runs.

  The phases, each sample tagged with its own:

    1. `warm`: one person opens every page of the console once, and the assistant calls every tool
       of EHOS's MCP server once, so the code each loads is loaded before the traffic;
    2. `steady`: the traffic of `Ehos.Dev.ReferenceUsage.Traffic` alone;
    3. `rollout`: with the traffic, ledger's newer image is promoted to production and approved;
    4. `upgrade`: with the traffic, EHOS is upgraded to another build of the checkout, so every
       pod of EHOS's image starts again;
    5. `settle`: the traffic stops, and nothing happens for 90 seconds;
    6. `ephemeral`: one more ephemeral environment of ledger, with the newer image, held for 90
       seconds once it is active.

  The people come from `priv/reference_usage/setup.exs`, run once before the first sample with
  `bin/ehos eval` in a pod of its own made from governance's pod template, then deleted: only a
  release command makes the first person of a new installation. Everything after goes through
  EHOS's API and pages, as those people, with the pinned `ehosctl`.
  """

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.ReferenceUsage
  alias Ehos.Dev.ReferenceUsage.Browser
  alias Ehos.Dev.ReferenceUsage.Console
  alias Ehos.Dev.ReferenceUsage.Report
  alias Ehos.Dev.ReferenceUsage.Sampler
  alias Ehos.Dev.ReferenceUsage.Terminal
  alias Ehos.Dev.ReferenceUsage.Traffic
  alias EhosPlatform.Install
  alias EhosPlatform.TmpDir

  @namespace "ehos-system"
  @ledger_repository "EmpoweredHouse/ehos-ledger"
  # ehos-ledger's CI on main: 1d5e1f8 (run 45009525244), before its migration of 24 November, and
  # 402f902 (run 49025585827), the newest, which adds it. Each run published the artifact
  # `ehos-deployment`: the image by digest and the manifest from the repository's own ehos.yaml.
  @ledger_runs [
    older:
      {45_009_525_244,
       "ghcr.io/empoweredhouse/ehos-ledger@sha256:42f5fa6319bfd86678ecc49b3fcd3401ae00153776e418fd2b492bb4dff85397"},
    newer:
      {49_025_585_827,
       "ghcr.io/empoweredhouse/ehos-ledger@sha256:fe3caffc20835cb2ca71a3e1b89b13d2fd0be88c0b44badad939786d3a14a00c"}
  ]
  @settle_ms 90_000

  # The ephemeral environment the assistant works in, ledger's first candidate, kept: EHOS refuses
  # `mcp-inspector` for a production environment (Ehos.SignIn in eh-os, D-215).
  @assistant_environment "assistant-1"
  @hold_ms 90_000

  @doc "The images of ledger the scenario deploys, the older first."
  @spec ledger_images() :: [String.t()]
  def ledger_images, do: for({_name, {_run, image}} <- @ledger_runs, do: image)

  @doc """
  Builds the installation, runs the scenario, and returns the run as the file holds it. `ctx` has
  `:runner`, `:clock`, `:progress`, `:cpus` and `:memory`; `traffic` is
  `Ehos.Dev.ReferenceUsage.Traffic.traffic/1`'s options.
  """
  @spec run(map(), keyword()) :: {:ok, map()} | {:error, String.t()}
  def run(ctx, traffic) do
    rates = Traffic.traffic(traffic)

    TmpDir.with_tmp_dir("ehos-reference", fn dir ->
      try do
        {:ok, measured(ctx, rates, dir)}
      rescue
        exception in RuntimeError -> {:error, exception.message}
      end
    end)
  end

  defp measured(ctx, rates, dir) do
    step(
      ctx,
      "Creating the cluster #{ReferenceUsage.name()}, pinned to #{ctx.cpus} CPUs, with #{ctx.memory}"
    )

    local = YamlElixir.read_from_file!(Cluster.config_file())

    ok!(
      ReferenceUsage.create(
        ctx.runner,
        ReferenceUsage.k3d_config(local, ctx.memory),
        ctx.cpus,
        dir
      )
    )

    target = ReferenceUsage.target(ctx.runner, ctx.progress)
    ok!(Install.prerequisites(target))
    ok!(Install.certificate_authority(target))
    ok!(Install.name_in_cluster(target))
    {username, token} = ghcr!()
    ok!(Install.write_pull_credential(target, "ghcr.io", username, token))

    commit = git_head(ctx.runner)
    first = build!(ctx, [])
    second = build!(ctx, ["EHOS_COMMIT=#{commit || "reference-usage"}"])
    ca_file = ca_file!(target, dir)
    values_file = values_file!(dir)

    step(ctx, "Installing EHOS with the chart's defaults")
    ok!(Install.chart(target, chart_options(first, ca_file, values_file)))

    ledger = ledger!(ctx.runner, dir)
    host = Cluster.host()
    browser = Browser.new(ca_file)
    people = setup!(ctx, target)
    binary = value!(Ehosctl.binary(Ehosctl.dir()))
    operator = Terminal.new(dir, "operator", binary, ca_file)
    step(ctx, "Signing the operator in with ehosctl")

    :ok =
      Terminal.login!(
        operator,
        browser,
        Cluster.url(ReferenceUsage.cluster()),
        people.operator.email,
        people.operator.password
      )

    step(ctx, "Preparing the environments, and deploying ledger to production")
    environments!(operator)
    deploy_to_production!(operator, ledger.older, @assistant_environment)
    access!(operator, people.operator.email)

    credential = credential!(operator)
    {tunnel, sql} = Traffic.tunnel!(operator)

    mcp_token =
      Traffic.mcp_sign_in!(
        browser,
        host,
        people.operator.email,
        people.operator.password,
        @assistant_environment
      )

    tools = Traffic.mcp_tools!(browser, host, mcp_token, @assistant_environment)

    sampler =
      Sampler.start(ReferenceUsage.node_container(), ReferenceUsage.context(), "warm",
        runner: ctx.runner,
        clock: ctx.clock
      )

    try do
      step(ctx, "Warming every page of the console and every tool of the MCP server")
      warm!(browser, host, people, mcp_token, tools)

      Sampler.phase(sampler, "steady")
      step(ctx, "Running the traffic for #{rates[:steady]} seconds")

      console = [
        {people.operator.email, people.operator.password}
        | Enum.map(people.console, &{&1.email, &1.password})
      ]

      sources =
        Traffic.start(browser, host, rates, %{
          people: console,
          ledger: credential,
          sql: sql,
          mcp: %{token: mcp_token, tools: tools, environment: @assistant_environment}
        })

      :ok = ctx.clock.sleep(rates[:steady] * 1000)

      Sampler.phase(sampler, "rollout")
      step(ctx, "Rolling ledger's newer image out to production")
      deploy_to_production!(operator, ledger.newer, "candidate-2")
      remove_environment!(operator, "candidate-2")

      Sampler.phase(sampler, "upgrade")
      step(ctx, "Upgrading EHOS to another build, which starts every pod of its image again")
      ok!(Install.chart(target, chart_options(second, ca_file, values_file)))

      Sampler.phase(sampler, "settle")
      failed = Traffic.stop(sources)
      :ok = Traffic.close_tunnel(tunnel)
      step(ctx, "Letting the installation settle for #{div(@settle_ms, 1000)} seconds")
      :ok = ctx.clock.sleep(@settle_ms)

      Sampler.phase(sampler, "ephemeral")
      step(ctx, "Making one more ephemeral environment of ledger")
      ephemeral!(operator, ledger.newer, "preview-1")
      :ok = ctx.clock.sleep(@hold_ms)

      {samples, missed} = Sampler.stop(sampler)

      value!(ReferenceUsage.values(ctx.runner))
      |> run_map(samples, missed, failed, rates, ctx, %{
        "ehos" => %{"installed" => first, "upgraded_to" => second},
        "ledger" => ledger_images()
      })
    after
      # A run that failed leaves no sampler behind.
      if Sampler.running?(sampler), do: _ = Sampler.stop(sampler)
    end
  end

  defp run_map(values, samples, missed, failed, rates, ctx, images) do
    summary = Report.summarize(samples, "upgrade")

    summary
    |> Map.merge(ReferenceUsage.facts(ctx.runner, images))
    |> Map.merge(%{
      "date" => DateTime.to_iso8601(ctx.clock.utc_now()),
      "node_limits" => %{"cpus" => ctx.cpus, "memory" => ctx.memory},
      "values" => values,
      "traffic" => Map.new(rates, fn {k, v} -> {Atom.to_string(k), v} end),
      "failed_requests" => Map.new(failed, fn {k, v} -> {Atom.to_string(k), v} end),
      "interval_seconds" => 5,
      "samples" => length(samples),
      "missed_samples" => missed,
      "ephemeral" =>
        Report.ephemeral(samples, "settle", "ephemeral", ephemeral_namespace(samples))
    })
  end

  # The namespace the preview's pods ran in: the one only the phase `ephemeral` saw.
  defp ephemeral_namespace(samples) do
    {before, during} = Enum.split_with(samples, &(&1.phase != "ephemeral"))

    seen = fn list ->
      for s <- list, {_uid, pod} <- s.pods, into: MapSet.new(), do: pod.namespace
    end

    seen.(during) |> MapSet.difference(seen.(before)) |> Enum.sort() |> List.first("")
  end

  defp chart_options(digest, ca_file, values_file) do
    cluster = ReferenceUsage.cluster()

    [
      repository: "#{cluster.registry}:#{cluster.registry_port}/ehos",
      digest: digest,
      ca_file: ca_file,
      allowed_image_prefixes: [
        "#{cluster.registry}:#{cluster.registry_port}/",
        "ghcr.io/empoweredhouse/"
      ],
      pull_credential?: true,
      installation: %{"name" => ReferenceUsage.name(), "provider" => "k3d"},
      values_files: [values_file]
    ]
  end

  # The one value besides what an install needs: the MCP Inspector's client, which the assistant of
  # the scenario signs in as. The chart leaves it off; it changes no pod's resources.
  # sobelow_skip ["Traversal.FileModule"]
  defp values_file!(dir) do
    path = Path.join(dir, "values.json")

    File.write!(
      path,
      Jason.encode!(%{"governance" => %{"assistants" => %{"mcpInspector" => true}}})
    )

    path
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp ca_file!(target, dir) do
    pem = value!(Install.ca_certificate(target))
    path = Path.join(dir, "ca.crt")
    File.write!(path, pem)
    path
  end

  defp build!(ctx, build_args) do
    value!(
      Cluster.build_and_push(ReferenceUsage.cluster(), "ehos", Ehos.Dev.path("."),
        runner: ctx.runner,
        progress: ctx.progress,
        build_args: build_args
      )
    )
  end

  defp git_head(runner) do
    case runner.run("git", ["rev-parse", "HEAD"]) do
      {head, 0} -> String.trim(head)
      _other -> nil
    end
  end

  defp ghcr! do
    case {System.get_env("GHCR_USERNAME", ""), System.get_env("GHCR_TOKEN", "")} do
      {username, token} when username != "" and token != "" ->
        {username, token}

      _missing ->
        raise "ehos-ledger's images are private on GHCR: set GHCR_USERNAME and GHCR_TOKEN to your " <>
                "GitHub user and a classic token with read:packages alone (docs/DEVELOPMENT.md)"
    end
  end

  # Each of ledger's two runs' artifact, from GitHub, its image checked against the one pinned here.
  # sobelow_skip ["Traversal.FileModule"]
  defp ledger!(runner, dir) do
    Map.new(@ledger_runs, fn {name, {run, image}} ->
      into = Path.join(dir, "ledger-#{name}")

      ok!(
        ReferenceUsage.run(runner, "gh", [
          "run",
          "download",
          Integer.to_string(run),
          "-R",
          @ledger_repository,
          "-n",
          "ehos-deployment",
          "-D",
          into
        ])
      )

      published = into |> Path.join("image") |> File.read!() |> String.trim()

      if published != image,
        do: raise("ehos-ledger's run #{run} published #{published}, not the image pinned here")

      {name, %{image: image, manifest: Path.join(into, "ehos.manifest.json")}}
    end)
  end

  # The people, from a pod made from governance's pod template that runs the setup once, then is
  # deleted. Never in a pod that is measured, and before the first sample. The script is this
  # project's own file.
  # sobelow_skip ["Traversal.FileModule"]
  defp setup!(ctx, target) do
    step(ctx, "Making the people the scenario acts as")
    run = Integer.to_string(System.unique_integer([:positive]))

    script =
      ~s(run = "#{run}"\n) <>
        File.read!(Application.app_dir(:ehos_dev, "priv/reference_usage/setup.exs"))

    job = "ehos-reference-setup-#{run}"

    template =
      value!(
        json(ctx.runner, ["-n", @namespace, "get", "deployment/ehos-governance", "-o", "json"])
      )

    manifest = setup_job(job, template["spec"]["template"], script)

    try do
      ok!(apply_manifest(ctx.runner, manifest))

      ok!(
        Install.kubectl(target, [
          "-n",
          @namespace,
          "wait",
          "--for=condition=complete",
          "job/#{job}",
          "--timeout=5m"
        ])
      )

      logs = value!(output(ctx.runner, ["-n", @namespace, "logs", "job/#{job}"]))

      case Regex.run(~r/^REFERENCE_USAGE (\{.*\})$/m, logs, capture: :all_but_first) do
        [printed] -> printed |> Jason.decode!(keys: :atoms) |> people()
        nil -> raise "the setup printed no people"
      end
    after
      Install.kubectl(target, [
        "-n",
        @namespace,
        "delete",
        "job",
        job,
        "--ignore-not-found",
        "--wait=true"
      ])
    end
  end

  defp people(%{operator: operator, console: console}),
    do: %{operator: operator, console: console}

  @doc false
  # The Job that runs the setup: governance's pod template, its labels kept so the network
  # policies that admit governance to its database admit it, with governance's container alone,
  # running `bin/ehos eval` with the script. Its own memory limit keeps the eval's VM out of every
  # running pod's, and a readiness probe on a port nothing opens keeps it out of governance's
  # Service, which selects the same labels. Public for its test.
  @spec setup_job(String.t(), map(), String.t()) :: map()
  def setup_job(name, template, script) do
    container =
      template["spec"]["containers"]
      |> Enum.find(&(&1["name"] == "governance"))
      |> Map.drop(["livenessProbe", "readinessProbe", "startupProbe", "ports", "args"])
      |> Map.put("command", ["/app/bin/ehos", "eval", script])
      |> Map.put("readinessProbe", %{"tcpSocket" => %{"port" => 1}, "periodSeconds" => 60})
      |> Map.put("resources", %{
        "requests" => %{"cpu" => "100m", "memory" => "512Mi"},
        "limits" => %{"memory" => "1Gi"}
      })

    spec =
      template["spec"]
      |> Map.drop(["initContainers"])
      |> Map.put("containers", [container])
      |> Map.put("restartPolicy", "Never")

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{"name" => name, "namespace" => @namespace},
      "spec" => %{
        "backoffLimit" => 0,
        "ttlSecondsAfterFinished" => 600,
        "template" => %{
          "metadata" => %{"labels" => template["metadata"]["labels"]},
          "spec" => spec
        }
      }
    }
  end

  defp kubectl_args(args), do: ["--context", ReferenceUsage.context() | args]

  defp json(runner, args) do
    with {:ok, text} <- output(runner, args), do: decoded(Jason.decode(text))
  end

  defp decoded({:ok, decoded}), do: {:ok, decoded}
  defp decoded(_other), do: {:error, "kubectl gave something other than JSON"}

  defp output(runner, args) do
    case runner.run("kubectl", kubectl_args(args)) do
      {text, 0} -> {:ok, text}
      {:error, :not_found} -> {:error, "`kubectl` is not installed"}
      {text, status} -> {:error, "kubectl #{Enum.at(args, 2)} failed (#{status}):\n#{text}"}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp apply_manifest(runner, manifest) do
    TmpDir.with_tmp_dir("ehos-reference-job", fn dir ->
      path = Path.join(dir, "job.json")
      File.write!(path, Jason.encode!(manifest))
      File.chmod!(path, 0o600)

      case output(runner, ["apply", "-f", path]) do
        {:ok, _text} -> :ok
        error -> error
      end
    end)
  end

  # docs/INSTALLING.md, "Prepare the environments": `shared` serves production, `trial` the
  # ephemeral environments, through the default template `sandbox`.
  defp environments!(operator) do
    _ = Terminal.json!(operator, ["resources", "classify", "shared", "production"])
    _ = Terminal.json!(operator, ["resources", "classify", "trial", "non_production"])
    _ = Terminal.json!(operator, ["env", "create", "production", "--type", "production"])
    _ = Terminal.json!(operator, ["env", "bind", "production", "shared"])
    _ = Terminal.json!(operator, ["env", "template", "create", "sandbox", "--default"])
    _bound = Terminal.json!(operator, ["env", "template", "bind", "sandbox", "trial"])
    :ok
  end

  # D-105: a candidate in an ephemeral environment, promoted to production, approved there. The
  # version's manifest is registered first: an ephemeral environment belongs to an application
  # EHOS knows.
  defp deploy_to_production!(operator, version, candidate_env) do
    _ = Terminal.json!(operator, ["apps", "register", version.manifest])

    _ =
      Terminal.json!(operator, [
        "env",
        "create",
        candidate_env,
        "--app",
        "ledger",
        "--template",
        "sandbox"
      ])

    deployed =
      Terminal.json!(operator, [
        "deploy",
        "ledger",
        "--env",
        candidate_env,
        "--image",
        version.image,
        "--manifest",
        version.manifest
      ])

    candidate = id!(deployed, ["deployment", "id"], "the candidate's deployment")

    asked =
      Terminal.json!(operator, [
        "promote",
        "ledger",
        "--candidate",
        candidate,
        "--env",
        "production"
      ])

    promotion = id!(asked, ["promotion", "id"], "the promotion")
    _approved = Terminal.json!(operator, ["approve", promotion, "--yes"])
    :ok
  end

  defp remove_environment!(operator, name) do
    _removed =
      Terminal.json!(operator, ["env", "remove", name, "--app", "ledger", "--confirm", name])

    :ok
  end

  defp ephemeral!(operator, version, name) do
    _ =
      Terminal.json!(operator, ["env", "create", name, "--app", "ledger", "--template", "sandbox"])

    _ =
      Terminal.json!(operator, [
        "deploy",
        "ledger",
        "--env",
        name,
        "--image",
        version.image,
        "--manifest",
        version.manifest
      ])

    :ok
  end

  # The operator clerks in ledger's production, for the credential the traffic records entries
  # with, and reads its data, for the data session.
  defp access!(operator, email) do
    _ =
      Terminal.json!(operator, [
        "role-bindings",
        "bind",
        "ledger.clerk",
        "--to",
        email,
        "--app",
        "ledger",
        "--env",
        @assistant_environment
      ])

    _ =
      Terminal.json!(operator, [
        "role-bindings",
        "bind",
        "ledger.clerk",
        "--to",
        email,
        "--app",
        "ledger",
        "--env",
        "production"
      ])

    _ =
      Terminal.json!(operator, [
        "role-bindings",
        "bind",
        "ehos.data_reader",
        "--to",
        email,
        "--app",
        "ledger",
        "--env",
        "production",
        "--for",
        "4h",
        "--reason",
        "The measurement of the reference installation (#952)"
      ])

    :ok
  end

  defp credential!(operator) do
    printed = Terminal.json!(operator, ["credential", "ledger", "--env", "production"])
    id!(printed, ["credential", "token", "access_token"], "the credential")
  end

  @doc false
  # The first value of one of `keys`, in that order, anywhere in `json`, as text. Public for its
  # test.
  @spec find(term(), [String.t()]) :: String.t() | nil
  def find(json, keys), do: Enum.find_value(keys, &deep(json, &1))

  defp deep(%{} = map, key) do
    case Map.get(map, key) do
      value when is_binary(value) -> value
      value when is_integer(value) -> Integer.to_string(value)
      %{"id" => id} when is_binary(id) -> id
      _other -> Enum.find_value(Map.values(map), &deep(&1, key))
    end
  end

  defp deep(list, key) when is_list(list), do: Enum.find_value(list, &deep(&1, key))
  defp deep(_value, _key), do: nil

  defp id!(json, keys, what), do: find(json, keys) || raise("ehosctl did not name #{what}")

  # Every page of the console opened once by the operator, a second apart, and every tool of the
  # MCP server called once.
  defp warm!(browser, host, people, token, tools) do
    pid = Console.start(browser, host, people.operator.email, people.operator.password, 1_000, 0)
    Process.sleep(length(Console.pages()) * 1_000 + 2_000)
    _failed = Console.stop(pid)

    for tool <- tools, do: Traffic.mcp_tool(browser, host, token, @assistant_environment, tool)
    :ok
  end

  defp step(ctx, text), do: ctx.progress.({:step, text})

  defp ok!(:ok), do: :ok
  defp ok!({:error, message}) when is_binary(message), do: raise(message)
  defp ok!({:error, other}), do: raise(inspect(other))

  defp value!({:ok, value}), do: value
  defp value!({:error, message}) when is_binary(message), do: raise(message)
  defp value!({:error, other}), do: raise(inspect(other))
end
