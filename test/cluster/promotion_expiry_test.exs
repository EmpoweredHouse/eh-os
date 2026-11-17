defmodule Ehos.Cluster.PromotionExpiryTest do
  # Part of Stage 8's closing test (promotion_test.exs, #685), on the local cluster: an ephemeral
  # environment made from a template, once past its expiry, is taken down by the governance
  # server's expirer, the decision recorded as the governance plane's own, and its namespace goes
  # (D-98, D-100).
  #
  # In the tier `cluster_full` (D-183): it deploys and then waits for the expirer, which passes
  # once a minute, and for the namespace to go, and nothing a pull request changes is proved only
  # here. The environment is ledger's, made from the template `candidates`, one of the three an
  # application may have (D-98) beside `ledger-candidate` and isolation_test.exs's; the modules are
  # not async, so these never run at once. The image is `ehos-ledger`'s, by digest.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  alias Ehos.Dev.ServerCheck

  @moduletag timeout: :timer.minutes(15)

  @script "test/support/cluster/promotion.exs"
  @marker "PROMOTION"
  @image ServerCheck.ledger_image()

  setup_all do
    require_pull_credential!(@image)
    %{manifest: File.read!(ServerCheck.ledger_manifest())}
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
end
