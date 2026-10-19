---
status: accepted
date: 2026-10-18
decision-makers: [Emil]
consulted: [D-54, D-56, "#648", "#536"]
---

# D-120 · EHOS gives a workload `POOL_SIZE`, so that two copies of it fit the connections its runtime role may hold

Extends [D-56](0056-what-a-workload-is-given-at-start.md)'s table of what a workload is given,
which is accepted and is not rewritten beyond its row.

## Context and problem statement

Each environment's runtime role, `ehos_<app>_<env>_app`, may hold
`environments.databaseRoles.runtimeConnectionLimit` connections, 20 by default
([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), `Ehos.Operator.Binding`). The
operator rolls a workload out with `maxSurge: 1, maxUnavailable: 0` (`Ehos.Operator.Workload`).
For a while, then, two copies run against that one limit.

A Phoenix project's `config/runtime.exs`, as `ehosctl init` generates it, reads `POOL_SIZE`, 10
when it is absent. The template's Oban uses `Oban.Notifiers.Postgres`, which holds one more
connection. EHOS gave no `POOL_SIZE`, so one copy held 11 connections and two wanted 22 against
20.

On 18 October 2026, upgrading taxvision from EHOS 0.9.0 to 0.10.0, the new copy logged
`FATAL 53300 (too_many_connections)` from Ecto's pool and from Oban's notifier until the old copy
stopped (#648). TaxVision's readiness does not touch its database, so the rollout went through. An
application whose readiness does would not become ready inside that window, and with
`maxUnavailable: 0` its rollout would wait for its own connections.

## Decision drivers

1. Every rollout of every application fits, without the application knowing the limit or the
   strategy.
2. One number is decided where both of them are known: the operator.
3. What each application costs the instance's `max_connections` does not grow (#536 counts it).
4. An application that needs another number can still choose it, knowingly.

## Considered options

1. **EHOS gives `POOL_SIZE`**, sized so that two copies fit the runtime role's limit with room
   for each copy's connections outside its pool.
2. **A higher runtime limit**, 24 or more by default.
3. **Nothing, documented**: the template, or each application, sizes its own pool.

## Decision outcome

Chosen option: **"EHOS gives `POOL_SIZE`"**, because the operator is the one place that knows both
the limit and the rollout's surge, and the template already reads the variable. The user chose it
on 18 October 2026.

- **The number.** `POOL_SIZE = max(1, floor(runtimeConnectionLimit / 2) - 2)`: 8 with the default
  20. Two copies fit, each with two connections beside its pool, such as Oban's notifier.
- **Where.** The serving container, which connects as the runtime role. The migration and the
  seed connect as the owner role, one at a time in each pod, and are given
  `max(1, ownerConnectionLimit - 2)`, 3 with the default 5. A seed is the application's own
  command and may start the whole application; a migration on `Ecto.Migrator.with_repo` keeps the
  pool that function sets.
- **An application that wants another number** declares a secret `pool_size` (D-99). Its serving
  container is then given that secret and no number of EHOS's; it must still fit two copies in the
  runtime limit. The migration and the seed keep the owner's pool, so a value sized for the
  runtime role never reaches the owner's smaller limit. The variable is in D-56's
  table, so it is visible.

### Consequences

- Good, because the window of #648 is gone for every application on the template, and for any
  Phoenix application that reads `POOL_SIZE`.
- Good, because an application now costs the instance at most the runtime limit during a rollout,
  as #536 assumes, and less when it is idle.
- Bad, because an application gets 8 connections, not Phoenix's 10. That is enough for the
  applications on EHOS today. One that needs more raises the runtime limit, which is a value of
  the installation, and gets `limit / 2 - 2`.
- Bad, because an application that ignores `POOL_SIZE` still meets #648. Mitigation: the template
  reads it, and D-56's table names it.
- Bad, because two copies fill the limit exactly (2 × (8 + 2) = 20): a third connection outside a
  pool, such as a second listener, brings #648 back. Today only Oban's notifier is known.
- Bad, because the upgrade that brings this restarts every workload with a database, and so does
  a later change of either connection limit that changes the pool it gives: their pods'
  variables change.
- Bad, because the owner's pool fills its limit exactly too (3 + 2 = 5): a seed that holds more
  than two connections beside its pool, or one that overlaps another pod's migration, goes over.
  A crash loop of that kind ends when the other pod's container exits.
- Neutral: a runtime limit below 8 gives a pool of 1, and below 6 two copies cannot fit at all;
  an owner limit below 3 cannot fit one container with two beside its pool either. The chart
  accepts such limits, and the fit this record promises does not hold for them.

### Confirmation

- `test/ehos/operator/workload_test.exs`: the serving container, the migration and the seed are
  each given `POOL_SIZE` as the formula gives it for their role's limit in the settings; a
  workload that declares a secret `pool_size` gives its serving container only that, and its
  migration and seed the owner's pool.
- On a server, `pg_stat_activity` for `ehos_<app>_<env>_app` shows at most `POOL_SIZE + 2` per
  copy, and a rollout logs no `too_many_connections`.

## Pros and cons of the options

### EHOS gives `POOL_SIZE`

- Good, because it fixes every application at once, with no new value to set.
- Bad, because it takes two connections from Phoenix's default pool.

### A higher runtime limit

- Good, because no application's pool changes.
- Bad, because each application costs the instance more of its `max_connections`, 100 on
  CloudNativePG's default, shared by every application bound to it (#536).
- Bad, because the limit and the pool are still decided apart, and the next application with a
  larger pool meets the same window.

### Nothing, documented

- Good, because EHOS gives nothing new.
- Bad, because every application has to know EHOS's limit and its rollout strategy, which driver 1
  rules out.

## More information

Decided under #648, found while upgrading taxvision to EHOS 0.10.0. Related: #536, the
connection budget of an instance.

Revisit if the rollout strategy changes (a surge of more than one), or if the runtime limit
becomes a value per application.
