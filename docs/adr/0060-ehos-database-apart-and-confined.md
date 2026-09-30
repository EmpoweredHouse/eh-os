---
status: accepted
date: 2026-09-30
decision-makers: [Emil]
consulted: [D-54, ARCHITECTURE.md §5.8, the local cluster's ehos-system on 30 September 2026]
---

# D-60 · EHOS's own database is apart from the data resources and never one of them, and network rules admit to it only the governance plane, its own instances and CloudNativePG's operator

Gives the reasons for what [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) states
in one sentence ("EHOS's own database stays where it is, apart from all of them"), and makes the
network enforce it.

## Context and problem statement

The governance database holds the platform's authority: every person and agent, every role
binding, every application's manifest and the version in force in each environment, and the audit
record of every decision ([D-31](0031-roles-and-the-union-credential.md),
[D-32](0032-application-manifest.md), [D-39](0039-audit-record-of-platform-decisions.md)).
Whoever can change it can grant themselves anything EHOS governs, and whoever can read it learns
who holds what. It is the CloudNativePG `Cluster` `ehos-governance-db` in `ehos-system`
([D-30](0030-distribution-chart-waits-and-encrypts.md)), or an external database the installer
names.

Stage 5 adds data resources for applications, in `ehos-data` (D-54). Nothing written says why the
governance database is not one of them, and nothing enforces that applications cannot reach it.
On the local cluster on 30 September 2026, `ehos-system` had no NetworkPolicy at all. An
environment's own rules deny its pods egress there
([D-55](0055-operator-realises-environments-and-deployments.md)), but a pod in any namespace
without rules of its own reached `ehos-governance-db` on 5432, with only TLS and the roles'
passwords in its way. A new pod's own rules also take a moment to apply ([G-23](../ADR.md#g-23)).

## Decision drivers

1. What holds the platform's authority is reachable only by what must reach it.
2. The API server and the network bound it, not the code of every workload in the cluster behaving
   well ([D-55](0055-operator-realises-environments-and-deployments.md), driver 3).
3. The protection holds whatever the connecting pod's own state: a namespace with no rules, or a
   pod whose rules have not applied yet (G-23).
4. Kubernetes' own mechanisms, which k3s enforces with its bundled controller.

## Considered options

1. **Apart, never a data resource, and confined by network rules on the database's own pods**:
   ingress only from the governance plane's pods, the database's own instances and CloudNativePG's
   operator.
2. **Apart, and confined by TLS and passwords only**, as on `main` before this record.
3. **One of the data resources**: a schema on a shared instance in `ehos-data`, bound like an
   application's.

## Decision outcome

Chosen option: **"Apart, never a data resource, and confined by network rules on the database's own
pods"**, because the store of the platform's authority must not share a failure domain, a
superuser or a network path with the applications it governs, and because a rule on the
database's side holds whatever the connecting pod is.

- **Never a data resource.** The governance database is not in the register of resources, is
  never bound, and runs in `ehos-system`, not `ehos-data`. No application's schema, role or
  connection is on its instances, and no role of theirs is on the applications' instances.
- **Confined by the chart.** With the chart's CloudNativePG database, a NetworkPolicy
  `ehos-governance-db` selects its instances' pods (`cnpg.io/cluster`) and admits ingress only:
  - from the governance plane's pods, the server and its migrations, on 5432;
  - from the database's own instances, for replication and a new replica's join;
  - from CloudNativePG's operator, in its own namespace, on 8000 and 5432.

  Nothing else in the cluster reaches it, an environment's pod, an application's database or
  EHOS's operator included: the operator never connects to a database (D-55).
- **An external governance database** is the installer's to confine: the chart cannot write rules
  for a server outside the cluster, and its README says so.

### Consequences

- Good, because a compromised workload, or a pod in a namespace nobody wrote rules for, cannot
  reach the store of the platform's authority, whatever passwords it has learned.
- Good, because the rule is on the database's pods, which exist before any client, so G-23's
  window for a new pod does not open it.
- Good, because an application can never be given, by a binding made by mistake, the database
  EHOS's own authority lives in.
- Bad, because it rests on the network policy controller enforcing it: on a cluster whose network
  plugin enforces no NetworkPolicy, the rule is inert and the database is confined by TLS and
  passwords only. The chart's README names this.
- Bad, because the rule admits pods by their labels in `ehos-system`: anyone who may create a pod
  there with the governance plane's labels is admitted. Only the installer may; EHOS's two service
  accounts create no pods (D-55).
- Bad, because two stores cost more than one: the governance database's backups, upgrades and
  failures are its own, apart from the applications'.
- Neutral: egress from the database's pods is not confined here; they reach the API server and
  DNS as before.

### Confirmation

`test/cluster/governance_database_test.exs`, tagged D-60, each case seen to fail without the rule
on the live cluster and pass restored:

- a pod in a namespace with no rules of its own, and one in an environment's namespace, cannot
  reach the database's pod on 5432;
- the governance plane's pod reaches it;
- the database stays healthy, so CloudNativePG's operator still reaches its instances.

## Pros and cons of the options

### Apart, and confined by network rules on its pods

- Good, because the network refuses what should never try.
- Bad, because it is one more object whose absence would widen access, and it depends on the
  cluster enforcing NetworkPolicy.

### Apart, confined by TLS and passwords only

- Good, because it needs nothing.
- Bad, because a leaked password is then a connection from anywhere in the cluster.

### One of the data resources

- Good, because one instance serves everything, and costs less.
- Bad, because the applications EHOS governs would share the server, its superuser and its
  failures with the record of who may govern them.
- Bad, because a binding, a data decision anyone holding `ehos.resource.manage` makes, could then
  name the platform's own store.

## More information

- The local cluster's `ehos-system` had no NetworkPolicy on 30 September 2026
  (`kubectl -n ehos-system get netpol`).
- Revisit when the governance database moves outside the cluster by default, or when the
  installation's network plugin changes.
