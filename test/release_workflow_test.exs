defmodule Ehos.ReleaseWorkflowTest do
  # D-91, D-92: what the release job may do, where, and with which Helm. A change that gives a job
  # compiling EHOS a token that can write, or one publishing job both tokens, fails here first.
  use ExUnit.Case, async: true

  alias EhosPlatform.K3d.Definition

  @moduletag evidence: "D-92"
  @moduletag :tmp_dir

  @workflow ".github/workflows/release.yml"
  @cluster ".github/workflows/cluster.yml"

  setup_all do
    %{workflow: YamlElixir.read_from_file!(@workflow)}
  end

  test "the jobs that check out and compile hold read access only", %{workflow: workflow} do
    # D-183: Package reads CI's runs on main, for the full cluster run of the commit.
    assert permissions(workflow, "package") == %{
             "actions" => "read",
             "contents" => "read",
             "packages" => "read"
           }

    assert permissions(workflow, "prepare") == %{"contents" => "read"}
  end

  # Package makes what is published, so no code of EHOS or its dependencies runs in it: the k3s it
  # needs is read in a job of its own, which holds read access alone and gives Package one value.
  test "Package compiles nothing, and the job that reads the k3s holds read access alone", %{
    workflow: workflow
  } do
    steps = workflow["jobs"]["package"]["steps"]

    for step <- steps do
      refute String.starts_with?(action(step) || "", "erlef/"), inspect(step)
      refute Map.has_key?(step, "shell"), inspect(step)
      run = step["run"] || ""
      refute run =~ ~r/\b(mix|elixir|erl|iex)\b/, run
      # The value comes as an environment variable, never as text of a script.
      refute run =~ "needs.cluster-k3s", run
    end

    k3s = workflow["jobs"]["cluster-k3s"]
    assert permissions(workflow, "cluster-k3s") == %{"contents" => "read"}

    [checkout | _] = k3s["steps"]
    assert action(checkout) == "actions/checkout"
    assert checkout["with"]["persist-credentials"] == false
  end

  # Cluster k3s compiles the dependencies of the commit only once it is on main, and Package takes
  # its k3s only when it was read from the commit Package packages: started by hand on `main`, the
  # branch can move between the two checkouts.
  test "the k3s is read from main, and from the commit Package packages", %{workflow: workflow} do
    k3s = workflow["jobs"]["cluster-k3s"]
    names = Enum.map(k3s["steps"], & &1["name"])
    on_main = Enum.find_index(k3s["steps"], &(&1["id"] == "commit"))
    read = Enum.find_index(k3s["steps"], &(&1["id"] == "k3s"))

    assert on_main < read, inspect(names)
    assert Enum.at(k3s["steps"], on_main)["run"] =~ "git merge-base --is-ancestor"
    assert k3s["outputs"]["commit"] == "${{ steps.commit.outputs.commit }}"

    commit = step(workflow, "package", "The commit is on main, and the tag names it")
    assert commit["env"]["READ_FROM"] == "${{ needs.cluster-k3s.outputs.commit }}"
    assert commit["run"] =~ ~S{"$READ_FROM" != "$commit"}
  end

  # The job that fetches the dependencies, whose `mix.exs` files it evaluates, compiles nothing and
  # holds read access alone; Prepare compiles them.
  test "the job that fetches the dependencies compiles nothing and holds read access alone", %{
    workflow: workflow
  } do
    assert permissions(workflow, "dependencies") == %{"contents" => "read"}

    steps = workflow["jobs"]["dependencies"]["steps"]
    # The whole of every script, so no command beside these can run, however it is quoted.
    assert steps |> Enum.map(& &1["run"]) |> Enum.reject(&is_nil/1) |> Enum.map(&String.trim/1) ==
             [
               "mix deps.get --only prod",
               ~s(tar -czf "$RUNNER_TEMP/deps.tar.gz" deps)
             ]

    assert steps |> Enum.map(&action/1) |> Enum.reject(&is_nil/1) ==
             ~w(actions/checkout erlef/setup-beam actions/upload-artifact)

    assert "dependencies" in workflow["jobs"]["prepare"]["needs"]
  end

  test "each publishing job holds one permission to write, and only on a tag", %{
    workflow: workflow
  } do
    assert permissions(workflow, "publish-chart") == %{
             "contents" => "read",
             "packages" => "write"
           }

    assert permissions(workflow, "publish") == %{"contents" => "write"}

    for job <- ["publish-chart", "publish"] do
      assert workflow["jobs"][job]["if"] =~
               ~r/\A!cancelled\(\) && github.event_name == 'push' && /

      assert workflow["jobs"][job]["environment"] == "release"
    end
  end

  test "the publishing jobs check nothing out, so no code of the repository runs there", %{
    workflow: workflow
  } do
    for job <- ["publish-chart", "publish"], step <- workflow["jobs"][job]["steps"] do
      refute String.starts_with?(step["uses"] || "", "actions/checkout@"), "#{job} checks out"
    end
  end

  test "Helm is the version .tool-versions pins", %{workflow: workflow} do
    [pinned] =
      for line <- File.read!(".tool-versions") |> String.split("\n"),
          ["helm", version] <- [String.split(line)],
          do: version

    assert workflow["env"]["HELM_VERSION"] == pinned
    assert workflow["env"]["HELM_SHA256"] =~ ~r/\A[0-9a-f]{64}\z/
  end

  defp permissions(workflow, job), do: workflow["jobs"][job]["permissions"]

  # Each publishing job installs Helm, and checks what it publishes, the same way: copied, since a
  # local action would need the checkout these jobs do without.
  test "the jobs that install Helm, or check release.json, do it in the same words", %{
    workflow: workflow
  } do
    for {name, jobs} <- [
          {"Install Helm", ["package", "publish-chart"]},
          {"release.json names what Package made", ["publish-chart", "publish"]}
        ] do
      runs = for job <- jobs, do: step(workflow, job, name)["run"]
      assert [run, run] = runs
    end
  end

  # D-268: release.json names the oldest Kubernetes a local cluster may run, and both publishing
  # jobs hold the file to the fields Ehos.Version writes, so a field is added in both or the
  # release stops.
  @tag evidence: "D-268"
  test "both lists of release.json's fields are the fields Ehos.Version writes", %{
    workflow: workflow
  } do
    fields = full_release() |> Map.keys() |> Enum.sort() |> JSON.encode!()

    for job <- ["publish-chart", "publish"] do
      run = step(workflow, job, "release.json names what Package made")["run"]
      assert Regex.run(~r/"\$keys" != '(\[[^']*\])'/, run, capture: :all_but_first) == [fields]

      assert workflow["jobs"][job]["env"]["OLDEST_KUBERNETES"] ==
               "${{ needs.package.outputs.oldest-kubernetes }}"
    end
  end

  @tag evidence: "D-268"
  test "a release stops when release.json lacks the oldest Kubernetes, or names another", %{
    workflow: workflow,
    tmp_dir: dir
  } do
    release = full_release()
    assert {_, 0} = check_release_json(workflow, dir, release)

    assert {output, 1} =
             check_release_json(workflow, dir, Map.delete(release, "oldest_kubernetes"))

    assert output =~ "release.json has the fields"

    assert {output, 1} =
             check_release_json(workflow, dir, Map.put(release, "oldest_kubernetes", "1.36"))

    assert output =~ ~s(release.json names the oldest Kubernetes "1.36", the release proved 1.37)
  end

  # The cluster check runs test code and its dependencies in the same run, after Prepare, and code
  # in a run can replace an artifact: the publishing jobs take the file only
  # with the SHA-256 Prepare gave as its output, which no artifact reaches.
  @tag evidence: "D-268"
  test "a release stops when release.json is not the file Prepare wrote", %{
    workflow: workflow,
    tmp_dir: dir
  } do
    assert workflow["jobs"]["prepare"]["outputs"]["release-sha256"] ==
             "${{ steps.release.outputs.sha256 }}"

    for job <- ["publish-chart", "publish"] do
      assert workflow["jobs"][job]["env"]["RELEASE_SHA256"] ==
               "${{ needs.prepare.outputs.release-sha256 }}"
    end

    release = full_release()

    assert {output, 1} =
             check_release_json(workflow, dir, release, %{
               "RELEASE_SHA256" => String.duplicate("0", 64)
             })

    assert output =~ "release.json: FAILED"

    assert {_, 1} = check_release_json(workflow, dir, release, %{"RELEASE_SHA256" => ""})
  end

  # D-268: the value is proved. The cluster tests run on the k3s ehos_platform pins; an older
  # oldest Kubernetes gets a cluster of its own, and a newer one was never run.
  @tag evidence: "D-268"
  test "the oldest Kubernetes is proved on a cluster of its own only when older than the Cluster job's",
       %{workflow: workflow, tmp_dir: dir} do
    assert oldest_kubernetes(workflow, dir, "v1.37.1-k3s1", "v1.37.1-k3s1") ==
             {"oldest-kubernetes=1.37\nolder-kubernetes=false\noldest-k3s=v1.37.1-k3s1\n", 0}

    assert oldest_kubernetes(workflow, dir, "v1.37.0-k3s1", "v1.37.1-k3s1") ==
             {"oldest-kubernetes=1.37\nolder-kubernetes=false\noldest-k3s=v1.37.0-k3s1\n", 0}

    assert oldest_kubernetes(workflow, dir, "v1.36.4-k3s1", "v1.37.1-k3s1") ==
             {"oldest-kubernetes=1.36\nolder-kubernetes=true\noldest-k3s=v1.36.4-k3s1\n", 0}

    assert oldest_kubernetes(workflow, dir, "v1.9.0-k3s1", "v1.37.1-k3s1") ==
             {"oldest-kubernetes=1.9\nolder-kubernetes=true\noldest-k3s=v1.9.0-k3s1\n", 0}

    for {oldest, cluster, error} <- [
          {"v1.38.0-k3s1", "v1.37.1-k3s1", "is newer than the k3s the cluster tests run on"},
          {"1.37", "v1.37.1-k3s1", "OLDEST_K3S is not a k3s as rancher/k3s tags it"},
          {"v1.37.1+k3s1", "v1.37.1-k3s1", "OLDEST_K3S is not a k3s as rancher/k3s tags it"},
          {"v1.37.1-k3s1", "latest", "ehos_platform names no k3s the cluster tests run on"},
          {"v1.37.1-k3s1", "", "ehos_platform names no k3s the cluster tests run on"}
        ] do
      assert {"", 1, printed} = oldest_kubernetes(workflow, dir, oldest, cluster, :printed)
      assert printed =~ "::error::"
      assert printed =~ error
    end
  end

  @tag evidence: "D-268"
  test "today the oldest Kubernetes is the Cluster job's, which Ehos.Version names", %{
    workflow: workflow,
    tmp_dir: dir
  } do
    cluster = Definition.k3s()
    oldest = workflow["env"]["OLDEST_K3S"]

    assert {output, 0} = oldest_kubernetes(workflow, dir, oldest, cluster)
    assert output =~ "oldest-kubernetes=#{Ehos.Version.oldest_kubernetes()}\n"
    assert output =~ "older-kubernetes=false\n"
  end

  @tag evidence: "D-268"
  test "an older Kubernetes runs the cluster check before anything is published", %{
    workflow: workflow
  } do
    job = workflow["jobs"]["oldest-kubernetes"]

    assert job["uses"] == "./.github/workflows/cluster.yml"
    assert job["needs"] == ["package", "prepare"]
    assert job["if"] == "needs.package.outputs.older-kubernetes == 'true'"
    assert job["permissions"] == %{"contents" => "read", "packages" => "read"}

    assert job["with"] == %{
             "ref" => "${{ needs.package.outputs.commit }}",
             "release" => true,
             "k3s" => "${{ needs.package.outputs.oldest-k3s }}"
           }

    assert "oldest-kubernetes" in workflow["jobs"]["publish-chart"]["needs"]

    assert workflow["jobs"]["publish-chart"]["if"] =~
             "needs.oldest-kubernetes.result == 'success'"

    assert workflow["jobs"]["publish-chart"]["if"] =~
             "needs.oldest-kubernetes.result == 'skipped' && needs.package.outputs.older-kubernetes == 'false'"

    assert workflow["jobs"]["publish"]["if"] =~ "needs.publish-chart.result == 'success'"
  end

  # The shard runs only when the oldest Kubernetes is older than the Cluster job's, maybe long after
  # this commit: what it names must still be there, and run under the tags it gives.
  @tag evidence: "D-268"
  test "the shard of the oldest Kubernetes runs test files that exist, under the tags it gives",
       %{
         tmp_dir: dir
       } do
    [shard] = cluster_shards(dir, %{"K3S" => "v1.36.4-k3s1"})
    assert cluster_shards(dir, %{}) |> Enum.map(& &1["name"]) == ["core 1 of 2", "core 2 of 2"]

    files = String.split(shard["files"])
    assert files != []

    for file <- files do
      tier = cluster_tier(file)
      assert to_string(tier) in [shard["only"], shard["also"]], "#{file} has the tier #{tier}"
    end
  end

  # D-268: a job of its own reads the k3s from ehos_platform's code at the commit mix.lock holds,
  # for Package's step that compares it, and the Cluster job asks `mix ehos.cluster up` for the k3s it is
  # given: no file of eh-os names one.
  @tag evidence: "D-268"
  test "the k3s comes from ehos_platform, and the shard asks for its own with --k3s", %{
    workflow: workflow
  } do
    job = workflow["jobs"]["cluster-k3s"]
    read = Enum.find(job["steps"], &(&1["id"] == "k3s"))["run"]

    assert read =~ ~S{Code.eval_file("mix.lock")}
    assert read =~ ~S{lockfile: "mix.lock"}
    assert read =~ "IO.puts(EhosPlatform.K3d.Definition.k3s())"
    assert job["outputs"]["k3s"] == "${{ steps.k3s.outputs.k3s }}"

    assert workflow["jobs"]["package"]["needs"] == "cluster-k3s"

    assert Enum.find(workflow["jobs"]["package"]["steps"], &(&1["id"] == "kubernetes"))["env"] ==
             %{"CLUSTER_K3S" => "${{ needs.cluster-k3s.outputs.k3s }}"}

    up =
      YamlElixir.read_from_file!(@cluster)["jobs"]["cluster"]["steps"]
      |> Enum.find(&(&1["name"] == "Bring up the cluster from the newest release"))

    assert up["env"]["K3S"] == "${{ inputs.k3s }}"
    assert up["run"] =~ ~S(mix ehos.cluster up --from-release newest ${K3S:+--k3s "$K3S"})
    refute File.exists?("deploy/k3d/ehos.yaml")
  end

  # The tier a test module's `use Ehos.ClusterCase` gives, read as the compiler reads the call: one
  # such `use`, with a literal keyword list, or the test fails rather than guess.
  defp cluster_tier(file) do
    {_ast, uses} =
      file
      |> File.read!()
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:use, _, [{:__aliases__, _, [:Ehos, :ClusterCase]} | args]} = node, uses ->
          {node, [args | uses]}

        node, uses ->
          {node, uses}
      end)

    case uses do
      [[]] ->
        :cluster

      [[opts]] when is_list(opts) ->
        Keyword.get(opts, :tier, :cluster)

      other ->
        flunk(
          "#{file} uses Ehos.ClusterCase in a form this test does not read: #{inspect(other)}"
        )
    end
  end

  # cluster.yml's choice of shards, with `env` over a full run's: the shards it chooses.
  defp cluster_shards(dir, env) do
    steps = YamlElixir.read_from_file!(@cluster)["jobs"]["shards"]["steps"]
    %{"run" => run} = Enum.find(steps, &(&1["id"] == "shards"))
    output = Path.join(dir, "shards")
    File.write!(output, "")

    env =
      Map.merge(
        %{
          "FULL" => "false",
          "K3S" => "",
          "REF" => String.duplicate("a", 40),
          "GITHUB_OUTPUT" => output
        },
        env
      )

    {_, 0} = System.cmd("bash", ["-e", "-c", run], env: env, stderr_to_stdout: true)
    ["shards=" <> json] = output |> File.read!() |> String.split("\n", trim: true)
    JSON.decode!(json)
  end

  defp full_release do
    Ehos.Version.release(
      commit: String.duplicate("a", 40),
      image: "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("0f", 32),
      chart: "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:" <> String.duplicate("1e", 32),
      modules: %{"asset" => "ehos-modules.tar.gz", "sha256" => "set below"},
      migrates: false
    )
  end

  # The publishing jobs' check of release.json against what Package made, run on `release` with
  # the files Package made: its output and exit status.
  defp check_release_json(workflow, dir, release, overrides \\ %{}) do
    version = Ehos.Version.version()

    files = %{
      "installs/ehos-modules.tar.gz" => "modules",
      "installs/chart/ehos-#{version}.tgz" => "chart",
      "installs/notes.md" => "notes"
    }

    for {path, body} <- files do
      File.mkdir_p!(Path.dirname(Path.join(dir, path)))
      File.write!(Path.join(dir, path), body)
    end

    sha256 = &(:sha256 |> :crypto.hash(files[&1]) |> Base.encode16(case: :lower))

    modules = %{
      "asset" => "ehos-modules.tar.gz",
      "sha256" => sha256.("installs/ehos-modules.tar.gz")
    }

    File.mkdir_p!(Path.join(dir, "release"))

    release_json = release |> Map.replace("modules", modules) |> JSON.encode!()
    File.write!(Path.join(dir, "release/release.json"), release_json)

    env = %{
      "RUNNER_TEMP" => dir,
      "COMMIT" => release["commit"] || String.duplicate("a", 40),
      "CHART_VERSION" => version,
      "IMAGE" => release["image"],
      "CHART" => release["chart"],
      "MODULES_SHA256" => modules["sha256"],
      "CHART_SHA256" => sha256.("installs/chart/ehos-#{version}.tgz"),
      "NOTES_SHA256" => sha256.("installs/notes.md"),
      "OLDEST_KUBERNETES" => Ehos.Version.oldest_kubernetes(),
      "RELEASE_SHA256" => :sha256 |> :crypto.hash(release_json) |> Base.encode16(case: :lower)
    }

    env = Map.merge(env, overrides)

    # GNU sha256sum's --check --strict, as shasum gives it on macOS and on the runner alike.
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "sha256sum"), ~s(#!/bin/sh\nexec shasum -a 256 "$@"\n))
    File.chmod!(Path.join(bin, "sha256sum"), 0o755)
    env = Map.put(env, "PATH", "#{bin}:#{System.get_env("PATH")}")

    run = step(workflow, "publish", "release.json names what Package made")["run"]
    System.cmd("bash", ["-e", "-c", run], env: env, stderr_to_stdout: true)
  end

  # Package's step that chooses how the oldest Kubernetes is proved, run where ehos_platform pins
  # `cluster`: what it writes to its outputs and its status, and with `:printed` what it
  # printed too.
  defp oldest_kubernetes(workflow, dir, oldest, cluster) do
    {outputs, status, _printed} = oldest_kubernetes(workflow, dir, oldest, cluster, :printed)
    {outputs, status}
  end

  defp oldest_kubernetes(workflow, dir, oldest, cluster, :printed) do
    output = Path.join(dir, "output")
    File.write!(output, "")

    %{"run" => run} =
      Enum.find(workflow["jobs"]["package"]["steps"], &(&1["id"] == "kubernetes")) ||
        flunk("package has no step kubernetes")

    env = %{"OLDEST_K3S" => oldest, "CLUSTER_K3S" => cluster, "GITHUB_OUTPUT" => output}

    {printed, status} =
      System.cmd("bash", ["-e", "-c", run], cd: dir, env: env, stderr_to_stdout: true)

    {File.read!(output), status, printed}
  end

  defp step(workflow, job, name) do
    Enum.find(workflow["jobs"][job]["steps"], &(&1["name"] == name)) ||
      flunk("#{job} has no step #{name}")
  end

  defp action(%{"uses" => uses}), do: uses |> String.split("@") |> hd() |> String.trim()
  defp action(_step), do: nil
end
