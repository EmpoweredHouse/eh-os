defmodule Ehos.Cluster.TelemetrySoakTest do
  # Stage 15's closing test, its last point (#495, docs/plans/stage-15-logs-and-traces-through-ehos.md,
  # step 7): the log collector's and the store's memory stay within the limits the chart gives them,
  # sampled from the cluster's metrics API for as long as EHOS_TELEMETRY_SOAK says (`10m`, `24h`).
  #
  # Skipped unless EHOS_TELEMETRY_SOAK is set: a day is too long for CI's Cluster job, and the user
  # chose on 15 October 2026 to run it on the local cluster when asked, rather than on a server.
  #
  #     EHOS_TELEMETRY_SOAK=24h mix test --only cluster test/cluster/telemetry_soak_test.exs
  #
  # The cluster is used as it is, whatever runs on it; the test only watches.
  use Ehos.ClusterCase, async: false

  @soak System.get_env("EHOS_TELEMETRY_SOAK")

  if @soak in [nil, ""] do
    @moduletag skip: "set EHOS_TELEMETRY_SOAK to a duration, such as 10m or 24h, to run it"
  end

  @components ["telemetry-collector", "telemetry-store"]

  # EHOS_TELEMETRY_SOAK in milliseconds, or nil when it is no duration.
  @total (case Regex.run(~r/\A([1-9][0-9]*)([smh])\z/, @soak || "") do
            [_all, amount, unit] ->
              String.to_integer(amount) * %{"s" => 1_000, "m" => 60_000, "h" => 3_600_000}[unit]

            nil ->
              nil
          end)

  @moduletag timeout: (@total || 0) + :timer.minutes(5)

  @tag evidence: "#495"
  test "the collector's and the store's memory stay within the chart's limits for the whole run" do
    total =
      @total ||
        flunk("EHOS_TELEMETRY_SOAK is #{inspect(@soak)}, not a duration such as 10m or 24h")

    # Every minute, or ten samples in a shorter run.
    every = min(60_000, max(div(total, 10), 1_000))
    deadline = System.monotonic_time(:millisecond) + total

    peaks =
      Stream.repeatedly(fn ->
        sample = sample()
        Process.sleep(every)
        sample
      end)
      |> Stream.take_while(fn _sample -> System.monotonic_time(:millisecond) < deadline end)
      |> Enum.reduce(%{}, fn sample, peaks ->
        for {pod, %{used: used, limit: limit}} <- sample do
          assert used <= limit,
                 "#{pod} used #{mib(used)} MiB, over its limit of #{mib(limit)} MiB"
        end

        Map.merge(peaks, sample, fn _pod, peak, now ->
          if now.used > peak.used, do: now, else: peak
        end)
      end)

    assert map_size(peaks) >= length(@components), "no sample of #{inspect(@components)}"

    for {pod, %{used: used, limit: limit}} <- peaks do
      IO.puts("#{pod}: peak #{mib(used)} MiB of #{mib(limit)} MiB")
    end
  end

  # Each telemetry pod's memory now, from the metrics API, beside its container's limit.
  defp sample do
    limits = limits()

    "/apis/metrics.k8s.io/v1beta1/namespaces/#{namespace()}/pods"
    |> raw!()
    |> Map.fetch!("items")
    |> Enum.filter(&Map.has_key?(limits, &1["metadata"]["name"]))
    |> Map.new(fn pod ->
      name = pod["metadata"]["name"]
      used = pod["containers"] |> Enum.map(&bytes(&1["usage"]["memory"])) |> Enum.sum()
      {name, %{used: used, limit: Map.fetch!(limits, name)}}
    end)
  end

  defp limits do
    selector = "app.kubernetes.io/component in (#{Enum.join(@components, ",")})"

    ["-n", namespace(), "get", "pods", "-l", selector, "-o", "json"]
    |> kubectl!()
    |> json()
    |> Map.fetch!("items")
    |> Map.new(fn pod ->
      limit =
        pod["spec"]["containers"]
        |> Enum.map(&bytes(get_in(&1, ["resources", "limits", "memory"])))
        |> Enum.sum()

      {pod["metadata"]["name"], limit}
    end)
  end

  defp raw!(path), do: ["get", "--raw", path] |> kubectl!() |> json()

  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  # A Kubernetes quantity of memory, in bytes: `512Mi`, `1Gi`, `262144Ki`, `1000000`.
  defp bytes(nil), do: flunk("a telemetry container has no memory limit")

  defp bytes(quantity) do
    {amount, unit} = Integer.parse(quantity)

    amount *
      %{
        "" => 1,
        "Ki" => 1024,
        "Mi" => 1024 ** 2,
        "Gi" => 1024 ** 3,
        "k" => 1000,
        "M" => 1000 ** 2,
        "G" => 1000 ** 3
      }[unit]
  end

  defp mib(bytes), do: div(bytes, 1024 ** 2)
end
