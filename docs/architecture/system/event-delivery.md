# How an event crosses a boundary

<!-- generated: concept event-delivery -->

**Maturity:** [Built](../../evidence/stage-17.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-04](../../ADR.md#d-04), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)

<!-- /generated -->

An event recorded by one application, a visit booked, is something another, billing, may need to act
on. The application publishes it under a versioned name its environment
approved, another application subscribes to that name, and EHOS lets the event through only where
the receiving application is granted `<published name>.subscribe`, the name taken without its
version, a capability of its own
([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)).

Whatever carries it, an event is delivered at least once at every step, and its contract declares
which of its fields make two occurrences the same event, so the receiver drops a repeat
([D-04](../../ADR.md#d-04)).

What runs today: the application's half is built in ehos_contract. Of EHOS's half, the manifest
names each publication with its fields and each subscription, as authority
([the manifest](../../manifest.md)). A version's review shows the events it adds, removes and
changes, and once it is approved the deployment's object in the cluster carries them for the
operator ([`Ehos.Deployments.Cluster`](../../../lib/ehos/deployments/cluster.ex)). A promotion's
check of the readers there counts the subscriptions in force as readers too
([`Ehos.Promotions.ReaderCheck`](../../../lib/ehos/promotions/reader_check.ex)). The operator
runs a bus proxy for each application that uses events, and the application's adapter, `EhosBus`,
calls it ([what carries the events](event-bus.md)). CI's full Cluster run sends an event from one
application's workload to another's, which takes it once, and to a third application that is not
granted it, which takes nothing (`test/cluster/events_closing_test.exs`). On a server, two
applications made from the application template of `ehos_app` hand an accepted quote over as an
event, which the subscriber takes once ([Stage 17's evidence](../../evidence/stage-17.md)).

## The design

- **Publishing.** A contract declares each integration event it publishes, under a name that
  starts with the application's followed by a dot and carries a version, with the fields, if any, that make a repeat recognisable.
  ehos_contract refuses to publish a field declared personal, when the publisher compiles.
- **Subscribing.** Another application's contract declares the name it subscribes to and the policy
  that reacts to it.
- **What EHOS keeps.** The manifest says which events an application publishes, with their fields,
  and which published names it subscribes to. The
  `<published name>.subscribe` capability is the application's, in one environment, never part of a person's role.
  A version that adds a publication, a field of one or a subscription changes the application's
  authority, and is approved as any such change is. What a promotion refuses stays D-132's; this
  design adds the readers granted a subscription to those it checks
  ([dependencies and collisions](dependencies-and-collisions.md)).
- **What carries it.** A bus proxy EHOS runs beside each application, not in the governance
  plane, accepts only a publication approved for the publisher, with its approved fields, delivers only where
  `<published name>.subscribe` is granted, and keeps doing so on what is in force while EHOS is
  down, a grant dropped meanwhile taking effect when the operator runs again
  ([what carries the events](event-bus.md)).
- **What a person sees.** The [landscape](landscape.md) adds what is in force: whether each
  subscription is granted; for a publisher the reader may open, whether each of its publications is
  approved and its fields; and the readers of such a publisher's names, by name where the reader
  may open them and as a count for each name otherwise.

## What runs in an application

ehos_contract has the application's half:

- **the relay**: for each event published, it follows the application's log in order and hands each
  one to the bus, moving on only when the bus has it, so an event is delivered at least
  once;
- **the inbox**: an event received is written, its policy run and the result committed together, and a
  repeat is dropped by its key; a foreign event never enters the receiving application's log;
- **the bus's interface** (`EhosContract.Bus`), which any bus adapter must meet, and a bus adapter that
  works only inside one running program, for tests and development. The adapter that carries events
  between applications on EHOS is `EhosBus`, in ehos-tools, a client of the application's bus
  proxy.

## Where what runs falls short

- **Who may publish under a name.** A bus proxy takes a request as its application's by its
  network rule, with the limits [what carries the events](event-bus.md) names
  ([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
- **An application without a bus.** Its relay waits. EHOS gives a proxy's address only to a
  deployment whose manifest lists events, in an installation that runs them, as each does unless
  it turns events off.
- **How long an inbox keeps what it received**: for good, today.

## Where the detail is

The relay, the inbox and the bus's interface:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). The
design: [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md).

Part of [The system of applications](../system.md).
