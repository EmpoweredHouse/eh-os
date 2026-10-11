defmodule Ehos.VersionTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest

  @moduletag evidence: "D-91"

  test "accepts exactly the ehos.yaml and manifest versions the checks take" do
    accepts = Ehos.Version.accepts()

    assert Enum.filter(accepts, &String.starts_with?(&1, "ehos.yaml/")) == EhosYaml.versions()
    assert Enum.filter(accepts, &String.starts_with?(&1, "ehos.manifest/")) == Manifest.versions()
    assert accepts == EhosYaml.versions() ++ Manifest.versions()
  end

  test "every interface is named and versioned as <name>/v<N>" do
    for interface <- Ehos.Version.produces() ++ Ehos.Version.accepts() do
      assert interface =~ ~r/\A[a-z_]+(\.[a-z_]+)*\/v[1-9][0-9]*\z/
    end
  end

  test "the version is mix.exs's, and the chart is released with it" do
    chart = YamlElixir.read_from_file!("deploy/charts/ehos/Chart.yaml")

    assert Ehos.Version.version() == Mix.Project.config()[:version]
    assert chart["version"] == Ehos.Version.version()
    assert chart["appVersion"] == Ehos.Version.version()
  end

  test "between releases the version is the next one's -dev, and a release's is plain" do
    assert {:ok, %Version{pre: pre}} = Version.parse(Ehos.Version.version())
    assert pre in [[], ["dev"]]
  end

  test "describe names the component and takes the commit it is given" do
    assert %{
             "component" => "ehos",
             "version" => version,
             "commit" => "abc123",
             "produces" => produces,
             "accepts" => accepts,
             "requires" => %{}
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
end
