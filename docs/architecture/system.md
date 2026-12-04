# The system of applications

How a company's applications work together: the ways they talk, how an event crosses from one to
another, what carries it, and how a change to one is kept from breaking another.

Each application decides its own commands and keeps its own history. Another application asks it,
with a command, a query or a recording, or learns from the events it publishes. Today an application calls another only
as a person: an application's pages call another with the person's own credential, once a person
who may deploy that application has given a sign-in agreement. An application also publishes events, and EHOS delivers each
to the applications granted it, through a bus proxy of each application's own
([how an event crosses a boundary](system/event-delivery.md)). A picture of the applications as one system,
drawn from what each declares it publishes and subscribes to, is decided and not built yet
([the landscape of applications](system/landscape.md)).

## How it holds together

- **Each application owns its history.** Another learns it by asking the owner, never by reading its
  data ([D-03](../ADR.md#d-03)).
- **A command goes to its owner.** An application asks another to change something; only the owner
  decides ([D-15](../ADR.md#d-15), [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **What crosses is granted.** A call is decided by the credential it carries; an event crosses
  only where the receiving application is granted `<published name>.subscribe` ([D-34](../adr/0034-verifier-in-ehos-contract.md), [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)).
- **EHOS is not in the path, only behind it.** Calls go from one application to another without
  passing through EHOS, but each carries a credential EHOS issues and renews, so once EHOS is down
  they stop when the credential they carry expires
  ([when something breaks](evidence/when-something-breaks.md)). Events travel beside the applications,
  through their bus proxies, and keep moving while EHOS is down, until a proxy's NATS user expires,
  10 to 30 days after the operator stops ([what carries the events](system/event-bus.md)).

## What it does not protect against

- **An application acting as itself in another.** Not possible yet, and not designed ([G-2](../ADR.md#g-2)).
- **Everything a person may do, through one sign-in agreement.** Once a person who may deploy an
  application gives another's pages a sign-in agreement, the calling application can use every capability the person holds there
  ([commands, events and queries](system/message-kinds.md)).
- **A change that breaks a reader.** EHOS knows only that one application's pages call another, not
  what they call or read, so it cannot see what a change breaks ([dependencies and collisions](system/dependencies-and-collisions.md)).
- **An event published as another application.** Whoever can make a pod labelled as an application's workload, or reaches the node's network, and for
  a moment any pod ([G-23](../ADR.md#g-23)), can publish as it, and whoever reads
  the operator's NATS signing keys can read and forge every event ([what carries the events](system/event-bus.md)).

## Concepts

<!-- generated: area system -->

| Concept | Maturity |
| --- | --- |
| [Commands, events and queries](system/message-kinds.md) | Built |
| [How an event crosses a boundary](system/event-delivery.md) | Built |
| [What carries the events](system/event-bus.md) | Built |
| [Dependencies, versions and collisions](system/dependencies-and-collisions.md) | Built |
| [The landscape of applications](system/landscape.md) | Built |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- What happens inside each application: [The application](application.md).
- How a person signs in to an application that calls another: [signing in to an application](authority/application-sign-in.md).
- The engine's relay and inbox: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).
