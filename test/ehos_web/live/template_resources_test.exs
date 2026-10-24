defmodule EhosWeb.TemplateResourcesTest do
  # #986: a template's limits as the console's fields, and back.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Quota
  alias EhosWeb.TemplateResources

  test "every kind the limits take has a field, in the order the API server holds them" do
    assert Enum.map(TemplateResources.kinds(), &elem(&1, 0)) ==
             ~w(min defaultRequest default max)

    assert Enum.sort(Enum.map(TemplateResources.kinds(), &elem(&1, 0))) ==
             Enum.sort(Quota.kinds())
  end

  test "limits read as fields are given back as they were" do
    limits = [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
        "max" => %{"memory" => "2Gi"}
      }
    ]

    assert limits |> TemplateResources.fields() |> TemplateResources.given() == limits
    assert TemplateResources.given(TemplateResources.fields(nil)) == nil
  end

  test "the installation's limits show what the fields have of them, whatever else they name" do
    installation = [
      %{
        "type" => "Container",
        "max" => %{"memory" => "1Gi", "nvidia.com/gpu" => "1"},
        "maxLimitRequestRatio" => %{"cpu" => "2"}
      }
    ]

    assert TemplateResources.installation_fields(installation) == %{"memory" => %{"max" => "1Gi"}}
  end

  test "limits the fields cannot hold whole have none, so a save from them drops nothing" do
    item = %{"type" => "Container", "max" => %{"memory" => "1Gi"}}

    assert TemplateResources.fields([item, item]) == :items

    assert TemplateResources.fields([Map.put(item, "maxLimitRequestRatio", %{"cpu" => "2"})]) ==
             :items

    assert TemplateResources.fields([Map.put(item, "max", %{"nvidia.com/gpu" => "1"})]) ==
             :items
  end
end
