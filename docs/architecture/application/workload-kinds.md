# Kinds of workload

<!-- generated: concept workload-kinds -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/pull/1800) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-19](../../ADR.md#d-19), [D-22](../../ADR.md#d-22), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md), [D-188](../../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md), [D-190](../../adr/0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md)

<!-- /generated -->

A **workload** is anything EHOS deploys. The target has three kinds of thing EHOS knows, two of them
deployed ([D-19](../../ADR.md#d-19), and for a utility service
[D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)):

| Kind | What it is | Contract | What EHOS gives it |
| --- | --- | --- | --- |
| **Business application** | The company's own process, built from its contract | Required | Everything: identity, deployment, environments, data, secrets, logs, and conformance |
| **Utility service** | A program that takes a request and gives an answer, such as a converter; any language | None | A registered name, deployment, environments, secrets, observability and the hosts outside that it names. What it may not ask for is below |
| **External system** | Something EHOS does not deploy, such as another product | None | A registered identity and grants |

The line between them is the contract: publishing an event needs one, serving requests does not. A
utility that starts recording events has stopped being a utility ([D-19](../../ADR.md#d-19)).

A **frontend** is not a utility service: it needs a public entry and sign-in, which a utility
service may not ask for ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
While it serves one application it may live inside that application's workload
([D-22](../../ADR.md#d-22)). One that serves several was to become a workload of its own, in the
utility category as D-22 had it, which is not designed. Frontends share their look through the
design system.

A **utility service** is an application of another kind
([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)):

- **It says what it is.** Its `ehos.yaml` says `kind: service`, and may not ask for a database, the
  people directory, mail, sign-in, another utility service or a public entry. It may name hosts
  outside the installation, which are its authority as an application's are.
- **It has a manifest with nothing to offer.** `ehosctl` writes the manifest from `ehos.yaml`
  alone, with no capability and no role, so its repository needs no Elixir.
- **It is deployed and promoted as an application is.** One copy runs in an environment, and the
  applications there share it. A person with the administrator role approves its promotion, or a
  person whom one binds the process owner role on it. A promotion that adds a host needs more,
  as the next point says.
- **Its hosts are seen and agreed where it is used.** What an application sends to it can reach
  those hosts, so EHOS shows them on each application that calls it and on each service
  agreement. A service agreement for a service that names hosts holds only once a person who may
  approve for the application has agreed too. A promotion that adds a host needs an approver who
  may approve for each application with a service agreement there.
- **An application reaches it only by a service agreement.** The application asks in its
  `ehos.yaml`, a person who may deploy the service agrees, and the network rules admit only the
  pods of the applications whose service agreement holds. The network rules are the only guard: the call carries
  no credential and no TLS, and the node reaches every pod whatever the rules say. The cluster's
  DNS still answers a utility service, and it reaches the ingress controller, as every pod does,
  so one that is broken can send out what its callers give it that way, and to the hosts it names
  ([G-1](../../ADR.md#g-1)). The threat model lists the other limits of this guard
  ([a workload to a utility service](../cross-cutting/threat-model.md#the-trust-boundaries)).
- **It is copied into an application's ephemeral environments.** An environment template's service
  entry names, for one application, a utility service and a production environment. An ephemeral
  environment of that application made from that environment template, such as a pull request
  preview, gets a copy of the build active there. The environment gets the copy when its version
  asks for the service, unless the person who made it opted out of the environment template's
  entries. The copy
  runs with that environment's secrets or the environment template's defaults. Only that
  application's pods there reach it ([D-188](../../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)). A person who may deploy the service sets the entry. A
  person who may approve the application's releases agrees to its hosts. Either of them removes
  it, and the application's next deployment there withdraws the copy ([D-190](../../adr/0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md)).

What runs today: `ehos.yaml` says the kind, and an application's names the utility services it
calls. EHOS reads both and refuses a utility service's file that asks for what one may not have
([what a workload asks for](../operation/ehos-yaml.md)). EHOS registers a utility service from a
manifest that offers nothing, which the console writes from the service's `ehos.yaml`, and keeps
the kind of each application from its first manifest: a manifest of the other kind under that name
is refused wherever EHOS takes one
([`Ehos.Applications.same_kind/2`](../../../lib/ehos/applications.ex),
[the manifest](../../manifest.md#ehosmanifestv9)). EHOS deploys a utility service to an ephemeral
environment of its own and promotes it as an application, approved by the same people
([`Ehos.Deployments`](../../../lib/ehos/deployments.ex),
[`test/ehos/utility_service_promotion_test.exs`](../../../test/ehos/utility_service_promotion_test.exs)).
A utility service that names hosts outside reaches them through a proxy of its own, as an
application does ([reaching a host outside](../operation/hosts-outside.md),
[`test/cluster/utility_service_test.exs`](../../../test/cluster/utility_service_test.exs)). The operator
marks a utility service's pods, and they open no direct connection to the other pods of their
environment; through the ingress controller they still reach every public entry, as every pod
does ([the operator's network rules](../operation/operator-and-cluster-objects.md#the-network)). A person who may deploy a utility service in an environment gives and withdraws a
service agreement there, in the console, the API or `ehosctl`. EHOS records each one
([`Ehos.Services.Agreements`](../../../lib/ehos/services/agreements.ex),
[the agreements API](../../agreements-api.md#service-agreements)). Where the service's version in
force there names a host, the service agreement holds only once a person who may approve the
application's releases there agrees to those hosts too, and stops holding when the hosts change
other than by a promotion, as a deployment outside production can change them; that side is given and withdrawn on the application's
tab, under For you on Home, in the API or with `ehosctl`, and is recorded. Both sides, For you, the API's
listing and an application's deployments show the hosts of the service in that environment, and
the review of a deployment or a promotion of an application that starts to ask for the service
shows them. A promotion of the service that adds a host keeps the hosts and the callers on its
request, and its approval reads them again under the environment's lock, needs an approver who
may approve for each caller, and agrees for each caller's side, so none is cut off
([`Ehos.Promotions.Callers`](../../../lib/ehos/promotions/callers.ex),
[`test/ehos/service_hosts_promotion_test.exs`](../../../test/ehos/service_hosts_promotion_test.exs)). While it holds, the operator
admits the workload pods of that application, and no other pod, to the service's ports, and gives
them the service's address. The address names a port of the entry's `Service` that does not move
when the service serves the entry on another port, so a caller keeps it
([`Ehos.Cluster.entry_port/0`](../../../lib/ehos/cluster.ex)). A change reaches the cluster without
a deployment of either side, also while the service's rollout is stalled
([D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md),
[the operator's network rules](../operation/operator-and-cluster-objects.md#the-network),
[`test/cluster/utility_service_test.exs`](../../../test/cluster/utility_service_test.exs)). EHOS
refuses to deploy an application to a production environment where a utility service it asks for
has no active deployment, so a first rollout of the service that fails takes no address from a
caller ([`Ehos.Deployments.Checks.services_deployed/2`](../../../lib/ehos/deployments/checks.ex)).
In an ephemeral environment of the application, EHOS deploys it with no address, unless an
environment template copies the service there, as below. It
refuses a deployment of the service that serves nothing while a service agreement names it, and
takes down an ephemeral environment's callers with the service, so no other path takes the service
from under them. A build
may carry the service's OpenAPI file, which EHOS keeps as it came and gives as a download
([the bundle](../../bundle.md)). A workload with no contract can still be deployed by writing an
application's manifest for it by hand, with a capability and a role, and EHOS cannot tell it from
an application.

In such an ephemeral environment, the application's deployment makes each copy that the
environment template's service entries give. It does so under the environment's lock, with a
service agreement that names the environment template and with the copy's address. A copy that
cannot be made refuses the deployment, naming the service. A name both use, no room in the quota
for both and a secret of the service with no value there are among what refuses it. Each later
deployment there is refused the same way until the entry is removed or skipped, or the cause is
gone. The deployment
records each entry it skipped and why. Before it counts the quota, it withdraws a copy the
environment template no longer gives
([`Ehos.Deployments.Copies`](../../../lib/ehos/deployments/copies.ex),
[`test/ehos/service_copies_test.exs`](../../../test/ehos/service_copies_test.exs)). On a
cluster, the application there reaches its copy at the address it is given. No pod of another
namespace, production's included, reaches the copy. The copy reaches none of production's pods
directly. Through the ingress controller it reaches production's public addresses, as every pod
does ([`test/cluster/utility_service_test.exs`](../../../test/cluster/utility_service_test.exs)).
The network rules are the only guard, with the limits the threat model lists
([a workload to a utility service](../cross-cutting/threat-model.md#the-trust-boundaries)).
On the service's page, the console sets and removes an entry. Under For you on Home, it agrees
to an entry's hosts and removes the entry. It marks a copy's service agreement on the application's ephemeral
environment. EHOS's API and `ehosctl` do the same ([ephemeral environments](../operation/ephemeral-environments.md#its-environment-template)).

`ehosctl` writes a utility service's `ehos.yaml` and its pipeline
([starting a utility service](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/docs/commands/init.md#start-a-utility-service)).
The pipeline calls a shared workflow of ehos-tools, released with `ehosctl`
([T-27](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0027-a-utility-service-s-pipeline-is-a-workflow-of-ehos-tools-released-by-ehosctl-s-tag-which-installs-the-ehosctl-of-that-tag.md)).
`ehosctl` checks the `ehos.yaml` and writes the
bundle, so the repository needs no Elixir. That pipeline runs under a trust that names no
workflow, because a trust that names one refuses a workflow that the repository calls from another
repository ([#1574](https://github.com/EmpoweredHouse/eh-os/issues/1574)).

## Where what runs falls short

- **The hosts as a bound on what a caller sends.** The proxy holds the service to the hosts and
  ports it names, not to a path, a method or a body; the service's code alone bounds what it sends
  there of what a caller gave it, and the host sees the service, not the caller
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
- **Hosts measured against what runs.** As for an application, a utility service's added hosts are
  measured against its version in force, not against what its deployment in force reaches
  ([#931](https://github.com/EmpoweredHouse/eh-os/issues/931)).
- **A withdrawal and a stalled rollout of the service.** A withdrawal reaches a stalled service
  after a pass of the poller and one of the operator, as at any other time, but no test on a
  cluster shows it: an agreement holds only where a promotion deploys, and a version that stalls
  cannot be promoted. Unit tests show both orders
  ([`test/ehos/services/agreements_test.exs`](../../../test/ehos/services/agreements_test.exs),
  [`test/ehos/operator/deployment_controller_test.exs`](../../../test/ehos/operator/deployment_controller_test.exs)).
  On an object stalled by an operator that did not name the stalled deployment, as one before
  [D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md),
  it waits for the operator's next pass to name it; while the object cannot be read, it waits,
  and EHOS logs why. A caller put back with its last available version keeps the service's
  address, which the service's rule refuses
  ([#1611](https://github.com/EmpoweredHouse/eh-os/issues/1611)).
- **A connection open at a withdrawal.** The network rules refuse a new connection, and one that
  is already open stays open
  ([a workload to a utility service](../cross-cutting/threat-model.md#the-trust-boundaries)).
- **A copy made again while its old object is still deleted.** When a copy is withdrawn and made
  again within seconds, the new copy can be written onto the object the cluster still deletes.
  Nothing then runs, and the application's calls to the service there fail until the environment
  is taken down
  ([#1781](https://github.com/EmpoweredHouse/eh-os/issues/1781)).
- **A copy's own deployments are listed nowhere.** The application's ephemeral environment marks
  the copy's service agreement, but the service's page and its history in the API do not list the
  copy. No person withdraws a copy by hand, and the review of a deployment does not count it
  ([#1786](https://github.com/EmpoweredHouse/eh-os/issues/1786)).
- **A frontend over several applications.** Pages that call other applications live in one
  application's workload and name the others, each of which agrees first. A frontend as a workload
  of its own is not designed ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).
  How pages call another application: [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
  [signing in to an application](../authority/application-sign-in.md).
- **Files of a utility service's own.** A utility service keeps nothing between two requests, and
  what it writes goes with its pod. A proposed record plans storage for one, used by one application
  ([D-256](../../adr/0256-a-utility-service-may-keep-files-in-storage-of-its-own-for-one-application-and-a-new-version-starts-on-a-copy-only-after-the-old-one-has-ended.md)).
- **A check that a utility records no event.** Nothing would stop one.
- **External systems.** None can be registered, so none has an identity to call an application with.
  An application reaching out to one is a separate gap ([G-1](../../ADR.md#g-1)).

The application template makes one kind: a business application with ehos_contract, the design
system, and an `ehos.yaml` that serves pages and signs people in
([the application template](../platform/application-template.md)). A utility service's repository
has no template.

## Where the detail is

Why a contract draws the line: [D-19](../../ADR.md#d-19). The design system: [components and interfaces](../platform/components-and-interfaces.md).

Part of [The application](../application.md).
