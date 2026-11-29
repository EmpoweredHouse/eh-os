---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [ehos-knowledge decisions/0007-shared-postgres-with-schema-isolation.md, data/shared-postgres.md §9.3–9.15, data/service-requirement-provider-instance-binding.md]
---

# D-54 · An application's need is bound, per environment, to a resource EHOS registers, and a need for PostgreSQL gets a schema `<application>_<environment>` on it, with an owner role that migrates and a runtime role that reads and writes

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* a resource has a second provider, `external`: a PostgreSQL database outside the installation that the chart lists. A Job makes each schema there, with its two roles and its two group roles, as a managing role that is no superuser.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* a binding has two more roles, a read and a write group without login, to which the grants Job grants `USAGE` on the schema and `SELECT` on its tables and sequences, and to the write group also `INSERT`, `UPDATE`, `DELETE` and the sequences' `USAGE`, none of it with grant option; it grants nothing to `ehos_sessions` any more, and revokes what it granted.

*Amended by [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (accepted, 17 October 2026):* each managed instance also has a managing role, `ehos_sessions`, which the operator writes and OpenBao uses to make and drop a person's session roles; the grants Job also grants it the runtime role's privileges `WITH GRANT OPTION`, and revokes `EXECUTE` on the schema's routines from `PUBLIC`, granting it to the runtime role.

*Amended by [D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md) (accepted, 1 October
2026):* the schema is `ehos_<application>_<environment>`, which the `EhosDeployment` definition and
the operator check exactly, and a name too long for PostgreSQL is refused when the second of its
two halves is chosen, not only when a binding is made. The rest of this record stands.

## Context and problem statement

Stage 5 hands a deployed application "a database schema and user … as a binding"
([ROADMAP](../ROADMAP.md#stage-5--the-first-deployment)), and a need the environment cannot bind
must be refused at deployment, not found broken at boot
([FM-28](../TESTING.md#environments-and-promotion)). [D-08](../ADR.md#d-08) says production's data
services run apart from non-production's, because non-production is created without review and
must not compete with production for the same machine. It said so as a topology, two instances.
[D-57](0057-several-production-environments-and-resources-apart.md) keeps the reason and turns it
into a rule, because an installation can have two production environments, one per region.

Three questions are left: what satisfies a need in a given environment, who decides it, and what one
application × environment receives there. `ehos.yaml` cannot answer the first two. It is one file
per application, the same in every environment, and it states intent, never infrastructure
([D-51](0051-ehos-yaml-is-defined-by-ehos.md), [ARCHITECTURE.md §5.2](../architecture/operation/resources-and-schemas.md)).
On 29 September 2026 the user asked that some applications have a database of their own while
others share one, and that it be manageable. They chose a register of resources in the console, in
Stage 5.

The research repository had the model: a requirement, a provider, an instance and a binding
(`ehos-knowledge/data/service-requirement-provider-instance-binding.md`). It had settled what one
application × environment receives too. The research repository settled most of it before D-08:
`ehos-knowledge/decisions/0007-shared-postgres-with-schema-isolation.md` chose a schema per
application × environment on a shared instance, with EHOS creating the schema and roles and the
application running its own migrations. It kept a separate migration role as possible hardening.
D-08 superseded it only on the number of instances. The user chose schemas and two roles on
29 September 2026.

Today the Stage 4 test application `ledger` gets a CloudNativePG cluster of its own, written by
hand in `test/apps/ledger/deploy/ledger.yaml`. CloudNativePG 1.30 runs on the local cluster. It
manages PostgreSQL roles declaratively, one object per role (`DatabaseRole`, the approach its
documentation recommends over the `Cluster`'s `managed.roles` list), and databases and their
schemas with owners declaratively too (`Database.spec.schemas`). It does not manage grants.

## Decision drivers

1. One application × environment cannot read or change another's data
   ([P-3](../TESTING.md#a1-the-nine-properties): no application reads another's data directly).
2. Code that serves requests cannot change the database's structure.
3. The application says what it needs; EHOS decides, per environment, what satisfies it. Nothing
   in `ehos.yaml` names a server.
4. A binding is data, so the same application is bound to a shared instance in one environment and
   to one of its own in another without a line of it changing
   ([ARCHITECTURE.md §5.4](../architecture/application/given-at-start.md)).
5. Cost: applications share an instance unless someone decides otherwise.
6. Standard tools do the provisioning. EHOS writes no PostgreSQL administration of its own where
   CloudNativePG already has it.

## Considered options

Where a need is satisfied:

1. **A register of resources in EHOS**, with a default binding per environment and an override per
   application × environment, all in the console.
2. **An instance per class of environment**, production and non-production, fixed by the chart.
3. **`ehos.yaml` names the resource.**

What one application × environment receives on a PostgreSQL resource:

1. **A schema, with an owner role and a runtime role.**
2. **A schema, with one role** that owns the schema and serves requests.
3. **A database** of its own on the instance.
4. **An instance of its own**, as `ledger.yaml` does by hand.

## Decision outcome

Chosen: **a register of resources in EHOS**, because what satisfies a need differs by environment
and `ehos.yaml` does not, and a fixed instance per class cannot give one application its own
database or two regions their own instances. Chosen: **a schema, with an owner role and a runtime
role**, because it isolates applications by PostgreSQL's own privileges on a shared instance, keeps
DDL out of the serving code, and is the model the research had already chosen.

**Resources.** A resource is something real that satisfies a kind of need, recorded in the
governance database and shown in the console at `/resources`:

- its name, its kind (`postgres` in Stage 5), how it is provided (a CloudNativePG `Cluster` EHOS
  manages, in Stage 5; later a client's own database), the PostgreSQL version it runs, and whether
  it serves production or non-production environments. That last one is set when it is registered
  and never changes, so D-57's rule is checked on every binding;
- in Stage 5 the distribution chart installs each managed instance, listed in its values, and EHOS
  registers each one at start. An installation begins with one. A second, for a region or for one
  application, is another entry in the chart's values, and appears in the register. Creating an
  instance from the console is later;
- registering a resource's class, and binding it, need `ehos.resource.manage`, a new platform
  capability held by `ehos.administrator` and `ehos.platform_operator`. Every change is recorded.

**Bindings.** Per environment and kind, one default resource, chosen when the environment is
created. Per application × environment, optionally, another resource of the same kind that
overrides it: "`payroll` in `production-eu` gets its own instance". A binding across the line D-57
draws, a production environment to a non-production resource or the reverse, is refused and
recorded. Once a deployment has used a binding, it does not move in Stage 5: moving an application's
data to another resource is its own record. A deployment whose manifest needs a kind with no binding
in its environment, or a PostgreSQL version the bound resource does not run, is refused and recorded
before anything is written to the cluster (FM-28).

**A managed PostgreSQL resource.** Each is a CloudNativePG `Cluster` in the namespace `ehos-data`,
with PostgreSQL by digest, TLS as [D-30](0030-distribution-chart-waits-and-encrypts.md) requires,
and superuser access off. EHOS's own database stays where it is, apart from all of them.

- The chart owns each `Cluster`, its bootstrap and its `pg_hba`. The bootstrap creates the one
  database, `apps`, owned by `apps_owner`, and, as the superuser it runs as then, revokes `CONNECT`
  on `postgres` and `TEMPORARY` on `apps` from `PUBLIC` (CloudNativePG's `postInitSQL` and
  `postInitApplicationSQL`). Every application role needs `CONNECT` on `apps`, so `PUBLIC` keeps
  it there. `pg_hba` admits application roles to `apps` only, over TLS.
- The operator owns the roles, as `DatabaseRole` objects, and the `Database` object that manages
  `apps`'s schemas, which takes over the database the bootstrap made. So every object has one writer,
  and a `helm upgrade` never undoes what the operator wrote. Nothing at run time needs the
  superuser, which stays off.
- The instance's own network rules admit EHOS's environment namespaces on 5432, CloudNativePG's
  operator from `cnpg-system` on its status and PostgreSQL ports, and the instances' egress to the
  Kubernetes API.

**What one binding creates** on the resource it names. For application `ledger` in environment
`production`:

| Object | Name | Holds |
| --- | --- | --- |
| Schema | `ledger_production` | Owned by the owner role. Nothing else has `USAGE` on it but the runtime role |
| Owner role | `ledger_production_owner` | `LOGIN`. Owns the schema; runs the application's migrations (DDL) there and nowhere else |
| Runtime role | `ledger_production_app` | `LOGIN`. `USAGE` on the schema; `SELECT`, `INSERT`, `UPDATE`, `DELETE` on its tables, and `USAGE`, `SELECT` on its sequences, by default privileges |

- The name is `<application>_<environment>`, with `-` written as `_`. Two bindings that would share
  a name, on any resource, are refused, and so is one whose name is longer than 57 characters, which leaves room for
  the role suffixes within PostgreSQL's 63. Both refusals are recorded. The governance plane derives
  the name once and keeps it on the binding.
- **The operator provisions it with CloudNativePG's own objects**:
  - two `DatabaseRole` objects, `LOGIN` with a connection limit and nothing else (no superuser,
    `createrole`, `createdb`, `replication`, `bypassrls` or membership in another role). An
    admission policy refuses any other ([D-55](0055-operator-realises-environments-and-deployments.md));
  - each role's password, generated by the operator and written once as two Secrets: one in
    `ehos-data`, labelled `cnpg.io/reload`, which the `DatabaseRole` names, and its copy in the
    environment's namespace, since a workload can only read a Secret in its own. The operator may
    create and delete Secrets in `ehos-data` but not read them;
  - the schema, as an entry with its owner in that resource's `apps` `Database`'s `schemas`.
- **The grants CloudNativePG does not manage** (`USAGE` on the schema; default privileges for the
  owner's future tables and sequences; the same privileges on what already exists; the owner's
  `search_path`) are run by a Job in the environment's namespace, connected as the owner. The owner
  may grant on its own schema, so the Job needs no superuser. It runs before every rollout, and
  completes before the migrate init container starts. So a table the first migration creates gets
  the default privileges, and one created before them gets the explicit grant.
- The instance's CA certificate reaches the environment's namespace without the operator reading a
  Secret that also holds the CA's key. CloudNativePG keeps the two in one Secret. The step that
  builds this chooses how, for example cert-manager's trust-manager distributing the certificate
  alone.
- The workload receives the runtime role's connection. Its migrations, run before it starts,
  receive the owner's ([D-56](0056-what-a-workload-is-given-at-start.md)).

### Consequences

- Good, because another application's schema is out of reach by privilege: its runtime role has no
  `USAGE` on it.
- Good, because a workload's own requests cannot alter tables or create objects. Only its migrations
  can, and only in its schema.
- Good, because which server an application uses is decided per environment in the console, so one
  application can have its own instance, two regions their own, and the rest share one, with no
  change to any `ehos.yaml`.
- Good, because an ephemeral environment in Stage 8 is a new schema on a non-production resource,
  not a new server. Its template (Stage 8) names the resource.
- Good, because roles, passwords and schemas are CloudNativePG's declarative objects, reconciled
  like the rest of the cluster, each with one writer.
- Bad, because a shared instance is a shared failure domain and a shared pool of resources for
  every application bound to it. An application that cannot accept that is bound to its own.
- Bad, because the register is one more thing an administrator must keep right. Binding a
  production environment to the wrong region's resource is possible, and only its recorded
  decision shows it.
- Bad, because extensions are installed per database, not per schema. Two applications that need
  different extensions, or different versions of one, share the `apps` database's. The first
  application that needs an extension gets a dedicated provider or a record.
- Bad, because a shared database leaks more than rows would. Every role that can connect sees the
  catalog: table and column names, function bodies, view definitions, defaults and size estimates of
  every schema. It also sees `pg_stat_activity`'s sessions and roles, though not their queries.
  `LISTEN` and `NOTIFY` have no privileges, so an application can listen on another's channels.
  Oban's notifier and Phoenix's PostgreSQL PubSub use them, and their payloads must carry no data.
  Advisory locks are shared by the whole database, so one application can hold another's. These
  are the price of one database. An application that cannot accept them needs a dedicated provider.
- Bad, because every application shares the instance's `max_connections`. Each role's connection
  limit bounds how many one of them can take.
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
- neither role can connect to `postgres` or create temporary tables in `apps`;
- a table the first migration creates is readable by the runtime role;
- a deployment whose manifest needs a kind with no binding (for example `cache`), or `postgres >=
  99`, is refused with its reason recorded, and nothing appears in the cluster;
- binding a production environment to a non-production resource, and the reverse, is refused and
  recorded;
- an application bound to another resource by an override gets its schema there and not on the
  environment's default;
- a binding whose derived name is taken or too long is refused and recorded.

## Pros and cons of the options

### A register of resources in EHOS

- Good, because what satisfies a need is decided where environments are, per environment, and can
  differ per application.
- Bad, because it is a register, a page and a capability more than a fixed instance.

### An instance per class of environment

- Good, because it is two instances and no register.
- Bad, because it cannot give one application its own database, nor two production regions their
  own instances. It writes D-08's reason as topology.

### `ehos.yaml` names the resource

- Good, because the developer sees where their data lives.
- Bad, because `ehos.yaml` is the same file in every environment, and a test environment would name
  production's server.

### A schema, an owner role and a runtime role

- Good, because it isolates rows by privilege and keeps DDL out of the serving code.
- Bad, because it needs one Job's worth of grants that CloudNativePG does not manage.
- Bad, because names, notifications and advisory locks are shared by the whole database.

### A schema and one role

- Good, because it needs no grants beyond ownership.
- Bad, because code that serves requests can drop or alter its tables.

### A database per application

- Good, because extensions and dumps are per application.
- Bad, because every binding adds a database's connection pool and catalog. The user chose schemas.

### An instance per application

- Good, because it has the strongest isolation, a process of its own.
- Bad, because it is a server per application, which is too much by default. It is what an override
  to a resource of its own gives the application that needs it.

## More information

- `ehos-knowledge/data/shared-postgres.md` §9.3 (requirement, provider, instance, binding), §9.5
  (EHOS creates schema and roles, the application migrates), §9.6 (separate roles) and §9.15 (the
  narrow v1).
- CloudNativePG 1.30: `DatabaseRole`, `Cluster.spec.managed.roles` and `Database.spec.schemas`,
  checked with `kubectl explain` on the local cluster on 29 September 2026;
  [declarative role management](https://cloudnative-pg.io/docs/devel/declarative_role_management/).
- Revisit when an application needs an extension the `apps` database cannot give it, when a
  client's own database is to be registered as a resource, or when an application's data has to move
  between resources.
