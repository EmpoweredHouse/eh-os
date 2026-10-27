defmodule Ehos.Cluster.RoomTest do
  # D-143: what a pod takes of its namespace's quota, as the API server defaults its container, and
  # whether a deployment's steady state with room for one more pod fits.
  use ExUnit.Case, async: true

  alias Ehos.Cluster.Room

  @moduletag evidence: "D-143"

  doctest Room

  # The chart's production limits and quota (deploy/charts/ehos/values.yaml).
  @limits [
    %{
      "type" => "Container",
      "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi", "ephemeral-storage" => "64Mi"},
      "default" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"},
      "max" => %{"memory" => "2Gi", "ephemeral-storage" => "2Gi"}
    }
  ]

  @quota %{
    "requests.cpu" => "2",
    "requests.memory" => "4Gi",
    "limits.memory" => "8Gi",
    "requests.ephemeral-storage" => "2Gi",
    "limits.ephemeral-storage" => "20Gi",
    "pods" => "20"
  }

  defp pod(compute),
    do: compute |> Room.compute_resources() |> Room.given(@limits) |> Room.footprint()

  describe "what a container is given" do
    test "what compute names, and the limits' defaults for the rest" do
      assert Room.given(Room.compute_resources(%{"cpu" => "250m", "memory" => "1Gi"}), @limits) ==
               %{
                 "requests" => %{
                   "cpu" => "250m",
                   "memory" => "1Gi",
                   "ephemeral-storage" => "64Mi"
                 },
                 "limits" => %{"memory" => "1Gi", "ephemeral-storage" => "1Gi"}
               }
    end

    test "a container naming nothing takes the defaults, as before ehos.yaml/v7" do
      assert Room.given(Room.compute_resources(nil), @limits) == %{
               "requests" => %{
                 "cpu" => "100m",
                 "memory" => "256Mi",
                 "ephemeral-storage" => "64Mi"
               },
               "limits" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"}
             }
    end

    test "a default CPU limit in the limits is given, and a request above it is refused" do
      limits = [put_in(hd(@limits), ["default", "cpu"], "500m")]
      given = Room.given(Room.compute_resources(%{"cpu" => "1"}), limits)

      assert given["limits"]["cpu"] == "500m"

      assert Room.refusals(given, limits) == [
               "cpu 1 is more than the 500m limit every container is given there"
             ]
    end

    test "a limit above the limits' max, or a request below their min, is refused" do
      assert Room.refusals(
               Room.given(Room.compute_resources(%{"memory" => "3Gi"}), @limits),
               @limits
             ) ==
               ["memory 3Gi is more than the most one container may have there, 2Gi"]

      limits = [put_in(hd(@limits), ["min"], %{"cpu" => "200m"})]

      assert Room.refusals(Room.given(Room.compute_resources(%{"cpu" => "100m"}), limits), limits) ==
               ["cpu 100m is less than the least one container may ask for there, 200m"]

      assert Room.refusals(
               Room.given(Room.compute_resources(%{"memory" => "2Gi"}), @limits),
               @limits
             ) == []
    end

    test "a bound or a value that is not a quantity refuses nothing" do
      given = %{"requests" => %{"memory" => "lots"}, "limits" => %{"memory" => "lots"}}
      assert Room.refusals(given, @limits) == []

      limits = [%{"type" => "Container", "max" => %{"memory" => "lots"}}]

      assert Room.refusals(
               Room.given(Room.compute_resources(%{"memory" => "1Gi"}), limits),
               limits
             ) == []
    end

    test "the grants Job's resources are its own, and ephemeral-storage the limits' default" do
      assert Room.given(Room.grants_job(), @limits) == %{
               "requests" => %{"cpu" => "50m", "memory" => "128Mi", "ephemeral-storage" => "64Mi"},
               "limits" => %{"memory" => "256Mi", "ephemeral-storage" => "1Gi"}
             }
    end
  end

  describe "what a pod takes" do
    test "each key in its unit, millicores or bytes, and one pod" do
      assert pod(%{"cpu" => "250m", "memory" => "1Gi"}) == %{
               "requests.cpu" => 250,
               "requests.memory" => 1024 * 1024 * 1024,
               "limits.memory" => 1024 * 1024 * 1024,
               "requests.ephemeral-storage" => 64 * 1024 * 1024,
               "limits.ephemeral-storage" => 1024 * 1024 * 1024,
               "pods" => 1
             }
    end

    # Millibytes would pass a signed 64-bit number above 8 PiB; bytes do not before 8 EiB.
    test "memory too large for thousandths of a byte is counted, and refused for its size" do
      huge = pod(%{"memory" => "9000Ti"})
      assert huge["requests.memory"] == 9000 * Integer.pow(1024, 4)

      assert [%{key: "limits.memory", quota: "8Gi"}, %{key: "requests.memory", quota: "4Gi"}] =
               Room.shortfalls(@quota, [huge], [])

      given = Room.given(Room.compute_resources(%{"memory" => "9000Ti"}), @limits)

      assert Room.refusals(given, @limits) == [
               "memory 9000Ti is more than the most one container may have there, 2Gi"
             ]
    end

    test "a compute that does not read as quantities takes the limits' defaults" do
      assert pod(%{"memory" => 12, "cpu" => "lots"}) == pod(nil)
      assert Room.compute_resources(["1Gi"]) == %{}
    end
  end

  describe "an application's several deployments" do
    test "count at the largest of each key" do
      a = pod(%{"cpu" => "1", "memory" => "256Mi"})
      b = pod(%{"cpu" => "250m", "memory" => "1Gi"})
      largest = Room.largest([a, b])

      assert largest["requests.cpu"] == 1000
      assert largest["requests.memory"] == 1024 * 1024 * 1024
      assert largest["pods"] == 1
    end
  end

  describe "whether it fits" do
    test "the steady state with room for one more pod, within every key the quota bounds" do
      a = pod(%{"memory" => "1Gi"})
      new = pod(%{"memory" => "1Gi"})
      job = Room.given(Room.grants_job(), @limits) |> Room.footprint()

      assert Room.shortfalls(@quota, [a, new], [job]) == []

      big = pod(%{"memory" => "2Gi"})

      assert Room.shortfalls(@quota, [big, big], [job]) == [
               %{key: "requests.memory", needed: "6Gi", quota: "4Gi"}
             ]
    end

    test "the pod a rollout replaces counts when it is larger than any in the steady state" do
      new = pod(%{"memory" => "1Gi"})
      replaced = pod(%{"memory" => "2Gi"})
      quota = %{"requests.memory" => "2560Mi"}

      assert Room.shortfalls(quota, [new], []) == []

      assert Room.shortfalls(quota, [new], [replaced]) == [
               %{key: "requests.memory", needed: "3Gi", quota: "2560Mi"}
             ]
    end

    test "a quota's bare cpu bounds requests, pods are counted, and a key no pod takes is not" do
      many = for _ <- 1..3, do: pod(%{"cpu" => "1"})

      assert Room.shortfalls(%{"cpu" => "3", "pods" => "3", "services" => "0"}, many, []) == [
               %{key: "cpu", needed: "4", quota: "3"},
               %{key: "pods", needed: "4", quota: "3"}
             ]

      assert Room.shortfalls(%{"requests.cpu" => "1"}, [pod(%{"cpu" => "250m"})], []) == []

      assert Room.shortfalls(%{"requests.cpu" => "400m"}, [pod(%{"cpu" => "250m"})], []) == [
               %{key: "requests.cpu", needed: "500m", quota: "400m"}
             ]
    end
  end

  # #1021: a fraction of a unit never makes a pod Kubernetes refuses look as if it fits.
  test "rounds what a pod takes up and a quota's bound down" do
    pod = Room.footprint(%{"requests" => %{"cpu" => "2"}})

    assert [%{key: "requests.cpu", needed: "4", quota: "3.9996"}] =
             Room.shortfalls(%{"requests.cpu" => "3.9996"}, [pod], [pod])

    assert Room.footprint(%{"requests" => %{"cpu" => "0.0001"}})["requests.cpu"] == 1

    assert ["memory 2Gi is more than the most one container may have there, 2147483647.9"] =
             Room.refusals(
               %{"requests" => %{}, "limits" => %{"memory" => "2Gi"}},
               [%{"type" => "Container", "max" => %{"memory" => "2147483647.9"}}]
             )
  end
end
