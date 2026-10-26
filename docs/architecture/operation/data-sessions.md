# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Decided](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-144](../../adr/0144-the-governance-plane-reaches-the-data-instances-and-the-environments-workloads-for-a-session-s-tunnel-and-each-workload-admits-it-only-to-the-ports-it-serves.md)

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

The network bounds the tunnel to the kind of target it may have, at all times
([D-144](../../adr/0144-the-governance-plane-reaches-the-data-instances-and-the-environments-workloads-for-a-session-s-tunnel-and-each-workload-admits-it-only-to-the-ports-it-serves.md)): the governance plane may reach every data instance on PostgreSQL's
port and the applications' workloads on any port, and each workload admits it only to the ports it
serves, never its health port, as each already admits the ingress controller only to its public
ones; that narrowing is the operator's rule, which admission does not hold. Which application,
environment, instance or port a session reaches, and until when, is the governance plane's code to
hold, which takes the target from the session, never from the request.

## What it does not protect against

- **A compromised governance plane** can mint a session on any schema, and hand a client a false
  certificate authority to read its session. It already reaches every application's data
  ([D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- **The managing role on each instance**, which OpenBao uses, can read and write every schema there.
  Whoever can change OpenBao's database roles, or holds that role's password, reaches every
  application's data on the instance, and could leave a role nothing removes.
- **A flaw in the governance plane short of taking it over**, one that makes it connect where it
  should not, reaches every application's served ports, public or not, and every data instance's
  PostgreSQL port, since the network admits them for tunnels at all times; it does so silently, with
  no deployment and no record. An application must authenticate what it serves
  ([EmpoweredHouse/ehos-tools#448](https://github.com/EmpoweredHouse/ehos-tools/issues/448)).
  Without a password it can still open connections to an instance, again and again, until none is
  left for the applications there ([D-144](../../adr/0144-the-governance-plane-reaches-the-data-instances-and-the-environments-workloads-for-a-session-s-tunnel-and-each-workload-admits-it-only-to-the-ports-it-serves.md);
  [#536](https://github.com/EmpoweredHouse/eh-os/issues/536)).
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
