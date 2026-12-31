# Environments, and taking one down

<!-- generated: concept environments -->

**Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-57](../../adr/0057-several-production-environments-and-resources-apart.md), [D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md), [D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md), [D-101](../../adr/0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md), [D-133](../../adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md), [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-172](../../adr/0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md), [D-174](../../adr/0174-the-operator-deletes-on-its-own-only-an-ephemeral-environment-s-namespace-and-leaves-a-production-one-whose-object-is-gone-to-a-person.md), [D-271](../../adr/0271-ehos-s-pods-wait-for-room-rather-than-evict-an-application-s-pod-and-a-part-with-two-or-more-replicas-is-rolled-one-pod-at-a-time.md)

**Known gaps:** [G-22](../../ADR.md#g-22)

<!-- /generated -->

An **environment** is a part of an installation where applications run with their own data,
credentials and policies. It is one of two types:

- **production**, where an application's people work. An installation may have several, a region
  each for example ([D-57](../../adr/0057-several-production-environments-and-resources-apart.md));
- **ephemeral**, which belongs to one application, is made to try a change, and expires
  ([ephemeral environments](ephemeral-environments.md)).

There is no third type: no permanent staging environment.

## What keeps environments apart

- **Their credentials.** A credential names one application in one environment, so one issued for
  an ephemeral environment is refused by the same application in production
  ([credentials and keys](../authority/credentials-and-keys.md)).
- **Their data.** A production environment never uses a resource that serves non-production, and the
  reverse ([D-57](../../adr/0057-several-production-environments-and-resources-apart.md)); a resource binding across that line is refused
  ([resources and schemas](resources-and-schemas.md)).
- **Their namespace.** Each environment is a namespace of its own in the cluster, with its quota, its
  limits and network rules that deny by default ([the operator](operator-and-cluster-objects.md)).
  The quota and limits bound the server's disk as well as its processors and memory, so a pod that
  writes past its own share is evicted alone; ephemeral environments are counted, but nothing
  bounds how many production ones there are
  ([#624](https://github.com/EmpoweredHouse/eh-os/issues/624)).
  A production environment's quota and limits are the chart's until it is given its own through
  EHOS, by whoever may make one, within a ceiling the chart sets; each change is recorded, and
  decided one at a time with the deployments there
  ([D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)). A
  quota lowered below what is deployed is taken: nothing running stops, and the decision names the
  applications whose next deployment no longer fits. The operator holds every environment's quota
  to its ceiling again, and a ceiling lowered under one applies at once, the environment saying so;
  the governance plane counts a deployment against what is applied.
- **Who comes first.** The quotas of all environments together may promise more than the server
  holds. When it runs short, the scheduler places EHOS's own pods first: the governance plane, the
  operator, OpenBao and the databases. Production's pods come next, and then an ephemeral
  environment's, which evict nothing to start
  ([`priority-classes.yaml`](../../../deploy/charts/ehos/templates/priority-classes.yaml),
  [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
  The ingress controller runs as Kubernetes' own critical class, above them all. The operator
  gives a workload's pods their class from the environment's object, and an admission policy
  refuses a pod in an environment that names EHOS's own
  ([`operator-admission.yaml`](../../../deploy/charts/ehos/templates/operator-admission.yaml)).
  Priority makes no room the server does not have. A pod of EHOS's that rolls, made
  beside the pod it replaces, waits for room and evicts nothing; a pod made only once its old one
  is gone, such as a database's or OpenBao's, still evicts a workload's pod to take its room back, as
  [D-271](../../adr/0271-ehos-s-pods-wait-for-room-rather-than-evict-an-application-s-pod-and-a-part-with-two-or-more-replicas-is-rolled-one-pod-at-a-time.md) decides
  ([#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081)). Nor does it decide alone when
  memory runs low: the kubelet first evicts pods that use
  more than they request, EHOS's own among them, and priority orders only the pods on each side of
  that line. It never evicts a pod of Kubernetes' critical classes: the ingress controller and the
  controllers below
  ([D-241](../../adr/0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)).
  The controllers the installation brings beside EHOS, cert-manager, trust-manager
  and CloudNativePG's operator, run as `system-cluster-critical`, above EHOS's own class, with
  requests of their own, so no pod of EHOS's evicts one it depends on
  ([EmpoweredHouse/ehos-tools#500](https://github.com/EmpoweredHouse/ehos-tools/issues/500),
  [EmpoweredHouse/ehos-tools#576](https://github.com/EmpoweredHouse/ehos-tools/issues/576)). An
  installation made before
  [ehosctl 0.29.0](https://github.com/EmpoweredHouse/ehos-tools/releases/tag/v0.29.0) runs them
  so only once it is installed again or upgraded to another EHOS, as that release's notes say.

What does not keep them apart: every environment reaches every address the installation serves
publicly, through the ingress controller
([the operator](operator-and-cluster-objects.md#the-network)).

## Who makes one

A production environment is made by a person holding `ehos.environment.manage` for the whole
platform: the administrator of the whole platform and the platform operator role hold it. An ephemeral one is
made by whoever may deploy its application ([ephemeral environments](ephemeral-environments.md)).
The governance plane records the environment and writes its object to the cluster in the same
decision; the operator makes the namespace from it.

## Taking one down

A person or a pipeline removing an environment types its name. Every removal is recorded, allowed or
refused, an expiry included.

**A production environment** is removed only by someone holding `ehos.environment.remove_production`,
which only the administrator of the whole platform holds ([D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)), and only once nothing names it:
no role binding, no version of a manifest in force, no resource binding, no deployment that may be in
force ([D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)), no secret ([#503](https://github.com/EmpoweredHouse/eh-os/issues/503)), no mapped domain ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)), and no promotion waiting ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).

**An application's ephemeral environment** is taken down whole ([D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)), by a person who may deploy
the application, by its pipeline, or by EHOS when it expires:

1. In one transaction, its deployments are withdrawn, the promotions waiting on them are withdrawn,
   its role bindings, sign-in and people agreements, versions in force and secrets' rows are
   deleted, its environment object is deleted, and its row is marked removed.
2. After that commits, its deployments' objects are deleted, each found by the deployment it names,
   never by a name that may come back ([D-101](../../adr/0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)), and its secrets' values are purged from OpenBao
   ([#503](https://github.com/EmpoweredHouse/eh-os/issues/503)).
3. The operator drops its data: each application's schema and roles on the non-production resource.
   It drops data only when the environment's object says it is ephemeral and the database role was
   made to be dropped. A resource binding keeps the schema's name until the data is gone.

**Its namespace goes with its object.** The operator holds an environment's object until it has
deleted the namespace, and it ties the namespace to that one object, not to its name: an environment
whose name was used before never takes over a namespace the earlier one left. A namespace whose
object is gone, however that came about, is deleted by the operator when the object is deleted, or
failing that, by a sweep the operator repeats on its own, and only once no deployment
names the environment
([D-172](../../adr/0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md)).
The operator deletes so only an ephemeral environment's namespace. A production environment's,
whose object went without the operator's finalizer or came back with a new uid, for example in a
cluster restore, is left for an installation administrator, and the operator logs it. The
administrator deletes it, or gives it the new object's uid, and the operator takes it over
([D-174](../../adr/0174-the-operator-deletes-on-its-own-only-an-ephemeral-environment-s-namespace-and-leaves-a-production-one-whose-object-is-gone-to-a-person.md)).

An ephemeral environment that the release command makes belongs to no application. Someone holding
`ehos.environment.manage` for the whole platform removes it, and it is taken down whole. It expires
as any other does ([D-133](../../adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md)).

Production's data is guarded by EHOS's code twice: the governance plane never asks for it to be
dropped, and the operator refuses to drop it. The drop itself is a job the operator runs, as the
schema's owner role, which no admission policy sees; admission policies refuse only deleting a
database role not made to be dropped, and asking CloudNativePG to drop a schema. Neither guard holds
against a compromised governance plane, whose deployment's migrations run as the schema's owner
([its trust boundary](../cross-cutting/governance-plane-trust.md)).

**What stays.** A removed environment keeps its row, so the record keeps naming it, and its name is
free again once its objects are gone ([D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)). A credential issued for the old environment names it
by name, so a new environment of the same name accepts it until it expires, at most ten minutes.

## Where what runs falls short

- **Nothing withdraws an application from production.** A production environment where any
  application was ever deployed can therefore never be removed
  ([#537](https://github.com/EmpoweredHouse/eh-os/issues/537)).
- **One cluster.** Every environment is in the installation's own cluster; how one in another
  cluster would be realised is not designed ([G-22](../../ADR.md#g-22)).

## Where the detail is

The calls and their refusals: [environments-api.md](../../environments-api.md). Who holds which
platform role: [roles and capabilities](../authority/roles-and-capabilities.md).

Part of [Operation](../operation.md).
