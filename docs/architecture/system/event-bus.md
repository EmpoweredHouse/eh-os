# What carries the events

<!-- generated: concept event-bus -->

**Maturity:** [Built](../../evidence/stage-17.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-210](../../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md), [D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md), [D-218](../../adr/0218-a-message-is-delivered-again-only-into-room-its-publisher-s-stream-has-without-pushing-out-a-message-a-subscriber-has-not-taken.md), [D-226](../../adr/0226-the-governance-plane-writes-since-when-each-grant-of-a-subscription-is-in-force-and-the-operator-starts-a-durable-consumer-there-and-makes-again-one-an-earlier-grant-made.md), [D-228](../../adr/0228-a-grant-takes-a-new-time-later-than-its-last-whenever-its-version-in-force-may-have-broken-it-and-the-operator-makes-again-at-once-a-consumer-whose-new-grant-is-ahead-of-its-clock.md), [D-231](../../adr/0231-a-consumer-the-operator-makes-again-at-once-for-a-grant-ahead-of-its-clock-starts-at-the-remake-not-at-the-grant-s-time.md)

**Known gaps:** [G-14](../../ADR.md#g-14)

<!-- /generated -->

Something has to carry an event from the application that published it to each one that subscribed,
and refuse it to any that did not. Events travel over NATS JetStream, installed by the chart, reached by
each application only through a **bus proxy** of its own
([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
What runs today is the server, its keys and the environments' accounts, unless an installation
turns events off: the chart installs the server, and the operator's replica that leads makes the
keys it trusts and connects to it. The operator makes each environment's account, with the limits
of its type, when it makes the environment, and removes it with its streams when the environment
goes. An account that does not fit the server's store beside the others is not made: an
ephemeral environment waits for it, and a production one is ready without it
([`Ehos.Operator.Nats.Accounts`](../../../lib/ehos/operator/nats/accounts.ex)). In each
environment's account, the operator makes a stream for each application that publishes there and a
durable consumer for each engine consumer granted a name, from the environment's deployments, and
deletes those no longer in force. A durable consumer starts when its grant came in force, which
the governance plane keeps and writes into the subscriber's deployment. The time it writes is never
earlier than one the deployment carried before, and the consumer keeps it. When a later grant
replaces the one that made it, the operator purges its parked copies and makes it again, so that a subscriber gets every event published while its grant was in
force and none from outside it, once a pass has made the consumer again, while the clocks agree, and but for the cases in
"What it does not protect", below
([D-226](../../adr/0226-the-governance-plane-writes-since-when-each-grant-of-a-subscription-is-in-force-and-the-operator-starts-a-durable-consumer-there-and-makes-again-one-an-earlier-grant-made.md),
[`Ehos.Deployments.Granting`](../../../lib/ehos/deployments/granting.ex)). A stream the server lost is made again, and the environment's
status names its publisher, whose relay a person resets
([`Ehos.Operator.Nats.Streams`](../../../lib/ehos/operator/nats/streams.ex),
`test/cluster/nats_streams_test.exs`). On the same pass, the operator reads how each durable
consumer takes its messages, and the environment's status, its page in the console and EHOS's API
name a consumer that acknowledges nothing, one the server has stopped, and one whose stream
drops, or is about to drop, a message it has not acknowledged, with a warning event when one first
does ([`Ehos.Operator.Nats.Delivery`](../../../lib/ehos/operator/nats/delivery.ex),
[what each says](../../environments-api.md#how-an-application-takes-its-events)). A durable
consumer delivers a message ten times, further apart each time; the operator then parks it in a
stream of the account, and parks at once one the bus proxy could not read. The environment's
status, its page in the console and `ehosctl env parked` name each parked message without its
payload, and whoever may deploy the subscriber there has it delivered again to that durable
consumer alone, or dropped, through a request the operator does on its next pass. A copy goes
back into its publisher's stream only while it fits half of the stream's free bytes and of the
bytes of the oldest messages every durable consumer of the stream acknowledged, an estimate from
the stream's average message size. For a durable consumer the pass did not read, the operator uses
what it read of that consumer at an earlier pass, if that can be of the stream as it is now. It
keeps this in its memory, and forgets it before it asks NATS to make the consumer again. It
forgets every floor when it restarts or leads again after another replica. Without a floor, the
room counts the free bytes alone. A request that does not fit waits, and the status says why
([`Ehos.Operator.Nats.Parking`](../../../lib/ehos/operator/nats/parking.ex),
[`Ehos.Deployments.Parked`](../../../lib/ehos/deployments/parked.ex),
`test/cluster/parked_messages_test.exs`). EHOS's image starts as a bus proxy, which publishes only
approved names with approved fields and fetches only the application's own durable consumers
([`Ehos.BusProxy`](../../../lib/ehos/bus_proxy.ex), [its HTTP interface](../../bus-proxy.md),
[D-210](../../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md), `test/cluster/bus_proxy_test.exs`). The operator runs one for
each application that publishes or subscribes in an environment, in `ehos-bus`, before the
workload's pods start, with a NATS user it issues and revokes, and holds both versions' names while
a rollout runs ([`Ehos.Operator.BusProxy`](../../../lib/ehos/operator/bus_proxy.ex),
[`Ehos.Operator.Nats.Users`](../../../lib/ehos/operator/nats/users.ex),
`test/cluster/bus_proxies_test.exs`). An application reaches its proxy through `EhosBus`, the
adapter in ehos-tools' [`ehos_bus`](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_bus),
and `EhosContract.Bus.Suite` passes through it, a proxy the operator runs and the chart's NATS
server (`test/cluster/bus_suite_test.exs`). An application made from the template of `ehos_app`, from
its release 0.42.0, lists its events in its manifest, and EHOS gives it its proxy's address in
`EHOS_BUS_URL`. CI's full Cluster run deploys three such applications to one environment
(`test/cluster/events_closing_test.exs`):

- the application granted the subscription takes each event once, and the one not granted takes
  none;
- an event moves while the governance plane and the operator are stopped;
- a full stream still takes its publisher's next message;
- after the server's volume is lost, the operator makes the account, the stream and the durable
  consumer again, the publisher's relay, reset by a person, publishes again, and the inbox drops
  the repeats.

## What it must do

Whatever carries the events has to meet what ehos_contract already asks of a bus
(`EhosContract.Bus`), and what EHOS holds everywhere:

- **hold an event once it says it does**, and deliver it at least once; no order is promised, and the
  receiving application drops repeats;
- **run beside the applications, not in the governance plane**, so an event keeps moving while EHOS is
  down, and EHOS configures the path without being on it;
- **refuse a subscriber that is not granted**, since an adapter that cannot refuse grants every one,
  and a publication that is not approved for its publisher
  ([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)), which a receiver cannot check itself;
- **keep environments apart**, so an event published in one never reaches another;
- **never be EHOS's own database**, which would put EHOS on the path.

## The design

- **The server.** One NATS server with JetStream, installed by the chart in `ehos-system`, or three
  for an installation that asks for them. Each environment is an account of its own, with limits
  on its storage, streams and consumers, so one environment can neither see nor fill another's.
- **Streams and consumers.** Each publishing application has a stream in each environment, which
  keeps messages for a maximum age and size that the chart sets
  ([`events.streams`](../../../deploy/charts/ehos/README.md)), and drops the oldest
  first, so a subscriber that does not acknowledge never stops its publisher; what a subscriber
  misses past those limits comes again only when a person resets its publisher's relay. Each engine consumer granted a name has a durable
  consumer of its own. The operator reads each durable consumer on its pass and reports the one
  that is stuck or about to miss messages, where the environment's other problems show, so a
  person resets the relay or mends the subscriber while it still counts. A stream that fills
  between two passes can drop a message before the operator sees the risk. A message a
  subscriber never takes is delivered ten times, further apart each time, and then parked in its
  environment, where a person sees it by name and id and has it delivered again to that consumer
  alone, or dropped
  ([D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md)).
  A message delivered again goes back into its publisher's stream, but only into room that every
  subscriber of that stream has already taken, so it does not push out a message a subscriber
  still needs. What does not fit waits for a later pass, and the status says why. The room is an
  estimate from the stream's average message size, so a stream whose acknowledged oldest messages
  are smaller than half its average can still lose one
  ([D-218](../../adr/0218-a-message-is-delivered-again-only-into-room-its-publisher-s-stream-has-without-pushing-out-a-message-a-subscriber-has-not-taken.md)).
- **The bus proxy.** The operator runs one for each application that publishes or subscribes, in
  each environment, in `ehos-bus`. Its network rule admits that application's pods, with the
  limits below. No workload of the application holds its NATS user; the proxy does, issued by the
  operator. It publishes only
  approved names with approved fields, and fetches only from that application's own durable
  consumers. The application's implementation of `EhosContract.Bus` reaches it over HTTP. NATS
  takes a user of a limited size, so the operator refuses a version whose names and durable
  consumers would not fit its proxy's user, before it touches the version's data or sessions; the
  version in force keeps running, with its proxy's user still renewed, or its proxy removed where
  it uses no events and its pods alone run
  ([the bus proxy's limits](../../bus-proxy.md#how-many-events-a-proxy-can-hold)).
- **Who administers it.** The operator holds the NATS signing keys and makes every account, user,
  stream and consumer from what is in force. It makes the keys on its first start, keeps them in a
  Secret of EHOS's namespace that Helm never renders, and writes the server's configuration, which
  the server waits for ([`Ehos.Operator.Nats.Keys`](../../../lib/ehos/operator/nats/keys.ex)). The
  server trusts only what those keys sign, takes connections only over TLS, and admits only the
  operator and the bus proxies through its network rule
  ([`events-nats.yaml`](../../../deploy/charts/ehos/templates/events-nats.yaml),
  `test/cluster/nats_test.exs`). The governance plane never reaches NATS. With EHOS
  down, events keep moving on what is in force until a proxy's NATS user expires, 10 to 30 days
  after the operator stops, and a publication or grant dropped meanwhile takes effect only when the
  operator runs again (below, "What it does not protect").
- **What it does not protect.**
  - The operator reads its consumers on its pass, not as each message moves
    ([how an application takes its events](../../environments-api.md#how-an-application-takes-its-events)).
    What it reports is as old as its last read, which is older while NATS does not answer. It
    does not see a message the server never delivered that the stream drops while others wait: it
    can report the consumer at risk before, not the loss after.
  - A pass of an environment's events starts no new work after 25 seconds, and the next pass
    continues. If NATS answers slowly, the operator can make a consumer, read the advisories of
    messages not taken, and do what people asked several passes late. A consumer made late still
    starts when its grant came in force. The advisories of messages not taken go before the requests of people on about half
    of the passes, so that neither waits for the other for long. A request for all of a
    consumer's copies leaves those parked in the same pass. If NATS stays slow until the store of
    advisories is full, NATS drops the oldest, and they count as unseen.
  - Where a consumer starts compares the governance plane's clock with the NATS server's, which
    nothing keeps together: the consumer gets the events of their difference from before its
    grant, or misses those of it after. Whether to make a consumer again compares only times the
    governance plane wrote ([D-226](../../adr/0226-the-governance-plane-writes-since-when-each-grant-of-a-subscription-is-in-force-and-the-operator-starts-a-durable-consumer-there-and-makes-again-one-an-earlier-grant-made.md)).
  - Until a pass makes a consumer again, the subscriber can fetch from the consumer in place,
    with what was published while its grant was revoked. The workload and its bus proxy get the
    grant from the deployment's own controller. The environment's pass decides from what NATS
    lists of each stream's consumers, before it makes any: a stream the pass does not list, as
    while NATS is slow or does not answer, waits for a later pass. A time the operator refuses
    keeps the consumer as it is, with what it holds, but for one an earlier grant made: when the
    new grant is more than 1 minute ahead of the operator's clock, the pass makes that consumer
    again at once, starting at the new grant's time, and still refuses the time. NATS reads that
    time when it makes the consumer, to choose its first message: while the time is ahead of the
    NATS server's clock as well, that is the next message published, so the remake, not the grant's time, is where the
    consumer starts, and the consumer and its parked copies take what is published after it,
    though a request to deliver such a copy again waits while the time is ahead
    ([#2529](https://github.com/EmpoweredHouse/eh-os/issues/2529)). NATS keeps that first message
    when the server restarts, also while the time is still ahead and the consumer has delivered
    nothing: it writes the position into the consumer's state on its volume when it makes the
    consumer, and reads it back, not the time. EHOS's consumers have one replica, so no other
    server takes one over. A node that loses power before that write reaches the disk loses the
    position, and NATS then chooses again from the time ahead, or loses the consumer itself,
    which a grant ahead does not make again for a while: either way the subscriber misses what
    was published since the remake, which no test shows
    ([#2530](https://github.com/EmpoweredHouse/eh-os/issues/2530)). While it is ahead, every
    message the consumer takes comes before the grant's time, and only the time NATS made the
    consumer tells such a message from one of an earlier consumer. A pass that did not list the
    consumer's stream does not know that time, for any grant: parking stops at the message, and
    the advisories of the whole environment after it wait, until a pass that lists the stream
    decides. After 5 minutes on the operator's clock, a pass counts such messages as lost, with
    a reason that says the message is still in its stream, and reads on. NATS can drop the oldest
    advisories as unseen if their store fills during the wait
    ([#2531](https://github.com/EmpoweredHouse/eh-os/issues/2531);
    [D-228](../../adr/0228-a-grant-takes-a-new-time-later-than-its-last-whenever-its-version-in-force-may-have-broken-it-and-the-operator-makes-again-at-once-a-consumer-whose-new-grant-is-ahead-of-its-clock.md),
    [D-231](../../adr/0231-a-consumer-the-operator-makes-again-at-once-for-a-grant-ahead-of-its-clock-starts-at-the-remake-not-at-the-grant-s-time.md)).
  - A consumer made again loses the messages it had not acknowledged, and its parked copies.
    When the new grant is ahead and a pass deleted the consumer during the revocation, or the
    remake fails after the delete, no consumer is made until the operator's clock is within
    1 minute of the grant, and the subscriber misses what was published until then
    ([D-231](../../adr/0231-a-consumer-the-operator-makes-again-at-once-for-a-grant-ahead-of-its-clock-starts-at-the-remake-not-at-the-grant-s-time.md)). The
    database counts each change of a version in force, whoever writes it, and a grant keeps its
    time only while no change it did not make came between; the writer of the object gives a new
    time to one another writer's change may have broken. A revoked grant keeps its last time, and
    a new time is at least one second after it. Both hold once a governance plane of this version
    writes the object, and while the grant's row is kept: a removal of the application or its
    version in force drops it, and so does a put by an older governance plane. A consumer still waiting
    when EHOS first keeps the times starts then. A consumer deleted for its revoked grant keeps its
    parked copies for a person to drop. The operator delivers none again whose message was
    published before the grant of the consumer that would take it, unless that consumer parked it.
    A consumer made long after its grant, as one deleted by hand, gets its stream's messages since
    the grant again, up to the stream's maximum age, and the inbox drops those it took before.
  - The governance plane decides from when a new consumer reads, back to the stream's maximum
    age. Admission does not let a consumer's time move earlier, and the operator does not make a
    consumer again for an earlier time; a consumer added, or added again, starts wherever the
    deployment says. If the governance plane's table holds an earlier time than the deployment
    carries, as after a restore from a backup, the later time stays while the deployment carries
    it. A consumer made after that on a stream already there starts at the later time, and misses
    the events published between the two times. A compromised governance plane can already grant
    itself any event
    ([the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).
  - A deployment that carries no grants' times, written by a governance plane before them or with
    a chart that drops them, gets its consumers as before: a consumer starts 5 minutes before the
    pass that first wanted it, a release restarts that wait, and a consumer in place is kept, also
    when its grant was revoked and given again while no pass ran
    ([#2413](https://github.com/EmpoweredHouse/eh-os/issues/2413)). So is a consumer made before
    the times, until a pass gives it its grant's time.
  - If NATS is restored from a backup while the operator keeps running, what the operator read
    of a durable consumer can be more than the consumer has acknowledged now, until a pass reads
    it again. The room for a message delivered again is then too large, and a message a subscriber
    has not taken can leave its stream
    ([#2300](https://github.com/EmpoweredHouse/eh-os/issues/2300)).
  - A parked message is kept until a person delivers it again or drops it, in a store of the
    account as large as one stream. While that store is full, the operator parks nothing more,
    and a message not taken leaves its stream at the stream's limits, which the environment's
    status names as lost. Whoever may deploy the subscriber in the environment can drop its
    parked messages, and a compromised governance plane any of them
    ([D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md)).
  - Whoever can make a pod labelled as an application's workload, or reaches the node's network,
    can publish as that application, and so put a fact into another application's inbox: the
    operator, the installation administrator, and a compromised governance plane through the
    operator. For a moment after a new proxy pod starts, any pod can ([G-23](../../ADR.md#g-23)).
    Every workload of the application, its migrations among them, counts as the application.
  - Whoever reads the operator's signing keys can read and forge every event of every environment:
    the operator, a compromised governance plane through it, the installation administrator, the
    controllers that read every secret in the cluster, and whoever holds a backup of the cluster's
    store with its key.
  - A subscription or a publication that a version drops goes on working for a time: until the
    operator's next pass, through a rollout that has old pods left, and, with the operator
    stopped, until the proxy's NATS user expires, 10 to 30 days later. A user the operator
    replaces works until the proxy's new pod is available and no old pod of it is left, and past an account's 1000 revocations
    until it expires ([the threat model](../cross-cutting/threat-model.md)).
  - Events are kept in the clear on the server's disk, for up to a stream's maximum age, where the
    installation administrator, the node and any copy of the disk can read them. They travel in the
    clear from a workload to its proxy, which in a cluster of three can cross between servers.
  - That an event carries no field declared personal is the publisher's to hold: ehos_contract
    refuses to publish such a field when the publishing application compiles
    ([its rule](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/lib/ehos_contract/contract/rules/boundaries.ex)).
    EHOS checks only the names of the top-level fields, and only the form of an event's key, id
    and correlation ([`Ehos.BusProxy.Publish`](../../../lib/ehos/bus_proxy/publish.ex)). An
    application built without that check, or with a changed contract, can send personal data in an
    approved field, or in an event's key, id or correlation. A field not declared personal can
    still hold identifiers of people and confidential amounts.

## What is open

- **Where a run across applications is seen.** Each application keeps its own log, and a run across
  several is followed by its correlation; how EHOS would assemble that view without any application's
  data crossing to it is open ([G-14](../../ADR.md#g-14)).

## Where the detail is

The design, the candidates and what each costs: [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md). What a bus must do:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [The system of applications](../system.md).
