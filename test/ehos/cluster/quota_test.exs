defmodule Ehos.Cluster.QuotaTest do
  # D-98: an ephemeral environment's quota and limits, held to the installation's ceiling, as the
  # governance plane holds a template and the operator an EhosEnvironment's spec.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Quota

  doctest Ehos.Cluster.Quota, only: [container_defaults: 1]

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
      assert {:error, "pods is not a quantity"} = Quota.check(%{"pods" => [1]}, @ceiling)
      assert {:error, "is not an object of quantities"} = Quota.check(["pods"], @ceiling)

      many = Map.new(1..17, &{"k#{&1}", "1"})
      assert {:error, "names more than 16 keys"} = Quota.check(many, @ceiling)
    end

    test "is written with each value a string, a number from a values file included" do
      assert Quota.normalized(%{"pods" => 6, "requests.cpu" => 0.5, "limits.memory" => "1Gi"}) ==
               %{"pods" => "6", "requests.cpu" => "0.5", "limits.memory" => "1Gi"}

      assert :ok = Quota.check(%{"requests.cpu" => 1.5}, @ceiling)
      assert Quota.normalized(nil) == nil

      assert Quota.normalized_limits([
               %{"type" => "Container", "defaultRequest" => %{"cpu" => 1}}
             ]) ==
               [%{"type" => "Container", "defaultRequest" => %{"cpu" => "1"}}]
    end

    test "leaving out a key the ceiling bounds gets the ceiling's" do
      assert Quota.filled(%{"pods" => "6"}, @ceiling) == Map.put(@ceiling, "pods", "6")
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
      assert :ok = Quota.check_limits([], %{"pods" => "6"})
    end

    test "with a container's max.memory above the quota's limits.memory are refused" do
      assert {:error, "a container's max.memory is more than the quota's limits.memory, 512Mi"} =
               Quota.check_limits(@limits, %{"limits.memory" => "512Mi"})
    end

    test "the API server would refuse, or that would leave a container refused, are refused" do
      quota = %{"requests.cpu" => "500m", "requests.memory" => "1Gi", "limits.memory" => "2Gi"}

      for {limits, message} <- [
            # A LimitRange holds min ≤ defaultRequest ≤ default ≤ max, of each resource.
            {[
               %{
                 "type" => "Container",
                 "defaultRequest" => %{"cpu" => "100m", "memory" => "1Gi"},
                 "default" => %{"memory" => "1Gi"},
                 "max" => %{"memory" => "512Mi"}
               }
             ], "a container's default.memory is more than its max"},
            {[
               %{
                 "type" => "Container",
                 "min" => %{"cpu" => "200m"},
                 "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
                 "default" => %{"memory" => "256Mi"}
               }
             ], "a container's min.cpu is more than its defaultRequest"},
            # What a container is given by default is within its namespace's quota.
            {[
               %{
                 "type" => "Container",
                 "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
                 "default" => %{"memory" => "3Gi"}
               }
             ], "a container's default.memory is more than the quota's limits.memory, 2Gi"},
            # A quota on requests refuses a container naming none, unless the limits give one.
            {[],
             "give no default for limits.memory, which the quota bounds, so a container naming none would be refused"},
            {[%{"type" => "Container", "default" => %{"memory" => "256Mi"}}],
             "give no default for requests.cpu, which the quota bounds, so a container naming none would be refused"}
          ] do
        assert {:error, ^message} = Quota.check_limits(limits, quota)
      end

      # ... so a default with no default request is held to the quota's requests as well.
      assert {:error,
              "a container's defaultRequest.memory is more than the quota's requests.memory, 1Gi"} =
               Quota.check_limits(
                 [
                   %{
                     "type" => "Container",
                     "defaultRequest" => %{"cpu" => "100m"},
                     "default" => %{"memory" => "2Gi"}
                   }
                 ],
                 quota
               )

      # Every container requests at least min, so min is held to the quota's requests.
      assert {:error, "a container's min.memory is more than the quota's requests.memory, 1Gi"} =
               Quota.check_limits(
                 [
                   %{
                     "type" => "Container",
                     "min" => %{"memory" => "2Gi"},
                     "defaultRequest" => %{"cpu" => "100m", "memory" => "512Mi"},
                     "default" => %{"memory" => "2Gi"}
                   }
                 ],
                 quota
               )

      # A max alone defaults the default, and so the default request, as Kubernetes takes it.
      assert :ok =
               Quota.check_limits(
                 [
                   %{
                     "type" => "Container",
                     "defaultRequest" => %{"cpu" => "100m"},
                     "max" => %{"memory" => "256Mi"}
                   }
                 ],
                 quota
               )

      # A quota's cpu bounds requests as requests.cpu does.
      assert {:error, "give no default for cpu, which the quota bounds" <> _} =
               Quota.check_limits([], %{"cpu" => "1"})

      # A default limit is a default request too, as Kubernetes takes it.
      assert :ok =
               Quota.check_limits(
                 [
                   %{
                     "type" => "Container",
                     "defaultRequest" => %{"cpu" => "100m"},
                     "default" => %{"memory" => "256Mi"}
                   }
                 ],
                 quota
               )
    end

    test "of another shape are refused" do
      for {limits, message} <- [
            {[%{"type" => "Pod"}], "holds items of type Container only"},
            {[%{"type" => "Container", "maxLimitRequestRatio" => %{"cpu" => "2"}}],
             "a container's maxLimitRequestRatio is not one of defaultRequest, default, max, min"},
            {[%{"type" => "Container", "max" => "1Gi"}], "a container's max is not an object"},
            {[%{"type" => "Container", "max" => %{"storage" => "1Gi"}}],
             "a container's max.storage is not one of cpu, memory, ephemeral-storage"},
            {[%{"type" => "Container", "max" => %{"memory" => "lots"}}],
             "a container's max.memory is not a quantity"},
            {%{"type" => "Container"}, "is not a list"},
            {[Map.new(1..5, &{"k#{&1}", %{}}) |> Map.put("type", "Container")],
             "a container names more than defaultRequest, default, max, min"},
            {[
               %{
                 "type" => "Container",
                 "max" => %{
                   "cpu" => "1",
                   "memory" => "1Gi",
                   "ephemeral-storage" => "1Gi",
                   "x" => "1"
                 }
               }
             ], "a container's max names more than cpu, memory, ephemeral-storage"},
            {List.duplicate(%{"type" => "Container"}, 17), "has more than 16 items"}
          ] do
        assert {:error, ^message} = Quota.check_limits(limits, %{})
      end
    end
  end

  # #586: the node's disk a container writes to, its scratch volume and logs among it.
  describe "ephemeral-storage" do
    @quota %{
      "requests.cpu" => "500m",
      "requests.ephemeral-storage" => "512Mi",
      "limits.ephemeral-storage" => "6Gi"
    }

    test "is a resource limits may name, held to the quota as cpu and memory are" do
      item = %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "ephemeral-storage" => "64Mi"},
        "default" => %{"ephemeral-storage" => "1Gi"},
        "max" => %{"ephemeral-storage" => "2Gi"}
      }

      assert :ok = Quota.check_limits([item], @quota)

      assert {:error,
              "a container's max.ephemeral-storage is more than the quota's limits.ephemeral-storage, 1Gi"} =
               Quota.check_limits([item], %{@quota | "limits.ephemeral-storage" => "1Gi"})

      assert {:error,
              "a container's defaultRequest.ephemeral-storage is more than the quota's requests.ephemeral-storage, 512Mi"} =
               Quota.check_limits(
                 [put_in(item, ["defaultRequest", "ephemeral-storage"], "4Gi")],
                 @quota
               )

      assert {:error, "give no default for limits.ephemeral-storage, which the quota bounds" <> _} =
               Quota.check_limits(
                 [%{item | "default" => %{}} |> Map.delete("max")],
                 @quota
               )

      # A quota's bare ephemeral-storage bounds requests, as Kubernetes takes it.
      assert {:error, "give no default for ephemeral-storage, which the quota bounds" <> _} =
               Quota.check_limits(
                 [%{"type" => "Container", "defaultRequest" => %{"cpu" => "100m"}}],
                 %{"ephemeral-storage" => "1Gi"}
               )
    end
  end

  describe "filled_limits/2" do
    @installation [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi", "ephemeral-storage" => "64Mi"},
        "default" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"},
        "max" => %{"memory" => "1Gi", "ephemeral-storage" => "1Gi"}
      }
    ]

    test "gives a resource the limits name nowhere the installation's, in their first item" do
      own = [
        %{"type" => "Container", "defaultRequest" => %{"cpu" => "50m", "memory" => "128Mi"}},
        %{"type" => "Container", "default" => %{"memory" => "256Mi"}}
      ]

      assert Quota.filled_limits(own, @installation) == [
               %{
                 "type" => "Container",
                 "defaultRequest" => %{
                   "cpu" => "50m",
                   "memory" => "128Mi",
                   "ephemeral-storage" => "64Mi"
                 },
                 "default" => %{"ephemeral-storage" => "1Gi"},
                 "max" => %{"ephemeral-storage" => "1Gi"}
               },
               %{"type" => "Container", "default" => %{"memory" => "256Mi"}}
             ]
    end

    test "keeps a resource the limits name in any item theirs alone" do
      own = [
        %{"type" => "Container", "defaultRequest" => %{"cpu" => "50m", "memory" => "128Mi"}},
        %{"type" => "Container", "max" => %{"ephemeral-storage" => "128Mi"}}
      ]

      assert Quota.filled_limits(own, @installation) == own
    end

    test "gives empty limits the installation's whole, and leaves others for check_limits/2" do
      assert Quota.filled_limits([], @installation) == @installation

      for odd <- [
            [%{"type" => "Pod"}],
            [%{"type" => "Container", "max" => "1Gi"}],
            [Map.new(1..5, &{"k#{&1}", %{}}) |> Map.put("type", "Container")],
            %{"type" => "Container"},
            List.duplicate(%{"type" => "Container"}, 17)
          ] do
        assert Quota.filled_limits(odd, @installation) == odd
      end
    end
  end

  # D-143: the API server applies every item of a LimitRange: a later default over an earlier,
  # and every bound, so the strictest one holds.
  test "of several container items, the later default and the strictest bound are what a container gets" do
    limits = [
      %{
        "type" => "Container",
        "default" => %{"memory" => "512Mi"},
        "max" => %{"memory" => "4Gi"},
        "min" => %{"cpu" => "10m"}
      },
      %{
        "type" => "Container",
        "default" => %{"memory" => "1Gi"},
        "max" => %{"memory" => "2Gi"},
        "min" => %{"cpu" => "50m"}
      },
      %{"type" => "Container", "max" => %{"memory" => "3Gi"}, "min" => %{"cpu" => "20m"}}
    ]

    defaults = Quota.container_defaults(limits)

    assert defaults["max"] == %{"memory" => "2Gi"}
    assert defaults["min"] == %{"cpu" => "50m"}
    # The third item gives its max as its default, as the API server does.
    assert defaults["default"]["memory"] == "3Gi"
  end

  test "of two bounds one of which is not a quantity, the readable one holds" do
    limits = [
      %{"type" => "Container", "max" => %{"memory" => "lots"}},
      %{"type" => "Container", "max" => %{"memory" => "2Gi"}}
    ]

    assert Quota.container_defaults(limits)["max"] == %{"memory" => "2Gi"}
    assert Quota.container_defaults(Enum.reverse(limits))["max"] == %{"memory" => "2Gi"}
  end

  # D-143 (#1013): an environment's limits give no container a CPU limit.
  describe "a CPU limit" do
    test "under default or max is refused, and a CPU request is taken" do
      quota = %{"requests.cpu" => "2", "requests.memory" => "1Gi", "limits.memory" => "2Gi"}

      for kind <- ["default", "max"] do
        limits = [
          %{
            "type" => "Container",
            "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi"},
            "default" => %{"memory" => "512Mi"},
            kind => %{"cpu" => "1"}
          }
        ]

        expected = "a container's #{kind}.cpu gives it a CPU limit, which EHOS sets none of"
        assert {:error, ^expected} = Quota.check_limits(limits, quota)
      end

      assert :ok =
               Quota.check_limits(
                 [
                   %{
                     "type" => "Container",
                     "min" => %{"cpu" => "10m"},
                     "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi"},
                     "default" => %{"memory" => "512Mi"}
                   }
                 ],
                 quota
               )
    end

    test "a quota bounding limits.cpu is refused, since no container may be given one" do
      assert {:error, "give no default for limits.cpu" <> _} =
               Quota.check_limits(
                 [%{"type" => "Container", "defaultRequest" => %{"cpu" => "100m"}}],
                 %{"limits.cpu" => "2"}
               )
    end
  end

  # D-143, "Above the ceiling": what the operator applies.
  describe "clamped/2" do
    test "holds each key the ceiling bounds at the lower value, and keeps what it does not bound" do
      ceiling = %{"requests.memory" => "4Gi", "pods" => "20"}

      assert {%{"requests.memory" => "4Gi", "pods" => "10", "count/jobs.batch" => "2"},
              ["requests.memory 8Gi is held to the ceiling's 4Gi"]} =
               Quota.clamped(
                 %{"requests.memory" => "8Gi", "pods" => "10", "count/jobs.batch" => "2"},
                 ceiling
               )
    end

    test "leaves a value that is not a quantity for check/2 to refuse" do
      assert {%{"pods" => "lots"}, []} = Quota.clamped(%{"pods" => "lots"}, %{"pods" => "20"})
    end
  end

  describe "clamped_limits/2" do
    test "holds what a container is given to the quota, and keeps the order" do
      limits = [
        %{
          "type" => "Container",
          "min" => %{"memory" => "128Mi"},
          "defaultRequest" => %{"cpu" => "100m", "memory" => "1Gi"},
          "default" => %{"memory" => "2Gi", "cpu" => "1"},
          "max" => %{"memory" => "4Gi"}
        }
      ]

      quota = %{"requests.cpu" => "1", "requests.memory" => "2Gi", "limits.memory" => "512Mi"}

      assert {_quota, [clamped], held, dropped} = Quota.applied(quota, limits, quota)

      assert clamped == %{
               "type" => "Container",
               "min" => %{"memory" => "128Mi"},
               "defaultRequest" => %{"cpu" => "100m", "memory" => "512Mi"},
               "default" => %{"memory" => "512Mi"},
               "max" => %{"memory" => "512Mi"}
             }

      assert dropped == ["a container's default.cpu is not applied: EHOS sets no CPU limit"]
      assert "a container's max.memory 4Gi is held to 512Mi" in held
      assert "a container's defaultRequest.memory 1Gi is held to 512Mi" in held
      assert :ok = Quota.check_limits([clamped], quota)
    end

    test "changes nothing within the quota, and leaves limits of another shape" do
      limits = [%{"type" => "Container", "defaultRequest" => %{"cpu" => "100m"}}]
      assert {^limits, []} = Quota.clamped_limits(limits, %{"requests.cpu" => "1"})
      assert {[%{"type" => "Pod"}], []} = Quota.clamped_limits([%{"type" => "Pod"}], %{})
      assert {:nope, []} = Quota.clamped_limits(:nope, %{})
    end
  end

  # #1013's review: dropping a CPU limit keeps the CPU request Kubernetes took from it.
  describe "without_cpu_limit/1" do
    test "keeps the request a dropped default or max gave, and an item's own" do
      assert {[item], [_dropped]} =
               Quota.without_cpu_limit([
                 %{
                   "type" => "Container",
                   "defaultRequest" => %{"memory" => "256Mi"},
                   "default" => %{"cpu" => "500m", "memory" => "512Mi"}
                 }
               ])

      assert item["defaultRequest"] == %{"memory" => "256Mi", "cpu" => "500m"}
      assert item["default"] == %{"memory" => "512Mi"}
      assert :ok = Quota.check_limits([item], %{"requests.cpu" => "2"})

      assert {[item], [_max]} =
               Quota.without_cpu_limit([
                 %{
                   "type" => "Container",
                   "defaultRequest" => %{"cpu" => "100m"},
                   "max" => %{"cpu" => "1"}
                 }
               ])

      assert item["defaultRequest"] == %{"cpu" => "100m"}
      assert item["max"] == %{}

      limits = [%{"type" => "Container", "defaultRequest" => %{"cpu" => "100m"}}]
      assert {^limits, []} = Quota.without_cpu_limit(limits)
      assert {:nope, []} = Quota.without_cpu_limit(:nope)
    end
  end

  # #1013's review: an environment's own quota is given every key only the ceiling names.
  describe "own/5" do
    test "merges over the installation's, and fills what only the ceiling names" do
      assert {%{"pods" => "8", "requests.memory" => "4Gi", "services.loadbalancers" => "0"},
              [%{"type" => "Container"}]} =
               Quota.own(
                 %{"pods" => 8},
                 nil,
                 %{"pods" => "20", "requests.memory" => "4Gi"},
                 [%{"type" => "Container"}],
                 %{"pods" => "20", "requests.memory" => "4Gi", "services.loadbalancers" => "0"}
               )

      assert {"six", []} = Quota.own("six", [], %{}, [], %{})
    end
  end

  # #1021: a value a fraction of a thousandth above a bound is above it, as Kubernetes holds it.
  describe "a value a fraction above a bound" do
    test "is refused by check/2 and clamped by clamped/2" do
      assert {:error, "requests.cpu is more than the ceiling's 2"} =
               Quota.check(%{"requests.cpu" => "2.0004"}, %{"requests.cpu" => "2"})

      assert {%{"requests.cpu" => "2"}, ["requests.cpu 2.0004 is held to the ceiling's 2"]} =
               Quota.clamped(%{"requests.cpu" => "2.0004"}, %{"requests.cpu" => "2"})

      # The same amount written two ways is equal, and within its bound.
      assert :ok = Quota.check(%{"requests.memory" => "1024Mi"}, %{"requests.memory" => "1Gi"})
      assert {%{"pods" => "20"}, []} = Quota.clamped(%{"pods" => "20"}, %{"pods" => "2e1"})
    end

    test "in limits, is held to the quota" do
      assert {:error, "a container's max.memory is more than the quota's limits.memory, 1Gi"} =
               Quota.check_limits(
                 [%{"type" => "Container", "max" => %{"memory" => "1073741824.0004"}}],
                 %{"limits.memory" => "1Gi"}
               )
    end
  end
end
