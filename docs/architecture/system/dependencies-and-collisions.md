# Dependencies, versions and collisions

**Maturity:** [Idea](../../ROADMAP.md#after-that-in-rough-order) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** none yet

When one application depends on another, a change to one can break the other: a field it reads
removed, a fact it subscribes to no longer published, a name another already uses. The idea is that
EHOS sees what a change breaks in the applications that depend on it before it is deployed, from a
graph of who depends on what, and refuses it until both sides agree.

What runs today: EHOS checks names, addresses and the names of capabilities and roles when a
deployment is decided, and again when a promotion is approved. It knows no dependency between
applications, so nothing that needs one is checked.

## The collisions

The records name five kinds ([ADR.md](../../ADR.md#c-1)):

| Kind | What collides | Caught today |
| --- | --- | --- |
| C-1 | Two applications claiming the same name | Names of entries, addresses and cluster objects, when a deployment is decided |
| C-2 | An application declaring under another's name | Capabilities and roles, when a manifest is submitted; what it publishes, only by eh-os-contract when the application compiles |
| C-3 | A reader left on something its owner no longer provides | No: it needs the graph |
| C-4 | A change of meaning under the same name | No: it needs the graph |
| C-5 | Two applications claiming the same business fact | No: no mechanism is proposed ([G-10](../../ADR.md#g-10)) |

A promotion decides production's deployment again, with what production runs now, so a collision
that arose meanwhile is caught there too ([promotion](../operation/promotion.md)).

## What the graph would need

- **The edges.** EHOS knows only which applications' pages call which, and the agreements between
  them; it records nothing of which fields of a command one application sends to another, and nothing
  of what is published or subscribed ([how a fact crosses a boundary](fact-delivery.md)).
- **Versions that mean something.** A published fact carries its version in its name, and two
  versions can be published side by side; nothing tracks who still reads the old one, so nothing
  says when it may stop.

## Where the detail is

The collisions and the stage that would check them: [ADR.md](../../ADR.md#c-1). What is checked at
deploy and why: [a deployment and its lifecycle](../operation/deployment-lifecycle.md).

Part of [The system of applications](../system.md).
