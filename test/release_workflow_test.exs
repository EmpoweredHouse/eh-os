defmodule Ehos.ReleaseWorkflowTest do
  # D-91, D-92: what the release job may do, where, and with which Helm. A change that gives a job
  # compiling EHOS a token that can write, or one publishing job both tokens, fails here first.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-92"
  @moduletag :tmp_dir

  @workflow ".github/workflows/release.yml"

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

  # The cluster check runs test code and its dependencies in the same run, after Prepare uploaded
  # release.json, and code in a run can replace an artifact: the publishing jobs take the file only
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
  end

  # D-268: the value is proved. The cluster tests run on the k3s of deploy/k3d/ehos.yaml; an older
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

    for {oldest, cluster} <- [
          {"v1.38.0-k3s1", "v1.37.1-k3s1"},
          {"1.37", "v1.37.1-k3s1"},
          {"v1.37.1+k3s1", "v1.37.1-k3s1"},
          {"v1.37.1-k3s1", "latest"}
        ] do
      assert {"", 1} = oldest_kubernetes(workflow, dir, oldest, cluster)
    end
  end

  @tag evidence: "D-268"
  test "today the oldest Kubernetes is the Cluster job's, which Ehos.Version names", %{
    workflow: workflow,
    tmp_dir: dir
  } do
    [cluster] =
      Regex.run(~r/^image: rancher\/k3s:(\S+)$/m, File.read!("deploy/k3d/ehos.yaml"),
        capture: :all_but_first
      )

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
    assert job["needs"] == "package"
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

    # The runner's GNU sha256sum, as shasum gives it where only BSD's is installed.
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "sha256sum"), ~s(#!/bin/sh\nexec shasum -a 256 "$@"\n))
    File.chmod!(Path.join(bin, "sha256sum"), 0o755)
    env = Map.put(env, "PATH", "#{bin}:#{System.get_env("PATH")}")

    run = step(workflow, "publish", "release.json names what Package made")["run"]
    System.cmd("bash", ["-e", "-c", run], env: env, stderr_to_stdout: true)
  end

  # Package's step that chooses how the oldest Kubernetes is proved, run where deploy/k3d/ehos.yaml
  # pins `cluster`: what it writes to its outputs, or its output when it fails, and its status.
  defp oldest_kubernetes(workflow, dir, oldest, cluster) do
    File.mkdir_p!(Path.join(dir, "deploy/k3d"))

    File.write!(
      Path.join(dir, "deploy/k3d/ehos.yaml"),
      "servers: 1\nimage: rancher/k3s:#{cluster}\n"
    )

    output = Path.join(dir, "output")
    File.write!(output, "")

    %{"run" => run} =
      Enum.find(workflow["jobs"]["package"]["steps"], &(&1["id"] == "kubernetes")) ||
        flunk("package has no step kubernetes")

    env = %{"OLDEST_K3S" => oldest, "GITHUB_OUTPUT" => output}

    case System.cmd("bash", ["-e", "-c", run], cd: dir, env: env, stderr_to_stdout: true) do
      {_, 0} -> {File.read!(output), 0}
      {_, status} -> {File.read!(output), status}
    end
  end

  defp step(workflow, job, name) do
    Enum.find(workflow["jobs"][job]["steps"], &(&1["name"] == name)) ||
      flunk("#{job} has no step #{name}")
  end

  defp action(%{"uses" => uses}), do: uses |> String.split("@") |> hd() |> String.trim()
  defp action(_step), do: nil
end
