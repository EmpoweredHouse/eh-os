---
status: proposed
date: 2026-09-29
decision-makers: []
consulted: [ehos-knowledge decisions/0007-shared-postgres-with-schema-isolation.md, data/shared-postgres.md §9.3–9.15]
---

# D-54 · An application's need for PostgreSQL is bound to a schema `<application>_<environment>` on the shared instance of its environment's class, with an owner role that migrates and a runtime role that reads and writes

## Context and problem statement

Stage 5 hands a deployed application "a database schema and user … as a binding"
([ROADMAP](../ROADMAP.md#stage-5--the-first-deployment)), and a need the environment cannot bind
must be refused at deployment, not found broken at boot
([FM-28](../TESTING.md#environments-and-promotion)). [D-08](../ADR.md#d-08) fixes the instances:
production's data services run on an instance of their own, and all non-production environments
share a second. It is two instances, not one and not N, because non-production is created without
review and must not compete with production for the same machine.

What D-08 leaves open is what one application × environment receives on that instance, who
creates it, and how an application that needs more (its own instance, or the client's existing
database) fits later. The research repository settled most of it before D-08:
`ehos-knowledge/decisions/0007-shared-postgres-with-schema-isolation.md` chose a schema per
application × environment on a shared instance, with EHOS creating the schema and roles and the
application running its own migrations. It kept a separate migration role as possible hardening.
D-08 superseded it only on the number of instances. The user chose schemas and two roles on
29 September 2026.

Today the Stage 4 test application `ledger` gets a CloudNativePG cluster of its own, written by
hand in `test/apps/ledger/deploy/ledger.yaml`. CloudNativePG 1.30 runs on the local cluster. It
manages PostgreSQL roles declaratively (`Cluster.spec.managed.roles`), and databases and their
schemas with owners declaratively too (`Database.spec.schemas`). It does not manage grants.

## Decision drivers

1. One application × environment cannot read or change another's data
   ([P-3](../TESTING.md#a1-the-nine-properties): no application reads another's data directly).
2. Code that serves requests cannot change the database's structure.
3. Cost: one server per class of environment, as D-08 says.
4. A binding is data, so the same application can later be bound to a dedicated instance or to a
   client's own database without a line of it changing
   ([ARCHITECTURE.md §5.4](../ARCHITECTURE.md#54-what-the-platform-already-provides)).
5. Standard tools do the provisioning. EHOS writes no PostgreSQL administration of its own where
   CloudNativePG already has it.

## Considered options

1. **A schema per application × environment, with an owner role and a runtime role**, on the shared
   instance.
2. **A schema per application × environment, with one role** that owns the schema and serves
   requests.
3. **A database per application × environment** on the shared instance.
4. **An instance per application**, as `ledger.yaml` does by hand.

## Decision outcome

Chosen option: **"A schema per application × environment, with an owner role and a runtime role"**,
because it isolates applications by PostgreSQL's own privileges at the cost of one server per class,
keeps DDL out of the serving code, and is the model the research had already chosen.

**The instance.** The distribution chart installs the production class's instance as a
CloudNativePG `Cluster` named `ehos-apps-production` in its own namespace, `ehos-data`, with PostgreSQL
by digest, TLS as [D-30](0030-distribution-chart-waits-and-encrypts.md) requires, and one database,
`apps`. The non-production instance, `ehos-apps-nonproduction`, arrives in Stage 8. EHOS's own
database stays where it is, separate from both.

**What one binding creates.** For application `ledger` in environment `production`:

| Object | Name | Holds |
| --- | --- | --- |
| Schema | `ledger_production` | Owned by the owner role. Nothing else has `USAGE` on it but the runtime role |
| Owner role | `ledger_production_owner` | `LOGIN`. Owns the schema; runs the application's migrations (DDL) there and nowhere else |
| Runtime role | `ledger_production_app` | `LOGIN`. `USAGE` on the schema; `SELECT`, `INSERT`, `UPDATE`, `DELETE` on its tables, and `USAGE`, `SELECT` on its sequences, by default privileges |

- The name is `<application>_<environment>`, with `-` written as `_`. Two bindings that would share
  a name are refused, and so is one whose name is longer than 57 characters, which leaves room for
  the role suffixes within PostgreSQL's 63. Both refusals are recorded. The governance plane derives
  the name once and keeps it on the binding.
- **The operator provisions it with CloudNativePG's own objects**: the two roles in the `Cluster`'s
  `managed.roles`, each with a password in a Secret the operator generates, and the schema in the
  `apps` `Database`'s `schemas`, with its owner. The operator is the only writer of both lists.
  The grants that CloudNativePG does not manage (`USAGE`, the default privileges, the owner's
  `search_path`) are run once per binding by a Job, connected as the owner role. The owner may
  grant on its own schema, so the Job needs no superuser.
- The workload receives the runtime role's connection. Its migrations, run before it starts,
  receive the owner's ([D-56](0056-what-a-workload-is-given-at-start.md)).

**A need is bound per environment, and a binding is data.** The governance database records, per
environment, which provider satisfies which kind of need. In Stage 5 production has one provider,
`postgres` on `ehos-apps-production`, present when the chart installs it. Per application ×
environment it records the binding: the need, the provider and the schema. A deployment whose
manifest needs a kind the environment has no provider for, or a PostgreSQL version the provider
does not run, is refused and recorded before anything is written to the cluster (FM-28). A
dedicated instance for one application, or a client's existing database, will be another provider
of the same kind. Each is its own record when a stage needs it.

### Consequences

- Good, because another application's schema is out of reach by privilege: its runtime role has no
  `USAGE` on it.
- Good, because a workload's own requests cannot alter tables or create objects. Only its migrations
  can, and only in its schema.
- Good, because an ephemeral environment in Stage 8 is a new schema on the non-production instance,
  not a new server.
- Good, because roles, passwords and schemas are CloudNativePG's declarative objects, reconciled
  like the rest of the cluster.
- Bad, because the instance is a shared failure domain and a shared pool of resources for every
  application of its class. That is D-08's accepted cost.
- Bad, because extensions are installed per database, not per schema. Two applications that need
  different extensions, or different versions of one, share the `apps` database's. The first
  application that needs an extension gets a dedicated provider or a record.
- Bad, because the catalog (`pg_catalog`) shows every schema's table names to any role that can
  connect. It shows names, not rows.
- Bad, because restoring one application from a backup is a `pg_dump` of its schema. A
  point-in-time recovery restores the whole instance.
- Bad, because a library that assumes `public` must be told the schema. Oban's migrations default
  to the `public` prefix, and the template sets it (D-56).
- Neutral: the grants Job is a small piece of SQL EHOS owns, because CloudNativePG has no
  declarative grants.

### Confirmation

A cluster test tagged FM-28 and one tagged P-3, on the local cluster:

- the runtime role cannot `CREATE TABLE` in its schema, and cannot read a table in another
  application's schema;
- the owner role can migrate its schema and cannot create objects in `public` or in another schema;
- a deployment whose manifest needs a kind with no provider (for example `cache`), or `postgres >=
  99`, is refused with its reason recorded, and nothing appears in the cluster;
- a binding whose derived name is taken or too long is refused and recorded.

## Pros and cons of the options

### A schema, an owner role and a runtime role

- Good, because it isolates by privilege and keeps DDL out of the serving code.
- Bad, because it needs one Job's worth of grants that CloudNativePG does not manage.

### A schema and one role

- Good, because it needs no grants beyond ownership.
- Bad, because code that serves requests can drop or alter its tables.

### A database per application

- Good, because extensions and dumps are per application.
- Bad, because every binding adds a database's connection pool and catalog. The user chose schemas.

### An instance per application

- Good, because it has the strongest isolation, a process of its own.
- Bad, because it is N servers, which D-08 rejects on cost. It stays possible as a dedicated
  provider for the application that needs it.

## More information

- `ehos-knowledge/data/shared-postgres.md` §9.3 (requirement, provider, instance, binding), §9.5
  (EHOS creates schema and roles, the application migrates), §9.6 (separate roles) and §9.15 (the
  narrow v1).
- CloudNativePG 1.30: `Cluster.spec.managed.roles` and `Database.spec.schemas`, checked with
  `kubectl explain` on the local cluster on 29 September 2026.
- Revisit when an application needs an extension the `apps` database cannot give it, or when a
  second provider is built.
