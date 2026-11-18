defmodule Ehos.Operator.RolloutTest do
  # D-53, D-55, D-65: what a rollout has come to, read from the Deployment and its pods, and which
  # spec the operator applies next.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Rollout

  @moduletag evidence: "D-55"

  @old "ghcr.io/empoweredhouse/ehos-ledger@sha256:" <> String.duplicate("a", 64)
  @new "ghcr.io/empoweredhouse/ehos-ledger@sha256:" <> String.duplicate("b", 64)
  @now "2026-10-01T12:00:00Z"

  defp spec(image, deployment \\ "d-1"),
    do: %{
      "application" => "ledger",
      "environment" => "production",
      "image" => image,
      "deployment" => deployment
    }

  defp resource(spec, generation, status \\ %{}),
    do: %{"metadata" => %{"generation" => generation}, "spec" => spec, "status" => status}

  # A Deployment as the API server returns it, made from `made_from`, its controller having seen
  # its template, with `ready` of `wanted` replicas updated and available.
  defp deployment(made_from, image, opts \\ []) do
    wanted = Keyword.get(opts, :wanted, 1)
    ready = Keyword.get(opts, :ready, wanted)
    progressing = Keyword.get(opts, :progressing, {"True", "NewReplicaSetAvailable"})
    {status, reason} = progressing

    %{
      "metadata" => %{"generation" => 4, "annotations" => %{Rollout.annotation() => made_from}},
      "spec" => %{
        "replicas" => wanted,
        "template" => %{"spec" => %{"containers" => [%{"name" => "app", "image" => image}]}}
      },
      "status" => %{
        "observedGeneration" => Keyword.get(opts, :observed, 4),
        "replicas" => Keyword.get(opts, :replicas, wanted),
        "updatedReplicas" => ready,
        "availableReplicas" => ready,
        "conditions" => [%{"type" => "Progressing", "status" => status, "reason" => reason}]
      }
    }
  end

  defp pod(image, ready? \\ true, opts \\ []) do
    [_repository, digest] = String.split(image, "@")

    %{
      "metadata" => Map.merge(%{"name" => "ledger-x"}, Map.new(Keyword.get(opts, :metadata, []))),
      "spec" => %{"containers" => [%{"name" => "app", "image" => image}]},
      "status" => %{
        "containerStatuses" => [
          %{
            "name" => "app",
            "ready" => ready?,
            "imageID" =>
              Keyword.get(opts, :image_id, "ghcr.io/empoweredhouse/ehos-ledger@" <> digest)
          }
        ]
      }
    }
  end

  defp condition(status, type), do: Enum.find(status["conditions"], &(&1["type"] == type))

  describe "the spec applied next" do
    test "is the spec while its generation has not stalled" do
      assert Rollout.source(resource(spec(@new), 2, %{"stalled" => 1})) == {:spec, spec(@new)}
    end

    test "is the last available spec once the generation stalled" do
      status = %{"stalled" => 2, "lastAvailable" => spec(@old, "d-0")}
      assert Rollout.source(resource(spec(@new), 2, status)) == {:restore, spec(@old, "d-0")}
    end

    test "is no replica once a first deployment stalled" do
      assert Rollout.source(resource(spec(@new), 2, %{"stalled" => 2})) == :scaled_to_zero
    end
  end

  describe "a generation has stalled" do
    test "when the Deployment made from this generation reports its deadline exceeded" do
      stalled =
        deployment("2", @new, ready: 0, progressing: {"False", "ProgressDeadlineExceeded"})

      assert Rollout.stalled?(resource(spec(@new), 2), stalled)
    end

    test "not for a Deployment made from another generation, or put back" do
      for made_from <- ["1", "2-restored"] do
        stalled =
          deployment(made_from, @new,
            ready: 0,
            progressing: {"False", "ProgressDeadlineExceeded"}
          )

        refute Rollout.stalled?(resource(spec(@new), 2), stalled)
      end
    end

    test "not before its controller has seen its latest template" do
      stalled =
        deployment("2", @new,
          ready: 0,
          observed: 3,
          progressing: {"False", "ProgressDeadlineExceeded"}
        )

      refute Rollout.stalled?(resource(spec(@new), 2), stalled)
    end

    test "not while it progresses, nor with no Deployment" do
      refute Rollout.stalled?(
               resource(spec(@new), 2),
               deployment("2", @new,
                 ready: 0,
                 progressing: {"True", "ReplicaSetUpdated"}
               )
             )

      refute Rollout.stalled?(resource(spec(@new), 2), nil)
    end
  end

  describe "after the review" do
    test "a later rollout of a spec that was available already is not its stall" do
      # A restart, or a field someone added, rolled the available spec out again, and it stalled.
      stalled =
        deployment("2", @new, ready: 0, progressing: {"False", "ProgressDeadlineExceeded"})

      resource = resource(spec(@new), 2, %{"lastAvailable" => spec(@new)})

      refute Rollout.stalled?(resource, stalled)
      assert Rollout.next(resource, stalled) == {:ok, {:spec, spec(@new)}}
    end

    test "the available decision written again with other domains or agreements is not its stall" do
      # #1672: a restart of the available decision did not progress, and the governance plane
      # wrote the same decision again with a mapped domain or a service agreement it adds.
      stalled =
        deployment("3", @new, ready: 0, progressing: {"False", "ProgressDeadlineExceeded"})

      written_again =
        Map.merge(spec(@new), %{
          "domains" => [%{"host" => "ledger.example.test", "port" => "http"}],
          "calls" => [%{"name" => "converter", "port" => 8080}],
          "callers" => ["office"]
        })

      resource = resource(written_again, 3, %{"lastAvailable" => spec(@new)})

      refute Rollout.stalled?(resource, stalled)
      assert Rollout.next(resource, stalled) == {:ok, {:spec, written_again}}
    end

    test "a stall is put back from the spec kept, once, and the source says so" do
      stalled =
        deployment("2", @new, ready: 0, progressing: {"False", "ProgressDeadlineExceeded"})

      resource = resource(spec(@new), 2, %{"lastAvailable" => spec(@old, "d-0")})

      assert Rollout.next(resource, stalled) == {:stalled, {:restore, spec(@old, "d-0")}}
      assert Rollout.next(resource, nil) == {:ok, {:spec, spec(@new)}}
    end

    test "a spec kept for another application, environment or data is not put back" do
      for {key, value} <- [
            {"application", "payroll"},
            {"environment", "staging"},
            {"data", %{"resource" => "other", "schema" => "ehos_ledger_production"}}
          ] do
        kept = Map.put(spec(@old, "d-0"), key, value)
        resource = resource(spec(@new), 2, %{"stalled" => 2, "lastAvailable" => kept})
        assert Rollout.source(resource) == :scaled_to_zero
      end
    end

    # D-170: a later deployment says its binding's data was ready; the binding is the same.
    test "a spec kept before its binding's data was ready is put back" do
      data = %{"resource" => "shared", "schema" => "ehos_ledger_production"}
      kept = Map.put(spec(@old, "d-0"), "data", data)
      stalled = Map.put(spec(@new), "data", Map.put(data, "ready", true))
      resource = resource(stalled, 2, %{"stalled" => 2, "lastAvailable" => kept})

      assert Rollout.source(resource) == {:restore, kept}
    end

    test "a later rollout of an available spec that did not progress is not progressing" do
      stalled =
        deployment("2", @new, ready: 0, progressing: {"False", "ProgressDeadlineExceeded"})

      resource = resource(spec(@new), 2, %{"lastAvailable" => spec(@new)})

      status =
        Rollout.status(%{}, resource, {:spec, spec(@new)}, Rollout.observe(stalled, []), @now)

      assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
               condition(status, "Progressing")

      refute Map.has_key?(status, "stalled")
    end

    test "the Deployment's reason is taken once its controller has seen its template" do
      # Just applied: the reason is still the rollout before's.
      unseen = deployment("2", @new, ready: 0, observed: 3)

      status =
        Rollout.status(
          %{},
          resource(spec(@new), 2),
          {:spec, spec(@new)},
          Rollout.observe(unseen, []),
          @now
        )

      assert %{"status" => "True", "reason" => "Applying"} = condition(status, "Progressing")
    end

    test "the Deployment applied keeps the annotations it carries" do
      manifest = %{"metadata" => %{"annotations" => %{"other" => "kept"}}, "spec" => %{}}
      marked = Rollout.mark(manifest, resource(spec(@new), 2), {:spec, spec(@new)})

      assert marked["metadata"]["annotations"] == %{
               "other" => "kept",
               Rollout.annotation() => "2"
             }
    end

    test "a digest that is not the definition's lowercase hex is no digest" do
      upper = "ghcr.io/x@sha256:" <> String.duplicate("A", 64)

      assert Rollout.observe(deployment("2", @new), [pod(@new, true, image_id: upper)]).image ==
               nil
    end
  end

  describe "the Deployment applied" do
    test "names the generation, and whether it was put back" do
      manifest = %{"metadata" => %{"name" => "ledger"}, "spec" => %{"replicas" => 1}}
      resource = resource(spec(@new), 2)

      assert get_in(Rollout.mark(manifest, resource, {:spec, spec(@new)}), [
               "metadata",
               "annotations"
             ]) == %{Rollout.annotation() => "2"}

      assert get_in(Rollout.mark(manifest, resource, {:restore, spec(@old)}), [
               "metadata",
               "annotations",
               Rollout.annotation()
             ]) == "2-restored"
    end

    test "leaves no replica when scaled to zero" do
      manifest = %{"metadata" => %{"name" => "ledger"}, "spec" => %{"replicas" => 1}}
      marked = Rollout.mark(manifest, resource(spec(@new), 2), :scaled_to_zero)

      assert marked["spec"]["replicas"] == 0
      assert marked["metadata"]["annotations"][Rollout.annotation()] == "2-restored"
    end
  end

  describe "a rollout observed" do
    test "a complete rollout, and the digest its pods report" do
      observation = Rollout.observe(deployment("2", @new), [pod(@new)])

      assert observation.complete?
      assert observation.made_from == "2"
      assert observation.image == "sha256:" <> String.duplicate("b", 64)
    end

    test "no digest from pods of another template, not ready, going, or fewer than wanted" do
      digest_of = fn pods, opts ->
        Rollout.observe(deployment("2", @new, opts), pods).image
      end

      assert digest_of.([pod(@old)], []) == nil
      assert digest_of.([pod(@new, false)], []) == nil
      assert digest_of.([pod(@new, true, metadata: [{"deletionTimestamp", @now}])], []) == nil
      assert digest_of.([pod(@new)], wanted: 2) == nil
      assert digest_of.([pod(@new, true, image_id: "docker.io/x:tag")], []) == nil
    end

    test "not complete while an old replica remains, or before the template is seen" do
      refute Rollout.observe(deployment("2", @new, replicas: 2), [pod(@new)]).complete?
      refute Rollout.observe(deployment("2", @new, ready: 0), []).complete?
      refute Rollout.observe(deployment("2", @new, observed: 3), [pod(@new)]).complete?
    end

    test "nothing of a Deployment that is not there" do
      observation = Rollout.observe(nil, [])

      refute observation.complete?
      assert observation.made_from == nil
      assert observation.image == nil
    end
  end

  describe "the deployment's status" do
    test "available, with the digest, the decision and the spec kept" do
      resource = resource(spec(@new), 2)
      observation = Rollout.observe(deployment("2", @new), [pod(@new)])

      status =
        Rollout.status(%{"grantsJob" => "job"}, resource, {:spec, spec(@new)}, observation, @now)

      assert %{"status" => "True", "reason" => "Available", "observedGeneration" => 2} =
               condition(status, "Available")

      assert %{"status" => "True", "reason" => "NewReplicaSetAvailable"} =
               condition(status, "Progressing")

      assert status["image"] == "sha256:" <> String.duplicate("b", 64)
      assert status["deployment"] == "d-1"
      assert status["lastAvailable"] == spec(@new)
      assert status["grantsJob"] == "job"
    end

    test "not available while it rolls out, nor before the Deployment is made from this spec" do
      resource = resource(spec(@new), 2, %{"lastAvailable" => spec(@old, "d-0")})

      rolling =
        Rollout.observe(
          deployment("2", @new, ready: 0, progressing: {"True", "ReplicaSetUpdated"}),
          []
        )

      status = Rollout.status(%{}, resource, {:spec, spec(@new)}, rolling, @now)
      assert %{"status" => "False", "reason" => "RollingOut"} = condition(status, "Available")

      assert %{"status" => "True", "reason" => "ReplicaSetUpdated"} =
               condition(status, "Progressing")

      refute Map.has_key?(status, "lastAvailable")

      # Read before this pass applied the new spec: what serves is still generation 1's.
      before = Rollout.observe(deployment("1", @old), [pod(@old)])

      status =
        Rollout.status(%{"image" => "sha256:x"}, resource, {:spec, spec(@new)}, before, @now)

      assert %{"status" => "False", "reason" => "NotApplied"} = condition(status, "Available")
      assert %{"status" => "True", "reason" => "Applying"} = condition(status, "Progressing")
      refute Map.has_key?(status, "image")
    end

    test "a pod of another digest than the spec's is not available" do
      resource = resource(spec(@new), 2)
      # The template names the new image, and a pod reports another digest for it.
      observation =
        Rollout.observe(deployment("2", @new), [
          pod(@new, true, image_id: "ghcr.io/x@sha256:" <> String.duplicate("c", 64))
        ])

      status = Rollout.status(%{}, resource, {:spec, spec(@new)}, observation, @now)
      assert %{"status" => "False"} = condition(status, "Available")
      refute Map.has_key?(status, "lastAvailable")
    end

    test "stalled and put back: not progressing, and the previous copy available" do
      kept = spec(@old, "d-0")
      resource = resource(spec(@new), 2, %{"stalled" => 2, "lastAvailable" => kept})
      observation = Rollout.observe(deployment("2-restored", @old), [pod(@old)])
      status = Rollout.status(resource["status"], resource, {:restore, kept}, observation, @now)

      assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
               condition(status, "Progressing")

      assert %{"status" => "True", "reason" => "Restored"} = condition(status, "Available")
      assert status["image"] == "sha256:" <> String.duplicate("a", 64)
      assert status["deployment"] == "d-1"
      assert status["lastAvailable"] == kept
      assert status["stalled"] == 2
    end

    test "stalled with nothing to put back: not progressing, and nothing available" do
      resource = resource(spec(@new), 2, %{"stalled" => 2})
      observation = Rollout.observe(deployment("2-restored", @new, wanted: 0), [])
      status = Rollout.status(resource["status"], resource, :scaled_to_zero, observation, @now)

      assert %{"status" => "False", "reason" => "ProgressDeadlineExceeded"} =
               condition(status, "Progressing")

      assert %{"status" => "False", "reason" => "ScaledToZero"} = condition(status, "Available")
      refute Map.has_key?(status, "image")
    end

    test "a condition keeps the time it changed, while its status stays" do
      resource = resource(spec(@new), 2)
      observation = Rollout.observe(deployment("2", @new), [pod(@new)])
      first = Rollout.status(%{}, resource, {:spec, spec(@new)}, observation, @now)

      again =
        Rollout.status(first, resource, {:spec, spec(@new)}, observation, "2026-10-01T13:00:00Z")

      assert condition(again, "Available")["lastTransitionTime"] == @now
    end

    test "no decision without one in the spec" do
      resource = resource(Map.delete(spec(@new), "deployment"), 2)
      observation = Rollout.observe(deployment("2", @new), [pod(@new)])

      refute Map.has_key?(
               Rollout.status(
                 %{"deployment" => "old"},
                 resource,
                 {:spec, resource["spec"]},
                 observation,
                 @now
               ),
               "deployment"
             )
    end
  end

  test "a stall records the generation that stalled, and its decision" do
    assert Rollout.stall(%{"image" => "x"}, resource(spec(@new), 7)) == %{
             "image" => "x",
             "stalled" => 7,
             "stalledDeployment" => "d-1"
           }
  end

  # D-185 (#1611): the governance plane writes the stalled decision again when the service
  # agreements or mapped domains it adds move on.
  describe "a stall belongs to the decision" do
    @describetag evidence: "D-185"

    test "a later generation of the stalled decision is still put back, and its stall recorded" do
      kept = spec(@old, "d-0")
      status = %{"stalled" => 2, "stalledDeployment" => "d-1", "lastAvailable" => kept}
      written_again = resource(spec(@new), 3, status)

      assert Rollout.source(written_again) == {:restore, kept}
      assert Rollout.next(written_again, nil) == {:carried, {:restore, kept}}

      recorded = resource(spec(@new), 3, Rollout.stall(status, written_again))
      assert Rollout.next(recorded, nil) == {:ok, {:restore, kept}}
    end

    test "a later decision is rolled out" do
      status = %{"stalled" => 2, "stalledDeployment" => "d-1", "lastAvailable" => spec(@old)}
      later = resource(spec(@new, "d-2"), 3, status)

      assert Rollout.next(later, nil) == {:ok, {:spec, spec(@new, "d-2")}}
    end

    test "a stall recorded before its decision was gets the decision on the next pass" do
      kept = spec(@old, "d-0")
      before = resource(spec(@new), 2, %{"stalled" => 2, "lastAvailable" => kept})

      assert Rollout.next(before, nil) == {:carried, {:restore, kept}}
    end
  end
end
