# Commands, events and queries

<!-- generated: concept message-kinds -->

**Maturity:** [Built](../../evidence/stage-9.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-03](../../ADR.md#d-03), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)

**Known gaps:** [G-14](../../ADR.md#g-14), [G-16](../../ADR.md#g-16)

<!-- /generated -->

Applications, and the people using them, talk in four ways, each declared in the contract
([what a contract declares](../agreement/contract-declarations.md)):

| Kind | What it is | Creates an event |
| --- | --- | --- |
| **Command** | An intention to change something, decided by the owner's rules | Yes, when accepted |
| **Recording** | An event a person observed, entered by whoever may | Yes |
| **Query** | A request for current state | No |
| **Event** | Something that already happened, kept in the owner's log | It is one |

A command, a recording and a query are each a **capability** of an application EHOS can grant, and
nothing else of an application is
([D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). An event is never a person's capability. For an event of another application that a policy takes,
eh-os-contract derives a `subscribe` capability of the application, which the manifest does not
carry ([G-16](../../ADR.md#g-16)).

## What crosses between applications today

- **Commands, recordings and queries, as a person.** An application's pages call another
  application with the credential EHOS issues the signed-in person for it, once the calling application
  names it, a person who may deploy it has given a sign-in agreement in that environment, and the
  person holds a role there, over HTTP to its public address ([D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)). The other
  application decides as it decides any call
  ([how a command runs](../application/how-a-command-runs.md)).
- **Nothing as an application.** No application holds a credential of its own for another; its own key reaches
  only EHOS's API.
- **No events.** An application can declare what it publishes, and its relay is ready to hand it on,
  but nothing carries an event to another application
  ([how an event crosses a boundary](event-delivery.md)).

## What holds

- **History stays with its owner.** An event lives in the application that recorded it; another learns
  its history by asking the owner, never by reading its database ([D-03](../../ADR.md#d-03)).
- **A command goes to its owner.** No application decides another's rule; it can only ask.
- **What runs across applications is correlated, not merged.** Each event carries a correlation that
  a later view could follow across applications; how EHOS would assemble it without any
  application's data crossing to it is open
  ([G-14](../../ADR.md#g-14)).

## Where what runs falls short

- **A command or query narrowed to rows is refused across applications** as within one, because EHOS issues
  no grant that carries the narrowing ([#94](https://github.com/EmpoweredHouse/eh-os/issues/94),
  [G-9](../../ADR.md#g-9)).
- **A sign-in agreement covers everything the person may do.** Once it is given, the
  calling application's server can use every capability the person holds there, not only what its
  pages need.

## Where the detail is

The kinds in a contract: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract).

Part of [The system of applications](../system.md).
