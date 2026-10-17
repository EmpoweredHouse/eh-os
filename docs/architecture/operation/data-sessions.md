# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Planned](../../plans/stage-14-reaching-an-applications-data-through-ehos.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (proposed)

<!-- /generated -->

No person reaches an application's database through EHOS today. The owner and runtime roles'
passwords are written only into the application's own namespace
([resources and schemas](resources-and-schemas.md)), and each instance admits only EHOS's
environment namespaces and CloudNativePG's operator. A person who needs to look at the rows behind a bug has no way in through
EHOS. The way that exists is the cluster's own access, outside the product, as whoever holds it,
and nothing EHOS keeps records it
([`ehosctl` and its two planes](../platform/ehosctl-planes.md)).

## Planned

[D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
proposed, plans a **data session**: a person asks EHOS for a time-limited way into one application's
database in one environment, or to a port it serves.

- EHOS decides from the person's role bindings and records the opening, the refusal and the end.
- Each session gets a database role of its own, made and dropped by OpenBao. It can read the
  schema, and write rows only where a role binding for that one environment grants it, never change
  its structure or call the application's functions. The application's own roles are never handed
  out.
- The person's client reaches the instance through a tunnel in EHOS's API, with TLS end to end
  between the client and the database. A governance plane working as built carries what it cannot
  read; a compromised one could hand the client a false certificate authority and read it.
- When a session ends, by expiry, by the client, by someone ending it or by the person losing the
  capability, its connections end and its role is dropped. Expiry needs nothing of EHOS's; the
  other ends do.

If the record is accepted, the governance plane will reach the data instances' port, which it
cannot today, and will hand a person one credential per session. A managing role on each instance,
which OpenBao uses, will be able to read and write every schema there. What these add to a
compromised governance plane's or OpenBao's reach is in the record.

## Where the detail is

The record, and [the plan that builds it](../../plans/stage-14-reaching-an-applications-data-through-ehos.md).

Part of [Operation](../operation.md).
