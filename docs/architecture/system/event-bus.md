# What carries the events

<!-- generated: concept event-bus -->

**Maturity:** [Decided](../../adr/0041-integration-events-publish-consumes-and-inbox.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)

**Known gaps:** [G-14](../../ADR.md#g-14), [G-16](../../ADR.md#g-16)

<!-- /generated -->

Something has to carry an event from the application that published it to each one that subscribed,
and refuse it to any that did not. The target is NATS JetStream, installed by the chart, reached by
each application only through a **bus proxy** of its own
([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)). None of it is built
([G-16](../../ADR.md#g-16)).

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
  keeps messages for a maximum age and size and drops the oldest first, so a subscriber that does
  not acknowledge never stops its publisher. Each engine consumer granted a name has a durable
  consumer of its own.
- **The bus proxy.** The operator runs one for each application that publishes or subscribes, in
  each environment, in `ehos-bus`. Only that application's pods reach it, and it alone holds the
  application's NATS credential: it publishes only approved names with approved fields, and fetches
  only from that application's own consumers. The application's adapter reaches it over HTTP.
- **Who administers it.** The operator holds the NATS signing keys and makes every account, user,
  stream and consumer from what is in force. The governance plane never reaches NATS. With EHOS
  down, events keep moving on what is in force.
- **What it does not protect.** Whoever can make a pod labelled as an application's workload, or
  reaches the node's network, can publish as that application; whoever reads the operator's
  signing keys can read and forge every event. Events are kept in the clear on the server's disk,
  and travel in the clear from a workload to its proxy.

## What is open

- **Where a run across applications is seen.** Each application keeps its own log, and a run across
  several is followed by its correlation; how EHOS would assemble that view without any application's
  data crossing to it is open ([G-14](../../ADR.md#g-14)).
- **How long an event is kept**, and what happens to one no subscriber has taken.

## Where the detail is

The design, the candidates and what each costs: [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md). What a bus must do:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [The system of applications](../system.md).
