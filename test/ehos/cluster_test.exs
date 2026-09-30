defmodule Ehos.ClusterTest do
  use ExUnit.Case, async: true

  alias Ehos.Cluster

  @moduletag evidence: "D-28"

  doctest Cluster

  test "defines the three EHOS kinds, namespaced, in the ehos.empowered.house group" do
    crds = Cluster.crds()

    assert Enum.map(crds, & &1.names.kind) == ~w(EhosEnvironment EhosApplication EhosDeployment)
    assert Enum.all?(crds, &(&1.group == "ehos.empowered.house"))
    assert Enum.all?(crds, &(&1.scope == :Namespaced))
  end

  test "every manifest has a status subresource, one v1alpha1 version, and is kept by Helm" do
    for manifest <- Cluster.manifests() do
      assert [version] = manifest.spec.versions
      assert version.name == "v1alpha1"
      assert version.storage
      assert version.subresources == %{status: %{}}
      assert manifest.metadata.annotations == %{"helm.sh/resource-policy" => "keep"}
      assert manifest.metadata.labels == %{"app.kubernetes.io/part-of" => "ehos"}
      assert manifest.spec.names.categories == ["ehos"]
    end
  end

  test "conditions have the shape of a standard Kubernetes condition" do
    [manifest | _] = Cluster.manifests()
    [version] = manifest.spec.versions
    status = version.schema.openAPIV3Schema.properties.status
    condition = status.properties.conditions.items

    assert condition.required == ~w(type status reason lastTransitionTime)
    assert condition.properties.status.enum == ~w(True False Unknown)
  end

  describe "EhosDeployment's image" do
    setup do
      [_, _, deployment] = Cluster.manifests()
      [version] = deployment.spec.versions
      pattern = version.schema.openAPIV3Schema.properties.spec.properties.image.pattern

      %{image: Regex.compile!(pattern)}
    end

    test "is accepted when pinned by digest", %{image: image} do
      assert "ghcr.io/empoweredhouse/ehos@sha256:#{String.duplicate("a", 64)}" =~ image
    end

    test "is rejected when referenced by tag, or with a malformed digest", %{image: image} do
      refute "ghcr.io/empoweredhouse/ehos:main" =~ image
      refute "ghcr.io/empoweredhouse/ehos:main@sha256:#{String.duplicate("A", 64)}" =~ image
      refute "ghcr.io/empoweredhouse/ehos@sha256:abc" =~ image
    end
  end
end
