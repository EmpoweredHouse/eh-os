defmodule Ehos.Cluster.QuotaTest do
  # D-98: an ephemeral environment's quota and limits, held to the installation's ceiling, as the
  # governance plane holds a template and the operator an EhosEnvironment's spec.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Quota

  @moduletag evidence: "D-98"

  @ceiling %{
    "requests.cpu" => "2",
    "requests.memory" => "4Gi",
    "limits.memory" => "8Gi",
    "pods" => "20"
  }

  describe "a quota" do
    test "within the ceiling, in any unit Kubernetes writes, is taken" do
      assert :ok =
               Quota.check(
                 %{"requests.cpu" => "2000m", "requests.memory" => "4096Mi", "pods" => 20},
                 @ceiling
               )
    end

    test "above the ceiling, by the smallest step, is refused, naming the key and the ceiling" do
      assert {:error, "requests.memory is more than the ceiling's 4Gi"} =
               Quota.check(%{"requests.memory" => "4294967297"}, @ceiling)

      assert {:error, "requests.cpu is more than the ceiling's 2"} =
               Quota.check(%{"requests.cpu" => "2001m"}, @ceiling)
    end

    test "naming a key the ceiling does not is refused, as nothing would bound it" do
      assert {:error, "requests.storage is not a key the ceiling names"} =
               Quota.check(%{"requests.storage" => "1Gi"}, @ceiling)
    end

    test "that is not an object of quantities is refused" do
      assert {:error, "pods is not a quantity"} = Quota.check(%{"pods" => "many"}, @ceiling)
      assert {:error, "pods is not a quantity"} = Quota.check(%{"pods" => "-1"}, @ceiling)
      assert {:error, "pods is not a quantity"} = Quota.check(%{"pods" => 1.5}, @ceiling)
      assert {:error, "is not an object of quantities"} = Quota.check(["pods"], @ceiling)

      many = Map.new(1..17, &{"k#{&1}", "1"})
      assert {:error, "names more than 16 keys"} = Quota.check(many, @ceiling)
    end

    test "is written with each value a string" do
      assert Quota.normalized(%{"pods" => 6, "requests.cpu" => "500m"}) ==
               %{"pods" => "6", "requests.cpu" => "500m"}

      assert Quota.normalized(nil) == nil
    end
  end

  describe "limits" do
    @limits [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi"},
        "default" => %{"memory" => "512Mi"},
        "max" => %{"memory" => "1Gi"}
      }
    ]

    test "in the chart's shape, within the quota, are taken" do
      assert :ok = Quota.check_limits(@limits, %{"limits.memory" => "2Gi"})
      assert :ok = Quota.check_limits([], %{})
    end

    test "with a container's max.memory above the quota's limits.memory are refused" do
      assert {:error, "a container's max.memory is more than the quota's limits.memory, 512Mi"} =
               Quota.check_limits(@limits, %{"limits.memory" => "512Mi"})
    end

    test "of another shape are refused" do
      for {limits, message} <- [
            {[%{"type" => "Pod"}], "holds items of type Container only"},
            {[%{"type" => "Container", "maxLimitRequestRatio" => %{"cpu" => "2"}}],
             "a container's maxLimitRequestRatio is not one of defaultRequest, default, max, min"},
            {[%{"type" => "Container", "max" => "1Gi"}], "a container's max is not an object"},
            {[%{"type" => "Container", "max" => %{"ephemeral-storage" => "1Gi"}}],
             "a container's max.ephemeral-storage is not cpu or memory"},
            {[%{"type" => "Container", "max" => %{"memory" => "lots"}}],
             "a container's max.memory is not a quantity"},
            {%{"type" => "Container"}, "is not a list"},
            {List.duplicate(%{"type" => "Container"}, 17), "has more than 16 items"}
          ] do
        assert {:error, ^message} = Quota.check_limits(limits, %{})
      end
    end
  end
end
