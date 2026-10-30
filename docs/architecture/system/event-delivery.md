# How an event crosses a boundary

<!-- generated: concept event-delivery -->

**Maturity:** [Planned](../../ROADMAP.md#after-that-in-rough-order) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-04](../../ADR.md#d-04), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md) (proposed)

<!-- /generated -->

An event recorded by one application, a visit booked, is something another, billing, may need to act
on. The design proposed in D-41, not yet accepted, is that the application publishes it under a
versioned name, another application subscribes to that name, and EHOS lets the event through only
where the receiving application is granted `<published name>.subscribe`, a capability of its own
([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)).

Whatever carries it, an event is delivered at least once at every step, and its contract declares
which of its fields make two occurrences the same event, so the receiver drops a repeat
([D-04](../../ADR.md#d-04)).

What runs today: the application's half is built in eh-os-contract; EHOS's half is not started, so no
event crosses between two applications on EHOS.

## The design proposed

- **Publishing.** A contract declares each integration event it publishes, under a name that
  starts with the application's and carries a version, with the fields, if any, that make a repeat recognisable.
  No field declared personal is published.
- **Subscribing.** Another application's contract declares the name it subscribes to and the policy
  that reacts to it.
- **What EHOS keeps.** The manifest says what an application publishes and subscribes to; the
  `<published name>.subscribe` capability is the application's, in one environment, never part of a person's role;
  putting a version in force, and promoting it, check that what one side reads the other still
  publishes ([dependencies and collisions](dependencies-and-collisions.md)).
- **What carries it.** A bus adapter EHOS runs beside the applications, not in the governance
  plane, delivers only where `<published name>.subscribe` is granted, and keeps doing so while EHOS is down
  ([what carries the events](event-bus.md)).

## What runs in an application

eh-os-contract has the application's half:

- **the relay**: for each event published, it follows the application's log in order and hands each
  one to the bus, moving on only when the bus has it, so an event is delivered at least
  once;
- **the inbox**: an event received is written, its policy run and the result committed together, and a
  repeat is dropped by its key; a foreign event never enters the receiving application's log;
- **the bus's interface** (`EhOsContract.Bus`), which any bus adapter must meet, and a bus adapter that
  works only inside one running program, for tests and development.

## What is not built

- **In EHOS**: nothing of it. The manifest carries no publications or subscribed events, EHOS
  grants no `<published name>.subscribe`, and no bus adapter runs. An application's relay that has no bus waits.
- **Who may publish under a name.** Nothing would stop an application publishing under another's
  name on a bus ([#96](https://github.com/EmpoweredHouse/eh-os/issues/96),
  [#201](https://github.com/EmpoweredHouse/eh-os/issues/201)).
- **How long an inbox keeps what it received**: for good, today.

## Where the detail is

The relay, the inbox and the bus's interface:
[eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract). The
design: [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md).

Part of [The system of applications](../system.md).
