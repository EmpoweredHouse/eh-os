defmodule Ehos.Operator.EnvironmentController do
  @moduledoc """
  Realises `EhosEnvironment` objects (D-55).

  For each environment it makes what `Ehos.Operator.Environment` lists, in that order: the
  namespace, the `RoleBinding` that gives the operator its rights there, then the limits, the quota
  and the network rules, and the installation's pull credential, read from the file the chart
  mounts, or removed when the installation has none. Once all of them are in place it reports
  `Ready: True`; until then `Ready: False`, with the reason it stopped at. Periodic
  reconciliation, every 30 seconds, tries again.

  An environment carries the operator's finalizer, since what it made lives in another namespace
  and an owner reference cannot cross one. When the object is deleted, the operator deletes the
  namespace, which takes everything in it, and lets the object go once the namespace is gone. Its
  addresses, which are in `ehos-addresses`, go first: those its namespace's uid labels, so
  none of an environment made again under its name. It never deletes a namespace it did not make:
  one that lacks its labels is left, and the object let go.

  Once the namespace is in place, and when the installation runs events, it makes the
  environment's NATS account (`Ehos.Operator.Nats.Accounts`, D-206) and says how that went in the
  condition `EventsAccount`. An ephemeral environment whose account does not fit the server's store
  is `Ready: False` until it does; a production one, or one whose account NATS did not take, is
  ready all the same, since nothing uses the account yet, and the account is tried again at the
  next pass. When the environment is removed, its account goes once its namespace is gone, before
  the object is let go.

  Once its account is in place, it makes the environment's streams and durable consumers from what
  its deployments carry (`Ehos.Operator.Nats.Streams`), and says how that went in the condition
  `EventsStreams`. It records the streams it made in the status, `eventsStreams`; one the server
  lost with its store is made again, and the status (`eventsStreamsLost`), the condition and an
  event say whose, so that a person resets those publishers' relays.

  It then records how each durable consumer takes its messages (`eventsDelivery`,
  `Ehos.Operator.Nats.Delivery`), and says in the condition `EventsDelivery` which consumers are
  stuck, blocked, at risk of missing messages or missed some. A consumer that gains such a problem
  is announced with a warning event. Neither changes `Ready`: the environment's own workloads run.

  The namespace is tied to the object by its uid (D-172): a namespace an earlier object of the same
  name left is not taken over, and the environment is not ready until it is gone. An object deleted
  without the finalizer, or while a pass was still making its namespace, leaves that namespace with
  nothing to take it down: its deletion event takes it down, and `Ehos.Operator.NamespaceController`
  does whatever the event misses.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Condition, Environment, EnvironmentTeardown, Kube, Settings}
  alias Ehos.Operator.Nats.{Accounts, Delivery, Floors, Parking, Streams}

  @finalizer "ehos.empowered.house/environment"
  @environment_uid Environment.environment_uid_label()
  # The streams the server lost, each with when the operator found it so (D-206).
  @lost "eventsStreamsLost"
  # How many of NATS's refusals the condition quotes.
  @refusals_shown 3
  # How many consumers with a problem the delivery condition names.
  @consumers_shown 3
  # The most consumers the status records, as its schema holds it.
  # The API server refuses an event's note over 1 kB: 3 entries of names this long, each with its
  # problem's sentence, and the count of the others fit it.
  @name_bytes 48

  # RBAC takes a moment to see a new RoleBinding, and until it does the operator may not write in
  # the namespace. It asks again this many times, this far apart, before leaving it to the next
  # reconciliation.
  @binding_attempts 5
  @binding_retry_ms 1_000

  # A deleted environment is handled before anything else, whatever its generation.
  step(:finalize)
  # Skips a change it has already seen, and records the generation it saw.
  step(Bonny.Pluggable.SkipObservedGenerations)
  step(:handle_event)

  @doc "The finalizer every `EhosEnvironment` carries while the operator holds what it made."
  @spec finalizer() :: String.t()
  def finalizer, do: @finalizer

  @doc false
  @spec finalize(Axn.t(), keyword()) :: Axn.t()
  def finalize(%Axn{action: action, resource: %{"metadata" => metadata}} = axn, _opts)
      when action in [:add, :modify, :reconcile] and is_map_key(metadata, "deletionTimestamp") do
    if @finalizer in List.wrap(metadata["finalizers"]) do
      axn |> remove() |> Pluggable.Token.halt()
    else
      Pluggable.Token.halt(axn)
    end
  end

  def finalize(axn, _opts), do: axn

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    name = axn.resource["metadata"]["name"]

    result =
      with {:ok, axn} <- hold(axn),
           {:ok, settings} <- settings(),
           {:ok, quota, limits, applied} <-
             Environment.resources(axn.resource["spec"] || %{}, settings),
           :ok <- make_namespace(axn.conn, name, axn.resource),
           :ok <- make_role_binding(axn.conn, name, settings),
           :ok <- apply_contents(axn.conn, Environment.contents(name, settings, quota, limits)),
           :ok <- retired(axn.conn, name) do
        # The quota is in place from here, whatever the pull credential does (#1013's review).
        realised(axn, applied, pull_credential(axn.conn, name, settings))
      else
        {:error, reason, message} -> {:error, axn, reason, message, nil}
      end

    {result, account} = with_account(result)
    streams = streams(result, account)

    case result do
      {:ok, axn, applied} ->
        axn
        |> ready(
          "True",
          "Realised",
          "The environment's namespace, quota and network rules are in place." <>
            dropped(applied.dropped)
        )
        |> clamped(applied.held)
        |> account_condition(account)
        |> streams_status(streams)
        |> without_storage()
        |> announce(action)

      {:error, axn, reason, message, applied} ->
        Logger.warning("Environment #{name} is not realised: #{reason}: #{message}")

        axn
        |> ready("False", reason, message)
        |> then(&if(applied, do: clamped(&1, applied.held), else: not_clamped(&1)))
        |> account_condition(account)
        |> streams_status(streams)
        |> without_storage()
        |> announce(action, reason: reason, message: message)
    end
  end

  # D-172: an object deleted without the finalizer, or while a pass was making its namespace, leaves
  # the namespace with nothing to take it down. Its uid label says whether it is this object's.
  def handle_event(%Axn{action: :delete, resource: %{"metadata" => metadata}} = axn, _opts) do
    %{"name" => name, "uid" => uid} = metadata
    namespace = Environment.namespace_name(name)
    # #2300: nothing is left to read the floors of its consumers; #2347: nor to write them back.
    Floors.forget(Floors, uid)

    case Kube.current().get(axn.conn, "v1", "Namespace", nil, namespace) do
      {:ok, %{"metadata" => %{"labels" => %{@environment_uid => ^uid}}} = existing} ->
        EnvironmentTeardown.left_behind(axn.conn, existing)

      {:error, reason} when reason != :not_found ->
        Logger.warning("Environment #{name}: cannot read #{namespace}: #{describe(reason)}")

      _none_of_its_own ->
        :ok
    end

    axn
  end

  # D-206: the account is made once everything else is; an ephemeral environment with no room for
  # it waits.
  defp with_account({:ok, axn, applied} = realised),
    do: waits_for_room(realised, axn.resource["spec"]["type"], account(axn), applied)

  defp with_account(not_realised), do: {not_realised, :skipped}

  defp waits_for_room({:ok, axn, _applied}, "ephemeral", {:no_room, message} = account, applied),
    do: {{:error, axn, "NoRoomForEvents", message, applied}, account}

  defp waits_for_room(realised, _type, account, _applied), do: {realised, account}

  defp account(axn) do
    case Settings.current().nats() do
      nil -> :off
      nats -> Accounts.ensure(axn.conn, axn.resource, nats, DateTime.utc_now())
    end
  end

  defp account_condition(axn, account) when account in [:off, :skipped], do: axn

  defp account_condition(axn, :ok),
    do:
      condition(
        axn,
        "EventsAccount",
        "True",
        "Made",
        "The environment's account on the server for events is in place."
      )

  defp account_condition(axn, {:no_room, message}),
    do: condition(axn, "EventsAccount", "False", "NoRoom", message)

  defp account_condition(axn, {:error, message}) do
    Logger.warning("Environment #{axn.resource["metadata"]["name"]}: no account: #{message}")

    condition(
      axn,
      "EventsAccount",
      "False",
      "NotMade",
      "The environment's account for events is not made: #{message}. The operator tries again."
    )
  end

  # D-206: the streams and consumers once the account is in place; nothing of them otherwise, and
  # what the status recorded stays.
  defp streams({:ok, axn, _applied}, :ok), do: streams(axn)
  defp streams(_result, _account), do: :skipped

  defp streams(axn) do
    name = axn.resource["metadata"]["name"]

    with {:ok, deployments} <- deployments(axn.conn, name) do
      Streams.ensure(
        axn.conn,
        axn.resource,
        deployments,
        Settings.current().nats(),
        DateTime.utc_now(),
        floors: Floors
      )
    end
  end

  # The environment's deployments, by its label, each also naming it in its spec.
  defp deployments(conn, name) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Environment.environment_label() => name}
         ) do
      {:ok, deployments} ->
        {:ok, Enum.filter(deployments, &(get_in(&1, ["spec", "environment"]) == name))}

      {:error, reason} ->
        {:error, "cannot list the environment's deployments: #{describe(reason)}"}
    end
  end

  defp streams_status(axn, :skipped), do: axn

  defp streams_status(axn, {:ok, result}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    lost = lost(axn.resource, result, now)

    axn
    |> Axn.update_status(fn status ->
      status
      |> Map.put(Streams.recorded_field(), result.streams)
      |> Map.put(Streams.awaited_field(), awaited(result))
      |> put_lost(lost)
    end)
    |> streams_condition(result.refused, streams_message(result, lost))
    |> lost_event(result.lost)
    |> delivery_status(result)
    |> parked_status(result.parking)
  end

  defp streams_status(axn, {:error, message}) do
    axn
    |> streams_condition([message], "")
    |> delivery_status(%{delivery: [], unread: [message], in_place: :unknown})
  end

  # #2299: with the records of the consumers in place, no more than the status records of
  # consumers: what `Delivery.recorded/0` counts the status's room for. #2316: past it, as when
  # grants name more consumers than the account holds, those that waited longest keep their times,
  # and a pass that writes fewer drops the latest first.
  defp awaited(result) do
    result.awaited
    |> Enum.sort_by(&{&1["since"], &1["consumer"]})
    |> Enum.take(max(Delivery.recorded() - result.consumers, 0))
  end

  defp streams_condition(axn, [], message),
    do: condition(axn, "EventsStreams", "True", "Made", message)

  defp streams_condition(axn, refused, message) do
    shown = Enum.take(refused, @refusals_shown)

    more =
      if length(refused) > @refusals_shown,
        do: "; and #{length(refused) - @refusals_shown} more",
        else: ""

    why = Enum.join(shown, "; ") <> more
    Logger.warning("Environment #{axn.resource["metadata"]["name"]}: streams: #{why}")

    condition(
      axn,
      "EventsStreams",
      "False",
      "NotMade",
      String.trim(
        "The environment's streams for events are not all made: #{why}. " <>
          "The operator tries again. #{message}"
      )
    )
  end

  # The losses recorded before, of applications that still publish, and this pass's, at `now`.
  defp lost(resource, result, now) do
    before =
      for %{"stream" => stream} = loss <- get_in(resource, ["status", @lost]) || [],
          stream in result.published and stream not in result.lost,
          do: loss

    Enum.sort_by(before ++ Enum.map(result.lost, &%{"stream" => &1, "at" => now}), & &1["stream"])
  end

  defp put_lost(status, []), do: Map.delete(status, @lost)
  defp put_lost(status, lost), do: Map.put(status, @lost, lost)

  defp streams_message(result, lost) do
    "#{result.streams |> length() |> count("stream")} and " <>
      "#{count(result.consumers, "durable consumer")} are in place." <>
      waiting(result.waiting) <> awaited_message(result) <> lost_message(lost)
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  defp waiting(0), do: ""

  defp waiting(n),
    do: " #{count(n, "consumer")} wait for a publisher that has no stream in the environment."

  defp awaited_message(%{awaited: []}), do: ""

  defp awaited_message(%{awaited: awaited} = result) do
    " The operator has not made or found #{count(length(awaited), "consumer")} yet, " <>
      "and tries again at the next pass." <> unrecorded(length(awaited) - length(awaited(result)))
  end

  defp unrecorded(0), do: ""

  defp unrecorded(n),
    do:
      " The status has no room to record since when it wants #{n} of them: " <>
        "each starts 5 minutes before the pass that makes it."

  defp lost_message([]), do: ""

  defp lost_message(lost),
    do:
      " The server lost the stream of " <>
        Enum.map_join(lost, ", ", &"#{&1["stream"]} at #{&1["at"]}") <>
        ", which the operator makes again: reset those publishers' relays, so they publish " <>
        "their logs again."

  # Published on any pass: a loss is found by a periodic one.
  defp lost_event(axn, []), do: axn

  defp lost_event(axn, lost) do
    message =
      "The server for events lost the stream of #{Enum.join(lost, ", ")}, which the operator " <>
        "makes again: reset those publishers' relays, so they publish their logs again."

    Logger.warning("Environment #{axn.resource["metadata"]["name"]}: #{message}")
    Axn.failure_event(axn, reason: "StreamsLost", message: message)
  end

  # D-206 (#2107): how each durable consumer takes its messages, from what the status recorded on
  # the pass before.
  # A consumer in place that NATS said nothing of on this pass keeps what the status recorded of
  # it, so neither its problems nor the time they began are lost to a pass that could not read it.
  # A pass that could not tell what is in place keeps every record. Neither is ever more than the
  # status holds: an account has no more consumers than that, nor did the pass before.
  defp delivery_status(axn, result) do
    previous = get_in(axn.resource, ["status", Delivery.field()]) || []
    read = Delivery.records(result.delivery, previous, DateTime.utc_now())
    names = MapSet.new(read, & &1["consumer"])

    kept =
      if result.unread == [],
        do: [],
        else: Enum.filter(previous, &kept?(&1["consumer"], names, result.in_place))

    # No account has more consumers than the status records (`Ehos.Operator.Nats.Settings`).
    records =
      (read ++ kept)
      |> Enum.sort_by(& &1["consumer"])
      |> Enum.take(Delivery.recorded())

    axn
    |> Axn.update_status(&Map.put(&1, Delivery.field(), records))
    |> delivery_condition(records, result.unread)
    |> delivery_event(Delivery.new_problems(records, previous))
  end

  defp kept?(consumer, read, :unknown), do: not MapSet.member?(read, consumer)

  defp kept?(consumer, read, in_place),
    do: consumer in in_place and not MapSet.member?(read, consumer)

  defp delivery_condition(axn, records, unread) do
    # The gravest first, so the consumers the message names include the one its reason names.
    troubled =
      records
      |> Enum.filter(&(&1["problems"] != []))
      |> Enum.sort_by(&gravity(&1["problems"]))

    case {troubled, unread} do
      {[], []} ->
        condition(
          axn,
          "EventsDelivery",
          "True",
          "Delivering",
          "#{taking(length(records))}."
        )

      {[], [why | _]} ->
        condition(axn, "EventsDelivery", "Unknown", "NotRead", not_read(why))

      {troubled, unread} ->
        gravest = troubled |> Enum.flat_map(& &1["problems"]) |> gravest()
        stale = Enum.map_join(Enum.take(unread, 1), &(" " <> not_read(&1)))

        condition(
          axn,
          "EventsDelivery",
          "False",
          reason(gravest),
          troubled_message(troubled) <> stale
        )
    end
  end

  defp not_read(why),
    do:
      "The operator did not read how every durable consumer takes its messages: #{why}. " <>
        "It reads them again on its next pass."

  defp taking(1), do: "1 durable consumer takes its messages"
  defp taking(n), do: "#{n} durable consumers take their messages"

  defp more_troubled(1), do: "1 more consumer has a problem."
  defp more_troubled(n), do: "#{n} more consumers have a problem."

  # An event's or an engine consumer's name may take 255 bytes: each is cut to what lets 3
  # entries, each with its problem, fit an event's note.
  defp short(name) when byte_size(name) <= @name_bytes, do: name

  defp short(name) do
    name
    |> String.graphemes()
    |> Enum.reduce_while("", fn grapheme, kept ->
      if byte_size(kept) + byte_size(grapheme) > @name_bytes - 3,
        do: {:halt, kept},
        else: {:cont, kept <> grapheme}
    end)
    |> Kernel.<>("...")
  end

  defp more_problems(n) when n <= 0, do: ""
  defp more_problems(1), do: " 1 more problem is in the status."
  defp more_problems(n), do: " #{n} more problems are in the status."

  defp gravity(problems), do: Enum.find_index(Delivery.problems(), &(&1 in problems))

  defp gravest(problems), do: Enum.find(Delivery.problems(), &(&1 in problems))

  defp reason("missed"), do: "Missed"
  defp reason("blocked"), do: "Blocked"
  defp reason("atRisk"), do: "AtRisk"
  defp reason("stuck"), do: "Stuck"

  defp troubled_message(troubled) do
    shown = troubled |> Enum.take(@consumers_shown) |> Enum.map_join(" ", &consumer_message/1)

    more =
      if length(troubled) > @consumers_shown,
        do: " #{more_troubled(length(troubled) - @consumers_shown)}",
        else: ""

    shown <> more
  end

  # Which application takes which event, how many of its messages wait, and each of its problems.
  defp consumer_message(record) do
    "#{record["application"]} takes #{record["event"]} through #{record["engineConsumer"]}: " <>
      "#{record["waiting"]} waiting, #{record["unacknowledged"]} not acknowledged, " <>
      "#{record["redelivered"]} delivered again." <>
      since_message(record["since"]) <>
      Enum.map_join(record["problems"], "", &(" " <> problem_message(&1, record)))
  end

  defp since_message(nil), do: ""
  defp since_message(since), do: " The oldest message not acknowledged waits since #{since}."

  defp problem_message("missed", record),
    do:
      "By #{record["missedAt"]}, the stream had dropped a message that it did not acknowledge: " <>
        "reset the relay of the publisher, so that it publishes its log again."

  defp problem_message("blocked", _record),
    do: "It delivers nothing more until the subscriber acknowledges a message."

  defp problem_message("atRisk", _record),
    do: "The stream drops a message that it did not acknowledge soon, at its limits."

  defp problem_message("stuck", _record),
    do: "Its oldest message waits for an acknowledgement for 5 minutes or more."

  # Published when a consumer gains a problem; one that persists is in the status.
  defp delivery_event(axn, []), do: axn

  defp delivery_event(axn, new) do
    gravest = new |> Enum.map(&elem(&1, 1)) |> gravest()

    # Without the counts, which move from pass to pass: the status has them. As few consumers as
    # the condition names, for the API server refuses an event's note over 1 kB.
    message =
      new
      |> Enum.take(@consumers_shown)
      |> Enum.map_join(" ", fn {record, problem} ->
        "#{short(record["application"])} takes #{short(record["event"])} through " <>
          "#{short(record["engineConsumer"])}: #{problem_message(problem, record)}"
      end)
      |> Kernel.<>(more_problems(length(new) - @consumers_shown))

    Logger.warning("Environment #{axn.resource["metadata"]["name"]}: #{message}")
    Axn.failure_event(axn, reason: "Events" <> reason(gravest), message: message)
  end

  # D-216: what is parked, said in the condition `EventsParked`, and each message parked in the pass
  # announced with a warning event.
  defp parked_status(axn, nil), do: axn

  # The parking streams went with the last publisher, once nothing was parked in them. The
  # requests in the spec stay done, should a publisher come back.
  defp parked_status(axn, :none) do
    requests = get_in(axn.resource, ["spec", Parking.requests_field()]) || []
    done = for %{"id" => id} when is_binary(id) <- requests, do: id

    axn
    |> Axn.update_status(&Map.put(&1, Parking.field(), %{"handled" => done}))
    |> condition("EventsParked", "True", "NothingParked", "No message is parked.")
  end

  defp parked_status(axn, %{status: status, parked: parked}) do
    axn
    |> Axn.update_status(&Map.put(&1, Parking.field(), status))
    |> parked_condition(status)
    |> parked_event(parked)
  end

  defp parked_condition(axn, %{"count" => 0, "full" => false, "unseen" => 0, "lost" => []}),
    do: condition(axn, "EventsParked", "True", "NothingParked", "No message is parked.")

  defp parked_condition(axn, status) do
    lost = length(status["lost"])

    {reason, first} =
      cond do
        status["full"] ->
          {"Full",
           "The stream of parked messages is full: deliver them again or drop them, so that " <>
             "the operator can park more."}

        lost > 0 ->
          {"Lost", lost(status["lost"])}

        status["unseen"] > 0 ->
          {"Unseen",
           "The operator did not record #{count(status["unseen"], "parked message")}: reset " <>
             "the relays of the publishers."}

        true ->
          {"Parked", ""}
      end

    n = status["count"]

    parked =
      if n == 0,
        do: "",
        else:
          "#{count(n, "message")} parked: deliver #{them(n)} again once the subscriber takes " <>
            "#{them(n)}, or drop #{them(n)}."

    condition(axn, "EventsParked", "False", reason, String.trim("#{first} #{parked}"))
  end

  # #2124: a message whose copy NATS would not keep has its reason, and a relay's reset would
  # publish it again only to lose it again.
  defp lost(entries) do
    {refused, dropped} = Enum.split_with(entries, &is_binary(&1["reason"]))
    {dropped, refused} = {length(dropped), length(refused)}

    [
      dropped > 0 &&
        "#{count(dropped, "message")} left #{its(dropped)} stream before the operator parked " <>
          "#{them(dropped)}: reset the relay of #{its(dropped)} publisher.",
      refused > 0 &&
        "NATS did not keep the copy of #{count(refused, "message")}: the list of lost " <>
          "messages gives the reason."
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp its(1), do: "its"
  defp its(_n), do: "their"

  defp them(1), do: "it"
  defp them(_n), do: "them"

  defp parked_event(axn, []), do: axn

  # Each name and id shortened, as in `delivery_event/2`: the API server refuses a note over 1 kB.
  defp parked_event(axn, parked) do
    message =
      parked
      |> Enum.take(@consumers_shown)
      |> Enum.map_join(" ", fn entry ->
        "#{short(entry["application"])} did not take #{short(entry["event"])} " <>
          "#{short(entry["id"])} through #{short(entry["engineConsumer"])} after " <>
          "#{entry["deliveries"]} deliveries: it is parked."
      end)

    more =
      if length(parked) > @consumers_shown,
        do: " #{count(length(parked) - @consumers_shown, "more message")} parked.",
        else: ""

    Logger.warning("Environment #{axn.resource["metadata"]["name"]}: #{message}#{more}")
    Axn.failure_event(axn, reason: "EventsParked", message: message <> more)
  end

  # The account's storage and its revoked users have one writer each, `Ehos.Operator.Nats.Accounts`,
  # under its lock: the status this pass writes leaves them out, or it would take them over with the
  # values it read when it began.
  defp without_storage(axn),
    do:
      Axn.update_status(
        axn,
        &Map.drop(&1, [Accounts.storage_field(), Accounts.revoked_field()])
      )

  defp realised(axn, applied, :ok), do: {:ok, axn, applied}

  defp realised(axn, applied, {:error, reason, message}),
    do: {:error, axn, reason, message, applied}

  # Adds the finalizer the first time the operator sees the environment.
  defp hold(%Axn{resource: resource} = axn) do
    finalizers = List.wrap(resource["metadata"]["finalizers"])

    if @finalizer in finalizers do
      {:ok, axn}
    else
      case Kube.current().put_finalizers(axn.conn, resource, [@finalizer | finalizers]) do
        :ok ->
          {:ok, put_in(axn.resource["metadata"]["finalizers"], [@finalizer | finalizers])}

        {:error, reason} ->
          {:error, "FinalizerNotAdded", describe(reason)}
      end
    end
  end

  defp settings do
    case Settings.current().environment() do
      %Environment{} = settings -> {:ok, settings}
      nil -> {:error, "NotConfigured", "The operator has no settings for environments."}
    end
  end

  # The namespace is created once and never changed (D-55). One that exists already must be the
  # operator's own for this object, or the environment is not realised there: one an earlier
  # object of its name left is deleted once that object is gone (D-172).
  defp make_namespace(conn, name, %{"metadata" => %{"uid" => uid}, "spec" => %{"type" => type}}) do
    case Kube.current().create(conn, Environment.namespace(name, uid, type)) do
      :ok -> :ok
      {:error, :already_exists} -> existing_namespace(conn, name, uid)
      {:error, reason} -> {:error, "NamespaceNotCreated", describe(reason)}
    end
  end

  defp existing_namespace(conn, name, uid) do
    namespace = Environment.namespace_name(name)

    case Kube.current().get(conn, "v1", "Namespace", nil, namespace) do
      {:ok, existing} -> usable(existing, name, uid, namespace)
      {:error, reason} -> {:error, "NamespaceUnreadable", describe(reason)}
    end
  end

  defp usable(existing, name, uid, namespace) do
    cond do
      not Environment.ours?(existing, name, uid) ->
        {:error, "NamespaceTaken",
         "The namespace #{namespace} exists and is not this environment's."}

      is_map_key(existing["metadata"], "deletionTimestamp") ->
        {:error, "NamespaceTerminating", "The namespace #{namespace} is still being deleted."}

      true ->
        :ok
    end
  end

  # A rule an earlier release wrote and this one does not: deleted after the rules that replace it
  # are in place, and not found on every pass after that.
  defp retired(conn, name) do
    namespace = Environment.namespace_name(name)

    Enum.reduce_while(Environment.retired_policies(), :ok, fn policy, :ok ->
      case Kube.current().delete(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, policy) do
        result when result in [:ok, {:error, :not_found}] ->
          {:cont, :ok}

        {:error, reason} ->
          {:halt, {:error, "NotApplied", "NetworkPolicy #{policy}: #{describe(reason)}"}}
      end
    end)
  end

  defp make_role_binding(conn, name, settings) do
    case Kube.current().create(conn, Environment.role_binding(name, settings)) do
      result when result in [:ok, {:error, :already_exists}] -> :ok
      {:error, reason} -> {:error, "RoleBindingNotCreated", describe(reason)}
    end
  end

  defp apply_contents(conn, manifests), do: apply_contents(conn, manifests, @binding_attempts)

  defp apply_contents(_conn, [], _attempts), do: :ok

  defp apply_contents(conn, [manifest | rest] = manifests, attempts) do
    case Kube.current().apply(conn, manifest) do
      :ok ->
        apply_contents(conn, rest, attempts)

      # The binding made a moment ago may not be seen yet: RBAC's refusal, which says the user
      # "cannot" do it. An admission policy's refusal is final and is not asked again.
      {:error, {:forbidden, message}} when attempts > 1 ->
        if message =~ " cannot " do
          Process.sleep(@binding_retry_ms)
          apply_contents(conn, manifests, attempts - 1)
        else
          {:error, "NotApplied",
           "#{manifest["kind"]} #{manifest["metadata"]["name"]}: #{message}"}
        end

      {:error, reason} ->
        {:error, "NotApplied",
         "#{manifest["kind"]} #{manifest["metadata"]["name"]}: #{describe(reason)}"}
    end
  end

  # D-55: the operator may read no Secret in ehos-system, so the credential reaches it as a file,
  # read again on every pass, so a rotated credential reaches every environment. Without one, a copy
  # made before is removed, so a credential taken away is not kept.
  defp pull_credential(conn, name, %Environment{pull_credential: nil}) do
    namespace = Environment.namespace_name(name)
    secret = Environment.pull_secret_name()

    case Kube.current().get(conn, "v1", "Secret", namespace, secret) do
      {:error, :not_found} ->
        :ok

      # Only a copy the operator made: its labels say so.
      {:ok, copy} ->
        if Environment.ours?(copy, name), do: pull_deleted(conn, namespace, secret), else: :ok

      {:error, reason} ->
        {:error, "PullCredentialNotApplied", describe(reason)}
    end
  end

  # The path is EHOS_PULL_CREDENTIAL_FILE, which the chart sets to the file it mounts, never input
  # from a request or an object.
  # sobelow_skip ["Traversal.FileModule"]
  defp pull_credential(conn, name, %Environment{pull_credential: path}) do
    with {:ok, document} <- File.read(path),
         {:ok, %{"auths" => auths}} when is_map(auths) <- Jason.decode(document),
         :ok <- pull_secret_free(conn, name) do
      pull_secret_applied(conn, name, document)
    else
      {:error, "PullCredentialNotApplied", _message} = refused -> refused
      {:error, %Jason.DecodeError{}} -> unreadable(path)
      {:error, reason} when is_atom(reason) -> unreadable(path, :file.format_error(reason))
      _no_auths -> unreadable(path)
    end
  end

  defp pull_secret_applied(conn, name, document) do
    case Kube.current().apply(conn, Environment.pull_secret(name, document)) do
      :ok -> :ok
      {:error, reason} -> {:error, "PullCredentialNotApplied", describe(reason)}
    end
  end

  # A server-side apply would take over a Secret of that name someone else made, and replace its
  # credential: only one absent, or the operator's, is written.
  defp pull_secret_free(conn, name) do
    namespace = Environment.namespace_name(name)
    secret = Environment.pull_secret_name()

    case Kube.current().get(conn, "v1", "Secret", namespace, secret) do
      {:error, :not_found} ->
        :ok

      {:ok, copy} ->
        if Environment.ours?(copy, name),
          do: :ok,
          else:
            {:error, "PullCredentialNotApplied",
             "#{secret} in #{namespace} is not the operator's, so it is left as it is."}

      {:error, reason} ->
        {:error, "PullCredentialNotApplied", describe(reason)}
    end
  end

  defp pull_deleted(conn, namespace, secret) do
    case Kube.current().delete(conn, "v1", "Secret", namespace, secret) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, reason} -> {:error, "PullCredentialNotApplied", describe(reason)}
    end
  end

  defp unreadable(path, why \\ "it is not a .dockerconfigjson document with auths"),
    do:
      {:error, "PullCredentialNotApplied", "The pull credential #{path} cannot be used: #{why}."}

  # Deletes the namespace, and lets the object go once it is gone. While it is being deleted, the
  # next reconciliation looks again.
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    name = resource["metadata"]["name"]
    namespace = Environment.namespace_name(name)

    case Kube.current().get(conn, "v1", "Namespace", nil, namespace) do
      # Deleted without it, its addresses are still found by its name, once no deployment of it is
      # left to write one: none of another environment of that name can be there yet, while this
      # one is being let go.
      {:error, :not_found} ->
        gone(axn, name)

      {:ok, existing} ->
        cond do
          # D-206: its account goes all the same; the namespace of that name is not its own.
          not Environment.ours?(existing, name, resource["metadata"]["uid"]) ->
            released_after_account(axn)

          is_map_key(existing["metadata"], "deletionTimestamp") ->
            axn

          EnvironmentTeardown.deployments_left?(conn, name) ->
            axn

          true ->
            torn_down(axn, name, existing)
        end

      {:error, reason} ->
        Logger.warning("Environment #{name}: cannot read #{namespace}: #{describe(reason)}")
        axn
    end
  end

  defp gone(axn, name) do
    cond do
      EnvironmentTeardown.deployments_left?(axn.conn, name) -> axn
      EnvironmentTeardown.addresses_removed(axn.conn, name, nil) != :ok -> axn
      account_removed(axn) == :ok -> release(axn)
      true -> axn
    end
  end

  defp released_after_account(axn),
    do: if(account_removed(axn) == :ok, do: release(axn), else: axn)

  # D-206: its account, with its streams, before the object is let go.
  defp account_removed(%Axn{resource: %{"metadata" => metadata}} = axn),
    do: EnvironmentTeardown.account_removed(axn.conn, metadata["name"], metadata["uid"])

  # Logged, not an event: the pipeline halts here, and a halted one publishes no events. The object
  # is let go at the next pass, once the namespace is gone.
  defp torn_down(axn, name, existing) do
    _done = EnvironmentTeardown.torn_down(axn.conn, name, existing)
    axn
  end

  defp release(%Axn{resource: resource} = axn) do
    finalizers = List.delete(List.wrap(resource["metadata"]["finalizers"]), @finalizer)

    case Kube.current().put_finalizers(axn.conn, resource, finalizers) do
      result when result in [:ok, {:error, :not_found}] ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Cannot remove the finalizer of #{resource["metadata"]["name"]}: #{describe(reason)}"
        )

        axn
    end
  end

  # D-143: a spec above the ceiling is applied at the ceiling's values, and its status says so, since
  # the namespace then holds less than EHOS recorded for it, until the quota is set again. Said only
  # once the namespace holds it: a pass that stopped before the quota was applied says nothing of
  # what it holds.
  defp clamped(axn, []),
    do:
      condition(
        axn,
        "QuotaClamped",
        "False",
        "WithinCeiling",
        "The quota and limits are applied as the spec names them."
      )

  defp clamped(axn, held),
    do:
      condition(
        axn,
        "QuotaClamped",
        "True",
        "AboveCeiling",
        "Applied within the installation's ceiling: #{Enum.join(held, "; ")}."
      )

  defp not_clamped(axn),
    do:
      condition(
        axn,
        "QuotaClamped",
        "Unknown",
        "NotApplied",
        "The quota and limits were not applied on this pass; the Ready condition says why."
      )

  # D-143: a CPU limit from limits made before EHOS refused one is left out, which is no matter of
  # the ceiling (#1013's review).
  defp dropped([]), do: ""
  defp dropped(dropped), do: " Left out: #{Enum.join(dropped, "; ")}."

  defp ready(axn, status, reason, message),
    do: condition(axn, "Ready", status, reason, message)

  defp condition(axn, type, status, reason, message) do
    condition = %{
      "type" => type,
      "status" => status,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    Axn.update_status(axn, fn status ->
      Map.put(
        status,
        "conditions",
        Condition.put(Map.get(status, "conditions", []), condition, now)
      )
    end)
  end

  # An event marks a change the operator has seen. Periodic reconciliation changes nothing, and an
  # event for every pass would bury the ones that matter.
  # A failure that persists is in the status; its event was published when it was first seen.
  defp announce(axn, action, failure \\ nil)
  defp announce(axn, :reconcile, _failure), do: axn

  defp announce(axn, _action, nil),
    do: Axn.success_event(axn, reason: "Realised", message: "The environment is in place.")

  defp announce(axn, _action, failure), do: Axn.failure_event(axn, failure)

  defp describe(reason), do: Ehos.Cluster.describe(reason)
end
