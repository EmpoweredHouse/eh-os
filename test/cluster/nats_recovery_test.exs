defmodule Ehos.Cluster.NatsRecoveryTest do
  # #2530: a durable consumer that the operator made again at once for a grant ahead of its clock
  # (D-228, item 5) starts at the grant's time, which NATS reads only to choose the first message
  # when it makes the consumer: the next one published (D-231). This shows that NATS keeps that
  # start when it recovers the consumer after a restart, though the consumer has delivered
  # nothing and its start time is still ahead: it does not choose again from the time, which would
  # skip what was published since the remake.
  #
  # Not async: it restarts the chart's NATS server, which every other module that publishes or
  # reads events uses. It puts the server back, ready, however it ends.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterNatsStreams

  alias Ehos.Operator.Nats.Streams

  @moduletag :tmp_dir
  @moduletag evidence: "D-231"
  # Eight waits of up to 180 s each, the server's restart, and what a failed one prints, fit in
  # it. The grant ahead is 30 minutes ahead, so the clocks never reach it while the test runs.
  @moduletag timeout: :timer.minutes(25)

  @system ["-n", "ehos-system"]
  @nats "statefulset/ehos-nats"

  setup c do
    environment = "cluster-test-recovery-#{System.unique_integer([:positive])}"
    governance = service_account("governance")

    kubectl!(
      ["--as", governance, "-n", namespace(), "apply", "-f"] ++
        [write!(environment(environment), c.tmp_dir)]
    )

    on_exit(fn ->
      for application <- ["billing", "clinic"] do
        kubectl(
          ["-n", namespace(), "delete", "ehosdeployment", "#{application}-#{environment}"] ++
            ["--ignore-not-found", "--wait=false"]
        )
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
    end)

    %{environment: environment, governance: governance, image: ehos_image()}
  end

  test "a consumer made again for a grant ahead keeps its start when NATS recovers it after a restart",
       c do
    consumer = Streams.consumer_name("clinic", invoices(), clinic())

    await_seen("#{c.environment}'s account was not made", c, fn ->
      account = condition(c.environment, "EventsAccount")
      {account == "True", account}
    end)

    uid = uid(c.environment)
    first = granted_now(-60)

    apply_events = fn application, events ->
      kubectl!(
        ["--as", c.governance, "-n", namespace(), "apply", "-f"] ++
          [write!(deployment(application, c.environment, c.image, events), c.tmp_dir)]
      )
    end

    apply_events.("billing", %{
      "publishes" => [%{"name" => invoices(), "fields" => ["invoice_id"]}]
    })

    apply_events.("clinic", clinic_granted(first))

    await_seen("clinic's consumer was not made from its grant", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{first}", seen}
    end)

    # Before the remake: the stream holds 3 messages, so a start chosen again from a time ahead
    # lands after the messages published between the remake and the restart.
    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold the three messages", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{first}", seen}
    end)

    ahead = granted_now(1_800)
    apply_events.("clinic", clinic_granted(ahead))

    await_seen("clinic's consumer was not made again at once from its grant ahead", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 0 #{ahead}", seen}
    end)

    await_seen("clinic's consumer made again does not start at its grant's time", c, fn ->
      seen = consumer_start(uid, consumer)
      {seen == "NATS_START by_start_time #{ahead}", seen}
    end)

    # No one fetches: the consumer has delivered nothing when NATS recovers it.
    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen("clinic's consumer did not hold the three messages published after it", c, fn ->
      seen = consumer_seen(uid, consumer)
      {seen == "NATS_CONSUMER 3 #{ahead}", seen}
    end)

    restarted!(c)

    # A start chosen again from the time ahead would be the stream's next message: 0 pending.
    await_seen(
      "clinic's consumer recovered by NATS lost what was published after the remake",
      c,
      fn ->
        seen = consumer_seen(uid, consumer)
        {seen == "NATS_CONSUMER 3 #{ahead}", seen}
      end
    )

    await_seen("clinic's consumer recovered by NATS does not start at its grant's time", c, fn ->
      seen = consumer_start(uid, consumer)
      {seen == "NATS_START by_start_time #{ahead}", seen}
    end)

    assert uid |> publish() |> last_line() == "NATS_PUBLISHED 3"

    await_seen(
      "clinic's consumer recovered by NATS did not take what was published after",
      c,
      fn ->
        seen = consumer_seen(uid, consumer)
        {seen == "NATS_CONSUMER 6 #{ahead}", seen}
      end
    )
  end

  # Each pod of the NATS server deleted, as a crash or a node's restart leaves it, and the server
  # started again from its volume. Waits until each pod is a new one and ready; however the test
  # ends, the server is ready again before the next module. The pods are named by the
  # StatefulSet, so that no probe pod that copies their labels is taken for one.
  defp restarted!(c) do
    on_exit(fn -> kubectl!(@system ++ ["rollout", "status", "--timeout=5m", @nats]) end)

    replicas = kubectl_stdout!(@system ++ ["get", @nats, "-o", "jsonpath={.spec.replicas}"])
    pods = Enum.map(0..(String.to_integer(replicas) - 1)//1, &"ehos-nats-#{&1}")
    before = Enum.map(pods, &(&1 |> pod() |> List.first()))

    kubectl!(@system ++ ["delete", "pod"] ++ pods ++ ["--wait=true", "--timeout=3m"])

    await_seen("the NATS server's pods did not come back ready", c, fn ->
      now = Enum.map(pods, &pod/1)

      ready? =
        Enum.zip_with(before, now, fn old, seen -> match?([uid, "True"] when uid != old, seen) end)

      {Enum.all?(ready?), now}
    end)
  end

  # The uid of the pod `pod` and the status of its condition Ready, read as `read/1` reads: [] while
  # it is not there, and kubectl's error when the read fails.
  defp pod(pod) do
    jsonpath = ~s|jsonpath={.metadata.uid} {.status.conditions[?(@.type=="Ready")].status}|

    (@system ++ ["get", "pod", pod, "--ignore-not-found", "-o", jsonpath])
    |> read()
    |> String.split()
  end
end
