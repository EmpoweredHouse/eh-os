# What a workload owns, and its schema

<!-- generated: concept ownership-and-schema -->

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-02](../../ADR.md#d-02), [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-60](../../adr/0060-ehos-database-apart-and-confined.md), [D-63](../../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md), [D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md), [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)

**Known gaps:** [G-23](../../ADR.md#g-23)

<!-- /generated -->

An application owns its data and nothing else. In each environment it has a schema of its own on a
database EHOS gives it, and everything it records lives there: its log of events, what became of each
command, its decisions on calls, and its own tables. No other application reads that
schema, and EHOS does not read it. On an instance EHOS runs, a person whom a role binding allows can
read it, or write its rows, through a [data session](../operation/data-sessions.md)
([D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-02](../../ADR.md#d-02), [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)).

## What it owns

- **A schema in each environment**, named after the application and the environment, on the
  resource its environment binds it to ([D-63](../../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md);
  [resources and schemas](../operation/resources-and-schemas.md)).
- **Two roles there**: an owner role, which may change the schema, and a runtime role, which may
  read and write rows but not change the schema. The running application uses the runtime role.
  Two group roles, one to read and one to write rows, serve data sessions alone
  ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)).
- **Its migrations.** They run at every start of the workload, before it serves, from the
  application's own image, as the owner role.
- **ehos_contract's tables**, made by those migrations: the application's log of events, its command
  and decision records, its sign-in sessions, the keys it checks credentials with, which its running code can change, and
  the work its
  reactions still have to do ([what gets recorded](../evidence/what-is-recorded.md)).

The data outlives a deployment: a new deployment takes over the schema and its roles. Only taking down an
ephemeral environment drops them ([D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).

## What it must not touch, and what stops it

| What | What stops it |
| --- | --- |
| Another application's schema | Its roles have no rights there; the database refuses |
| EHOS's own database | When the chart runs that database, a network rule on it lets only the governance plane, the database's own instances and CloudNativePG's operator reach it ([D-60](../../adr/0060-ehos-database-apart-and-confined.md)) |
| The cluster | Its pods carry no credential for the cluster's API, and its network rules give no way to it |
| Another environment | Its network rules deny it, but not public addresses, nor a database instance it shares with other environments, where only the roles' passwords stand; and its credentials name only its own environment |

## What it shares

Applications on one database instance share one database, so its catalogue, notification channels,
extensions, connections and locks ([resources and schemas](../operation/resources-and-schemas.md)).
Using any of these needs no right on another's schema: a neighbour can hold the lock ehos_contract
appends under, stalling another application's commands, or signal its job queue to pause and its
jobs to stop ([#577](https://github.com/EmpoweredHouse/eh-os/issues/577)). Applications on one instance trust each other not to. For a moment after a pod starts, its own network rules do not hold:
its first container, its migrations when it has them, can reach any applications' database instance
and pods in other namespaces that no rule of their own guards ([G-23](../../ADR.md#g-23)).

## What it does not protect against

- **The application's own image.** The owner role guards the schema against the running code, not
  against the image's author: every start runs the image's migrations, and its seed in an ephemeral
  environment, as the owner. In production only an image whose promotion was approved gets there.
- **Its neighbours on its database instance**, which can stall it or pause its jobs ([#577](https://github.com/EmpoweredHouse/eh-os/issues/577)).
- **Its neighbours on the network.** Within an environment every workload reaches every other, but
  for a utility service, which opens no connection to the others and admits only its callers; the
  database stands between applications by their passwords alone.

## Where what runs falls short

- **D-02's levels are out of date.** It describes a process as one OTP application with one contract
  and its own tables, and one database user per project; a process is now a module across contracts,
  with no tables, and an application has two roles in each environment. Table ownership between
  contexts inside one application is not enforced when it compiles
  ([#575](https://github.com/EmpoweredHouse/eh-os/issues/575)).
- **An application cannot be withdrawn from production**, so its schema there stays for good
  ([#537](https://github.com/EmpoweredHouse/eh-os/issues/537)).

## Where the detail is

How the schema and roles are made: [resources and schemas](../operation/resources-and-schemas.md).
The engine's tables: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract).

Part of [The application](../application.md).
