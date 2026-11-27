# What carries the events

<!-- generated: concept event-bus -->

**Maturity:** [Open](../../ADR.md#g-16) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md) (proposed)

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
  and a publication that is not approved for its publisher
  ([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)), which a receiver cannot check itself;
- **keep environments apart**, so an event published in one never reaches another;
- **never be EHOS's own database**, which would put EHOS on the path.

## What is open

- **The bus adapter.** [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), proposed, would choose NATS
  JetStream, installed by the chart, reached by each application only through a bus proxy of its
  own that holds the transport credential and checks each message. Until it is accepted, the
  transport is open.
- **Where a run across applications is seen.** Each application keeps its own log, and a run across
  several is followed by its correlation; how EHOS would assemble that view without any application's
  data crossing to it is open ([G-14](../../ADR.md#g-14)).
- **How long an event is kept**, and what happens to one no subscriber has taken.

## Where the detail is

The candidates and what each costs: [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), which is proposed. What a bus must do:
[ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [The system of applications](../system.md).
