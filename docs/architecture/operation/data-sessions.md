# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Decided](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)

<!-- /generated -->

A person who needs to look at the rows behind a bug, or reach a port an application serves, asks
EHOS for a **data session**: a time-limited way into one application's database in one
environment, or to one of its ports
([D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)). EHOS decides it from the
person's role bindings, and records its opening, its refusal and its end.

## A session's own role

- Each database session gets a role of its own on the instance, made and dropped by OpenBao, so the
  instance's log leads to one session and EHOS's record to its person. The application's own roles
  are never handed out.
- A session reads the schema. It writes rows only where a role binding for that one environment
  grants it. It never changes the schema's structure or calls the routines the migrations made.
- A session lasts an hour unless the person asks otherwise, eight at most. When it ends, by expiry,
  by its client, by someone ending it or by the person losing the right, its connections end and
  its role is dropped. Expiry needs nothing of EHOS's; the other ends do.
- Sessions are a person's alone, and limited per person and per instance, so the connections they
  take from an instance are bounded.

## The way in

The person's client reaches the instance through a tunnel in EHOS's API, never directly: the
instances stay off the network outside the cluster. The client verifies the instance's certificate
itself, so a governance plane working as built carries what it cannot read. A port's tunnel
carries whatever the application speaks there.

Planned, in a record not yet accepted ([D-149](../../adr/0149-a-person-s-data-session-reaches-its-target-through-a-data-gateway-of-its-own-not-the-governance-plane-and-an-application-names-the-ports-people-may-reach.md), proposed): the
tunnel runs through a data gateway of its own, not the governance plane, which connects to no
instance and no workload. The gateway holds no password, no key and no access to OpenBao; a client
proves its session with a key that never leaves `ehosctl`; and the gateway reaches a port only where
the application marks it in `ehos.yaml`. Each instance keeps connections for its applications, a
deployment ends the database sessions it would wait on, and a role nothing accounts for is found.
A production environment's data is read only by someone bound there by name, `ehosctl` keeps the
data CA from a person's first login on a machine so a later false one is refused, and sessions
never take the connections kept for the applications and take at most a share of the rest.

## What it does not protect against

- **A compromised governance plane** can mint a session on any schema, and hand a client a false
  certificate authority to read its session. Planned, in a record not yet accepted (D-149), it does
  so only at a person's first login on a machine, but can still point a session at another
  instance and open a person's session with the password it handed over. It already reaches every application's data
  ([D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- **The managing role on each instance**, which OpenBao uses, can read and write every schema there.
  Whoever can change OpenBao's database roles, or holds that role's password, reaches every
  application's data on the instance, and could leave a role nothing removes.
- **A session holds what its person chooses to**: it can keep a transaction open and hold back a
  migration until it ends.
- **Restoring OpenBao from an older snapshot** loses the leases of sessions opened since, and their
  roles stay until someone drops them.

## What runs today

None of this is built. No person reaches an application's database through EHOS: the owner's and
the runtime role's passwords are written only into the application's own namespace
([resources and schemas](resources-and-schemas.md)), and each instance admits only EHOS's
environment namespaces and CloudNativePG's operator. The way that exists is the cluster's own
access, outside the product, and nothing EHOS keeps records it
([`ehosctl` and its two planes](../platform/ehosctl-planes.md)).

## Where the detail is

The record, and [the plan that builds it](../../plans/stage-14-reaching-an-applications-data-through-ehos.md).

Part of [Operation](../operation.md).
