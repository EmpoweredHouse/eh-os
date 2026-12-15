# Secrets

<!-- generated: concept secrets -->

**Maturity:** [Built](../../evidence/stage-8.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), [D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)

**Known gaps:** [G-1](../../ADR.md#g-1)

<!-- /generated -->

A **secret** is a value an application needs that a person supplies, an SMTP password for example.
The application names it in its `ehos.yaml`; a person who may sets its value in EHOS; the workload is
given it when it starts. What the platform makes for a workload itself, its database role's
password or its sign-in key, is not a secret in this sense
([what a workload is given at start](../application/given-at-start.md)).

## Where a value lives

In OpenBao, inside the installation ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)). Two parts of EHOS reach it, each with one half of the
access:

- **the governance plane writes values and deletes them, and cannot read one back.** Its policy in
  OpenBao holds no read;
- **the operator reads values**, and writes none.

OpenBao is also to keep an application's signing keys in its transit engine, which the application
asks to sign with and never reads; the operator makes such a key and cannot export it ([D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md),
decided and not built yet). A compromised operator or governance plane, the installation
administrator and whoever holds a snapshot with its seal key can still sign as any application
that declares a signing key.
Apart from those keys, OpenBao keeps these values and nothing else: a
person's database session needs nothing of it
([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)). The policies are in
[`_openbao_config.tpl`](../../../deploy/charts/ehos/templates/_openbao_config.tpl): the
governance plane's names `ehos/data/*` and `ehos/metadata/*`, the operator's `ehos/data/*`, and
OpenBao mounts no store but `ehos`. An installation administrator who ran an earlier `main`, never
a release, may still hold its `database` and `ehos-operator` stores
([#1558](https://github.com/EmpoweredHouse/eh-os/issues/1558) says how to remove them).

A network rule lets only those two reach OpenBao today; once D-213 is built, also the pods of an
application that declares a signing key. EHOS's database keeps each secret's name, where it
is set and its versions, never a value, and a deployment carries the names and versions it was
given, never a value. No page and no call of EHOS returns a value ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).

OpenBao unseals itself with a key kept in the installation. It sets itself up at its first start and
revokes the root token it used, so no person ever holds one.

**While a deployment uses a value, it is also in a Kubernetes secret** in the environment's
namespace, so in the cluster's own store and its backups. On a server, k3s encrypts that store at
rest with a key kept on the same server ([D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)); a local cluster does not.

## Who sets one

A person holding `ehos.secret.manage` for the application in that environment
([D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)). The application's administrators and the administrator of the whole platform hold it; the
platform operator role does not. The same capability on the application sets its defaults for an
environment template. A value travels in a request's body, never in its address, and is never
written to EHOS's record. Listing a secret's name and versions needs that capability or
`ehos.application.deploy`. A secret that a deployment in force uses is not deleted.

## How a workload is given one

1. **When a deployment is decided**, EHOS resolves each name the workload declares: the
   environment's own value, then, in an ephemeral environment, its environment template's default. A name with
   neither refuses the deployment, and so does OpenBao not answering, before anything reaches the
   cluster.
2. **The operator reads those versions** from OpenBao and writes them into one cluster secret,
   which is never changed, in the environment's namespace.
3. **The workload gets each value as an environment variable at start**, in the container that
   serves; its migrations and seed get none
   ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576)). A running workload keeps its
   values while OpenBao is down.

**Setting a new value rolls the deployments that use it.** A version can be pinned instead. Each
roll keeps the deployer of the deployment it replaces; whoever set the value is in the setting's
record, and in the roll's when their setting made it ([four eyes](promotion.md#four-eyes)). A
rotation in production needs no promotion: it keeps the promoted image and changes only the value
([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).

## Who can reach a value

| Who | How far |
| --- | --- |
| A person through EHOS's console or API | Nowhere: nothing returns a value |
| A person who may deploy where the secret is set | Every value given there, by deploying an image that reads it. In production only an image a process owner approved reaches production ([promotion](promotion.md)); in an ephemeral environment any deployer does, the platform operator role and a pipeline included, and the application's defaults for an environment template reach everyone who may deploy the application |
| The operator | Every value of every application, in OpenBao and in every environment's namespace |
| A compromised governance plane | Every value, by deploying a workload that is given it ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)); it can also overwrite any value, and delete one with every earlier version |
| Controllers that read every secret in the cluster: cert-manager and CloudNativePG's operator, which [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) counts as the platform; and an ingress controller not yet confined to its own namespace and the addresses', k3s's on a server made from a release before 0.15.0 until it is switched ([#823](https://github.com/EmpoweredHouse/eh-os/issues/823)), or EHOS's on an installation not yet upgraded to confine it, or whose upgrade of it did not complete ([#846](https://github.com/EmpoweredHouse/eh-os/issues/846)) | Every value given to a workload, and every secret in EHOS's namespace, OpenBao's seal key among them; cert-manager and CloudNativePG's operator may also make pods there, which reach what EHOS's own pods do ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). EHOS's ingress controller, confined, reads none (`test/cluster/controller_access_test.exs`) |
| The installation administrator | Every value: they hold OpenBao's seal key and its administration, and the cluster's own access |
| Whoever holds a backup | Every value in it: of the cluster's store, with k3s's key on a server, or of OpenBao's volume with its seal key |
| Whoever may read an application's logs | A value the application writes to its output; only keys shaped like credentials are dropped ([logs and telemetry](logs-and-telemetry.md)) |

## What is recorded

EHOS's record holds each value set, rotated or deleted, with the place and the version, and each
listing of them it refused; never a value. OpenBao's own audit names every path the operator reads, and its
lines go to EHOS's own logs ([logs and telemetry](logs-and-telemetry.md)). The governance plane's credential cannot
write to the log store ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)). A compromised log collector can, so a line there
is not proof that OpenBao wrote it. The lines are kept in a store of EHOS's own, which the
applications' lines do not fill; what writes to EHOS's own logs can still push the oldest out
([D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)).

## Where what runs falls short

- **A secret for a system outside the installation is given to a workload that cannot reach it.**
  Outbound traffic is denied by default, and no governed way lets a declared outside dependency
  through ([G-1](../../ADR.md#g-1)).
- **Nothing bounds the total size** of a workload's secrets, and the operator's own check accepts any
  of the application's environment template defaults ([#509](https://github.com/EmpoweredHouse/eh-os/issues/509)).
- **Only signed images should be given secrets**, which would narrow what a compromised governance
  plane reaches, if the commands EHOS runs in an image, its migrations and its seed, are bound to
  the signature too, and EHOS's own image is no longer allowed in an environment
  ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)).

## Where the detail is

The calls and their refusals: [secrets-api.md](../../secrets-api.md). OpenBao in the chart, and
what an installation administrator does with it: the chart's
[README](../../../deploy/charts/ehos/README.md).

Part of [Operation](../operation.md).
