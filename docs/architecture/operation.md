# Operation

Getting an application running and keeping it running: what it asks for, the environments it runs
in, its data and its secrets, how a change reaches production, and what EHOS makes in the cluster
for it.

A developer's change is deployed first to an ephemeral environment of its application, made from an
environment template, with its own data on a non-production database. There it runs as a candidate.
A person who may deploy asks for it to be promoted; the application's process owner approves; the
same image and manifest then reach production. Throughout, EHOS's governance plane decides and
records, and EHOS's operator makes what was decided real in the cluster.

![In EHOS's namespace, the governance plane writes EHOS's objects and secrets' values; the operator reads both, and makes each deployment's workload in its environment's namespace and its application's schema on a resource in the data's namespace; numbered connectors for what crosses](img/operation.svg)

The picture leaves out two namespaces where the operator also makes proxies: one for
[hosts outside](operation/hosts-outside.md), one for [events](system/event-bus.md). For a database
outside the installation, a Job makes the schema
([resources and schemas](operation/resources-and-schemas.md#a-database-outside-the-installation)).

## How it holds together

- **A workload declares; EHOS decides.** `ehos.yaml` says what a workload needs, never what it is
  granted. A database, a secret, an address or sign-in is met by people and mechanisms EHOS governs,
  or the deployment is refused before anything reaches the cluster
  ([what a workload asks for](operation/ehos-yaml.md)).
- **Decide, then make.** The governance plane decides each deployment in full, in one transaction,
  and writes the outcome as EHOS's own objects. The operator, a separate role with separate
  permissions, reads them and makes the cluster's objects. The cluster's permissions keep each to
  what it may write, and admission policies hold the operator to its namespaces and kinds of
  object whatever its code does
  ([D-26](../adr/0026-one-image-two-roles.md), [D-55](../adr/0055-operator-realises-environments-and-deployments.md)).
- **Production only by promotion.** Nothing is deployed to production directly. A candidate is
  promoted, and the application's process owner approves it; by default not the person who deployed
  it or asked for it ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
- **Environments apart.** Each has its own credentials, its own data on a resource of its class, and
  a namespace that denies traffic by default. An ephemeral environment belongs to one application
  and is taken down whole, its data dropped with it ([D-57](../adr/0057-several-production-environments-and-resources-apart.md), [D-100](../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
- **Values no interface returns.** A secret's value is kept in OpenBao, written by the governance
  plane, which cannot read it back, and read by the operator alone of EHOS's parts, which copies it into the workload's namespace, where cert-manager, its cainjector and CloudNativePG's operator read it too, and, on an installation not yet upgraded to confine it, the ingress controller ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579), [#846](https://github.com/EmpoweredHouse/eh-os/issues/846)); no page or call returns it ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
- **What runs keeps running.** A workload is given its database password and its secrets when it
  starts, so it keeps running while the governance plane or OpenBao is down; while the governance
  plane is down, nobody can sign in to it. The operator keeps the last workload that was available when a rollout fails, and
  nothing a workload does waits on the log collector. After EHOS is uninstalled, a workload keeps
  running, but its pod cannot restart until a reinstall
  ([#622](https://github.com/EmpoweredHouse/eh-os/issues/622)).
- **Logs are attributed by the platform** and read through EHOS, one application in one environment
  at a time, each read recorded ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)).

## What it does not protect against

- **A compromised governance plane** reaches every application's data and secrets, by writing
  EHOS's objects and having the operator make them, and reads every log ([D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)). Its writes bypass EHOS's own record.
  The cluster's audit log shows them, under EHOS's own account and without their content
  ([D-264](../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). An older server has
  the log once its administrator turns it on ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)), and a flood of long requests can push lines out
  before EHOS copies them ([#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)).
- **A compromised operator** reads every secret and every application's database password, and so reaches every
  application's data, production's included. **The installation administrator**, with the
  cluster's own access, reaches everything.
- **Inside the installation, some traffic is plain HTTP**: from the ingress controller to each
  workload and to the MCP server, from workloads to their bus proxies, to utility services and to the
  log collector, and to the log stores and their proxy
  ([certificates](operation/certificates.md#what-is-not-tls)).
- **Anyone who may deploy where a secret is set** is given it, by deploying an image that reads it.
  That is how production's secrets are guarded by the promotion, and why an ephemeral environment's
  are reachable by every deployer of its application ([secrets](operation/secrets.md)).
- **The network** separates environments, not the applications inside one, and every environment
  reaches every address the installation serves publicly
  ([the operator](operation/operator-and-cluster-objects.md#the-network)).

## Concepts

<!-- generated: area operation -->

| Concept | Maturity |
| --- | --- |
| [What a workload asks for](operation/ehos-yaml.md) | Built |
| [Environments, and taking one down](operation/environments.md) | Built |
| [Ephemeral environments and environment templates](operation/ephemeral-environments.md) | Built |
| [Resources, resource bindings and schemas](operation/resources-and-schemas.md) | Built |
| [Secrets](operation/secrets.md) | Built |
| [Promotion to production](operation/promotion.md) | Built |
| [A deployment's own identity](operation/deployment-identity.md) | Built |
| [Builds, registered before they are deployed](operation/builds.md) | Built |
| [A deployment and its lifecycle](operation/deployment-lifecycle.md) | Built |
| [The operator and EHOS's cluster objects](operation/operator-and-cluster-objects.md) | Built |
| [Reaching a host outside the installation](operation/hosts-outside.md) | Built |
| [Logs and telemetry](operation/logs-and-telemetry.md) | Built |
| [Reaching an application's data](operation/data-sessions.md) | Built |
| [Certificates inside an installation](operation/certificates.md) | Built |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, or departs from it as a record allows, its page says how.

## Where the rest is

- Deploying an application, and the installation's first environment: [INSTALLING.md](../INSTALLING.md).
- The keys of `ehos.yaml`: [ehos-yaml.md](../ehos-yaml.md).
- The calls: [environments-api.md](../environments-api.md),
  [deployments-api.md](../deployments-api.md), [promotions-api.md](../promotions-api.md),
  [secrets-api.md](../secrets-api.md), [deployment-identity-api.md](../deployment-identity-api.md).
- What a refusal says: [refusals.md](../refusals.md).
- `ehosctl`'s commands: [ehosctl.md](../ehosctl.md).
- What the chart installs, and its values: the chart's [README](../../deploy/charts/ehos/README.md).
