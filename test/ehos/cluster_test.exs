defmodule Ehos.ClusterTest do
  use ExUnit.Case, async: true

  alias Ehos.Cluster

  @moduletag evidence: "D-28"

  doctest Cluster

  test "defines the five EHOS kinds, namespaced, in the ehos.empowered.house group" do
    crds = Cluster.crds()

    assert Enum.map(crds, & &1.names.kind) ==
             ~w(EhosEnvironment EhosApplication EhosDeployment EhosSession EhosResource)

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
      [_, _, deployment | _rest] = Cluster.manifests()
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

  describe "an application's name" do
    setup do
      [_, _, deployment | _rest] = Cluster.manifests()
      [version] = deployment.spec.versions
      spec = version.schema.openAPIV3Schema.properties.spec

      %{
        patterns: [
          spec.properties.application.pattern,
          spec.properties.signIn.properties.applications.items.pattern
        ]
      }
    end

    # #152: the definition carries the rule as a schema's string, which the API server reads; the
    # governance plane and the operator check it with application_name?/1.
    test "is the same rule in EhosDeployment's definition as in application_name?/1", %{
      patterns: patterns
    } do
      assert patterns == [Cluster.application_name(), Cluster.application_name()]
      assert Cluster.application_name() == "^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$"
      definition = Regex.compile!(Cluster.application_name())

      for name <-
            ["a", "ledger", "ledger-2", "a" <> String.duplicate("b", 62)] ++
              ["", "2ledger", "-ledger", "ledger-", "Ledger", "le_dger", "ledger\0", "ledger\n"] ++
              ["a" <> String.duplicate("b", 63)] do
        # PCRE's `$` matches before a final newline, which RE2's does not: that one name is
        # refused by both, but only application_name?/1 says so here.
        unless name == "ledger\n",
          do: assert(Cluster.application_name?(name) == (name =~ definition), inspect(name))
      end

      refute Cluster.application_name?("ledger\n")
      refute Cluster.application_name?(nil)
    end

    test "has its shape at any length, and is a name only up to the longest application name" do
      max = Cluster.max_application_name()

      # Each head and tail kept, whatever the length: a badly formed end stays badly formed.
      for head <- ["a", "2", "-", "A"],
          tail <- ["", "b", "-", "_", "\0"],
          length <- [2, 3, max - 1, max, max + 1, max + 2] do
        name = head <> String.duplicate("b", length - 1 - byte_size(tail)) <> tail
        assert String.length(name) == length

        assert Cluster.application_name?(name) ==
                 (Cluster.application_name_shape?(name) and String.length(name) <= max),
               inspect(name)
      end
    end
  end
end
