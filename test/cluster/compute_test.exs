defmodule Ehos.Cluster.ComputeTest do
  # Step 6 of the workload compute plan (#1055), D-143's "On a cluster": an application that needs
  # 1 GiB of memory, twice a container's default, says so in `ehos.yaml/v7`; where its environment
  # has no room for it, its deployment is refused, recorded with the reason; given room through
  # EHOS, within the ceiling the chart sets, it runs with that request and limit.
  #
  # The image is `ehos-ledger`'s, by digest, with its manifest made an `ehos.manifest/v8` whose
  # workload asks for `needs.compute.memory: 1Gi`. With the chart's defaults it fits production's
  # quota (`requests.memory: 4Gi`) but not an ephemeral environment's (`requests.memory: 1Gi`,
  # beside the grants Job), so the candidate goes through a template given a quota of its own, and
  # production is first given one too narrow, to show its refusal and the change that lifts it.
  #
  # Production here is `compute`, an environment of its own, so that the other tests keep theirs;
  # it keeps the deployment between runs, as `promotion` does, and each run narrows its quota
  # again. Its two ephemeral environments, `ledger-small-<run>` and the candidate's
  # `ledger-compute-<run>`, exist one at a time, one of the three an application may have (D-98),
  # and the second is removed when the run ends.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.ServerCheck

  @moduletag timeout: :timer.minutes(20)

  @script "test/support/cluster/compute.exs"
  @marker "COMPUTE"
  @image ServerCheck.ledger_image()
  @production "compute"
  @memory "1Gi"

  setup_all do
    require_pull_credential!(@image)
    # Unique across runs on a cluster that keeps what earlier ones made.
    run = System.system_time(:millisecond)

    on_exit(fn ->
      with %{"removed" => false, "why" => why} <-
             governance_eval!(@script, @marker, action: "remove", run: run) do
        IO.warn("an environment of run #{run} was not removed: #{why}")
      end
    end)

    refused =
      governance_eval!(@script, @marker,
        action: "refuse",
        run: run,
        image: @image,
        manifest: manifest()
      )

    # Removed only once the operator has made it: one removed while it is being made can leave its
    # namespace behind (#1058).
    small = "ledger-small-#{run}"

    await("the operator did not make #{small}", 120, fn ->
      case kubectl(["-n", "ehos-system", "get", "ehosenvironment", small, "-o", "json"]) do
        {output, 0} ->
          Enum.any?(
            Jason.decode!(output)["status"]["conditions"] || [],
            &(&1["type"] == "Ready" and &1["status"] == "True")
          )

        _not_yet ->
          false
      end
    end)

    ran =
      governance_eval!(@script, @marker,
        action: "run",
        run: run,
        production: @production,
        image: @image,
        manifest: manifest()
      )

    %{ran: Map.merge(ran, refused)}
  end

  # ehos-ledger's manifest, as the fixture holds it, made the version that carries `needs.compute`:
  # `ehos.manifest/v8` for an `ehos.yaml/v7`, as `eh_os_contract_auth` 0.9.0 writes it.
  defp manifest do
    ServerCheck.ledger_manifest()
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
    |> put_in(["needs", "compute"], %{"memory" => @memory})
    |> Jason.encode!()
  end

  @tag evidence: "D-143"
  test "an ephemeral environment with the chart's quota refuses it, naming what is missing",
       %{ran: ran} do
    assert ran["small_refused"] == %{"reason" => ":no_room"}
    reasons = ran["small_reasons"]

    assert Enum.any?(reasons, &(&1 =~ "requests.memory" and &1 =~ "template candidates")),
           inspect(reasons)
  end

  @tag evidence: "D-143"
  test "a template given its own quota within the ceiling runs it, asking for 1Gi with that limit",
       %{ran: ran} do
    assert ran["template_quota"]["requests.memory"] == "3Gi"
    assert ran["candidate"]["state"] == "active"
    assert_runs_with_memory("ehos-env-" <> ran["candidate_environment"])
  end

  @tag evidence: "D-143"
  test "production with its own narrow quota refuses the promotion; raised through EHOS, takes it",
       %{ran: ran} do
    assert %{"reason" => reason} = ran["narrow_promotion"]
    assert reason =~ "would_be_refused" and reason =~ "requests.memory", reason

    # Both changes are decided and recorded as `environment_quota.set` (P-4).
    assert [%{"outcome" => "allowed"}, %{"outcome" => "allowed"}] = ran["quota_decisions"]
    assert ran["production_quota"] == %{"requests.memory" => "3Gi"}

    production = ran["production"]
    assert production["object"] == "ledger-#{@production}"
    assert production["manifest_digest"] == ran["candidate"]["manifest_digest"]
    await_deployment(production, "active", 600)

    namespace = "ehos-env-#{@production}"
    assert_runs_with_memory(namespace)

    # The namespace's quota is the one EHOS was given.
    hard =
      Jason.decode!(
        kubectl!(["-n", namespace, "get", "resourcequota", "ehos-environment", "-o", "json"])
      )["spec"]["hard"]

    assert hard["requests.memory"] == "3Gi"
  end

  # D-143: `memory` is the serving container's request and limit, and no CPU limit is set, in the
  # workload's spec and in each pod that serves once its rollout is done.
  defp assert_runs_with_memory(namespace) do
    workload =
      Jason.decode!(kubectl!(["-n", namespace, "get", "deployment", "ledger", "-o", "json"]))

    _ready = kubectl!(["-n", namespace, "rollout", "status", "deployment/ledger", "--timeout=6m"])

    pods =
      kubectl!([
        "-n",
        namespace,
        "get",
        "pods",
        "-l",
        "ehos.empowered.house/application=ledger,app.kubernetes.io/component=workload",
        "--field-selector=status.phase=Running",
        "-o",
        "json"
      ])
      |> Jason.decode!()
      |> Map.fetch!("items")
      |> Enum.reject(&is_map_key(&1["metadata"], "deletionTimestamp"))

    assert [_one | _more] = pods

    for spec <- [workload["spec"]["template"]["spec"] | Enum.map(pods, & &1["spec"])] do
      [app] = for c <- spec["containers"], c["name"] == "app", do: c
      assert app["resources"]["requests"]["memory"] == @memory
      assert app["resources"]["limits"]["memory"] == @memory
      refute Map.has_key?(app["resources"]["limits"], "cpu")
    end
  end
end
