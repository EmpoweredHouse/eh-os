defmodule Ehos.Cluster.EhosDeploymentTest do
  # The API server holds an EhosDeployment's hosts to what ehos.yaml/v5 holds them to, so the
  # operator is never given one the governance plane would have refused (D-135). The rule's CEL is
  # compiled by the API server alone: test/cluster/deployment_definition_test.exs applies it.
  use ExUnit.Case, async: true

  alias Ehos.Applications.EhosYaml
  alias Ehos.Cluster.V1Alpha1.EhosDeployment

  @moduletag evidence: "D-135"

  defp egress do
    EhosDeployment.manifest().schema.openAPIV3Schema.properties.spec.properties.egress
  end

  test "a host is held to ehos.yaml/v5's pattern, length and number of hosts" do
    {:ok, schema} = EhosYaml.schema("ehos.yaml/v5")
    host = get_in(schema, ~w($defs egress properties host))

    assert egress().items.properties.host.pattern == host["pattern"]
    assert egress().items.properties.host.maxLength == host["maxLength"]
    assert egress().maxItems == get_in(schema, ~w(properties needs properties egress maxItems))
    assert egress().items.required == ["host", "port"]
    assert egress()."x-kubernetes-list-map-keys" == ["host", "port"]
  end

  # #2181: a server-side apply drops a list of type set once it is empty, and the API server then
  # refuses a deployment that lacks a required field. Each required list a new version can empty
  # is atomic.
  test "signIn's applications and an event's fields are atomic, and signIn names each application once" do
    spec = EhosDeployment.manifest().schema.openAPIV3Schema.properties.spec.properties
    sign_in = spec.signIn
    publication = spec.publishes.items

    assert "applications" in sign_in.required
    assert sign_in.properties.applications."x-kubernetes-list-type" == :atomic

    assert [%{rule: "self.all(a, self.exists_one(b, b == a))"}] =
             sign_in.properties.applications."x-kubernetes-validations"

    # Without it, the API server prices the rule past its budget and refuses the definition.
    assert sign_in.properties.applications.items.maxLength == 63

    assert "fields" in publication.required
    assert publication.properties.fields."x-kubernetes-list-type" == :atomic
  end

  test "a host under a name only a network inside answers is refused, as ehos.yaml/v5 refuses it" do
    [%{rule: rule}] = egress().items."x-kubernetes-validations"
    [_all, names] = Regex.run(~r/\\\\\.\((.+)\)\$/, rule)

    assert String.split(names, "|") == EhosYaml.V5.inside()
  end

  @tag evidence: "D-143"
  test "a deployment's compute is held to ehos.yaml/v7's patterns and lengths" do
    compute = EhosDeployment.manifest().schema.openAPIV3Schema.properties.spec.properties.compute
    {:ok, schema} = EhosYaml.schema("ehos.yaml/v7")
    asked = get_in(schema, ~w(properties needs properties compute))

    for key <- ~w(cpu memory) do
      field = Map.fetch!(compute.properties, String.to_existing_atom(key))
      assert field.pattern == asked["properties"][key]["pattern"], key
      assert field.maxLength == asked["properties"][key]["maxLength"], key
    end

    assert compute.minProperties == asked["minProperties"]
  end
end
