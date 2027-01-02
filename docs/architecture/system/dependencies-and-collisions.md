# Dependencies, versions and collisions

<!-- generated: concept dependencies-and-collisions -->

**Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-16](../../ADR.md#d-16), [D-20](../../ADR.md#d-20), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)

**Known gaps:** [G-10](../../ADR.md#g-10)

<!-- /generated -->

When one application depends on another, a change to one can break the other: a field it reads
removed, an event it subscribes to no longer published, a name another already uses. The target is that
EHOS sees what a change breaks in the applications that depend on it before it is deployed, from a
graph of who depends on what, and refuses it, naming both sides: [D-16](../../ADR.md#d-16) decides the
checks. At a promotion,
[D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md) refuses a candidate that would stop publishing a name another application in
that environment subscribes to, read from the graph documents deployments carry and from the
subscriptions in force there ([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)), unless someone who may approve both sides breaks it on
purpose. D-20 draws the line between EHOS's two editions here:
the registry of what exists, what one application needs, and that guard at a promotion are in
Community; reasoning across applications beyond it, a field a reader uses and the impact of a change
before it is promoted, is in Enterprise ([D-20](../../ADR.md#d-20)).

What runs today: EHOS checks names, addresses and the names of capabilities and roles when a
deployment is decided, and again when a promotion is approved. At a promotion it also checks the
readers there, by the names and versions applications declare they publish and subscribe to, and
by the subscriptions each version in force there holds ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)). It knows no field one application reads of another's.

## The collisions

The records name five kinds ([ADR.md](../../ADR.md#c-1)):

| Kind | What collides | Caught today |
| --- | --- | --- |
| C-1 | Two applications claiming the same name | Application names; entries' names, and so their addresses; cluster objects, when a deployment is decided |
| C-2 | An application declaring under another's name | Capabilities, roles and the events it publishes, when a manifest is submitted ([`Ehos.Applications.Manifest.Publication`](../../../lib/ehos/applications/manifest/publication.ex)); ehos_contract refuses the event already when the application compiles |
| C-3 | A field a reader uses, removed or changed by its owner | No: it needs the graph |
| C-4 | A reader left on a version its owner no longer publishes | At a promotion, by the names and versions the graph documents declare and the subscriptions in force ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)) |
| C-5 | Two applications claiming the same business event | No: no mechanism is proposed ([G-10](../../ADR.md#g-10)) |

A promotion decides production's deployment again, with what production runs now, so a collision
that arose meanwhile is caught there too ([promotion](../operation/promotion.md)).

## What stays interim

D-105 and D-132 name how what runs departs from the target. Nothing refuses C-3, a field a reader
uses removed: the graph documents hold no fields, so it stays with D-16's build stage
([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
C-4 is refused at a promotion only for what the documents declare: an application whose deployments
send none is neither checked nor protected, and the promotion says so; and a refusal may be broken
on purpose by someone who may approve both sides ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)).

## What the graph would need

- **The edges.** EHOS records nothing of which fields of a command one application sends to
  another. Of published events it keeps the names each side declares it publishes under and
  subscribes to, in the graph documents each deployment carries, which the [landscape](landscape.md)
  draws, and the subscriptions each version's manifest holds as authority ([D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)):
  names, not fields. The manifest also holds the fields of each publication, but
  EHOS does not know which of them a reader uses ([how an event crosses a boundary](event-delivery.md)).
- **Versions that mean something.** A published event carries its version in its name, and two
  versions can be published side by side. Under [D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md) a promotion that stops
  publishing a version still subscribed to is refused, so a version may stop once nobody declares
  it.

## Where the detail is

The collisions and D-16's build stage, which would check them: [ADR.md](../../ADR.md#c-1). What is checked at
deploy and why: [a deployment and its lifecycle](../operation/deployment-lifecycle.md).

Part of [The system of applications](../system.md).
