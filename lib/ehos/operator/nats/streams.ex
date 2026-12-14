defmodule Ehos.Operator.Nats.Streams do
  @moduledoc """
  An environment's streams and durable consumers, made from what is in force there (D-206): one
  stream for each application whose deployment publishes, and one durable pull consumer for each
  subscribing application, versioned name and engine consumer its deployment is granted. What is
  in force is what the environment's `EhosDeployment` objects carry; the governance plane is never
  asked.

  A pass lists what the account holds, as a user of it, and makes it what is in force: it deletes
  the streams no application publishes on and the consumers no grant names, so that the account's
  limits have room, then makes the streams and consumers that are missing, and changes a stream
  whose limits are not the chart's. A request NATS refuses is said in the result, and the pass goes
  on with the rest, except for consumers: once NATS refuses one, as at the account's limit, the
  rest wait for the next pass. When NATS does not answer, the pass stops there. A consumer that is
  there is kept as it is.

  A pass begins nothing once it has run for 25 seconds: what it did not begin waits for the next
  pass, 30 seconds after the last, and the result says so. A NATS that answers each request slowly
  then holds the pass for 25 seconds and what it had begun at that time: at most three requests
  in turn, as to read a parked message, deliver it again and delete it, each 5 seconds at most.
  The listings of the consumers and the checks of the streams' limits begin only in the first half
  of the time the pass has left once it has listed the streams and deleted those no deployment
  publishes on, in an order that changes with it, so that the rest of the pass makes the consumers
  missing on the streams it listed. A stream it did not list waits for a later pass: the result
  keeps its consumers in place, and says why it did not list them (`unread`). Parking still parks
  what such a consumer did not take: its stream is there.

  D-226: a consumer whose grant has its time, which the governance plane writes beside its engine
  consumer, starts there, or at every message of a stream the pass made, and keeps that time in its
  metadata. One whose metadata names an earlier time was made by a grant revoked since: the pass
  purges its parked copies and makes it again, at its grant's time, as soon as it lists the
  consumer, before it makes any (#2474). A time the operator cannot read, or earlier than the
  metadata's, is refused, and the consumer kept as it is. A later one ahead of its clock by more
  than 1 minute is refused too, and the consumer an earlier grant made is deleted until then. One made before grants had times is kept, and gets the time in its
  metadata. What follows holds for a grant without its time, from a governance plane before D-226.

  A consumer takes every message of a stream that the operator had not recorded, or made in the
  pass, since nothing there is older than the grants that wait for it. On a stream already there, it
  takes the messages of the 5 minutes before the operator first wanted it, and every later one: a
  grant comes in force when its deployment is written, and the next pass of the environment finds
  its consumer missing, so what was published in between reaches it when that pass comes within 5
  minutes, and the inbox drops what it took before. Until the consumer is made, as when NATS
  refuses it or a pass does not reach its stream, the status records when the operator first
  wanted it (`awaited` in the result, `awaited_field/0`), with the uid and generation of the
  deployment that named it. After any change of that deployment's spec, a grant revoked and given
  again or a release alike, the time recorded no longer holds, and the consumer starts 5 minutes
  before the pass that finds it.

  Once the consumers are in place, the pass reads how each takes its messages, and what its
  stream holds (`delivery` in the result, `Ehos.Operator.Nats.Delivery`). A consumer NATS did not
  say this of is left out, and the message says why (`unread`). These reads start only in
  the first 15 seconds of the reads, and a read already under way ends within its own 5, so that a NATS that
  answers slowly holds the pass with them for 20 seconds at most; each pass reads the
  streams and their consumers in another order, so that those it did not read in time are read by
  a later one.

  The environment's status records the streams the account holds after each pass. A recorded
  stream the server no longer holds was lost with its store: it is made again, and the pass says
  whose, so that a person resets those publishers' relays (`lost` in the result).

  A consumer delivers a message ten times, further apart each time, and takes the messages of its
  event and those delivered again to it alone (D-216). The pass keeps the account's two parking
  streams while it has a stream, changes a consumer made before to that, and last parks what a
  consumer did not take and does what people asked of it (`parking` in the result,
  `Ehos.Operator.Nats.Parking`).
  """

  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Delivery, Floors, JetStream, Keys, Parking, Settings}

  # The most messages a consumer hands out before one is acknowledged: the bus proxy fetches far
  # fewer at a time, and a stuck inbox then holds no more than this.
  @max_ack_pending 1_000
  # D-216: how often a message is delivered before it is parked, and how long each delivery waits
  # for its acknowledgement before the next: about 12 hours in all, far inside a stream's 7 days.
  @max_deliver 10
  @backoff_seconds [30, 60, 120, 300, 600, 1_800, 3_600, 7_200, 14_400]
  @nanoseconds 1_000_000_000
  # NATS keeps a consumer in a directory of its name: the longest a file's name may be.
  @max_name 255
  @hashed "_h"
  # How far back from when the operator first wanted it a new consumer on a stream already there
  # starts: more than a pass of the environment, every 30 seconds, and the pass itself take.
  @lookback_seconds 5 * 60
  # D-226: the key of a consumer's metadata that names since when the grant that made it is in
  # force, and how far past the operator's clock a grant's time may be before it is refused.
  @granted_key "ehos_granted"
  @ahead_seconds 60
  # #2127: for how long the reads of how the consumers take their messages may start, as
  # `ensure/6`'s `:delivery_within` sets it: no read begins after it. A read takes at most 5
  # seconds, so a pass of 30 seconds still has room for the rest of its work.
  @delivery_within 15_000
  # #2287: for how long a pass may begin its work, as `ensure/6`'s `:within` sets it: less than the
  # 30 seconds between two passes, and far less than the 5 minutes its NATS user lives.
  @within 25_000
  @late "the time a pass has run out, and the rest waits for the next pass"
  # #2299: the steps before the consumers are made begin their next stream only in this part of
  # the pass, so that a NATS that answers slowly leaves the rest of the pass to make them.
  @first_share 2
  @late_reads "the time a pass has run out"

  @typedoc """
  What a pass found and did: the streams in force, those the account holds, how many consumers are
  in place, how many wait for a publisher with no stream there, the recorded streams the server
  lost, what NATS refused, what it said of each consumer in place, why it said nothing of others,
  and the NATS names of the consumers in place, which the environment's applications want, less
  those NATS said it does not hold and those the pass made, whose records from before are of
  another consumer, and with those of the streams whose consumers the pass did not list. `awaited`
  is each consumer a grant names on a stream there that the pass did not make, with since when
  the operator wants it, for the status (`awaited_field/0`).
  """
  @type result :: %{
          published: [String.t()],
          streams: [String.t()],
          consumers: non_neg_integer(),
          waiting: non_neg_integer(),
          lost: [String.t()],
          refused: [String.t()],
          delivery: [Delivery.facts()],
          unread: [String.t()],
          in_place: [String.t()],
          wanted: [String.t()],
          awaited: [%{String.t() => String.t()}],
          parking: Parking.result() | :none | nil
        }

  @doc """
  Makes the streams and consumers of `environment`, an `EhosEnvironment` as the API server returned
  it, what `deployments`, its `EhosDeployment` objects, carry: `{:ok, result}` once the account was
  read, also when NATS refused some of the pass's requests, which `result.refused` says;
  `{:error, message}` when it could not be read, to try again. `now` is when the pass runs.
  `:within` in `opts` is for how many milliseconds the pass may begin its work, 25 seconds unless
  it says; `:delivery_within`, for how many the reads of the consumers may start, 15 seconds
  unless it says; `:floors`, the `Ehos.Operator.Nats.Floors` that remembers how far each consumer
  had acknowledged its stream, none unless it says.

  An environment that has no stream recorded and nothing in force is not asked about.
  """
  @spec ensure(K8s.Conn.t(), map(), [map()], Settings.t(), DateTime.t(), keyword()) ::
          {:ok, result()} | {:error, String.t()}
  def ensure(conn, environment, deployments, %Settings{} = settings, now, opts \\ []) do
    wanted = wanted(deployments, now)
    recorded = recorded(environment)

    if recorded == [] and wanted.streams == [] and not parked?(environment) do
      {:ok,
       %{
         published: [],
         streams: [],
         consumers: 0,
         waiting: length(wanted.consumers),
         lost: [],
         refused: [],
         delivery: [],
         unread: [],
         in_place: [],
         wanted: Enum.map(wanted.consumers, & &1.name),
         awaited: [],
         parking: nil
       }}
    else
      within =
        {Keyword.get(opts, :within, @within),
         Keyword.get(opts, :delivery_within, @delivery_within)}

      made(conn, environment, {wanted, recorded}, settings, {now, within, opts[:floors]})
    end
  end

  @doc "The status field that records the streams the operator made in an environment."
  @spec recorded_field() :: String.t()
  def recorded_field, do: "eventsStreams"

  @doc """
  The status field that records each consumer a grant names that the operator has not made yet,
  and since when it wants it: the consumer starts minutes before that, when it is made.
  """
  @spec awaited_field() :: String.t()
  def awaited_field, do: "eventsAwaited"

  @doc """
  The NATS name of the durable consumer through which `engine_consumer` of `application` takes
  `event`: the three parts, each with `_` written `__`, `.` written `_d` and `:` written `_c`,
  joined by `_s`, so that two triples never share a name, and none holds a character NATS refuses
  in one. A name longer than NATS keeps is `_h`, the SHA-256 of the three parts in hex, `_`, and
  the start of the long name: no short name starts with `_`.

      iex> Ehos.Operator.Nats.Streams.consumer_name("office", "billing.invoice_issued.v1", "office.ledger:inbox:invoices")
      "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices"
  """
  @spec consumer_name(String.t(), String.t(), String.t()) :: String.t()
  def consumer_name(application, event, engine_consumer) do
    name = Enum.map_join([application, event, engine_consumer], "_s", &escaped/1)

    if byte_size(name) <= @max_name do
      name
    else
      hash =
        :crypto.hash(:sha256, Enum.join([application, event, engine_consumer], "\n"))
        |> Base.encode16(case: :lower)

      binary_part(@hashed <> hash <> "_" <> name, 0, @max_name)
    end
  end

  @doc """
  The stream an event is published on: its publisher's, whose name is the event's first part.
  """
  @spec stream_of(String.t()) :: String.t()
  def stream_of(event), do: event |> String.split(".", parts: 2) |> hd()

  @doc """
  The application whose durable consumer `name` is, as `consumer_name/3` wrote it; nil for a name
  it did not write.
  """
  @spec consumer_application(String.t()) :: String.t() | nil
  def consumer_application(@hashed <> <<_hash::binary-size(64), "_", name::binary>>),
    do: unescaped(name, "")

  def consumer_application(name), do: unescaped(name, "")

  defp unescaped("_s" <> _rest, application), do: application
  defp unescaped("__" <> rest, application), do: unescaped(rest, application <> "_")
  defp unescaped("_d" <> rest, application), do: unescaped(rest, application <> ".")
  defp unescaped("_c" <> rest, application), do: unescaped(rest, application <> ":")
  defp unescaped("_" <> _rest, _application), do: nil

  defp unescaped(<<char::utf8, rest::binary>>, application),
    do: unescaped(rest, application <> <<char::utf8>>)

  defp unescaped(_rest, _application), do: nil

  defp escaped(part) do
    part
    |> String.replace("_", "__")
    |> String.replace(".", "_d")
    |> String.replace(":", "_c")
  end

  # What is in force: the streams of the applications that publish, and a consumer for each
  # subscribing application, name and engine consumer, on its publisher's stream.
  defp wanted(deployments, now) do
    in_force = Enum.reject(deployments, &is_map_key(&1["metadata"], "deletionTimestamp"))

    streams =
      for %{"spec" => %{"application" => application, "publishes" => [_ | _]}} <- in_force,
          uniq: true,
          do: application

    consumers =
      for %{"spec" => %{"application" => application} = spec} = deployment <- in_force,
          %{"name" => event, "consumers" => engine_consumers} = subscription <-
            spec["subscribes"] || [],
          engine_consumer <- engine_consumers do
        name = consumer_name(application, event, engine_consumer)

        %{
          stream: stream_of(event),
          name: name,
          event: event,
          application: application,
          engine_consumer: engine_consumer,
          grant: grant(deployment),
          since: granted_since(subscription, {engine_consumer, name}, now)
        }
      end

    # One deployment per application and environment names a consumer; should two, one waiting
    # time is recorded for its name.
    consumers = Enum.uniq_by(consumers, & &1.name)

    %{streams: Enum.sort(streams), consumers: Enum.sort_by(consumers, & &1.name)}
  end

  # #2316: the deployment that names a consumer, as written: a grant revoked and given again
  # writes it twice, and makes it again when it was deleted between.
  defp grant(%{"metadata" => %{"uid" => uid, "generation" => generation}}),
    do: %{"deployment" => uid, "generation" => generation}

  # D-226: since when the consumer's grant is in force, as the governance plane writes it beside
  # its engine consumer, in whole seconds: nil from a governance plane before it, or why the
  # operator refuses the time, which it cannot read or which is ahead of its clock.
  defp granted_since(subscription, {engine_consumer, name}, now) do
    granted = subscription["granted"]
    granted = if is_list(granted), do: granted, else: []

    case Enum.find(granted, &(is_map(&1) and &1["consumer"] == engine_consumer)) do
      nil -> nil
      %{"since" => since} when is_binary(since) -> granted_at(since, name, now)
      _no_time -> {:refused, unread_grant(name, "no time")}
    end
  end

  defp granted_at(since, name, now) do
    with {:ok, at, _offset} <- DateTime.from_iso8601(since),
         at = whole_second(at),
         false <- DateTime.diff(at, now) > @ahead_seconds do
      at
    else
      {:error, _reason} ->
        {:refused, unread_grant(name, since)}

      true ->
        {:ahead, whole_second(elem(DateTime.from_iso8601(since), 1)),
         "The grant of the durable consumer #{name} starts at #{since}, more than 1 minute " <>
           "after the clock of the operator, so the operator does not make the consumer yet. " <>
           "Make the clocks of the governance plane and the operator agree."}
    end
  end

  defp unread_grant(name, since),
    do:
      "The operator cannot read the time of the grant of the durable consumer #{name}: " <>
        "#{since}. It neither makes nor changes the consumer."

  # A time with a fraction of a second is rounded up, so that a consumer never starts before it.
  defp whole_second(%DateTime{microsecond: {0, _precision}} = at),
    do: DateTime.truncate(at, :second)

  defp whole_second(at), do: at |> DateTime.truncate(:second) |> DateTime.add(1)

  defp recorded(environment) do
    case get_in(environment, ["status", recorded_field()]) do
      streams when is_list(streams) -> streams
      _none -> []
    end
  end

  defp made(conn, %{"metadata" => metadata} = environment, {wanted, recorded}, settings, timing) do
    {now, _within, _floors} = timing

    with {:ok, keys} <- Keys.read(conn, metadata["namespace"]),
         {:ok, ca} <- Nats.ca(conn, metadata["namespace"]) do
      account = Keys.account(keys, metadata["uid"])

      settings
      |> JetStream.as_account(
        ca,
        account,
        now,
        "ehos-streams",
        fn connection ->
          reconciled(connection, environment, {wanted, recorded}, {settings, timing})
        end,
        publishing(wanted)
      )
      |> without_jetstream()
    end
  end

  # Nothing answers an account's JetStream API while the server has not given it JetStream yet:
  # not a sign that its streams are gone.
  defp without_jetstream({:error, :no_jetstream}),
    do: {:error, "nothing in NATS answers the account's JetStream API"}

  defp without_jetstream(result), do: result

  # D-216: the operator's user parks copies, and delivers them again on each consumer's own subject.
  defp publishing(wanted) do
    again = for consumer <- wanted.consumers, uniq: true, do: "#{consumer.event}.again.*"
    Parking.subjects() ++ again
  end

  defp reconciled(connection, environment, {wanted, recorded}, {settings, {now, within, floors}}) do
    {pass_within, delivery_within} = within
    started = System.monotonic_time(:millisecond)
    deadline = started + pass_within

    {term, remembered} = Floors.begin(floors, environment["metadata"]["uid"])

    with {:ok, held} <- JetStream.stream_names(connection) do
      %{held: held, kept: held, made: [], remade: [], consumers: %{}, created: []}
      |> Map.put(:refused, [])
      |> Map.merge(%{
        environment: environment["metadata"]["uid"],
        floors: floors,
        # #2300: what the pass writes of the floors is of this term alone.
        term: term,
        remembered: remembered,
        deadline: deadline,
        first: deadline,
        awaited: awaited(environment, now),
        # D-226: the consumers that get their grant's time in their metadata, by name.
        tagged: %{},
        purged: [],
        # D-226 (#2474): what NATS listed of each consumer in place, by name.
        listed: %{},
        late?: false,
        halted: false,
        delivery: [],
        unread: [],
        parking?: false,
        parked_made?: false,
        absent: [],
        unsettled: []
      })
      |> step(&streams_deleted(&1, connection, wanted, environment))
      |> first_steps(connection, wanted, {settings, now})
      |> step(&parking_put(&1, connection, wanted, settings))
      |> step(&consumers_regranted(&1, connection, wanted))
      |> step(&consumers_made(&1, connection, {wanted, recorded}, now))
      |> delivery_read(connection, wanted, {now, delivery_within})
      |> after_refusal(&consumers_updated(&1, connection))
      |> after_refusal(&parked(&1, connection, environment, wanted, now))
      |> remembered(wanted, floors)
      |> result(wanted, recorded, now)
    end
  end

  # #2299: the listings of the consumers and the checks of the streams' limits share the first
  # half of the time the pass has left once its streams are listed and the old ones deleted, so
  # that a slow listing of the streams starves neither; either may go first, by the pass, so that
  # slow listings starve no check.
  defp first_steps(pass, connection, wanted, {settings, now}) do
    begun = System.monotonic_time(:millisecond)
    pass = %{pass | first: begun + div(max(pass.deadline - begun, 0), @first_share)}
    prune = &step(&1, fn pass -> consumers_pruned(pass, connection, wanted, now) end)
    put = &step(&1, fn pass -> streams_put(pass, connection, wanted, {settings, now}) end)

    if :erlang.phash2(now, 2) == 0,
      do: pass |> prune.() |> put.(),
      else: pass |> put.() |> prune.()
  end

  defp step(%{halted: true} = pass, _fun), do: pass

  defp step(pass, fun),
    do: if(past?(pass.deadline), do: late(pass), else: fun.(pass))

  # #2287: the pass stops where its time ran out, and says so once.
  defp late(%{late?: true} = pass), do: pass
  defp late(pass), do: refused(%{pass | late?: true, halted: true}, @late)

  # A pass stopped at a refusal, as at the account's limit of consumers, still limits the
  # deliveries of the consumers in place and parks what they did not take; one NATS stopped
  # answering, also while it read the consumers, or whose time ran out, does nothing more.
  defp after_refusal(pass, fun) do
    cond do
      pass.late? or unanswered?(pass) -> pass
      pass.halted -> %{fun.(%{pass | halted: false}) | halted: true}
      true -> fun.(pass)
    end
  end

  defp unanswered?(%{refused: refused, unread: unread}),
    do:
      unanswered_in?(refused) or JetStream.unanswered(:no_responders) in refused or
        unanswered_in?(unread)

  defp result(pass, wanted, recorded, now) do
    waiting = Enum.reject(wanted.consumers, &(&1.stream in wanted.streams))

    # A consumer NATS answered it does not hold is not in place; one it did not answer of is, as is
    # one of a stream whose consumers the pass did not list.
    in_place = Enum.map(in_place(pass, wanted), & &1.name) -- pass.absent
    unlisted = for consumer <- unlisted(pass, wanted), do: consumer.name

    {:ok,
     %{
       published: wanted.streams,
       streams: Enum.sort(Enum.uniq(pass.kept ++ pass.made) -- Parking.streams()),
       consumers: length(in_place),
       waiting: length(waiting),
       lost:
         Enum.filter(
           recorded,
           &(&1 in wanted.streams and (&1 not in pass.held or &1 in pass.remade))
         ),
       refused: Enum.reverse(pass.refused),
       delivery: pass.delivery,
       unread: pass.unread ++ listings_late(pass, wanted),
       in_place: (in_place -- Enum.map(pass.created, & &1.name)) ++ unlisted,
       wanted: Enum.map(wanted.consumers, & &1.name),
       awaited: awaited(pass, wanted, now),
       parking: Map.get(pass, :parking)
     }}
  end

  # #2299: the consumers of the streams there whose consumers the pass did not list, as it did not
  # reach them or NATS did not answer; they are neither made nor read.
  defp unlisted(pass, wanted) do
    unlisted = MapSet.new(unlisted_streams(pass, wanted))
    Enum.filter(wanted.consumers, &MapSet.member?(unlisted, &1.stream))
  end

  defp unlisted_streams(pass, wanted),
    do: Enum.reject(present(pass, wanted), &listed?(pass, &1))

  defp listed?(pass, stream), do: stream in pass.made or is_map_key(pass.consumers, stream)

  # Why the consumers of a stream there were neither read nor made: its listing was not reached,
  # or NATS did not answer it, which `refused` says.
  defp listings_late(pass, wanted) do
    case {length(unlisted_streams(pass, wanted)), length(present(pass, wanted))} do
      {0, _present} ->
        []

      {unlisted, present} ->
        ["the operator did not list the durable consumers of #{unlisted} of #{present} streams"]
    end
  end

  # #2299: since when the operator wants each consumer it did not make: the time recorded before,
  # or the pass's. A consumer of a stream the pass did not list is recorded too, until a pass that
  # lists the stream finds it held, so that one made passes later still starts from the first.
  defp awaited(pass, wanted, now) do
    since = now |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    present = present(pass, wanted)

    # D-226: a consumer whose grant has its time starts there, and needs no record.
    for consumer <- wanted.consumers,
        consumer.since == nil,
        consumer.stream in present,
        consumer not in pass.created,
        record = awaited_record(pass, consumer, since),
        do: record
  end

  defp awaited_record(pass, %{name: name, stream: stream} = consumer, since) do
    previous = previous(pass, consumer)

    cond do
      listed?(pass, stream) and name in held_consumers(pass, stream) -> nil
      previous -> awaited_record(consumer, DateTime.to_iso8601(previous))
      true -> awaited_record(consumer, since)
    end
  end

  defp awaited_record(%{name: name, grant: grant}, since),
    do: Map.merge(%{"consumer" => name, "since" => since}, grant)

  # Since when the operator wants `consumer`: the time recorded while the same deployment, as
  # written then, named it, or the pass's.
  defp since(pass, consumer, now), do: previous(pass, consumer) || now

  # #2316: a time recorded for another write of the deployment may be from before its grant was
  # revoked; one recorded before the status kept the deployment's write (#2299) is taken.
  defp previous(pass, %{name: name, grant: grant}) do
    case Map.get(pass.awaited, name) do
      {at, recorded} when recorded in [nil, grant] -> at
      _other -> nil
    end
  end

  # The times the status recorded, by consumer, each with the deployment's write it waits for;
  # one it cannot read is not taken.
  defp awaited(environment) do
    for %{"consumer" => name, "since" => since} = record <-
          get_in(environment, ["status", awaited_field()]) || [],
        {:ok, at, _offset} <- [DateTime.from_iso8601(since)],
        into: %{},
        do: {name, {at, recorded_grant(record)}}
  end

  defp recorded_grant(%{"deployment" => uid, "generation" => generation}),
    do: %{"deployment" => uid, "generation" => generation}

  # Written before #2316 holds no write of the deployment; one with half of it is no write.
  defp recorded_grant(record)
       when not is_map_key(record, "deployment") and not is_map_key(record, "generation"),
       do: nil

  defp recorded_grant(_record), do: :partial

  # A time ahead of the pass, as after a clock went back, would skip what is published until then.
  defp awaited(environment, now) do
    now = DateTime.truncate(now, :second)

    Map.new(awaited(environment), fn {name, {at, grant}} ->
      {name, {if(DateTime.after?(at, now), do: now, else: at), grant}}
    end)
  end

  defp in_place(pass, wanted) do
    present = present(pass, wanted)

    Enum.filter(wanted.consumers, fn consumer ->
      consumer.stream in present and listed?(pass, consumer.stream) and
        (consumer in pass.created or consumer.name in held_consumers(pass, consumer.stream))
    end)
  end

  # D-206 (#2107): how each consumer in place takes its messages, with what its stream holds of its
  # event. Like the rest of the pass, the reads stop at the first request NATS does not answer; a
  # pass that stopped so, or because nothing answered a stream's API, reads nothing, while one that
  # stopped at a refusal reads what is in place.
  defp delivery_read(%{halted: true, refused: refused} = pass, connection, wanted, timing) do
    cond do
      pass.late? ->
        %{pass | unread: ["#{@late_reads} before the operator read the durable consumers"]}

      unanswered_in?(refused) or JetStream.unanswered(:no_responders) in refused ->
        %{pass | unread: ["NATS did not answer before the operator read the durable consumers"]}

      true ->
        delivery_read(%{pass | halted: false}, connection, wanted, timing)
        |> Map.put(:halted, true)
    end
  end

  # #2127: no read begins once the time the reads have is out, nor the pass's (#2287). Each stream
  # is read, then its consumers, in an order that changes with the pass, so that a NATS that
  # answers slowly leaves out other consumers each time, never the same ones.
  defp delivery_read(pass, connection, wanted, {now, within}) do
    deadline = min(System.monotonic_time(:millisecond) + within, pass.deadline)
    consumers = in_place(pass, wanted)

    read =
      consumers
      |> Enum.group_by(& &1.stream)
      |> Enum.sort_by(&:erlang.phash2({elem(&1, 0), now}))
      |> Enum.reduce_while(
        %{delivery: [], unread: [], reached: 0, late?: false},
        &stream_read(&1, &2, connection, {deadline, now})
      )

    {absent, delivery} = Enum.split_with(Enum.reverse(read.delivery), &match?({:absent, _}, &1))
    unread = Enum.reverse(read.unread) ++ reads_late(read.late?, read.reached, length(consumers))
    pass = %{pass | delivery: delivery, unread: unread, absent: Enum.map(absent, &elem(&1, 1))}
    if read.late? and past?(pass.deadline), do: late(pass), else: pass
  end

  # A stream, then its consumers, each read only before `deadline`. A consumer of a stream NATS
  # said nothing of is reached, and not read.
  defp stream_read({stream, consumers}, read, connection, {deadline, now}) do
    if past?(deadline) do
      {:halt, %{read | late?: true}}
    else
      connection
      |> JetStream.stream_info(stream, subjects(Enum.map(consumers, & &1.event)))
      |> stream_answered(consumers, read, connection, {deadline, now})
    end
  end

  defp stream_answered({:ok, nil}, consumers, read, _connection, _time),
    do: {:cont, reached(read, length(consumers))}

  defp stream_answered({:ok, info}, consumers, read, connection, {deadline, now}) do
    consumers
    |> Enum.sort_by(&:erlang.phash2({&1.name, now}))
    |> Enum.reduce_while({:cont, read}, &consumer_step(&1, &2, connection, info, deadline))
  end

  defp stream_answered({:error, message}, consumers, read, _connection, _time),
    do: read |> reached(length(consumers)) |> not_read(message)

  defp consumer_step(consumer, {_step, read}, connection, info, deadline) do
    if past?(deadline) do
      {:halt, {:halt, %{read | late?: true}}}
    else
      read = reached(read, 1)

      case consumer_read(consumer, connection, info) do
        {:ok, found} ->
          {:cont, {:cont, %{read | delivery: [found | read.delivery]}}}

        {:error, message} ->
          {step, read} = not_read(read, message)
          {step, {step, read}}
      end
    end
  end

  defp reached(read, count), do: %{read | reached: read.reached + count}

  # A NATS that does not answer ends the reads of this pass; another refusal ends only its own.
  defp not_read(read, message) do
    read = %{read | unread: [message | read.unread]}
    if JetStream.unanswered?(message), do: {:halt, read}, else: {:cont, read}
  end

  defp past?(deadline), do: System.monotonic_time(:millisecond) >= deadline

  # Why the consumers the reads did not reach were not read: the time they have ran out.
  defp reads_late(false, _reached, _consumers), do: []

  defp reads_late(true, reached, consumers),
    do: [
      "the time a pass gives the reads ran out after they reached #{reached} of #{consumers} " <>
        "durable consumers"
    ]

  defp unanswered_in?(unread), do: Enum.any?(unread, &JetStream.unanswered?/1)

  # One event's subject alone, or every subject of the stream when its consumers take several.
  defp subjects([event]), do: event

  defp subjects(events) do
    case Enum.uniq(events) do
      [event] -> event
      [event | _] -> stream_of(event) <> ".>"
    end
  end

  defp consumer_read(consumer, connection, stream_info) do
    case JetStream.consumer_info(connection, consumer.stream, consumer.name) do
      {:ok, nil} -> {:ok, {:absent, consumer.name}}
      {:ok, info} -> {:ok, facts(consumer, info, stream_info)}
      {:error, message} -> {:error, message}
    end
  end

  defp facts(consumer, info, stream_info) do
    consumer
    |> Map.take([:name, :application, :event, :engine_consumer, :stream])
    |> Map.merge(%{consumer: info, stream_info: stream_info})
  end

  defp present(pass, wanted),
    do: Enum.filter(wanted.streams, &(&1 in pass.kept or &1 in pass.made))

  # A stream made in the pass holds no consumer, whatever an earlier listing of its name said.
  defp held_consumers(pass, stream),
    do: if(stream in pass.made, do: [], else: Map.get(pass.consumers, stream, []))

  # The parking streams stay while any application publishes there (D-216).
  defp streams_deleted(pass, connection, wanted, environment) do
    {parking, pass} = parking_deleted(pass, connection, wanted, environment)

    pass.held
    |> Kernel.--(wanted.streams)
    |> Kernel.--(Parking.streams())
    |> Kernel.++(parking)
    |> attempt(pass, &JetStream.delete_stream(connection, &1))
    |> then(fn {deleted, pass} -> %{pass | kept: pass.held -- deleted} end)
  end

  # D-216: the parking streams go with the last publisher, but only once nothing is parked and
  # every advisory was read: a copy stays until a person drops it, and an advisory until it is
  # copied or recorded as lost. A stream NATS does not say it holds is kept.
  defp parking_deleted(pass, _connection, %{streams: [_ | _]}, _environment), do: {[], pass}

  defp parking_deleted(pass, connection, _wanted, environment) do
    held = Enum.filter(Parking.streams(), &(&1 in pass.held))
    [parking, parked] = Parking.streams()
    read_to = get_in(environment, ["status", Parking.field(), "readTo"]) || 0

    with {:ok, false} <- holds?(connection, {parked, held}, &((&1["messages"] || 0) > 0)),
         {:ok, false} <- holds?(connection, {parking, held}, &((&1["last_seq"] || 0) > read_to)) do
      {held, pass}
    else
      {:ok, true} -> {[], pass}
      {:error, message} -> {[], refused(pass, message)}
    end
  end

  defp holds?(connection, {name, held}, more?) do
    with true <- name in held,
         {:ok, %{"state" => state}} <- JetStream.stream_info(connection, name) do
      {:ok, more?.(state)}
    else
      false -> {:ok, false}
      {:ok, nil} -> {:ok, false}
      {:error, message} -> {:error, message}
    end
  end

  # The consumers each stream holds once those no grant names are deleted, before any is made, so
  # an account at its limit has room for a grant that moved. #2299: in an order that changes with
  # the pass, and only in its first part; a stream not reached is not listed, and waits.
  defp consumers_pruned(pass, connection, wanted, now) do
    wanted.streams
    |> Enum.filter(&(&1 in pass.kept))
    |> rotated(now)
    |> Enum.reduce(pass, &step(&2, fn pass -> stream_reached(pass, connection, wanted, &1) end))
  end

  defp stream_reached(pass, connection, wanted, stream) do
    if past?(pass.first), do: pass, else: stream_pruned(pass, connection, wanted, stream)
  end

  defp rotated(streams, now), do: Enum.sort_by(streams, &:erlang.phash2({&1, now}))

  defp stream_pruned(pass, connection, wanted, stream) do
    names = for %{stream: ^stream, name: name} <- wanted.consumers, do: name

    case JetStream.consumers(connection, stream) do
      {:ok, infos} ->
        held = for %{"name" => name} <- infos, do: name

        {deleted, pass} =
          attempt(held -- names, pass, &JetStream.delete_consumer(connection, stream, &1))

        listed = for %{"name" => name} = info <- infos, name in names, into: %{}, do: {name, info}
        pass = %{pass | listed: Map.merge(pass.listed, listed)}
        put_in(pass.consumers[stream], held -- deleted)

      # Every later request fails the same way: the pass stops.
      {:error, :no_jetstream} ->
        message = JetStream.unanswered(:no_responders)
        refused(%{pass | halted: true}, message)

      {:error, message} ->
        halted = JetStream.unanswered?(message)
        refused(%{pass | halted: halted}, message)
    end
  end

  # #2299: a stream not there is made at once; the limits of those there are checked in an order
  # that changes with the pass, and only in its first part.
  defp streams_put(pass, connection, wanted, {settings, now}) do
    {held, missing} = Enum.split_with(wanted.streams, &(&1 in pass.kept))

    (missing ++ rotated(held, now))
    |> attempt(pass, fn stream ->
      held? = stream in pass.kept

      if held? and past?(pass.first),
        do: :kept,
        else: stream_put(connection, stream, held?, settings)
    end)
    |> then(fn {made, pass} -> %{pass | made: made} end)
  end

  # D-216: the streams that keep what is parked, made beside the publishers', and changed when
  # their limits are not the chart's.
  defp parking_put(pass, _connection, %{streams: []}, _settings), do: pass

  # JetStream publishes an advisory only while a stream takes it: until `EHOS_PARKING` is held,
  # a consumer is delivered without a limit, so that no message leaves it unrecorded.
  defp parking_put(pass, connection, _wanted, settings) do
    [parking, parked] = Parking.configs(settings.stream_max_bytes)
    put = &parking_stream_put(connection, &1, &1["name"] in pass.kept)
    {_done, held} = attempt([parking], pass, put)
    held = %{held | parking?: held.refused == pass.refused}

    # A request NATS did not answer stops the pass; a refusal does not.
    {made, pass} = if held.halted, do: {[], held}, else: attempt([parked], held, put)
    %{pass | parked_made?: made != []}
  end

  defp parking_stream_put(connection, config, false),
    do: JetStream.put_stream(connection, config, :create)

  defp parking_stream_put(connection, %{"name" => name} = config, true) do
    case JetStream.stream(connection, name) do
      {:ok, nil} ->
        JetStream.put_stream(connection, config, :create)

      {:ok, held} ->
        limits_kept(connection, held, config)

      {:error, message} ->
        {:error, message}
    end
  end

  # A parking stream whose limits are not the chart's is changed to them.
  defp limits_kept(connection, held, config) do
    limits = ["max_bytes", "max_msgs", "discard"]

    if Map.take(held, limits) == Map.take(config, limits),
      do: :kept,
      else: kept(JetStream.put_stream(connection, config, :update))
  end

  defp kept(:ok), do: :kept
  defp kept(refused), do: refused

  # D-216: a consumer made before its limits on deliveries is changed to them; where it starts
  # stays, as NATS refuses to change it.
  # D-226: and one made before grants had times gets its grant's time in its metadata. One NATS
  # refused to change only so is still settled.
  defp consumers_updated(pass, connection) do
    changed =
      pass
      |> Map.get(:delivery, [])
      |> Enum.reject(&settled?(&1.consumer["config"] || %{}, updated(&1, pass)))

    changed
    |> attempt(pass, fn facts ->
      config =
        (facts.consumer["config"] || %{})
        |> Map.delete("filter_subject")
        |> Map.merge(updated(facts, pass))
        |> Map.put("durable_name", facts.name)

      JetStream.update_consumer(connection, facts.stream, config)
    end)
    |> then(fn {done, pass} ->
      unsettled =
        for facts <- changed -- done,
            not settled?(facts.consumer["config"] || %{}, settled(facts, pass.parking?)),
            do: facts.name

      %{pass | unsettled: unsettled}
    end)
  end

  defp settled?(held, wanted), do: Map.take(held, Map.keys(wanted)) == wanted

  # What a consumer in place is changed to: its limits on deliveries, and the grant's time in its
  # metadata when it has none, beside what the metadata holds.
  defp updated(facts, pass) do
    case Map.fetch(pass.tagged, facts.name) do
      {:ok, since} ->
        metadata = get_in(facts.consumer, ["config", "metadata"]) || %{}

        facts
        |> settled(pass.parking?)
        |> Map.put("metadata", Map.put(metadata, @granted_key, iso8601(since)))

      :error ->
        settled(facts, pass.parking?)
    end
  end

  # D-226: a consumer in place whose grant has its time is kept while its metadata names that time,
  # as a time, however written; one whose metadata names an earlier one was made by a grant
  # revoked since, and is made again, at its grant's time. One without the metadata, made before
  # grants had times, is kept and gets it; one that started at its grant's time and has none was
  # made by an operator whose metadata NATS did not keep, and is neither written nor deleted. A
  # remake goes on past a refusal, and stops at a request NATS does not answer, or with the pass's
  # time.
  # #2474: decided from what NATS listed of each consumer once the pass pruned its stream, before
  # any is made, so that no read of how consumers take their messages holds it back. A stream the
  # pass did not list waits, as its consumers do.
  defp consumers_regranted(pass, connection, wanted) do
    {remakes, pass} =
      wanted.consumers
      |> Enum.filter(&is_map_key(pass.listed, &1.name))
      |> Enum.reduce({[], pass}, fn consumer, {remakes, pass} ->
        config = pass.listed[consumer.name]["config"] || %{}

        case regranted(consumer, config) do
          :kept -> {remakes, pass}
          :tagged -> {remakes, put_in(pass.tagged[consumer.name], consumer.since)}
          :remade -> {[{:remade, consumer} | remakes], pass}
          {:withdrawn, message} -> {[{:withdrawn, consumer} | remakes], refused(pass, message)}
          {:refused, message} -> {remakes, refused(pass, message)}
        end
      end)

    remakes
    |> Enum.reverse()
    |> Enum.reduce_while(pass, &consumer_remade(&1, &2, connection))
  end

  defp regranted(%{since: nil}, _config), do: :kept
  defp regranted(%{since: {:refused, message}}, _config), do: {:refused, message}

  # #2474: a grant ahead of the operator's clock that replaced the one that made the consumer: the
  # consumer is deleted, and made once the clock reaches the grant. Any other is kept as it is.
  defp regranted(%{since: {:ahead, at, message}, name: name}, config) do
    with held when is_binary(held) <- get_in(config, ["metadata", @granted_key]),
         {:ok, made, _offset} <- DateTime.from_iso8601(held),
         true <- DateTime.before?(made, at) do
      {:withdrawn,
       "The grant of the durable consumer #{name} replaced the one that made it, and starts " <>
         "more than 1 minute after the clock of the operator: the operator deletes the " <>
         "consumer, and makes it once its clock reaches the grant. Make the clocks of the " <>
         "governance plane and the operator agree."}
    else
      _kept -> {:refused, message}
    end
  end

  defp regranted(%{since: since, name: name}, config) do
    held = get_in(config, ["metadata", @granted_key])

    case held && DateTime.from_iso8601(held) do
      nil -> untagged(since, name, config)
      {:ok, at, _offset} -> compared(DateTime.compare(at, since), {since, held}, name)
      {:error, _reason} -> {:refused, unread_metadata(name, held)}
    end
  end

  defp untagged(since, name, config) do
    with "by_start_time" <- config["deliver_policy"],
         {:ok, start, _offset} <- DateTime.from_iso8601(config["opt_start_time"] || ""),
         :eq <- DateTime.compare(start, since) do
      {:refused,
       "NATS kept no metadata of the durable consumer #{name}, so the operator cannot tell " <>
         "which grant made it, and keeps it as it is. Install NATS 2.10 or later."}
    else
      _other -> :tagged
    end
  end

  defp compared(:eq, _times, _name), do: :kept
  defp compared(:lt, _times, _name), do: :remade

  defp compared(:gt, {since, held}, name),
    do:
      {:refused,
       "The grant of the durable consumer #{name} starts at #{iso8601(since)}, before the " <>
         "grant that made the consumer, at #{held}, so the operator keeps the consumer as it is."}

  defp unread_metadata(name, held),
    do:
      "The operator cannot read the time of the grant that made the durable consumer #{name}: " <>
        "#{held}. It keeps the consumer as it is."

  # D-226: what the operator remembered of the consumer is forgotten, and its parked copies purged,
  # before it is deleted and made again: none from before the revocation is delivered again.
  defp consumer_remade({action, consumer}, pass, connection) do
    if past?(pass.deadline) do
      {:halt, late(pass)}
    else
      pass = forgotten(pass, [consumer.name])

      case parked_purged(connection, consumer, pass) do
        :ok ->
          pass = %{pass | purged: [consumer.name | pass.purged]}
          consumer_replaced(action, consumer, pass, connection)

        {:error, message} ->
          remake_refused(pass, message)
      end
    end
  end

  defp consumer_replaced(:withdrawn, consumer, pass, connection) do
    case JetStream.delete_consumer(connection, consumer.stream, consumer.name) do
      :ok -> {:cont, %{pass | absent: [consumer.name | pass.absent]}}
      {:error, message} -> remake_refused(pass, message)
    end
  end

  defp consumer_replaced(:remade, consumer, pass, connection) do
    others = Enum.reject(pass.delivery, &(&1.name == consumer.name))

    with {:kept, :ok} <-
           {:kept, JetStream.delete_consumer(connection, consumer.stream, consumer.name)},
         {:deleted, :ok} <-
           {:deleted, consumer_made(connection, consumer, pass.parking?, consumer.since)} do
      {:cont, %{pass | created: pass.created ++ [consumer], delivery: others}}
    else
      {:kept, {:error, message}} ->
        remake_refused(pass, message)

      {:deleted, {:error, message}} ->
        remake_refused(%{pass | absent: [consumer.name | pass.absent], delivery: others}, message)
    end
  end

  # `EHOS_PARKED` made this pass holds no copy.
  defp parked_purged(_connection, _consumer, %{parked_made?: true}), do: :ok

  defp parked_purged(connection, consumer, _pass) do
    [_parking, parked] = Parking.streams()
    JetStream.purge(connection, parked, Parking.parked_subject(consumer))
  end

  defp remake_refused(pass, message) do
    halt? = JetStream.unanswered?(message)
    pass = refused(%{pass | halted: pass.halted or halt?}, message)
    if halt?, do: {:halt, pass}, else: {:cont, pass}
  end

  # D-216: an environment whose status records what is parked is passed over until the parking
  # streams are gone, so that a copy kept after the last publisher can still be dropped.
  defp parked?(environment),
    do: is_map_key(get_in(environment, ["status", Parking.field()]) || %{}, "count")

  # With no publisher left and the parking streams gone, nothing is parked: the status says none.
  defp parked(pass, connection, environment, wanted, now) do
    if wanted.streams == [] and not Enum.any?(Parking.streams(), &(&1 in pass.kept)),
      do: Map.put(pass, :parking, :none),
      else: parking(pass, connection, environment, wanted, now)
  end

  # D-216: what is parked, and what a person asked of it.
  defp parking(pass, connection, environment, wanted, now) do
    in_place = in_place(pass, wanted)
    read = Enum.map(pass.delivery, & &1.name)

    facts = %{
      # A consumer whose configuration NATS did not give may not take what is delivered again.
      unsettled: pass.unsettled ++ for(%{name: name} <- in_place, name not in read, do: name),
      in_place: in_place,
      granted: Enum.filter(wanted.consumers, &(&1.stream in wanted.streams)),
      wanted: Enum.map(wanted.consumers, & &1.name),
      made: pass.parked_made?,
      # D-218: the room a copy delivered again may take in its publisher's stream.
      delivery: pass.delivery,
      floors: floors(in_place, pass),
      created: created_at(pass),
      # D-226: the consumers whose parked copies the pass purged, which the status lists no more.
      purged: pass.purged,
      deadline: pass.deadline
    }

    parking = Parking.pass(connection, environment, facts, now)

    pass =
      Map.put(%{pass | refused: Enum.reverse(parking.refused) ++ pass.refused}, :parking, parking)

    if parking.late?, do: late(pass), else: pass
  end

  # D-226: when NATS made each consumer in place, which tells an advisory of the consumer from one
  # of an older consumer of the same name: as the pass listed it (#2474), or read it after. What
  # the pass listed of a consumer it then made again is of the older one.
  defp created_at(pass) do
    made = Enum.map(pass.created, & &1.name)
    listed = for {name, info} <- pass.listed, name not in made, do: {name, info}
    read = for %{name: name, consumer: info} <- pass.delivery, do: {name, info}

    for {name, %{"created" => created}} <- listed ++ read,
        {:ok, at, _offset} <- [DateTime.from_iso8601(created)],
        into: %{},
        do: {name, at}
  end

  # #2297: how far each consumer in place had acknowledged its stream when a pass before read it.
  # A consumer's floor only rises, so this is never more than it acknowledged now; one the pass
  # made, or that NATS no longer holds, is another consumer. #2300: the floors are this operator's
  # own, not the status's, which can be of a consumer made again in a pass whose status was not
  # written.
  defp floors(in_place, pass),
    do: Map.take(pass.remembered, Enum.map(in_place, & &1.name) -- others(pass))

  defp others(pass), do: Enum.map(pass.created, & &1.name) ++ pass.absent

  # #2300: a consumer the pass asks NATS to make is another, also if NATS made it and its answer
  # was lost, or the pass stops before its end: its floor is forgotten before the request.
  defp forgotten(pass, names) do
    remembered = Map.drop(pass.remembered, names)

    if remembered != pass.remembered,
      do: Floors.put(pass.floors, pass.environment, remembered, pass.term)

    %{pass | remembered: remembered}
  end

  # #2300: what this pass read of each consumer, and what was remembered of the rest still wanted,
  # less those NATS no longer holds and those of a stream made this pass, also of a stream the pass
  # did not list, whose consumers it reads on a later pass.
  defp remembered(pass, wanted, floors) do
    read =
      for %{name: name, consumer: consumer} <- pass.delivery,
          floor = get_in(consumer, ["ack_floor", "stream_seq"]),
          is_integer(floor),
          into: %{},
          do: {name, floor}

    made = pass.made ++ pass.remade

    kept =
      for consumer <- wanted.consumers, consumer.stream not in made, do: consumer.name

    pass.remembered
    |> Map.take(kept -- pass.absent)
    |> Map.merge(read)
    |> then(&Floors.put(floors, pass.environment, &1, pass.term))

    pass
  end

  defp refused_since?({:refused, _message}), do: true
  defp refused_since?({:ahead, _at, _message}), do: true
  defp refused_since?(_since), do: false

  defp refusal({:refused, message}), do: message
  defp refusal({:ahead, _at, message}), do: message

  # Once NATS refuses a consumer, as at the account's limit, the rest wait for the next pass.
  defp consumers_made(pass, connection, {wanted, recorded}, now) do
    present = present(pass, wanted)
    fresh = pass.made ++ (present -- recorded)

    # D-226: a grant whose time the operator refuses does not make its consumer.
    {unmade, missing} =
      wanted.consumers
      |> Enum.filter(fn consumer ->
        consumer.stream in present and listed?(pass, consumer.stream) and
          consumer.name not in held_consumers(pass, consumer.stream)
      end)
      |> Enum.split_with(&refused_since?(&1.since))

    pass = Enum.reduce(unmade, pass, &refused(&2, refusal(&1.since)))

    pass = forgotten(pass, Enum.map(missing, & &1.name))

    {created, pass} =
      attempt(
        missing,
        pass,
        &consumer_made(connection, &1, pass.parking?, start(pass, &1, {fresh, now})),
        :any
      )

    # The one NATS refused was tried; none was when the pass's time ran out.
    pass = %{pass | created: pass.created ++ created}
    not_tried = length(missing) - length(created) - if(pass.late?, do: 0, else: 1)

    if pass.halted and not_tried > 0,
      do: refused(pass, "#{not_tried} more consumers are not tried in this pass"),
      else: pass
  end

  # Each item `fun` took (`:ok`, or `:made` or `:remade` for a stream it made; `:kept` for one it
  # left as it was), with the pass and the message of each it did not. It stops, and halts the
  # pass, at the first request NATS did not answer, or with `:any` at the first refusal.
  defp attempt(items, pass, fun, halt_on \\ :unanswered) do
    {done, pass} =
      Enum.reduce_while(items, {[], pass}, fn item, {done, pass} ->
        if past?(pass.deadline),
          do: {:halt, {done, late(pass)}},
          else: attempted(fun.(item), item, {done, pass}, halt_on)
      end)

    {Enum.reverse(done), pass}
  end

  defp attempted(result, item, {done, pass}, _halt_on) when result in [:ok, :made],
    do: {:cont, {[item | done], pass}}

  defp attempted(:remade, item, {done, pass}, _halt_on),
    do: {:cont, {[item | done], %{pass | remade: [item | pass.remade]}}}

  defp attempted(:kept, _item, acc, _halt_on), do: {:cont, acc}

  defp attempted({:error, message}, _item, {done, pass}, halt_on) do
    halt? = halt_on == :any or JetStream.unanswered?(message)
    pass = refused(%{pass | halted: pass.halted or halt?}, message)
    if halt?, do: {:halt, {done, pass}}, else: {:cont, {done, pass}}
  end

  defp refused(pass, message), do: %{pass | refused: [message | pass.refused]}

  defp stream_put(connection, name, false, settings) do
    with :ok <- JetStream.put_stream(connection, stream_config(name, settings), :create),
         do: :made
  end

  # A stream the server holds is changed only when its limits are not the chart's.
  defp stream_put(connection, name, true, settings) do
    config = stream_config(name, settings)

    case JetStream.stream(connection, name) do
      # Gone since the listing, as with a lost store: made again, and a loss.
      {:ok, nil} -> remade(stream_put(connection, name, false, settings))
      {:ok, held} -> changed(connection, held, config)
      {:error, message} -> {:error, message}
    end
  end

  defp remade(:made), do: :remade
  defp remade(refused), do: refused

  defp changed(connection, held, config) do
    if Map.take(held, ["max_age", "max_bytes"]) == Map.take(config, ["max_age", "max_bytes"]),
      do: :kept,
      else: with(:ok <- JetStream.put_stream(connection, config, :update), do: :kept)
  end

  # D-206: limits retention, the oldest discarded first, on the volume. One replica: an account's
  # storage counts each replica, and the operator's sum of the accounts holds one.
  defp stream_config(name, settings) do
    %{
      "name" => name,
      "subjects" => ["#{name}.>"],
      "retention" => "limits",
      "storage" => "file",
      "discard" => "old",
      "max_age" => settings.stream_max_age * @nanoseconds,
      "max_bytes" => settings.stream_max_bytes,
      "num_replicas" => 1
    }
  end

  # Where a consumer starts: at every message of a stream made in the pass. D-226: elsewhere at its
  # grant's time; without one, at a stream the operator had not recorded, at every message, or
  # minutes before the operator first wanted it.
  defp start(pass, %{since: %DateTime{} = since} = consumer, _fresh) do
    if consumer.stream in pass.made, do: :all, else: since
  end

  defp start(pass, consumer, {fresh, now}) do
    if consumer.stream in fresh,
      do: :all,
      else: pass |> since(consumer, now) |> DateTime.add(-@lookback_seconds)
  end

  defp consumer_made(connection, consumer, parking?, start) do
    config = consumer_config(consumer, start, parking?)
    JetStream.create_consumer(connection, consumer.stream, config)
  end

  defp consumer_config(consumer, start, parking?) do
    %{
      "durable_name" => consumer.name,
      "ack_policy" => "explicit",
      "max_ack_pending" => @max_ack_pending,
      "replay_policy" => "instant"
    }
    |> Map.merge(settled(consumer, parking?))
    |> Map.merge(delivery(start))
    |> Map.merge(granted_metadata(consumer))
  end

  # D-226: the grant that made the consumer, which a later grant replaces.
  defp granted_metadata(%{since: %DateTime{} = since}),
    do: %{"metadata" => %{@granted_key => iso8601(since)}}

  defp granted_metadata(_consumer), do: %{}

  defp iso8601(at), do: DateTime.to_iso8601(at)

  # D-216: ten deliveries, further apart each time, of its event and of what is delivered again to
  # it alone. The first wait is the acknowledgement wait, as NATS holds it. Without `EHOS_PARKING`,
  # the deliveries have no limit.
  defp settled(consumer, parking?) do
    backoff = Enum.map(@backoff_seconds, &(&1 * @nanoseconds))

    %{
      "filter_subjects" => [consumer.event, Parking.again_subject(consumer.event, consumer.name)],
      "ack_wait" => hd(backoff),
      "backoff" => backoff,
      "max_deliver" => if(parking?, do: @max_deliver, else: -1)
    }
  end

  defp delivery(:all), do: %{"deliver_policy" => "all"}

  defp delivery(at),
    do: %{"deliver_policy" => "by_start_time", "opt_start_time" => iso8601(at)}
end
