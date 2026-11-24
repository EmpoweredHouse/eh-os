defmodule Ehos.ReleaseWorkflowTest do
  # D-91, D-92: what the release job may do, where, and with which Helm. A change that gives a job
  # compiling EHOS a token that can write, or one publishing job both tokens, fails here first.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-92"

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

  # D-197: asking for a token takes `actions: write`, so the job that asks compiles nothing: it
  # fetches the dependencies, which Prepare compiles with read access only.
  test "the job that asks for a token fetches the dependencies and compiles nothing", %{
    workflow: workflow
  } do
    assert permissions(workflow, "dependencies") == %{"actions" => "write", "contents" => "read"}

    steps = workflow["jobs"]["dependencies"]["steps"]
    # The whole of every script, so no command beside these can run, however it is quoted.
    assert steps |> Enum.map(& &1["run"]) |> Enum.reject(&is_nil/1) |> Enum.map(&String.trim/1) ==
             [
               "rm -rf .ci-token",
               "mix deps.get --only prod",
               ~s(tar -czf "$RUNNER_TEMP/deps.tar.gz" deps)
             ]

    assert steps |> Enum.map(&action/1) |> Enum.reject(&is_nil/1) ==
             ~w(actions/checkout erlef/setup-beam actions/checkout
                ./.ci-token/.github/actions/ci-token actions/upload-artifact)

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
      assert workflow["jobs"][job]["if"] == "github.event_name == 'push'"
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

  defp step(workflow, job, name) do
    Enum.find(workflow["jobs"][job]["steps"], &(&1["name"] == name)) ||
      flunk("#{job} has no step #{name}")
  end

  defp action(%{"uses" => uses}), do: uses |> String.split("@") |> hd() |> String.trim()
  defp action(_step), do: nil
end
