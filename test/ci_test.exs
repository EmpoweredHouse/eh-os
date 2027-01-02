defmodule Ehos.CITest do
  # D-74: CI skips the code jobs for a pull request of prose alone, and a page under docs/ that the
  # code reads is not prose. The workflow lists those pages by hand; this keeps the list whole.
  # D-107: every document under docs/, which the architecture's checks read, starts Check alone.
  # Only those checks may lean on that: a page anything else reads must be in `read_by_tests`, or
  # `docs/**` would hide it from the jobs after Check.
  use ExUnit.Case, async: true

  alias Ehos.GitCheckout

  @workflow ".github/workflows/ci.yml"
  @cluster ".github/workflows/cluster.yml"
  @release ".github/workflows/release-pull-request.yml"
  @architecture_checks ~w(tools/ehos_dev/lib/ehos/dev/diagrams.ex
                          tools/ehos_dev/lib/ehos/dev/maturity.ex
                          tools/ehos_dev/lib/ehos/dev/parts.ex
                          tools/ehos_dev/lib/mix/tasks/ehos.gen.diagrams.ex
                          tools/ehos_dev/test/ehos/dev/diagrams_test.exs
                          tools/ehos_dev/test/ehos/dev/maturity_test.exs
                          tools/ehos_dev/test/ehos/dev/parts_test.exs
                          tools/ehos_dev/test/mix/tasks/ehos.gen.diagrams_test.exs
                          test/architecture_workflows_test.exs)

  test "every page under docs/ that the code or its tests read is code to CI's filter" do
    {checks, code} = Enum.split_with(sources(), &(&1 in @architecture_checks))

    assert read_pages(code) != []
    assert unlisted(read_pages(code), listed_globs(~w(read_by_tests))) == []
    assert checks |> Enum.sort() |> Enum.uniq() == Enum.sort(@architecture_checks)
  end

  defp unlisted(pages, globs),
    do: Enum.reject(pages, fn page -> Enum.any?(globs, &Regex.match?(&1, page)) end)

  test "the architecture's files start the Check job, and not the jobs after it" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@workflow)

    assert jobs["check"]["if"] =~ "needs.changes.outputs.architecture == 'true'"

    for job <- ~w(conformance image cluster),
        do: refute(jobs[job]["if"] =~ "outputs.architecture")
  end

  # D-176: a pull request that touches what Cluster installs or runs waits for Cluster, and its
  # merge starts Cluster on main. The filter, the push that starts it and the rule a person reads
  # name one list.
  test "the paths a pull request waits for Cluster on are the paths whose merge starts Cluster on main" do
    %{"on" => %{"push" => %{"paths" => on_main}}} =
      YamlElixir.read_from_file!(".github/workflows/cluster-on-main.yml")

    contributing = File.read!("CONTRIBUTING.md")

    assert Enum.sort(filter_paths(~w(cluster))) == Enum.sort(on_main)
    assert Enum.reject(on_main, &(contributing =~ "`#{String.trim_trailing(&1, "**")}`")) == []
  end

  # D-176: `main` requires the commit status `Cluster gate`. A job of that name would pass the
  # requirement on its own, and a gate that needed Cluster would hold every change of code.
  test "the Cluster gate is a status that opens without Cluster and closes with its result" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@workflow)

    assert jobs["cluster-gate-opens"]["needs"] == "changes"

    assert jobs["cluster-gate-closes"]["needs"] ==
             ~w(changes cluster-gate-opens cluster-plan cluster)

    assert steps_run(jobs["cluster-gate-opens"]) =~
             ~s(if [[ "$FILTER" == success && "$TOUCHES" == false && "$FULL" != true ]]; then\n  state=success)

    for clause <- [
          "needs.cluster.result != 'skipped'",
          "needs.changes.result != 'success' || needs.changes.outputs.cluster == 'true'",
          # D-183: a labelled pull request runs every tier, and its gate waits for them.
          "|| contains(github.event.pull_request.labels.*.name, 'cluster-full')"
        ],
        do: assert(jobs["cluster-gate-closes"]["if"] =~ clause)

    for job <- ~w(cluster-gate-opens cluster-gate-closes),
        do: assert(jobs[job]["if"] =~ "github.base_ref == 'main'")

    for job <- ~w(cluster-gate-opens cluster-gate-closes),
        do: assert(steps_run(jobs[job]) =~ "context='Cluster gate'")

    assert job_names() |> Enum.filter(&(&1 == "Cluster gate")) == []
  end

  # #3035: GitHub gives the result `cancelled` to a job that its `timeout-minutes` ends, and skips
  # Cluster after it as after a plan that failed.
  test "the Cluster gate that waits closes when the plan of Cluster fails or reaches its time limit" do
    %{"if" => condition, "steps" => [%{"env" => env}]} = jobs()["cluster-gate-closes"]

    assert String.replace(condition, ~r/\s+/, " ") =~
             "(needs.cluster.result != 'skipped' || (needs.cluster-plan.result != 'success' " <>
               "&& needs.cluster-gate-opens.outputs.state != 'success' && !github.event.pull_request.draft))"

    assert env["CLUSTER"] ==
             "${{ needs.cluster-plan.result != 'success' && format('plan {0}', needs.cluster-plan.result) || needs.cluster.result }}"
  end

  # #3035: a release's pull request never waits for Cluster, so a plan that does not end must not
  # turn its gate red.
  @tag :tmp_dir
  test "the job that opens the Cluster gate gives the state it posted to the job that closes it",
       %{tmp_dir: dir} do
    waits = %{"FILTER" => "success", "TOUCHES" => "true", "FULL" => "false"}

    assert jobs()["cluster-gate-opens"]["outputs"] == %{
             "state" => "${{ steps.gate.outputs.state }}"
           }

    assert open_the_gate(dir, waits) == {"state=pending\n", "state=pending"}

    assert open_the_gate(dir, Map.put(waits, "RELEASE", "true")) ==
             {"state=success\n", "state=success"}

    assert open_the_gate(dir, Map.put(waits, "TOUCHES", "false")) ==
             {"state=success\n", "state=success"}
  end

  # D-183: ExUnit's --slowest-modules and --slowest turn on --trace, which drops every test's
  # timeout and runs one module at a time.
  test "every cluster shard reports its slowest modules and keeps its timeouts" do
    %{"steps" => steps} = cluster_jobs()["cluster"]

    assert [run] = for(%{"run" => run} <- steps, run =~ "mix test", do: run)
    assert run =~ "--formatter ExUnit.CLIFormatter --formatter Ehos.ModuleTimes"
    assert run =~ ~s(--only "$ONLY")
    refute run =~ ~r/--slowest|--trace/
  end

  # #3004: a command with no bound held a failed shard for its 2 hours, and its log was lost.
  @tag :tmp_dir
  test "each command that shows the cluster's state is tried when every one of them hangs",
       %{tmp_dir: dir} do
    state = step(cluster_jobs()["cluster"], "Show the cluster's state")
    [_functions, commands] = String.split(state["run"], ~r/^cluster\(\) .*$/m)

    commands =
      for line <- String.split(commands, "\n", trim: true), not (line =~ ~r/^\s*#/), do: line

    {output, status} = run_with_every_command_hanging(dir, state["run"])
    bounded = bounded_commands(dir)

    assert Enum.reject(commands, &(&1 =~ ~r/^(show|cluster) /)) == []
    assert status == 0
    assert length(bounded) == length(commands)
    assert Enum.all?(bounded, &String.starts_with?(&1, "--kill-after=1s 6s "))
    assert length(Regex.scan(~r/^did not end within 6 seconds: /m, output)) == length(commands)
    assert length(bounded) * 7 < state["timeout-minutes"] * 60
  end

  # #3004: GitHub ends a cancelled job 5 minutes after the cancel, the 10 seconds it takes to stop
  # the running step included.
  test "a cancelled shard shows its cluster's state and removes it before GitHub ends the job" do
    cluster = cluster_jobs()["cluster"]
    state = step(cluster, "Show the cluster's state")
    down = step(cluster, "Tear it down, leaving nothing")

    assert state["if"] == "failure() || cancelled()"
    assert down["if"] == "always() && steps.up.outcome != 'skipped'"
    assert step(cluster, "Bring up the cluster from the newest release")["id"] == "up"
    assert (state["timeout-minutes"] + down["timeout-minutes"]) * 60 + 10 < 5 * 60
  end

  test "a shard loads br_netfilter before its cluster is made" do
    {before, [%{"id" => "up"} | _]} =
      Enum.split_while(cluster_jobs()["cluster"]["steps"], &(&1["id"] != "up"))

    assert %{
             "name" => "Load the bridge's netfilter before a rule asks for it",
             "run" => "sudo modprobe br_netfilter"
           } in before
  end

  # #1816: OpenBao crashed at start, and the job did not show why.
  @tag :tmp_dir
  test "the cluster's state holds the logs of the pods that crash, and not of those that run",
       %{tmp_dir: dir} do
    state = step(cluster_jobs()["cluster"], "Show the cluster's state")

    pods = """
    ehos-gateway-1      0/1   ContainerCreating   0               10m
    ehos-governance-1   0/1   Init:0/1            0               10m
    ehos-mcp-1          0/1   Pending             0               10m
    ehos-migrate-1      0/1   Completed           0               10m
    ehos-nats-1         1/2   Running             2 (4m ago)      10m
    ehos-openbao-1      0/1   CrashLoopBackOff    11 (3m50s ago)  10m
    ehos-operator-1     1/1   Running             1 (9m ago)      10m
    """

    File.write!(Path.join(dir, "pods"), pods)

    {output, 0} =
      run_with_stubs(dir, state["run"], %{
        "timeout" => ~s(shift 2; exec "$@"),
        "sudo" => ":",
        "docker" => ":",
        "kubectl" => """
        case "$*" in
          *"get pods --no-headers") cat "#{dir}/pods" ;;
          *--ignore-errors*) echo "log: $*" ;;
        esac
        """
      })

    logs =
      Regex.scan(~r/^log: .* logs (\S+) .*--previous=(\w+)$/m, output, capture: :all_but_first)

    assert logs ==
             for(
               pod <- ["ehos-openbao-1", "ehos-nats-1", "ehos-gateway-1"],
               previous <- ["false", "true"],
               do: [pod, previous]
             )
  end

  @tag :tmp_dir
  test "the log of each container Image started is tried when every one of them hangs",
       %{tmp_dir: dir} do
    logs = step(jobs()["image"], "Show the logs of every container started")

    {_output, status} = run_with_every_command_hanging(dir, logs["run"])

    assert status == 0

    assert bounded_commands(dir) ==
             for(
               name <- ~w(plaintext governance operator),
               do: "--kill-after=1s 10s docker logs #{name}"
             )

    assert is_integer(logs["timeout-minutes"])
  end

  # D-183: a pull request waits for the core in shards; the full run adds a shard for each other
  # tier, and the tiers are the tags a cluster test module may carry (test/ehos/cluster_tiers_test.exs).
  # D-205: the shards are cluster.yml's, which CI and the release call.
  test "the full run has a shard for every tier, and a pull request's run the core alone" do
    shards = steps_run(cluster_jobs()["shards"])
    plan = steps_run(jobs()["cluster-plan"])

    assert shard_tags(shards, "core") == ["cluster"]

    other_tiers = for tier <- Ehos.ClusterCase.tiers() -- [:cluster], do: to_string(tier)

    assert Enum.sort(shard_tags(shards, "tiers")) ==
             Enum.sort(["public_certificates" | other_tiers])

    assert shards =~ ~s(if [[ "$FULL" == true ]]; then\n  shards=$(jq)

    assert plan =~
             ~S{if jq -e 'index("cluster-full")' <<<"$LABELS" >/dev/null; then full=true; fi}

    assert plan =~ ~s(if [[ "$FULL" == true ]]; then full=true; fi)

    assert jobs()["cluster"]["uses"] == "./#{@cluster}"

    assert jobs()["cluster"]["with"] == %{
             "ref" => "${{ needs.cluster-plan.outputs.ref }}",
             "full" => "${{ needs.cluster-plan.outputs.full == 'true' }}"
           }

    assert cluster_jobs()["cluster"]["strategy"]["matrix"]["include"] =~
             "needs.shards.outputs.shards"

    assert cluster_jobs()["cluster"]["strategy"]["fail-fast"] == false
  end

  test "the full run starts each night, by hand with full, or on a pull request labelled cluster-full" do
    %{"on" => on} = YamlElixir.read_from_file!(@workflow)

    assert [%{"cron" => _}] = on["schedule"]
    # A label starts no run of its own: one would make each job's check run again, skipped, and
    # hide a failed one on the pull request's page. A labelled pull request's next push runs it.
    refute "labeled" in on["pull_request"]["types"]

    assert Map.keys(on["workflow_dispatch"]["inputs"]) |> Enum.sort() ==
             ~w(cluster_only commit full)

    assert jobs()["cluster"]["if"] =~
             ~r/\(github.event_name == 'workflow_dispatch' \|\| github.event_name == 'schedule'\)\s+&& github.ref == 'refs\/heads\/main'/

    assert steps_run(jobs()["cluster-plan"]) =~
             ~S(if [[ "$FULL" != true || ! "$COMMIT" =~ ^[0-9a-f]{40}$ ]])
  end

  # D-183: the schedule is for Cluster alone, and a full run by hand has a group of its own.
  test "the schedule starts no job but the cluster's" do
    cluster_jobs = ~w(cluster-plan cluster cluster-on-main-fails publish publish-index)

    for {name, job} <- jobs(), name not in cluster_jobs do
      assert job["if"] =~ "github.event_name != 'schedule'" or
               job["if"] =~ ~r/github.event_name == 'pull_request'/,
             "#{name} runs on the schedule"
    end

    %{"concurrency" => concurrency} = YamlElixir.read_from_file!(@workflow)
    assert concurrency["group"] =~ "inputs.commit || github.sha"
  end

  # D-200: Cluster on a pull request costs most of CI's minutes, so it runs only where the gate
  # reads its result.
  test "Cluster runs on a pull request on the condition the Cluster gate waits on" do
    cluster = jobs()["cluster"]["if"]

    assert cluster =~
             "needs.changes.result != 'success' || needs.changes.outputs.cluster == 'true'"

    assert cluster =~
             ~r/needs.changes.outputs.code == 'true'\s+&& contains\(github.event.pull_request.labels.\*.name, 'cluster-full'\)/

    refute cluster =~ ~r/needs.changes.outputs.code == 'true'\)/

    assert jobs()["cluster-gate-opens"]["steps"] |> hd() |> get_in(["env", "FULL"]) =~
             "contains(github.event.pull_request.labels.*.name, 'cluster-full') && needs.changes.outputs.code == 'true'"
  end

  # D-200: a push of prose alone runs no code job but Check, for docs/. It is compared with the
  # newest commit before it that a push run passed, since GitHub replaces a pending run and its
  # push would otherwise go unchecked.
  test "a push to main runs the code jobs only when it changes code since the last run that passed" do
    changes = jobs()["changes"]
    [checkout, base, filter] = changes["steps"]

    assert changes["if"] == "github.event_name == 'pull_request' || github.event_name == 'push'"
    assert checkout["if"] == "github.event_name == 'push'"

    assert checkout["with"] == %{
             "fetch-depth" => 0,
             "filter" => "blob:none",
             "persist-credentials" => false
           }

    assert base["if"] == "github.event_name == 'push'"
    assert base["run"] =~ "actions/workflows/ci.yml/runs?branch=main&event=push&status=success"
    # A rerun of an older run takes a commit before its own, never a later one.
    assert base["run"] =~ ~s("$sha" != "$GITHUB_SHA")
    assert base["run"] =~ ~s(git merge-base --is-ancestor "$sha" "$GITHUB_SHA")
    # A failed request stops the step with gh's own error, not as "no run passed".
    assert base["run"] =~ ~s(passed=$(gh api)

    assert base["run"] =~
             ~s(echo "::error::No push run of CI passed on a commit before $GITHUB_SHA"\nexit 1)

    assert filter["with"]["base"] == "${{ steps.base.outputs.sha }}"

    for job <- ~w(check conformance image) do
      assert jobs()[job]["needs"] == "changes"

      assert jobs()[job]["if"] =~
               "needs.changes.result != 'success' || needs.changes.outputs.code == 'true'"

      refute jobs()[job]["if"] =~ "'push'"
    end
  end

  # D-200: the run after a merge tests Cluster, which the push did not run; the push ran the rest.
  test "a run for Cluster alone, or a full run, runs no job but Cluster's" do
    %{"jobs" => %{"start" => %{"steps" => [_release, start]}}} =
      YamlElixir.read_from_file!(".github/workflows/cluster-on-main.yml")

    # #2083: main by its full ref, which a tag `main` cannot stand for.
    assert start["run"] == "gh workflow run ci.yml --ref refs/heads/main -f cluster_only=true"

    cluster_jobs = ~w(cluster-plan cluster cluster-on-main-fails publish publish-index)

    on_their_own_events = ~w(changes pins cluster-gate-opens cluster-gate-closes)

    for {name, job} <- jobs(), name not in (cluster_jobs ++ on_their_own_events) do
      assert job["if"] =~ "!(inputs.cluster_only || inputs.full)",
             "#{name} runs for Cluster alone"
    end

    assert jobs()["publish"]["needs"] == "image"
    assert jobs()["publish-index"]["needs"] == "publish"
    refute jobs()["changes"]["if"] =~ "workflow_dispatch"

    for job <- ~w(cluster-gate-opens cluster-gate-closes),
        do: assert(jobs()[job]["if"] =~ "github.event_name == 'pull_request'")
  end

  # #3023: GitHub ends a job with no bound of its own after 6 hours. A job that calls a reusable
  # workflow has no `runs-on`, and GitHub takes no limit on it.
  test "each job that runs on a runner has a time limit" do
    on_a_runner = for {name, %{"runs-on" => _} = job} <- jobs(), do: {name, job}

    assert on_a_runner != []
    assert for({name, job} <- on_a_runner, not is_integer(job["timeout-minutes"]), do: name) == []
  end

  # D-200: each shard repeats about 13 minutes of setup, so the core runs in two.
  test "the core runs in two shards" do
    [json] =
      Regex.run(~r/^\s*core='(\[.*?\])'/ms, steps_run(cluster_jobs()["shards"]),
        capture: :all_but_first
      )

    assert json |> JSON.decode!() |> Enum.map(&{&1["partition"], &1["partitions"]}) ==
             [{"1", "2"}, {"2", "2"}]
  end

  # #2164: on one node, the applications the failover tier's modules leave running filled its
  # memory while EventsClosingTest deployed its own. Mix deals the sorted test files out to the
  # partitions in turn, so a new file can put the two longest modules on one node again.
  test "the failover tier's two longest modules run in different shards" do
    [json] =
      Regex.run(~r/^\s*tiers='(\[.*?\])'/ms, steps_run(cluster_jobs()["shards"]),
        capture: :all_but_first
      )

    assert for(%{"only" => "cluster_failover"} = s <- JSON.decode!(json), do: s["partitions"]) ==
             ["2", "2"]

    files = "test/**/*_test.exs" |> Path.wildcard() |> Enum.reject(&(&1 =~ ~r{^test/apps/}))
    index = files |> Enum.sort() |> Enum.with_index() |> Map.new()

    shards =
      for file <- ~w(browser_sign_in_expiry_test.exs events_closing_test.exs),
          do: rem(index["test/cluster/" <> file], 2)

    assert Enum.uniq(shards) == shards, "move one of them to a tag of its own"
  end

  # D-200: EHOS's own applications compile from nothing in every job, so a cache hides none of
  # their warnings.
  test "a cache of _build holds the dependencies' build, never EHOS's own applications" do
    # actions/cache archives a directory it is given whole, whatever a `!` pattern removes below it:
    # each directory under lib/ is listed on its own, so the exclusions apply.
    builds =
      for {name, job} <- Map.merge(jobs(), cluster_jobs()),
          Map.has_key?(job, "steps"),
          paths <- cache_paths(job),
          lib <- Enum.filter(paths, &String.contains?(&1, "/lib")),
          not String.starts_with?(lib, "!"),
          do:
            {name, lib,
             Enum.filter(paths, &String.starts_with?(&1, "!" <> String.trim_trailing(lib, "*")))}

    assert Enum.sort(builds) == [
             {"check", "_build/test/lib/*", ~w(!_build/test/lib/ehos !_build/test/lib/ehos_dev)},
             {"check", "tools/ehos_dev/_build/test/lib/*",
              ~w(!tools/ehos_dev/_build/test/lib/ehos_dev)},
             {"cluster", "_build/test/lib/*",
              ~w(!_build/test/lib/ehos !_build/test/lib/ehos_dev)},
             {"conformance", "_build/conformance/lib/*",
              ~w(!_build/conformance/lib/ehos !_build/conformance/lib/ehos_dev)}
           ]
  end

  # D-183, D-205: a tag publishes only when every tier of the cluster tests passed on its commit, in
  # the run of the release workflow that the tag's message names.
  test "a release stops unless every tier of the cluster tests passed on its commit" do
    %{"jobs" => %{"package" => package}} =
      YamlElixir.read_from_file!(".github/workflows/release.yml")

    check =
      Enum.find(
        package["steps"],
        &(&1["name"] == "Every tier of the cluster tests passed on the commit")
      )

    assert package["permissions"]["actions"] == "read"
    assert check["run"] =~ ~S{[[ "$message" =~ ^ehos-release:\ run\ ([0-9]+)$ ]]}
    assert check["run"] =~ ~s(git merge-base --is-ancestor "$head" refs/remotes/origin/main)
    assert check["run"] =~ ~s(--jq "$EVERY_SHARD_PASSED")
    assert check["env"]["EVERY_SHARD_PASSED"] =~ ~s{all(.conclusion == "success")}
    assert check["env"]["RELEASE_RUN"] =~ ~s(.path == "#{@release}")
    assert check["env"]["RELEASE_RUN"] =~ ~s{(.event == "push" and .head_sha == env.COMMIT)}

    # A preview by hand reads the push run of the commit however many pushes came after it.
    assert check["run"] =~ "runs?branch=main&event=push&head_sha=$COMMIT&per_page=100"

    # A run by hand that tags again is named for the commit it tested.
    assert check["env"]["RELEASE_RUN"] =~
             ~S{.display_title == "Tag the release at \(env.COMMIT)"}

    assert YamlElixir.read_from_file!(@release)["run-name"] ==
             "${{ inputs.action == 'tag' && format('Tag the release at {0}', inputs.commit || github.sha) || '' }}"

    # The name holds the commit the stages test and tag, also when `commit` is left empty.
    release_jobs = YamlElixir.read_from_file!(@release)["jobs"]

    for {job, key} <- [{"merged", "commit"}, {"checks", "ref"}, {"tag", "commit"}] do
      assert release_jobs[job]["with"][key] == "${{ inputs.commit || github.sha }}"
    end

    # The night is skipped on the same test the release passes.
    [plan] = jobs()["cluster-plan"]["steps"]
    assert plan["env"]["EVERY_SHARD_PASSED"] == check["env"]["EVERY_SHARD_PASSED"]
    refute check["run"] =~ "pull_request"

    # #2061: the night is skipped also on the release's run of main's head, found as the release
    # finds it, its head on main.
    assert plan["env"]["RELEASE_RUN"] ==
             String.replace(check["env"]["RELEASE_RUN"], "env.COMMIT", "env.GITHUB_SHA")

    assert plan["run"] =~
             ~s(gh api "repos/$GITHUB_REPOSITORY/compare/$head...$GITHUB_SHA" --jq .status)

    assert plan["run"] =~
             "release-pull-request.yml/runs?branch=main&event=push&head_sha=$GITHUB_SHA&per_page=100"

    assert plan["run"] =~ "release-pull-request.yml/runs?branch=main&event=workflow_dispatch"
  end

  # #2061: a night whose plan fails skips Cluster, and no issue says so.
  @tag :tmp_dir
  test "the night runs every tier when the API gives no list of runs", %{tmp_dir: dir} do
    assert plan_the_night(dir, "echo 'HTTP 502' >&2\nexit 1") == night(true)
  end

  # #2061: a release run on a tag named `main` is reported as the branch, with a workflow of its own,
  # and `main` in a comparison may name that tag, which is where the run's head is.
  @tag :tmp_dir
  test "the night is skipped on a passed release run only when its head is on main",
       %{tmp_dir: dir} do
    gh = fn on_main ->
      """
      case "$2" in
        *release-pull-request.yml/runs?*event=workflow_dispatch*) echo "1 #{String.duplicate("b", 40)}" ;;
        */compare/*...$GITHUB_SHA) echo #{on_main} ;;
        */compare/*) echo identical ;;
        */jobs*) echo true ;;
      esac
      """
    end

    assert plan_the_night(dir, gh.("identical")) == night(false)
    assert plan_the_night(dir, gh.("behind")) == night(true)
  end

  # #2083: a CI run on a tag named `main` is reported as the branch, with a workflow of its own that
  # can name it for main's head and pass its shards untested.
  @tag :tmp_dir
  test "the night is skipped on a passed CI run only when its head is on main", %{tmp_dir: dir} do
    head = String.duplicate("b", 40)

    # The night's own filter picks run 2 from the list, as `gh --jq` would.
    runs =
      Jason.encode!(%{
        "workflow_runs" => [
          %{
            "id" => 2,
            "path" => ".github/workflows/ci.yml",
            "event" => "workflow_dispatch",
            "head_sha" => head,
            "display_title" => "Cluster full on #{String.duplicate("a", 40)}"
          },
          %{
            "id" => 3,
            "path" => ".github/workflows/ci.yml",
            "event" => "push",
            "head_sha" => String.duplicate("a", 40),
            "display_title" => "A change"
          }
        ]
      })

    gh = fn on_main ->
      """
      case "$2" in
        *ci.yml/runs?*) echo '#{runs}' | jq -r "$4" ;;
        */compare/#{head}...$GITHUB_SHA) echo #{on_main} ;;
        */compare/*) echo identical ;;
        */jobs*) echo true ;;
      esac
      """
    end

    assert plan_the_night(dir, gh.("ahead")) == night(false)
    assert plan_the_night(dir, gh.("diverged")) == night(true)
  end

  # A run whose head is main's head needs no comparison: each one spends part of the time the
  # plan has to search for a passed run.
  @tag :tmp_dir
  test "the night takes a passed run of main's head with no comparison", %{tmp_dir: dir} do
    runs =
      Jason.encode!(%{
        "workflow_runs" => [
          %{
            "id" => 4,
            "path" => ".github/workflows/ci.yml",
            "event" => "schedule",
            "head_sha" => String.duplicate("a", 40),
            "display_title" => "CI"
          }
        ]
      })

    gh = """
    case "$2" in
      *ci.yml/runs?*) echo '#{runs}' | jq -r "$4" ;;
      */compare/*) exit 1 ;;
      */jobs*) echo true ;;
    esac
    """

    assert plan_the_night(dir, gh) == night(false)
  end

  # A comparison spends part of the search's time too, so it is made only for a run that would
  # skip the night: one whose shards all passed.
  @tag :tmp_dir
  test "the night compares the head of a run only once its shards passed", %{tmp_dir: dir} do
    compared = Path.join(dir, "compared")

    gh = """
    case "$2" in
      *release-pull-request.yml/runs?*event=workflow_dispatch*) echo "1 #{String.duplicate("b", 40)}" ;;
      */compare/*) touch "#{compared}"; echo identical ;;
      */jobs*) echo false ;;
    esac
    """

    assert plan_the_night(dir, gh) == night(true)
    refute File.exists?(compared)
  end

  # #2140: a plan that runs out of its 3 minutes writes no decision, so the night's Cluster is
  # skipped and no issue says so. The plan's seconds are cut down here; `gh` hangs longer.
  @tag :tmp_dir
  test "the night runs every tier when the API does not answer in time", %{tmp_dir: dir} do
    runs = for id <- 1..20, do: "#{id} #{String.duplicate("a", 40)}"

    hung_lists = "sleep 20"

    hung_jobs = """
    case "$2" in
      *ci.yml/runs?*) printf '%s\\n' #{Enum.map_join(runs, " ", &"'#{&1}'")} ;;
      */jobs*) sleep 20 ;;
    esac
    """

    for {gh, case_dir} <- [{hung_lists, "lists"}, {hung_jobs, "jobs"}] do
      case_dir = Path.join(dir, case_dir)
      File.mkdir_p!(case_dir)

      plan =
        Task.async(fn ->
          run_the_plan(case_dir, gh, %{
            "EVENT" => "schedule",
            "CALL_SECONDS" => "1",
            "SEARCH_SECONDS" => "3"
          })
        end)

      assert {:ok, {output, 0}} = Task.yield(plan, 15_000) || Task.shutdown(plan, :brutal_kill)
      assert output == night(true)
    end

    # The search stops between runs, so its last run's two calls may come after its time: with
    # the job's start, all of it fits in the job's minutes.
    %{"timeout-minutes" => minutes, "steps" => [%{"env" => env}]} = jobs()["cluster-plan"]
    search = String.to_integer(env["SEARCH_SECONDS"]) + 2 * String.to_integer(env["CALL_SECONDS"])
    assert search + 30 <= minutes * 60
  end

  # #2083: in a comparison, the short name `main` may name a tag `main`, and a commit only on that
  # tag would pass for one on the branch.
  @tag :tmp_dir
  test "a run by hand takes a commit only when it is on the branch main", %{tmp_dir: dir} do
    commit = String.duplicate("c", 40)

    gh = fn on_branch ->
      """
      case "$2" in
        */commits/#{commit}) echo #{commit} ;;
        */compare/#{commit}...refs/heads/main) echo #{on_branch} ;;
        */compare/*) echo ahead ;;
      esac
      """
    end

    by_hand = %{"EVENT" => "workflow_dispatch", "FULL" => "true", "COMMIT" => commit}

    assert run_the_plan(dir, gh.("ahead"), by_hand) == {"run=true\nfull=true\nref=#{commit}\n", 0}
    assert run_the_plan(dir, gh.("diverged"), by_hand) == {"", 1}
  end

  # #2083: the release's checkout fetches every tag, and `origin/main` names a tag `origin/main`
  # before the branch.
  @tag :tmp_dir
  test "a release takes a commit, and a release run's head, only on the branch main",
       %{tmp_dir: dir} do
    repo = GitCheckout.init!(Path.join(dir, "repo"))
    on_main = GitCheckout.commit!(repo, %{})
    _ = GitCheckout.git!(repo, ["checkout", "--quiet", "-b", "side"])
    on_tag = GitCheckout.commit!(repo, %{})
    _ = GitCheckout.git!(repo, ["update-ref", "refs/remotes/origin/main", on_main])
    _ = GitCheckout.git!(repo, ["tag", "origin/main", on_tag])

    package = "The commit is on main, and the tag names it"

    assert release_step(dir, repo, package, %{"READ_FROM" => on_tag}) ==
             {"::error::#{on_tag} is not on main\n", 1}

    # D-268: Cluster k3s compiles the commit's dependencies only once it is on main.
    assert release_step(dir, repo, "The commit is on main", %{}, "cluster-k3s") ==
             {"::error::#{on_tag} is not on main\n", 1}

    _ = GitCheckout.git!(repo, ["checkout", "--quiet", on_main])

    assert release_step(dir, repo, package, %{"READ_FROM" => on_main}) == {"", 0}
    assert release_step(dir, repo, "The commit is on main", %{}, "cluster-k3s") == {"", 0}

    # Started by hand on `main`, which moved between the two checkouts.
    assert release_step(dir, repo, package, %{"READ_FROM" => on_tag}) ==
             {"::error::The k3s the cluster tests run on was read from #{on_tag}, not from " <>
                "#{on_main}\n", 1}

    gh = """
    case "$2" in
      *event=push*) echo "1 $COMMIT" ;;
      */jobs*) echo true ;;
    esac
    """

    File.write!(Path.join(dir, "gh"), "#!/bin/sh\n" <> gh)
    File.chmod!(Path.join(dir, "gh"), 0o755)
    check = "Every tier of the cluster tests passed on the commit"

    assert release_step(dir, repo, check, %{"COMMIT" => on_tag}) ==
             {"::warning::No run of the release workflow passed every tier of the cluster tests " <>
                "on #{on_tag}; a release of it would stop here.\n", 0}

    assert release_step(dir, repo, check, %{"COMMIT" => on_main}) ==
             {"Every tier passed on #{on_main}: https://github.com/owner/repo/actions/runs/1\n",
              0}
  end

  # D-205: the release's own costly check is every tier of Cluster on the merge commit, once, with
  # no cache a pull request could have saved, and the tag waits for its result.
  test "a release's merge commit runs every tier of Cluster once, with no cache, before its tag" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@release)

    assert jobs["checks"]["uses"] == "./#{@cluster}"
    assert jobs["checks"]["needs"] == "merged"

    # A refused release's merge still runs Cluster: Cluster on main starts none for it.
    assert jobs["checks"]["if"] == "needs.merged.outputs.release == 'true'"

    assert jobs["checks"]["with"] == %{
             "ref" => "${{ inputs.commit || github.sha }}",
             "full" => true,
             "release" => true
           }

    assert jobs["checks"]["permissions"] == jobs()["cluster"]["permissions"]
    assert jobs["tag"]["needs"] == ~w(merged checks)
    assert jobs["tag"]["with"]["checks"] == "${{ needs.checks.result }}"

    caches =
      for {_name, %{"steps" => steps}} <- cluster_jobs(),
          step <- steps,
          action(step) in ~w(actions/cache actions/cache/restore actions/cache/save),
          do: step["if"]

    assert length(caches) == 6
    assert Enum.all?(caches, &(&1 =~ "!inputs.release"))
  end

  # D-205: a `merged` stage that fails gives `tag` no verdict. Its own job opens an issue, as
  # `Report Cluster on main` does, for a push and for a run by hand that tags again.
  test "a release stage that fails or reaches its time limit before it decides opens an issue on its commit" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@release)
    report = jobs["merged-fails"]
    [step] = report["steps"]

    assert report["needs"] == "merged"
    # It runs on a failed `merged` exactly when `tag`, which reports a verdict, does not. A job
    # that its time limit ends is `cancelled` (#3041).
    assert report["if"] ==
             "${{ !cancelled() && (needs.merged.result == 'failure' || needs.merged.result == 'cancelled') && (needs.merged.outputs.release != 'true' || needs.merged.outputs.refused == '') }}"

    assert jobs["tag"]["if"] ==
             "${{ !cancelled() && needs.merged.outputs.release == 'true' && (needs.merged.result == 'success' || needs.merged.outputs.refused != '') }}"

    assert report["permissions"] == %{"issues" => "write"}
    assert step["env"]["COMMIT"] == "${{ inputs.commit || github.sha }}"
    assert step["run"] =~ ~s(gh issue comment "$number")
    assert step["run"] =~ ~s(gh issue create --title "$title")
    assert step["run"] =~ "$COMMIT"
    assert step["run"] =~ "actions/runs/$GITHUB_RUN_ID"
  end

  # D-205: the release App's key reaches the two called jobs that act as the App, from one workflow
  # that runs only on a dispatch and on a push to main. ehos_release refuses a release whose other
  # workflows name the App's secrets or the environment that holds them.
  test "only the release workflow names the release App's secrets, on a dispatch or a push to main" do
    naming =
      for file <- Path.wildcard(".github/**/*.{yml,yaml}"),
          File.read!(file) =~ ~r/RELEASE_APP_|release-app/i,
          do: file

    assert naming == [@release]
    refute File.read!(@release) =~ ~r/release-app/i

    %{"on" => on, "jobs" => jobs} = YamlElixir.read_from_file!(@release)

    assert on |> Map.keys() |> Enum.sort() == ~w(push workflow_dispatch)
    assert on["push"] == %{"branches" => ["main"]}

    given = for {name, job} <- jobs, Map.has_key?(job, "secrets"), do: name
    assert Enum.sort(given) == ~w(open tag)

    # Each job calls its own stage, so the key goes to `open` and `tag` alone.
    for stage <- ~w(open merged tag),
        do:
          assert(
            String.starts_with?(
              jobs[stage]["uses"],
              "EmpoweredHouse/ehos-tools/.github/workflows/ehos-release-#{stage}.yml@"
            )
          )

    assert on["workflow_dispatch"]["inputs"]["component"]["default"] == "ehos"

    # `refresh` is the stage `open` again, on the open release pull request of the component.
    assert on["workflow_dispatch"]["inputs"]["action"]["options"] == ~w(open refresh tag)
    assert jobs["open"]["with"]["refresh"] == "${{ inputs.action == 'refresh' }}"
  end

  # D-205: eh-os pins ehos-tools' release workflows, the three stages of a release and the check
  # of the pins, by the commit a protected `ehos_release` tag names, the same for all four: a stage
  # of an older release can refuse a release that the newer ones accept. The release checks the
  # pins again.
  test "the release stages and the pins workflow are pinned by the commit an ehos_release tag names" do
    pins =
      for file <- Path.wildcard(".github/**/*.{yml,yaml}"),
          [_, workflow, commit, tag] <-
            Regex.scan(
              ~r/uses: EmpoweredHouse\/ehos-tools\/\.github\/workflows\/(ehos-[a-z-]+\.yml)@(\S+) # (\S+)/,
              File.read!(file)
            ),
          uniq: true,
          do: {workflow, commit, tag}

    # Every call of ehos-tools, however it is spelled, has the pinned form, so none escapes the
    # list.
    unpinned =
      for file <- Path.wildcard(".github/**/*.{yml,yaml}"),
          [call] <- Regex.scan(~r/uses:\s*['"]?empoweredhouse\/ehos-tools\/.*/i, File.read!(file)),
          not (call =~
                 ~r/\Auses: EmpoweredHouse\/ehos-tools\/\.github\/workflows\/ehos-[a-z-]+\.yml@\S+ # \S+\s*\z/),
          do: {file, call}

    assert unpinned == []

    assert [{_, commit, tag} | _] = pins
    assert commit =~ ~r/\A[0-9a-f]{40}\z/
    assert tag =~ ~r/\Aehos_release-v\d+\.\d+\.\d+\z/

    assert Enum.sort(pins) ==
             for(
               workflow <-
                 ~w(ehos-pins.yml ehos-release-merged.yml ehos-release-open.yml ehos-release-tag.yml),
               do: {workflow, commit, tag}
             )

    # The pins are checked on every pull request that is ready.
    assert jobs()["pins"]["if"] ==
             "${{ github.event_name == 'pull_request' && !github.event.pull_request.draft }}"
  end

  # D-205: a release's pull request is the release App's, named by the variable RELEASE_BOT_SLUG,
  # from this repository's `release/ehos-X.Y.Z`. Without the variable no pull request is a
  # release's. It runs no Cluster, passes the gate and the issue link, and its merge starts no
  # Cluster on main, unless GitHub does not answer: the release runs every tier on the merge
  # commit. Nor does a pull request into another branch than main run Cluster, whose gate only
  # main reads.
  test "a release's pull request runs no Cluster, and its merge starts none on main" do
    release =
      "vars.RELEASE_BOT_SLUG != '' && github.event.pull_request.user.login == format('{0}[bot]', vars.RELEASE_BOT_SLUG) && startsWith(github.event.pull_request.head.ref, 'release/ehos-') && github.event.pull_request.head.repo.full_name == github.repository"

    cluster = jobs()["cluster"]["if"] |> String.split() |> Enum.join(" ")
    assert cluster =~ "&& github.base_ref == 'main' && !(#{release})"

    opens = hd(jobs()["cluster-gate-opens"]["steps"])
    assert opens["env"]["RELEASE"] == "${{ #{release} }}"
    assert opens["run"] =~ ~s(elif [[ "$RELEASE" == true ]]; then\n  state=success)

    %{"jobs" => %{"links-issue" => %{"steps" => [links]}}} =
      YamlElixir.read_from_file!(".github/workflows/pr-links-issue.yml")

    assert links["env"]["RELEASE"] == "${{ #{release} }}"

    %{"jobs" => %{"start" => %{"steps" => [found, start]}}} =
      YamlElixir.read_from_file!(".github/workflows/cluster-on-main.yml")

    assert found["env"]["APP"] == "${{ vars.RELEASE_BOT_SLUG }}"

    assert found["run"] =~ ~S{select(env.APP != "" and .merge_commit_sha == env.SHA}

    assert found["run"] =~
             ~S{(.user.login | ascii_downcase) == (env.APP + "[bot]" | ascii_downcase)}

    assert found["run"] =~ ~S{| length > 0') || release=false}
    assert found["run"] =~ ~S{if [ "$release" != true ]; then release=false; fi}

    assert found["run"] =~ ~S{(.head.ref | test("^release/ehos-[0-9]+\\.[0-9]+\\.[0-9]+$"))}

    %{"jobs" => %{"changelog" => %{"steps" => changelog_steps}}} =
      YamlElixir.read_from_file!(".github/workflows/changelog.yml")

    assert Enum.any?(changelog_steps, &(&1["env"]["RELEASE"] == "${{ #{release} }}"))
    assert Enum.any?(changelog_steps, &(&1["if"] == "${{ !cancelled() && !(#{release}) }}"))

    assert start["if"] == "steps.release.outputs.release == 'false'"
  end

  # #1879: the Cluster job runs the pull request's code and the dependencies it locks in every shard,
  # so no job of the cluster tests holds `actions: write`, and their callers grant none.
  test "no job of the cluster tests, nor a job that calls them, holds actions: write" do
    called =
      for file <- Path.wildcard(".github/workflows/*.yml"),
          {name, %{"uses" => "./.github/workflows/cluster.yml"} = job} <-
            YamlElixir.read_from_file!(file)["jobs"],
          do: {"#{Path.basename(file)} #{name}", job["permissions"]}

    # CI, the release pull request's costly checks, and the release's oldest Kubernetes (D-268).
    assert length(called) == 3

    for {name, permissions} <- called do
      assert {name, permissions} == {name, %{"contents" => "read", "packages" => "read"}}
    end

    for {name, job} <- cluster_jobs() do
      refute {name, (job["permissions"] || %{})["actions"]} == {name, "write"}
    end

    assert cluster_jobs()["cluster"]["permissions"] == %{
             "contents" => "read",
             "packages" => "read"
           }
  end

  # D-197: whoever may read this repository's runs may read their artifacts, caches and logs, so no
  # workflow names the CI App's key, mints an App token or checks another repository out. This holds
  # against a mistake: a name built by an expression, a clone or a download in a `run:`, and a
  # workflow called from another repository pass it. The Cluster job still pulls ehos-ledger's image.
  test "no workflow or action mints an App token or checks out another repository" do
    files = Path.wildcard(".github/**/*.{yml,yaml}")
    assert files != []

    for file <- files do
      text = File.read!(file)
      refute {file, text =~ ~r/EHOS_CI_APP_|create-github-app-token|ci-app/i} == {file, true}
    end

    others =
      for file <- files,
          yaml = YamlElixir.read_from_file!(file),
          job <- [yaml["runs"] || %{} | Map.values(yaml["jobs"] || %{})],
          step <- job["steps"] || [],
          String.downcase(action(step) || "") == "actions/checkout",
          repository = get_in(step, ["with", "repository"]),
          do: {file, repository}

    assert others == []
  end

  defp action(%{"uses" => uses}), do: uses |> String.split("@") |> hd()
  defp action(_step), do: nil

  defp jobs, do: YamlElixir.read_from_file!(@workflow)["jobs"]

  # The Cluster plan's script on the schedule, with `gh` answered by the given shell script: the
  # output it writes for the Cluster job.
  defp plan_the_night(dir, gh_script) do
    assert {output, 0} = run_the_plan(dir, gh_script, %{"EVENT" => "schedule"})
    output
  end

  # The Cluster plan's script, with `gh` answered by the given shell script and main's head at
  # `a…a`: the output it writes for the Cluster job, and its exit status.
  defp run_the_plan(dir, gh_script, env) do
    [plan] = jobs()["cluster-plan"]["steps"]
    gh = Path.join(dir, "gh")
    File.write!(gh, "#!/bin/sh\n" <> gh_script <> "\n")
    File.chmod!(gh, 0o755)
    output = Path.join(dir, "output")
    File.write!(output, "")

    env =
      plan["env"]
      |> Map.merge(%{
        "GITHUB_SHA" => String.duplicate("a", 40),
        "GITHUB_REPOSITORY" => "owner/repo",
        "GITHUB_OUTPUT" => output,
        "PATH" => "#{dir}:#{System.get_env("PATH")}"
      })
      |> Map.merge(env)

    {_, status} = System.cmd("bash", ["-e", "-c", plan["run"]], env: env, stderr_to_stdout: true)
    {File.read!(output), status}
  end

  # What the script that opens the Cluster gate gives the job that closes it, and the state it posts.
  defp open_the_gate(dir, env) do
    [%{"id" => "gate", "run" => script}] = jobs()["cluster-gate-opens"]["steps"]
    gh = Path.join(dir, "gh")
    File.write!(gh, ~s(#!/bin/sh\nprintf '%s\\n' "$@" >"#{dir}/posted"\n))
    File.chmod!(gh, 0o755)
    output = Path.join(dir, "output")
    File.write!(output, "")

    env =
      Map.merge(
        %{
          "DRAFT" => "false",
          "RELEASE" => "false",
          "HEAD_SHA" => String.duplicate("a", 40),
          "GITHUB_REPOSITORY" => "owner/repo",
          "GITHUB_SERVER_URL" => "https://github.com",
          "GITHUB_RUN_ID" => "1",
          "GITHUB_OUTPUT" => output,
          "PATH" => "#{dir}:#{System.get_env("PATH")}"
        },
        env
      )

    {_, 0} = System.cmd("bash", ["-e", "-c", script], env: env, stderr_to_stdout: true)
    [state] = Regex.run(~r/^state=.*$/m, File.read!(Path.join(dir, "posted")))
    {File.read!(output), state}
  end

  # A step of release.yml's `package` on a preview by hand, run in `repo` with `gh` from `dir`: what
  # it prints and its exit status.
  defp release_step(dir, repo, name, env, job \\ "package") do
    step =
      YamlElixir.read_from_file!(".github/workflows/release.yml")["jobs"][job]["steps"]
      |> Enum.find(&(&1["name"] == name))

    env =
      Map.merge(step["env"] || %{}, %{
        "PUBLISH" => "false",
        "GITHUB_REPOSITORY" => "owner/repo",
        "GITHUB_SERVER_URL" => "https://github.com",
        "GITHUB_ENV" => Path.join(dir, "env"),
        "GITHUB_OUTPUT" => Path.join(dir, "output"),
        "PATH" => "#{dir}:#{System.get_env("PATH")}"
      })
      |> Map.merge(env)

    System.cmd("bash", ["-e", "-c", step["run"]], cd: repo, env: env, stderr_to_stdout: true)
  end

  # A step's script where `timeout` ends every command it is given as one that hung.
  defp run_with_every_command_hanging(dir, script) do
    run_with_stubs(dir, script, %{
      "timeout" => ~s(echo "$*" >>"#{dir}/bounded"; exit 124),
      "sudo" => ~s(exec "$@")
    })
  end

  defp run_with_stubs(dir, script, stubs) do
    for {name, body} <- stubs do
      path = Path.join(dir, name)
      # Not `sh`: on a runner it is dash, which drops the functions that bash exports.
      File.write!(path, "#!/usr/bin/env bash\n#{body}\n")
      File.chmod!(path, 0o755)
    end

    env = %{"PATH" => "#{dir}:#{System.get_env("PATH")}", "RUNNER_TEMP" => dir}
    System.cmd("bash", ["-e", "-c", script], env: env, stderr_to_stdout: true)
  end

  defp bounded_commands(dir),
    do: dir |> Path.join("bounded") |> File.read!() |> String.split("\n", trim: true)

  defp step(%{"steps" => steps}, name), do: Enum.find(steps, &(&1["name"] == name))

  defp night(run?), do: "run=#{run?}\nfull=true\nref=#{String.duplicate("a", 40)}\n"

  defp cluster_jobs, do: YamlElixir.read_from_file!(@cluster)["jobs"]

  defp shard_tags(plan, variable) do
    [json] = Regex.run(~r/^\s*#{variable}='(\[.*?\])'/ms, plan, capture: :all_but_first)
    json |> JSON.decode!() |> Enum.map(& &1["only"]) |> Enum.uniq()
  end

  defp filter_step, do: Enum.find(jobs()["changes"]["steps"], &(&1["id"] == "filter"))

  defp cache_paths(%{"steps" => steps}) do
    for %{"with" => %{"path" => paths}} = step <- steps,
        action(step) == "actions/cache",
        paths =~ "_build/",
        do: String.split(paths, "\n", trim: true)
  end

  defp steps_run(%{"steps" => steps}), do: Enum.map_join(steps, "\n", &Map.get(&1, "run", ""))

  defp job_names do
    for file <- Path.wildcard(".github/workflows/*.{yml,yaml}"),
        {_id, job} <- YamlElixir.read_from_file!(file)["jobs"],
        do: job["name"]
  end

  # The patterns in `read_by_tests`, `architecture` and `cluster`, each a plain path or one brace
  # pattern of two or more: picomatch expands no brace without a comma, and with
  # `predicate-quantifier: every` a file must match each pattern of a filter, so a filter holds one.
  defp listed_globs(names), do: names |> filter_paths() |> Enum.map(&glob/1)

  defp filter_paths(names) do
    %{"with" => %{"filters" => filters}} = filter_step()
    filters = YamlElixir.read_from_string!(filters)

    for name <- names,
        pattern <- Map.fetch!(filters, name),
        path <- expand(pattern),
        do: path
  end

  defp expand(pattern) do
    case Regex.run(~r/^(.*)\{([^}]+,[^}]+)\}(.*)$/, pattern) do
      [_, before, names, rest] -> for name <- String.split(names, ","), do: before <> name <> rest
      nil -> [pattern]
    end
  end

  # `**` is any path below, `*` any name; a path the code names may be a directory the glob covers.
  defp glob(pattern) do
    body =
      pattern
      |> Regex.escape()
      |> String.replace("/\\*\\*", "(/.*)?")
      |> String.replace("\\*", "[^/]*")

    Regex.compile!("^" <> body <> "$")
  end

  # Every docs/ path a string literal in the code starts with, the developer tools' (D-159)
  # included and the applications under test/apps aside. A path built at run time,
  # Path.join("docs", ...), is not seen: write it whole.
  defp sources do
    ["mix.exs", "tools/ehos_dev/mix.exs"]
    |> Enum.concat(Path.wildcard("{lib,test,config,priv}/**/*.{ex,exs,heex}"))
    |> Enum.concat(Path.wildcard("tools/ehos_dev/{lib,test}/**/*.{ex,exs}"))
    |> Enum.reject(&String.starts_with?(&1, "test/apps/"))
  end

  defp read_pages(files) do
    files
    |> Enum.flat_map(&Regex.scan(~r/"(docs\/[^"\s]+)/, File.read!(&1), capture: :all_but_first))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end
end
