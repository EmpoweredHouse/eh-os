# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Planned](../../plans/stage-14-reaching-an-applications-data-through-ehos.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (proposed)

<!-- /generated -->

Nobody but a workload reaches an application's database today. The owner and runtime roles' passwords are
written only into the application's own namespace
([resources and schemas](resources-and-schemas.md)), and each instance admits only EHOS's
environment namespaces. A person who needs to look at the rows behind a bug has no way in through
EHOS. The way that exists is the cluster's own access, outside the product, as whoever holds it,
and nothing EHOS keeps records it
([`ehosctl` and its two planes](../platform/ehosctl-planes.md)).

## Planned

[D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
proposed, plans a **data session**: a person asks EHOS for a time-limited way into one application's
database in one environment, or to a port it declares.

- EHOS decides from the person's role bindings and records the opening, the refusal and the end.
- Each session gets a database role of its own, made and dropped by OpenBao. It can read the schema, and
  write rows only where a role grants it, never change its structure. The application's own roles
  are never handed out.
- The person's client reaches the instance through a tunnel in EHOS's API, with TLS end to end
  between the client and the database, so EHOS carries what it cannot read.
- When a session ends, by expiry, by the client, by someone ending it or by the person losing the
  capability, its connections end and its role is dropped, even with EHOS stopped.

If the record is accepted, the governance plane will reach the data instances' port, which it
cannot today, and will hand a person one credential per session. What that adds to a compromised
governance plane's reach is in the record.

## Where the detail is

The record, and [the plan that builds it](../../plans/stage-14-reaching-an-applications-data-through-ehos.md).

Part of [Operation](../operation.md).
