defmodule Ehos.Cluster.TelemetryEvictionTest do
  # D-233, the plan "logs and audit as evidence", "A flood evicts nothing" (#2443): each log store
  # drops its oldest days by the size of its own data, so the applications' days past their limit go
  # and EHOS's day of the same date stays.
  #
  # The failover tier (D-183): the test upgrades the release, so that the applications' store keeps
  # 1 MiB, which restarts the store, and rolls it back when it ends, which restarts it again. A
  # flood of gigabytes over two days would take as long, since VictoriaLogs always keeps its last
  # two days. The old days are written to each store itself, through a port forward, as the proxy
  # would forward them; the routes are telemetry_test.exs's.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  import Ehos.ClusterTelemetryStores, only: [await_count: 4, count: 3, flush!: 1, insert!: 3]

  @moduletag timeout: :timer.minutes(20)

  @store Ehos.ClusterTelemetryStores.applications_store()
  @platform_store Ehos.ClusterTelemetryStores.platform_store()

  # The tenants of D-94.
  @applications "1"
  @platform "2"

  # The applications' store, at a limit of 1 MiB, holds today, yesterday, and days 3, 4 and 5 back,
  # day 4 with more than the limit; EHOS's store holds a line of day 4. Once the applications' store
  # has checked its limit, its days older than its last two are gone, and EHOS's day 4 is still
  # there.
  @tag evidence: "D-233"
  test "the applications' store drops its oldest days past its limit, and EHOS's store keeps its own" do
    revision = Ehos.ClusterRelease.revision()
    on_exit(fn -> {_output, 0} = Ehos.ClusterRelease.rollback(revision, wait: :workloads) end)

    :ok =
      Ehos.ClusterRelease.upgrade(["--set", "telemetry.store.maxSize=1Mi"], wait: :workloads)

    kubectl!(["-n", namespace(), "rollout", "status", "deployment/#{@store}", "--timeout=2m"])

    old = marker()
    insert!(@platform_store, @platform, [line(old, 4)])

    # VictoriaLogs keeps the store's two newest days whatever their size: today and yesterday, so
    # that days 3 to 5 can go whatever else the store holds.
    for days <- [0, 1, 3, 5],
        do: insert!(@store, @applications, [line("#{old} day #{days}", days)])

    # About 4 MiB of base64, which compresses to about 3 MiB: past the limit on its own.
    insert!(@store, @applications, for(_n <- 1..1_000, do: line("#{old} filler", 4, 3_000)))
    flush!(@store)

    await_count(
      "the applications' store kept its days older than its last two",
      120,
      {@store, @applications, "#{old} day 5"},
      &(&1 == 0)
    )

    assert count(@store, @applications, "#{old} filler") == 0
    assert count(@store, @applications, "#{old} day 1") == 1
    assert count(@platform_store, @platform, old) == 1
  end

  # A line of `text`, `days_back` days old, with `random` random bytes in base64 after it, so that
  # it does not compress.
  defp line(text, days_back, random \\ 0) do
    time = DateTime.utc_now() |> DateTime.add(-days_back, :day) |> DateTime.to_iso8601()
    filler = if random > 0, do: " " <> Base.encode64(:crypto.strong_rand_bytes(random)), else: ""
    Jason.encode!(%{"_msg" => text <> filler, "_time" => time})
  end

  defp marker, do: "telemetry-eviction-#{System.unique_integer([:positive])}-#{System.os_time()}"
end
