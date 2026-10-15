---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [D-54, D-57, D-98, D-105, "#515"]
---

# D-108 · The chart installs a second PostgreSQL instance, `trial`, for non-production environments, so a candidate has a database to run on

Amends [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md):
what an installation needs before its first promotion.

## Context and problem statement

[D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)
makes production reachable only by promoting a candidate, and the first deployment is no exception.
A candidate runs in an ephemeral environment of its application
([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).
An application that needs a database gets a schema there on a resource bound to the ephemeral
environment, through its template ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)).
That resource must serve non-production environments, since
[D-57](0057-several-production-environments-and-resources-apart.md) keeps production's data apart:
one resource never serves both.

The chart installs one PostgreSQL instance, `shared`, and `docs/INSTALLING.md` classifies it to
serve production. So an installation made by the book has no resource a candidate's database could
live on. Its first application with a database could not be promoted, so it could not reach
production at all, until an operator added a second instance. The same holds for the local cluster,
CI's Cluster job and `mix ehos.server.check`, which deploy `ehos-ledger` to production. D-105 did
not say this. Found while making production reachable only by promotion (#515, step 4c).

## Decision drivers

1. An installation made by `docs/INSTALLING.md` can promote its first application, a database
   included, without a step the book does not name.
2. D-57 stands: production's data never shares an instance with what is tried.
3. The cost stays within a small server's budget (6 GB, Stage 8's step 2).

## Considered options

1. **A second instance in the chart's defaults**, `trial`, smaller than `shared`, which the
   installer classifies to serve non-production environments.
2. **No default second instance.** The local cluster's and CI's values add one, and
   `docs/INSTALLING.md` tells the operator to add one before the first promotion.

## Decision outcome

Chosen option: **1, a second instance in the chart's defaults**, decided by the user on
16 October 2026, because it is the only one that satisfies driver 1.

- **`dataResources.postgres`** lists `trial` after `shared`: one instance, PostgreSQL 18, 1 Gi of
  storage, and requests of 50m CPU and 128 Mi with a limit of 256 Mi of memory, half of `shared`'s.
- **Classification stays a person's**, set once (D-57). `docs/INSTALLING.md` classifies `shared` to
  serve production and `trial` to serve non-production environments, and binds `trial` as the
  default PostgreSQL of the template ephemeral environments are made from.
- **The local cluster, CI's Cluster job and `mix ehos.server.check`** do the same. Their scripts
  promote `ehos-ledger` to production through a candidate on `trial`, approved by a second person,
  as an installation does.
- **An installation that needs no second instance** removes `trial` from its values. An instance
  removed from the list stays registered, and its data is kept, as for any instance.

### Consequences

- Good, because the book's installation reaches production for an application with a database, by
  the only path D-105 leaves (driver 1).
- Good, because D-57 holds with no exception (driver 2).
- Bad, because every installation runs one more PostgreSQL pod: up to 256 Mi of memory and 1 Gi of
  storage, even one that tries nothing. Mitigated: its limits are half of `shared`'s, and an
  installation removes it from its values.
- Bad, because an installation upgraded from an earlier version gets `trial` unclassified, so its
  next promotion of an application with a database waits until someone classifies it and binds
  it to a template. The changelog says so.
- Neutral: `trial` holds what candidates write, which an ephemeral environment's teardown drops
  ([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).

### Confirmation

- The chart's tests render two `Cluster` objects in `ehos-data`, `shared` and `trial`, with
  `trial`'s requests and limits, and register both.
- The Cluster job's scripts deploy `ehos-ledger` as a candidate on `trial` and promote it to
  production, and a direct deployment to production is refused. The closing test of Stage 8
  (step 7) runs the same path.
- `mix ehos.server.check` does the same on a real server.

## Pros and cons of the options

### A second instance in the chart's defaults

- Good, because a default installation works from the first promotion.
- Bad, because every installation pays for an instance it may not use.

### No default second instance

- Good, because the chart stays the size it is.
- Bad, because a default installation can promote no application with a database, and finds out at
  its first promotion.

## More information

Decided under [#515](https://github.com/EmpoweredHouse/eh-os/issues/515), Stage 8's step 4.

Revisit when ephemeral environments need more than one non-production instance (by region, or one
per application), or when a small server's budget can no longer hold `trial`.
