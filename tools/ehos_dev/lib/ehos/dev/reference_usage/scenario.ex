defmodule Ehos.Dev.ReferenceUsage.Scenario do
  @moduledoc """
  Builds the reference installation of `Ehos.Dev.ReferenceUsage` on its new cluster and runs the
  scenario on it while the node is sampled.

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
  # ehos-ledger's CI on main: 1d5e1f8 (run 45009525244), before its migration of 24 November, and
  # 402f902 (run 49025585827), which adds it. Each run published the artifact `ehos-deployment`:
  # the image by digest, pinned here, and the manifest from the repository's own ehos.yaml, kept in
  # priv/reference_usage/ledger/, since GitHub deletes an artifact after 90 days.
  @ledger_images [
    older:
      "ghcr.io/empoweredhouse/ehos-ledger@sha256:42f5fa6319bfd86678ecc49b3fcd3401ae00153776e418fd2b492bb4dff85397",
    newer:
      "ghcr.io/empoweredhouse/ehos-ledger@sha256:fe3caffc20835cb2ca71a3e1b89b13d2fd0be88c0b44badad939786d3a14a00c"
  ]
  @settle_ms 90_000

  # The ephemeral environment the assistant works in, ledger's first candidate, kept: EHOS refuses
  # `mcp-inspector` for a production environment (Ehos.SignIn in eh-os, D-215).
  @assistant_environment "assistant-1"
  @hold_ms 90_000

  @doc "The images of ledger the scenario deploys, the older first."
  @spec ledger_images() :: [String.t()]
  def ledger_images, do: Keyword.values(@ledger_images)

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

    local = EhosPlatform.K3d.Cluster.config(Cluster.cluster())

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
    {username, token} = ghcr!(ctx.environment)
    ok!(Install.write_pull_credential(target, "ghcr.io", username, token))

    commit = git_head(ctx.runner)
    first = build!(ctx, [])
    second = build!(ctx, ["EHOS_COMMIT=#{commit || "reference-usage"}"])
    ca_file = ca_file!(target, dir)
    values_file = values_file!(dir)

    step(ctx, "Installing EHOS with the chart's defaults")
    ok!(Install.chart(target, chart_options(first, ca_file, values_file)))

    ledger = ledger()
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

    # Each source that runs ehosctl beside the scenario has a terminal of its own, so no two
    # programs renew one sign-in at once.
    ledger_terminal = signed_in!(dir, "ledger", binary, ca_file, browser, people.operator)
    sql_terminal = signed_in!(dir, "sql", binary, ca_file, browser, people.operator)

    sign_in = fn ->
      Traffic.mcp_sign_in!(
        browser,
        host,
        people.operator.email,
        people.operator.password,
        @assistant_environment
      )
    end

    mcp_token = sign_in.()
    tools = Traffic.mcp_tools!(browser, host, mcp_token, @assistant_environment)

    sampler =
      Sampler.start(ReferenceUsage.node_container(), ReferenceUsage.context(), "warm",
        runner: ctx.runner,
        clock: ctx.clock
      )

    try do
      step(ctx, "Warming every page of the console and every tool of the MCP server")
      warmed = warm(browser, host, people, mcp_token, tools)

      Sampler.phase(sampler, "steady")
      step(ctx, "Running the traffic for #{rates[:steady]} seconds")

      console = [
        {people.operator.email, people.operator.password}
        | Enum.map(people.console, &{&1.email, &1.password})
      ]

      sources =
        Traffic.start(browser, host, rates, %{
          people: console,
          ledger: fn -> credential!(ledger_terminal) end,
          sql: fn -> Traffic.tunnel!(sql_terminal) end,
          mcp: %{sign_in: sign_in, tools: tools, environment: @assistant_environment}
        })

      requests =
        try do
          :ok = ctx.clock.sleep(rates[:steady] * 1000)

          phase(sampler, sources, "rollout")
          step(ctx, "Rolling ledger's newer image out to production")
          deploy_to_production!(operator, ledger.newer, "candidate-2")
          remove_environment!(operator, "candidate-2")

          phase(sampler, sources, "upgrade")
          step(ctx, "Upgrading EHOS to another build, which starts every pod of its image again")
          ok!(Install.chart(target, chart_options(second, ca_file, values_file)))
          rolled_out!(ctx.runner)

          Sampler.phase(sampler, "settle")
          Traffic.stop(sources)
        after
          # A run that failed leaves no source, and no tunnel, behind.
          Traffic.halt(sources)
        end

      step(ctx, "Letting the installation settle for #{div(@settle_ms, 1000)} seconds")
      :ok = ctx.clock.sleep(@settle_ms)

      Sampler.phase(sampler, "ephemeral")
      step(ctx, "Making one more ephemeral environment of ledger")
      ephemeral!(operator, ledger.newer, "preview-1")
      :ok = ctx.clock.sleep(@hold_ms)

      {samples, missed} = Sampler.stop(sampler)

      value!(ReferenceUsage.values(ctx.runner))
      |> run_map(samples, missed, Map.merge(warmed, requests), rates, ctx, %{
        "ehos" => %{"installed" => first, "upgraded_to" => second},
        "ledger" => ledger_images()
      })
    after
      # A run that failed leaves no sampler behind.
      if Sampler.running?(sampler), do: _ = Sampler.stop(sampler)
    end
  end

  defp run_map(values, samples, missed, requests, rates, ctx, images) do
    summary = Report.summarize(samples, "upgrade")

    summary
    |> Map.merge(ReferenceUsage.facts(ctx.runner, images))
    |> Map.merge(%{
      "date" => DateTime.to_iso8601(ctx.clock.utc_now()),
      "node_limits" => %{"cpus" => ctx.cpus, "memory" => ctx.memory},
      "values" => values,
      "traffic" => Map.new(rates, fn {k, v} -> {Atom.to_string(k), v} end),
      "requests" =>
        Map.new(requests, fn {name, counts} -> {Atom.to_string(name), shown(counts)} end),
      "interval_seconds" => Report.mean_interval_seconds(samples),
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

  # Read where it is used, never held in `ctx`: an error that shows a function's arguments shows
  # no token. `Ehos.Dev.ReferenceUsage.preflight/3` checked both are there.
  defp ghcr!(environment), do: {environment.get("GHCR_USERNAME"), environment.get("GHCR_TOKEN")}

  # Each of ledger's two versions: its pinned image and its kept manifest.
  defp ledger do
    Map.new(@ledger_images, fn {name, image} ->
      manifest =
        Application.app_dir(:ehos_dev, "priv/reference_usage/ledger/#{name}.manifest.json")

      {name, %{image: image, manifest: manifest}}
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

      :ok = finished!(ctx, job, 150)
      people!(value!(output(ctx.runner, ["-n", @namespace, "logs", "job/#{job}"])))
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

  # The Job, read every 2 seconds `tries` times, until it succeeded; one that failed says its
  # conditions, never its log, which holds the passwords.
  defp finished!(ctx, job, tries) do
    case job_state(value!(json(ctx.runner, ["-n", @namespace, "get", "job", job, "-o", "json"]))) do
      :succeeded ->
        :ok

      {:failed, why} ->
        raise "the setup failed: #{why}"

      :running when tries > 1 ->
        :ok = ctx.clock.sleep(2_000)
        finished!(ctx, job, tries - 1)

      :running ->
        raise "the setup did not end within 5 minutes"
    end
  end

  @doc false
  # Whether the setup's Job succeeded, failed, with its conditions' reasons and messages, or still
  # runs. Public for its test.
  @spec job_state(map()) :: :succeeded | {:failed, String.t()} | :running
  def job_state(%{"status" => %{"succeeded" => succeeded}}) when succeeded > 0, do: :succeeded

  def job_state(%{"status" => %{"failed" => failed} = status}) when failed > 0 do
    {:failed,
     Enum.map_join(status["conditions"] || [], "; ", fn condition ->
       "#{condition["reason"]}: #{condition["message"]}"
     end)}
  end

  def job_state(_job), do: :running

  @doc false
  # The people the setup printed on its line, by string keys; any other output raises without
  # showing it, since it holds the passwords. Public for its test.
  @spec people!(String.t()) :: %{operator: map(), console: [map()]}
  def people!(logs) do
    with [printed] <- Regex.run(~r/^REFERENCE_USAGE (\{.*\})$/m, logs, capture: :all_but_first),
         {:ok, %{"operator" => operator, "console" => console}} when is_list(console) <-
           Jason.decode(printed),
         %{} = operator <- person(operator),
         console = Enum.map(console, &person/1),
         false <- nil in console do
      %{operator: operator, console: console}
    else
      _other -> raise "the setup printed no people"
    end
  end

  defp person(%{"email" => email, "password" => password})
       when is_binary(email) and is_binary(password),
       do: %{email: email, password: password}

  defp person(_other), do: nil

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
  # Every page once, each held a second, and every tool once: what each opened, and what failed.
  defp warm(browser, host, people, token, tools) do
    pages =
      Console.walk(browser, host, people.operator.email, people.operator.password, 1_000)

    called =
      for tool <- tools, do: Traffic.mcp_tool(browser, host, token, @assistant_environment, tool)

    calls = %{sent: length(called), failed: Enum.count(called, &(&1 != :ok))}
    %{warm_console: pages, warm_mcp: %{phases: %{"warm" => calls}, failed_pages: []}}
  end

  defp phase(sampler, sources, phase) do
    Sampler.phase(sampler, phase)
    Traffic.phase(sources, phase)
  end

  defp shown(%{phases: phases, failed_pages: pages}) do
    %{
      "phases" =>
        Map.new(phases, fn {phase, %{sent: sent, failed: failed}} ->
          {phase, %{"sent" => sent, "failed" => failed}}
        end),
      "failed_pages" => pages
    }
  end

  defp signed_in!(dir, name, binary, ca_file, browser, person) do
    terminal = Terminal.new(dir, name, binary, ca_file)

    :ok =
      Terminal.login!(
        terminal,
        browser,
        Cluster.url(ReferenceUsage.cluster()),
        person.email,
        person.password
      )

    terminal
  end

  # `helm upgrade --wait` can return while a pod of the old build still stops: the upgrade's phase
  # lasts until every Deployment and StatefulSet of EHOS has rolled out.
  defp rolled_out!(runner) do
    for namespace <- [@namespace, "ehos-data"], kind <- ["deployment", "statefulset"] do
      names =
        value!(
          output(runner, [
            "-n",
            namespace,
            "get",
            kind,
            "-o",
            "jsonpath={.items[*].metadata.name}"
          ])
        )

      _statuses =
        for name <- String.split(names) do
          _status =
            value!(
              output(runner, [
                "-n",
                namespace,
                "rollout",
                "status",
                "#{kind}/#{name}",
                "--timeout=5m"
              ])
            )
        end
    end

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
