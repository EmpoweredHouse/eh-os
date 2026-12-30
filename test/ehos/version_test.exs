defmodule Ehos.VersionTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest
  alias Ehos.Assistants.Document, as: AssistantDocument
  alias Ehos.Landscape.Document, as: GraphDocument

  @moduletag evidence: "D-91"

  doctest Ehos.Version

  test "accepts every ehos.yaml, manifest, bundle, graph, assistant and export version, oldest first" do
    assert Ehos.Version.accepts() == [
             "ehos.yaml/v1",
             "ehos.yaml/v2",
             "ehos.yaml/v3",
             "ehos.yaml/v4",
             "ehos.yaml/v5",
             "ehos.yaml/v6",
             "ehos.yaml/v7",
             "ehos.yaml/v8",
             "ehos.yaml/v9",
             "ehos.manifest/v1",
             "ehos.manifest/v2",
             "ehos.manifest/v3",
             "ehos.manifest/v4",
             "ehos.manifest/v5",
             "ehos.manifest/v6",
             "ehos.manifest/v7",
             "ehos.manifest/v8",
             "ehos.manifest/v9",
             "ehos.manifest/v10",
             "ehos.manifest/v11",
             "ehos.bundle/v1",
             "ehos.bundle/v2",
             "ehos.bundle/v3",
             "ehos.bundle/v4",
             "ehos_contract.graph/v1",
             "eh_os_contract.graph/v1",
             "ehos.assistant/v1",
             "ehos.ei_export/v1"
           ]

    # A version a check starts to take is listed with it, without anyone remembering to.
    assert Enum.all?(EhosYaml.versions(), &(&1 in Ehos.Version.accepts()))
    assert Enum.all?(Manifest.versions(), &(&1 in Ehos.Version.accepts()))
    assert Enum.all?(Ehos.Bundle.versions(), &(&1 in Ehos.Version.accepts()))
    assert Enum.all?(GraphDocument.versions(), &(&1 in Ehos.Version.accepts()))
    assert Enum.all?(AssistantDocument.versions(), &(&1 in Ehos.Version.accepts()))
  end

  test "every interface is named and versioned as <name>/v<N>" do
    for interface <- Ehos.Version.produces() ++ Ehos.Version.accepts() do
      assert interface =~ ~r/\A[a-z_]+(\.[a-z_]+)*\/v[1-9][0-9]*\z/
    end
  end

  test "the chart is released with EHOS's version" do
    chart = YamlElixir.read_from_file!("deploy/charts/ehos/Chart.yaml")

    assert chart["version"] == Ehos.Version.version()
    assert chart["appVersion"] == Ehos.Version.version()
  end

  test "what it requires is an Elixir version requirement per component" do
    for {component, requirement} <- Ehos.Version.requires() do
      assert component =~ ~r/\A[a-z_]+\z/
      assert {:ok, _} = Version.parse_requirement(requirement)
    end
  end

  test "the version is a release's, with no pre-release or build part" do
    assert {:ok, %Version{pre: [], build: nil}} = Version.parse(Ehos.Version.version())
  end

  test "the commit is the one the build was given" do
    mock_commit("abc123")

    assert Ehos.Version.commit() == "abc123"
    assert Ehos.Version.describe()["commit"] == "abc123"
  end

  test "describe names the component and takes the commit it is given" do
    assert %{
             "component" => "ehos",
             "version" => version,
             "commit" => "abc123",
             "produces" => produces,
             "accepts" => accepts,
             "requires" => %{"ehosctl" => ">= 0.3.0"}
           } = Ehos.Version.describe(commit: "abc123")

    assert version == Ehos.Version.version()
    assert produces == Ehos.Version.produces()
    assert accepts == Ehos.Version.accepts()
  end

  test "a release carries its schema and, when given, the image" do
    image = "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("a", 64)

    assert %{"schema" => "ehos.release/v1", "image" => ^image, "commit" => "abc"} =
             Ehos.Version.release(commit: "abc", image: image)

    refute Map.has_key?(Ehos.Version.release(commit: "abc"), "image")
  end

  @tag evidence: "D-92"
  test "a release names its chart, its modules and whether it migrates, each when given" do
    chart = "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:" <> String.duplicate("b", 64)
    modules = %{"asset" => "ehos-modules.tar.gz", "sha256" => String.duplicate("c", 64)}

    assert %{"chart" => ^chart, "modules" => ^modules, "migrates" => false} =
             Ehos.Version.release(commit: "abc", chart: chart, modules: modules, migrates: false)

    release = Ehos.Version.release(commit: "abc")

    for field <- ["chart", "modules", "migrates"], do: refute(Map.has_key?(release, field))
  end

  # D-268: `ehosctl local` refuses to upgrade a cluster older than this, and k3d cannot move a
  # cluster to another k3s. 1.37 for the fault D-148 found on 1.36.
  @tag evidence: "D-268"
  test "a release always names the oldest Kubernetes a local cluster may run, as major.minor" do
    assert Ehos.Version.oldest_kubernetes() == "1.37"
    assert Ehos.Version.release(commit: "abc")["oldest_kubernetes"] == "1.37"
    refute Map.has_key?(Ehos.Version.describe(commit: "abc"), "oldest_kubernetes")
  end

  defp mock_commit(commit),
    do: Hammox.stub(Ehos.Version.SettingsMock, :commit, fn -> commit end)
end
