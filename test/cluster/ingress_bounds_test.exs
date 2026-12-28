defmodule Ehos.Cluster.IngressBoundsTest do
  # D-229 (#2470), FM-30: the ingress controller holds at most 64 connections on port 443 from one client
  # address and 280 from all together, and 16 and 64 on port 80; a connection past a bound is
  # closed at once and logged with the address, and the ingress controller stays within its memory.
  #
  # The clients are pods, each with its own address, reaching Traefik through its Service. Each
  # holds plain TCP connections: the bounds count a connection before any TLS or HTTP is read, and
  # Traefik closes one past a bound as soon as it accepts it. A connection is counted refused when
  # Traefik closes it within 2 seconds, and held when it is still open then. The connections carry
  # no streams, so the check of the memory shows that 280 held connections and their refusals fit,
  # not what 280 full HTTP/2 connections cost: D-229's arithmetic, measured in Docker, gives that.
  #
  # In the load tier, whose shard runs on a cluster of its own, and not async: the test fills the
  # total bound, which every other test's connections share.
  use Ehos.ClusterCase, async: false, tier: :cluster_load

  @moduletag evidence: "FM-30"
  @moduletag :tmp_dir
  @moduletag timeout: :timer.minutes(12)

  @traefik "app.kubernetes.io/name=traefik"
  # Go's memory limit in Traefik's container, 90% of its 512Mi.
  @go_limit 460 * 1024 * 1024

  setup do
    ns = "ehos-ingress-bounds-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", ns])
    on_exit(fn -> kubectl(["delete", "namespace", ns, "--wait=false"]) end)

    service =
      kubectl_stdout!([
        "-n",
        "ehos-ingress",
        "get",
        "service",
        "traefik",
        "-o",
        "jsonpath={.spec.clusterIP}"
      ])

    %{ns: ns, service: String.trim(service), since: DateTime.utc_now() |> DateTime.to_iso8601()}
  end

  test "one address holds 64 connections on port 443 and 16 on port 80, and is logged past them",
       %{ns: ns, service: service, since: since, tmp_dir: dir} do
    secure = hold(ns, service, 443, 65, dir)
    assert {secure.held, secure.refused} == {64, 1}, state(since)
    assert refused_in_log?(secure.address, since), state(since)

    plain = hold(ns, service, 80, 17, dir)
    assert {plain.held, plain.refused} == {16, 1}, state(since)
  end

  test "all addresses together hold 280 connections on port 443, within Traefik's memory",
       %{ns: ns, service: service, since: since, tmp_dir: dir} do
    restarts = restarts()
    # The five pods open their connections at the same second, so all are held at once.
    start = System.os_time(:second) + 30

    pods =
      1..5
      |> Enum.map(fn _pod -> Task.async(fn -> hold(ns, service, 443, 64, dir, start) end) end)
      |> Task.await_many(:timer.minutes(3))

    held = pods |> Enum.map(& &1.held) |> Enum.sum()
    refused = pods |> Enum.map(& &1.refused) |> Enum.sum()

    # Other connections to port 443 that the cluster holds, such as a test's pool from this
    # machine, count towards the 280 too, so the pods get at most 280 and at least 280 less the
    # bound of one address.
    assert held + refused == 320

    assert held in (280 - 64)..280,
           "the five pods held #{held} connections together\n" <> state(since)

    assert refused_in_log?("127.0.0.1", since), state(since)

    # D-263: the governance plane counts them from the log store, by the words Traefik writes, and
    # names the bound of all addresses.
    counted = counted(since, refused, System.monotonic_time(:second) + 120)
    shown = fn -> "#{inspect(counted)}\n#{state(since)}\n#{store_failures(since)}" end
    assert is_integer(counted["refused"]), shown.()
    assert counted["refused"] >= refused, shown.()
    assert %{"address" => "all"} = counted["most"], shown.()

    assert peak() < @go_limit, "Traefik's memory peaked at #{div(peak(), 1024 * 1024)} MiB"
    assert restarts() == restarts, state(since)

    # Once they closed, a new address is served.
    assert %{held: 1, refused: 0} = hold(ns, service, 443, 1, dir)
  end

  # What the governance plane reads from the log store, once it holds `refused` refusals or
  # `deadline` has passed: the lines reach the store some seconds late.
  defp counted(since, refused, deadline) do
    counted = governance_eval!("test/support/cluster/alerts.exs", "ALERTS", since: since)

    if (is_integer(counted["refused"]) and counted["refused"] >= refused) or
         System.monotonic_time(:second) > deadline,
       do: counted,
       else: counted(since, refused, deadline)
  end

  # A pod opens `count` connections to Traefik's Service on `port`, from second `start` on where
  # one is given, counts those Traefik closed within 2 seconds, holds the others 20 seconds and
  # says its counts and its own address.
  defp hold(ns, service, port, count, dir, start \\ 0) do
    script = """
    while [ "$(date +%s)" -lt #{start} ]; do sleep 0.2; done
    fds=()
    refused=0
    for _ in $(seq 1 #{count}); do
      if exec {fd}<>"/dev/tcp/#{service}/#{port}"; then fds+=("$fd"); else refused=$((refused + 1)); fi
    done 2>/dev/null
    sleep 2
    held=0
    for fd in "${fds[@]}"; do
      # A held connection times out unread; one Traefik closed reads its end at once.
      read -r -t 0.05 -u "$fd" _
      if [ $? -gt 128 ]; then held=$((held + 1)); else refused=$((refused + 1)); fi
    done
    echo "counted $held $refused $(awk -v h="$HOSTNAME" '$2 == h {print $1}' /etc/hosts)"
    sleep 20
    """

    output = probe(ns, service, port, dir, %{}, script: script)

    case Regex.run(~r/^counted (\d+) (\d+) (\S+)$/m, output) do
      [_line, held, refused, address] ->
        %{held: String.to_integer(held), refused: String.to_integer(refused), address: address}

      nil ->
        flunk("the pod did not say its counts:\n#{output}")
    end
  end

  defp refused_in_log?(address, since) do
    "max number of connections reached for #{address}" in refusals(since)
  end

  defp refusals(since) do
    ["-n", "ehos-ingress", "logs", "-l", @traefik, "--since-time=#{since}", "--tail=-1"]
    |> kubectl_stdout!()
    |> String.split("\n")
    |> Enum.flat_map(&(Regex.run(~r/max number of connections reached for [0-9.]+/, &1) || []))
  end

  # What a failure shows: the ports Traefik's Service sends to, which name the bounds' entrypoints
  # once they are installed, and its last refusals since the test began.
  defp state(since) do
    ports =
      kubectl_stdout!([
        "-n",
        "ehos-ingress",
        "get",
        "service",
        "traefik",
        "-o",
        "jsonpath={range .spec.ports[*]}{.port}->{.targetPort} {end}"
      ])

    last = since |> refusals() |> Enum.take(-20) |> Enum.join("\n")
    "Traefik's Service: #{String.trim(ports)}\nIts last refusals:\n#{last}"
  end

  # Why the governance plane could not read the log store: it asks the same each minute, and says
  # the store's status or error in its log.
  defp store_failures(since) do
    lines =
      ["-n", "ehos-system", "logs", "deployment/ehos-governance", "--since-time=#{since}"]
      |> kubectl_stdout()
      |> elem(0)
      |> String.split("\n")
      |> Enum.filter(&(&1 =~ "the log store"))
      |> Enum.take(-20)

    redacted("What the governance plane said of the log store:\n" <> Enum.join(lines, "\n"))
  end

  defp traefik_pod do
    [
      "-n",
      "ehos-ingress",
      "get",
      "pod",
      "-l",
      @traefik,
      "-o",
      "jsonpath={.items[0].metadata.name}"
    ]
    |> kubectl_stdout!()
    |> String.trim()
  end

  defp peak do
    ["-n", "ehos-ingress", "exec", traefik_pod(), "--", "cat", "/sys/fs/cgroup/memory.peak"]
    |> kubectl_stdout!()
    |> String.trim()
    |> String.to_integer()
  end

  defp restarts do
    [
      "-n",
      "ehos-ingress",
      "get",
      "pod",
      traefik_pod(),
      "-o",
      "jsonpath={.status.containerStatuses[0].restartCount}"
    ]
    |> kubectl_stdout!()
    |> String.trim()
    |> String.to_integer()
  end
end
