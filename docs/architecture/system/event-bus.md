# What carries the events

<!-- generated: concept event-bus -->

**Maturity:** [Open](../../ADR.md#g-16) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md) (proposed)

**Known gaps:** [G-14](../../ADR.md#g-14), [G-16](../../ADR.md#g-16)

<!-- /generated -->

Something has to carry an event from the application that published it to each one that subscribed,
and refuse it to any that did not. No record has chosen what ([G-16](../../ADR.md#g-16)).

## What it must do

Whatever carries the events has to meet what ehos_contract already asks of a bus
(`EhosContract.Bus`), and what EHOS holds everywhere:

- **hold an event once it says it does**, and deliver it at least once; no order is promised, and the
  receiving application drops repeats;
- **run beside the applications, not in the governance plane**, so an event keeps moving while EHOS is
  down, and EHOS configures the path without being on it;
- **refuse a subscriber that is not granted**, since an adapter that cannot refuse grants every one,
  and, as the design proposed in D-41 would have it, a publication that is not approved for its
  publisher, which a receiver cannot check itself;
- **keep environments apart**, so an event published in one never reaches another;
- **never be EHOS's own database**, which would put EHOS on the path.

## What is open

- **The bus adapter.** Two remain: calls between the applications' relays over HTTP, which needs an
  identity for one application calling another ([G-2](../../ADR.md#g-2)) and the work a broker
  does written by hand, or NATS JetStream, which keeps each subscriber's position, recognises
  repeats and refuses by account, at the cost of one more stateful part in the installation. The
  choice waits for a record of its own.
- **Where a run across applications is seen.** Each application keeps its own log, and a run across
  several is followed by its correlation; how EHOS would assemble that view without any application's
  data crossing to it is open ([G-14](../../ADR.md#g-14)).
- **How long an event is kept**, and what happens to one no subscriber has taken.

## Where the detail is

The two candidates and what each costs: [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), which is proposed. What a bus must do:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [The system of applications](../system.md).
