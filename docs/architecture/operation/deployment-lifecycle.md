# A deployment and its lifecycle

<!-- generated: concept deployment-lifecycle -->

**Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md), [D-67](../../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md), [D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md), [D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md), [D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md), [D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)

**Known gaps:** [G-5](../../ADR.md#g-5)

<!-- /generated -->

A **deployment** is one image of an application, pinned by its digest, put into one environment with
one version of its application manifest ([D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). EHOS decides it in full before anything reaches
the cluster, and the operator then makes it run. Its deployer is always a person: when a pipeline
deployed it, the deployment also names the identity it came through.

## How one is decided

In one transaction, so that two deployments decided at once cannot both pass:

- **Who.** The deployer holds `ehos.application.deploy` there, for the whole platform, the
  application, or the application in that environment, and `ehos.application.register` too when
  the manifest's authority differs from what is in force there, a first version included.
- **Where.** An ephemeral environment takes only its own application. Production is refused: it is
  reached by [promotion](promotion.md).
- **What.** The image is pinned by digest, under a registry the installation allows: the governance
  plane refuses another before it decides, by the pattern the cluster's admission uses
  ([D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)),
  and admission still refuses its pods. A pipeline's image on GitHub's registry, a build's
  included, is also held to the path of the repository GitHub's token names
  ([builds](builds.md)); a person's is not. Each need of
  [`ehos.yaml`](ehos-yaml.md) is met or the deployment is refused: a database by a resource binding,
  every secret by a value. Its names, addresses and cluster objects are free, and its database stays
  where it was.
- **Room.** The environment's quota has room for one pod of each application in force there, this
  one in place of the version it replaces, and for one more pod, which a rollout runs beside the
  old one; and the environment's limits take its container. What each asks for is in
  [`ehos.yaml`](ehos-yaml.md), or the environment's defaults ([D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).

Then the manifest's version is put in force and the deployment is recorded, `pending`, with
everything the operator needs to make it. The decision is recorded, allowed or refused.

A deployment is made from files, an image and a manifest with the graph documents, or from a
[build](builds.md) its application's CI registered, named by its id, a commit or `latest` of a
ref. One from a build is decided by the same checks, from the build's own files, takes the build
first so it cannot be removed meanwhile, and keeps it; a promotion and a rotation keep it too.

## Its states

- **pending → activating** once its object is written to the cluster, or **failed** if the cluster
  refuses it.
- **activating → active** once its workload is available, or once the operator reports that it
  was available, though a later rollout of it (a restart, a new service agreement, a switched
  mapped domain) has not finished; the deployment it replaces becomes
  **superseded**, and any promotion waiting on that one is withdrawn. A pending or activating
  deployment overtaken by a later one is superseded too.
- **activating → failed** only when the operator marks its rollout stalled ([D-67](../../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)).
- **withdrawn**, from pending, activating or active, when its ephemeral environment is taken down
  ([D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).

The governance plane learns of each move by asking the cluster every few seconds; it does not watch
([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)). State moves are kept on the deployment; decisions are in the record.

## When a rollout fails

The operator keeps the last workload that was available. When a new one stalls, it puts that one
back and marks the deployment's object, and EHOS then marks the deployment failed and writes no
other deployment over the object ([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md), [D-67](../../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)). The previous version keeps serving.
The mark belongs to the stalled deployment, not to one write of its object: EHOS writes that
deployment again with the mapped domains and service agreements that hold now, and the operator
keeps it stalled and takes the callers of a utility service from it, not from the version it put
back ([D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md)).

At each start, a workload's migrations run first, as its schema's owner role, and in an ephemeral
environment its seed after them ([ephemeral environments](ephemeral-environments.md)). A migration
that passes there has not met production's data, which a seed is not, and nothing checks that it
leaves the schema usable by the version still serving ([G-5](../../ADR.md#g-5)).

## What stays interim

The target lifecycle has two more states, **verifying** and **verified**, in which D-16's build
stage boots a candidate in a throwaway environment and checks it serves what its manifest declares
([D-16](../../ADR.md#d-16)). Until that exists, a candidate is any deployment running in an ephemeral environment of its
application, and promotion trusts the trial ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).

A deployment made from files pairs an image and a manifest its deployer chose, and is named only
as D-129 names it: by the run whose credential deployed it, or by what its deployer stated. One made
from a build names the build, and through it the commit GitHub's token named for a pipeline's
build, or the one a person stated for theirs; either way the image is that commit's by the word of
whoever registered it ([builds](builds.md)). Deploying files stays for
what is built outside CI and for every client made before builds
([D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).

## Where what runs falls short

- **A deployment can stay active while nothing runs**: after a later one that adds a database
  stalls, the operator scales the workload to nothing ([#108](https://github.com/EmpoweredHouse/eh-os/issues/108)).
- **Nothing withdraws an application from production**
  ([#537](https://github.com/EmpoweredHouse/eh-os/issues/537)).
- **A full database instance stalls a deployment without saying why**
  ([#536](https://github.com/EmpoweredHouse/eh-os/issues/536)).

## Where the detail is

The calls, the states and the refusals: [deployments-api.md](../../deployments-api.md),
[refusals.md](../../refusals.md).

Part of [Operation](../operation.md).
