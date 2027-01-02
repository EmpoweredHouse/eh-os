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

  @components [
    "telemetry-collector",
    "telemetry-platform-collector",
    "telemetry-store",
    "telemetry-platform-store",
    "telemetry-security-store",
    "telemetry-store-proxy"
  ]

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

    # Every minute, or ten samples in a shorter run; one at the start and one at the end.
    every = min(60_000, max(div(total, 10), 1_000))
    deadline = System.monotonic_time(:millisecond) + total
    restarts = restarts()

    peaks = watch(deadline, every, %{}, 0)

    assert Map.keys(peaks) |> Enum.sort() == Enum.sort(@components),
           "no sample of #{inspect(@components -- Map.keys(peaks))}"

    # A container killed at its limit is never sampled above it: it shows as a restart.
    assert restarts() == restarts,
           "a telemetry container restarted during the run: #{inspect(restarts())}, from " <>
             inspect(restarts)

    for {component, %{used: used, limit: limit}} <- peaks do
      IO.puts("#{component}: peak #{mib(used)} MiB of #{mib(limit)} MiB")
    end
  end

  # Samples until the deadline, keeping each component's peak; a sample the metrics API does not
  # answer is skipped, but not three in a row.
  defp watch(deadline, every, peaks, missed) do
    {peaks, missed} =
      case sample() do
        {:ok, sample} ->
          for {component, %{used: used, limit: limit}} <- sample do
            assert used <= limit,
                   "#{component} used #{mib(used)} MiB, over its limit of #{mib(limit)} MiB"
          end

          {Map.merge(peaks, sample, fn _component, peak, now ->
             if now.used > peak.used, do: now, else: peak
           end), 0}

        {:error, reason} when missed < 2 ->
          IO.puts("a sample was missed: #{reason}")
          {peaks, missed + 1}

        {:error, reason} ->
          flunk("three samples in a row were missed, the last: #{reason}")
      end

    if System.monotonic_time(:millisecond) >= deadline do
      peaks
    else
      Process.sleep(min(every, max(deadline - System.monotonic_time(:millisecond), 0)))
      watch(deadline, every, peaks, missed)
    end
  end

  # Each telemetry component's memory now, summed over its pods, from the metrics API, beside the
  # sum of its containers' limits.
  defp sample do
    with {:ok, pods} <- pods(),
         {:ok, metrics} <-
           kubectl_json([
             "get",
             "--raw",
             "/apis/metrics.k8s.io/v1beta1/namespaces/#{namespace()}/pods"
           ]) do
      used =
        Map.new(metrics["items"], fn pod ->
          {pod["metadata"]["name"],
           pod["containers"] |> Enum.map(&bytes(&1["usage"]["memory"])) |> Enum.sum()}
        end)

      sample =
        pods
        |> Enum.group_by(& &1.component)
        |> Map.new(fn {component, pods} ->
          {component,
           %{
             used: pods |> Enum.map(&Map.get(used, &1.name, 0)) |> Enum.sum(),
             limit: pods |> Enum.map(& &1.limit) |> Enum.sum()
           }}
        end)

      {:ok, sample}
    end
  end

  # The telemetry pods: each its name, component and the sum of its containers' memory limits.
  defp pods do
    selector = "app.kubernetes.io/component in (#{Enum.join(@components, ",")})"

    with {:ok, pods} <-
           kubectl_json(["-n", namespace(), "get", "pods", "-l", selector, "-o", "json"]) do
      {:ok,
       Enum.map(pods["items"], fn pod ->
         %{
           name: pod["metadata"]["name"],
           component: pod["metadata"]["labels"]["app.kubernetes.io/component"],
           limit:
             pod["spec"]["containers"]
             |> Enum.map(&bytes(get_in(&1, ["resources", "limits", "memory"])))
             |> Enum.sum()
         }
       end)}
    end
  end

  # Each telemetry container's restarts, by pod and container.
  defp restarts do
    {:ok, pods} =
      kubectl_json([
        "-n",
        namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component in (#{Enum.join(@components, ",")})",
        "-o",
        "json"
      ])

    for pod <- pods["items"], status <- pod["status"]["containerStatuses"] || [], into: %{} do
      {{pod["metadata"]["name"], status["name"]}, status["restartCount"]}
    end
  end

  defp kubectl_json(args) do
    case kubectl(args) do
      {output, 0} -> {:ok, json(output)}
      {output, _status} -> {:error, String.slice(output, 0, 200)}
    end
  end

  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  # A Kubernetes quantity of memory, in bytes: `512Mi`, `1Gi`, `262144Ki`, `1000000`.
  defp bytes(nil), do: flunk("a telemetry container has no memory limit")

  defp bytes(quantity) do
    [_all, amount, unit] = Regex.run(~r/\A([0-9]+(?:\.[0-9]+)?)([A-Za-z]*)\z/, quantity)
    {amount, ""} = Float.parse(amount)

    factor =
      Map.fetch!(
        %{
          "" => 1,
          "Ki" => 1024,
          "Mi" => 1024 ** 2,
          "Gi" => 1024 ** 3,
          "Ti" => 1024 ** 4,
          "k" => 1000,
          "M" => 1000 ** 2,
          "G" => 1000 ** 3,
          "T" => 1000 ** 4
        },
        unit
      )

    round(amount * factor)
  end

  defp mib(bytes), do: div(bytes, 1024 ** 2)
end
