defmodule Ehos.Cluster.PromotionTest do
  # Stage 8's closing test (TESTING.md, "What closes each stage"; #685), with the cluster tests it
  # names. Here, on the local cluster: production is reached by promotion alone (D-105); with four
  # eyes on, whoever asked for a promotion may not approve it, and the application's process owner,
  # bound as the generated guide binds them (D-119), does; production then runs the candidate's own
  # digest and manifest (FM-26), each decision recorded; and an ephemeral environment made from a
  # template, once past its expiry, is taken down by the governance server's expirer, its namespace
  # gone (D-98, D-100).
  #
  # The rest of the stage's closing evidence is in the tests it names, each on this cluster:
  #
  # - an ephemeral environment's quota and a deployment's seed, written as the governance plane
  #   writes them: environment_test.exs, seed_test.exs (D-98);
  # - its secret the template's sandbox value, never production's (FM-23), a pinned version kept
  #   after a rotation (FM-25), and a new version that waits while OpenBao is stopped (FM-29):
  #   secrets_test.exs, secret_store_test.exs, secrets_backend_test.exs, which also shows the
  #   governance plane cannot read a value back (FM-24);
  # - a preview's credential refused by production (P-6): isolation_test.exs;
  # - one application's data out of another's reach (P-3): binding_test.exs;
  # - `trial`, where candidates' databases live, reaching no pod of `shared` (#523): data_test.exs;
  # - an environment's network and ingress rules: environment_test.exs, operator_access_test.exs;
  # - what a removal leaves: teardown_test.exs (D-100).
  #
  # What the cluster cannot show, since no GitHub job runs here, is shown by the unit tests and on
  # a pilot application's server (#685): the deployment identity's exchange (D-110, D-121), its credential refused
  # where a runtime one is admitted (FM-17), another application's previews answered as none
  # (#654), a merged pull request's preview left to expire (#672), and the deployer of a candidate
  # refused its approval (test/ehos/promotions_test.exs, D-119's registrar there too). Not shown
  # anywhere: the collision check FM-27 asks for at promotion, which nothing does yet (#725); and
  # FM-22, since EHOS has no stream an environment could publish to.
  #
  # Production here is `promotion`, an environment of its own, so that the other tests keep theirs,
  # and the image is `ehos-ledger`'s, by digest. The ephemeral environment that expires is ledger's,
  # made from the template `candidates`, one of the three an application may have (D-98) beside
  # `ledger-candidate` and isolation_test.exs's, which never run at once.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.ServerCheck

  @moduletag timeout: :timer.minutes(20)

  @script "test/support/cluster/promotion.exs"
  @marker "PROMOTION"
  @image ServerCheck.ledger_image()
  @production "promotion"

  setup_all do
    require_pull_credential!(@image)
    manifest = File.read!(ServerCheck.ledger_manifest())

    promoted =
      governance_eval!(@script, @marker,
        action: "promote",
        production: @production,
        image: @image,
        manifest: manifest
      )

    %{promoted: promoted, manifest: manifest}
  end

  # One test for each record: ExUnit selects `--only evidence:ID` by one tag value.
  @tag evidence: "D-105"
  test "a direct deployment to production is refused, and recorded", %{promoted: promoted} do
    assert promoted["direct"] == %{"refused" => ":promotion_required"}

    assert %{"outcome" => "refused", "reason" => "promotion_required"} =
             Enum.find(promoted["decisions"], &(&1["action"] == "deployment.deploy"))
  end

  # The candidate is whichever ledger-candidate runs this image, which an earlier test may have
  # deployed through `ehosctl`: whoever asked is always refused, and is the deployer too when they
  # deployed it.
  @tag evidence: "D-105"
  test "four eyes refuse the requester; the process owner, bound as the guide says, approves",
       %{promoted: promoted} do
    assert promoted["four_eyes"] == true
    assert promoted["own_approval"] == %{"refused" => ":self_approval"}
    assert promoted["promotion"]["state"] == "approved"
    assert promoted["promotion"]["requested_by_id"] == promoted["administrator_id"]

    approvals = for d <- promoted["decisions"], d["action"] == "promotion.approve", do: d

    assert [
             %{"outcome" => "refused", "reason" => "self_approval", "actor_id" => refused},
             %{"outcome" => "allowed", "actor_id" => owner}
           ] = approvals

    assert refused == promoted["administrator_id"]
    assert owner == promoted["owner_id"]
    refute owner == promoted["candidate"]["deployed_by_id"]
  end

  @tag evidence: "FM-26"
  test "production runs the candidate's own digest and manifest, which its pods pulled",
       %{promoted: promoted} do
    candidate = promoted["candidate"]
    production = promoted["production"]

    assert production["environment_id"] == promoted["production_id"]
    assert production["image_digest"] == candidate["image_digest"]
    assert production["manifest_digest"] == candidate["manifest_digest"]
    assert production["object"] == "ledger-#{@production}"

    await_deployment(production, "active", 600)

    pods = ledger_pods("ehos-env-#{@production}")
    assert [_one | _more] = pods

    for pod <- pods do
      [status] = for s <- pod["status"]["containerStatuses"], s["name"] == "app", do: s
      assert String.ends_with?(status["imageID"], "@" <> candidate["image_digest"])
    end
  end

  @tag evidence: "D-100"
  test "an ephemeral environment past its expiry is taken down, recorded, and its namespace goes",
       %{manifest: manifest} do
    # Unique across runs on a cluster that keeps what earlier ones made.
    ephemeral = "promotion-pr-#{System.system_time(:millisecond)}"

    on_exit(fn ->
      with %{"refused" => reason} <-
             governance_eval!(@script, @marker, action: "remove", ephemeral: ephemeral) do
        IO.warn("#{ephemeral} was not removed: #{reason}")
      end
    end)

    expired =
      governance_eval!(@script, @marker,
        action: "expire",
        ephemeral: ephemeral,
        image: @image,
        manifest: manifest
      )

    assert expired["deployment"]["state"] == "active"
    assert is_binary(expired["removed_at"]), "the expirer had not taken #{ephemeral} down"
    refute expired["current"]

    # The governance plane's own decision, not a person's.
    assert [%{"outcome" => "allowed", "actor_id" => nil, "via" => "governance"}] =
             expired["decisions"]

    namespace = "ehos-env-#{ephemeral}"

    # Gone is the API server saying so, not any failure to ask it.
    gone =
      Enum.find_value(1..60, fn attempt ->
        if attempt > 1, do: Process.sleep(5_000)
        {output, status} = kubectl(["get", "namespace", namespace])
        status != 0 and output =~ "NotFound"
      end)

    assert gone, "#{namespace} was still there five minutes after #{ephemeral} expired"
  end

  # Ledger's pods in `namespace` that serve, not its Jobs', nor one a rollout is taking away.
  defp ledger_pods(namespace) do
    output =
      kubectl!([
        "-n",
        namespace,
        "get",
        "pods",
        "-l",
        "ehos.empowered.house/application=ledger,!job-name",
        "--field-selector=status.phase=Running",
        "-o",
        "json"
      ])

    for pod <- Jason.decode!(output)["items"],
        not is_map_key(pod["metadata"], "deletionTimestamp"),
        do: pod
  end
end
