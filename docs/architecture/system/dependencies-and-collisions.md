# Dependencies, versions and collisions

<!-- generated: concept dependencies-and-collisions -->

**Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-16](../../ADR.md#d-16), [D-20](../../ADR.md#d-20), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)

**Known gaps:** [G-10](../../ADR.md#g-10), [G-16](../../ADR.md#g-16)

<!-- /generated -->

When one application depends on another, a change to one can break the other: a field it reads
removed, a fact it subscribes to no longer published, a name another already uses. The target is that
EHOS sees what a change breaks in the applications that depend on it before it is deployed, from a
graph of who depends on what, and refuses it, naming both sides: [D-16](../../ADR.md#d-16) decides the
checks, and [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), proposed,
designs them for published facts. D-20 draws the line between EHOS's two editions
here: the registry of what exists, and what one application needs, are in the open one; reasoning
across applications, such as what a change breaks in another, is in the one for an organization
([D-20](../../ADR.md#d-20)).

What runs today: EHOS checks names, addresses and the names of capabilities and roles when a
deployment is decided, and again when a promotion is approved. It knows no dependency between
applications beyond which one's pages call which, so nothing that needs one is checked.

## The collisions

The records name five kinds ([ADR.md](../../ADR.md#c-1)):

| Kind | What collides | Caught today |
| --- | --- | --- |
| C-1 | Two applications claiming the same name | Application names; entries' names, and so their addresses; cluster objects, when a deployment is decided |
| C-2 | An application declaring under another's name | Capabilities and roles, when a manifest is submitted; what it publishes, only by eh-os-contract when the application compiles |
| C-3 | A field a reader uses, removed or changed by its owner | No: it needs the graph |
| C-4 | A reader left on a version its owner no longer publishes | No: it needs the graph |
| C-5 | Two applications claiming the same business fact | No: no mechanism is proposed ([G-10](../../ADR.md#g-10)) |

A promotion decides production's deployment again, with what production runs now, so a collision
that arose meanwhile is caught there too ([promotion](../operation/promotion.md)).

## What stays interim

D-105 names how what runs departs from the target: the collision check at a promotion is production's
decision as it exists, and C-3 and C-4, a field a reader uses removed and a reader left on a version
no longer published, need the dependency graph, which does not exist yet ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [G-16](../../ADR.md#g-16)).

## What the graph would need

- **The edges.** EHOS knows only which applications' pages call which, and the sign-in agreements
  between them; it records nothing of which fields of a command one application sends to another, and nothing
  of what is published or subscribed ([how a fact crosses a boundary](fact-delivery.md)). The
  [landscape](landscape.md), decided in [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md) and not built yet, will hold the names each
  side declares it publishes facts under and subscribes to, for reading only: not the fields a
  reader uses.
- **Versions that mean something.** A published fact carries its version in its name, and two
  versions can be published side by side; nothing tracks who still reads the old one, so nothing
  says when it may stop.

## Where the detail is

The collisions and D-16's build stage, which would check them: [ADR.md](../../ADR.md#c-1). What is checked at
deploy and why: [a deployment and its lifecycle](../operation/deployment-lifecycle.md).

Part of [The system of applications](../system.md).
