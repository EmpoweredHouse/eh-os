# The system of applications

How a company's applications work together: the ways they talk, how a fact would cross from one to
another, what would carry it, and how a change to one is kept from breaking another.

Each application decides its own commands and keeps its own history. Another application asks it,
with a command or a query, or would learn from the facts it publishes. Today applications talk only
as a person: an application's pages call another with the person's own credential, once that
application agrees. Facts do not cross between applications yet: the application's half of that is
built in eh-os-contract, and EHOS's half is not.

## How it holds together

- **Each application owns its history.** Another learns it by asking the owner, never by reading its
  data ([D-03](../ADR.md#d-03)).
- **A command goes to its owner.** An application asks another to change something; only the owner
  decides ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **What crosses is granted.** A call is decided by the credential it carries; a fact would cross
  only along a granted subscription ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md), [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)).
- **Nothing in the path is EHOS.** Calls go from one application to another, and whatever carries
  facts would run beside them, so a running system does not stop when EHOS does.

## What it does not protect against

- **An application acting as itself in another.** Not possible yet, and not designed ([G-2](../ADR.md#g-2)).
- **Everything a person may do, through one agreement.** Once an application agrees to another's
  pages, the calling application can use every capability the person holds there
  ([commands, facts and queries](system/message-kinds.md)).
- **A change that breaks a reader.** EHOS knows no dependency between applications, so it cannot see
  one ([dependencies and collisions](system/dependencies-and-collisions.md)).

## Concepts

| Concept | Maturity |
| --- | --- |
| [Commands, facts and queries](system/message-kinds.md) | Built |
| [How a fact crosses a boundary](system/fact-delivery.md) | Planned |
| [What carries the facts](system/the-stream.md) | Open |
| [Dependencies, versions and collisions](system/dependencies-and-collisions.md) | Idea |

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- What happens inside each application: [The application](application.md).
- How a person signs in to an application that calls another: [signing in to an application](authority/application-sign-in.md).
- The engine's relay and inbox: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract).
