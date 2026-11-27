# What must stay replaceable

<!-- generated: concept replaceable-seams -->

**Maturity:** [Decided](../../ADR.md#d-23) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-23](../../ADR.md#d-23), [D-24](../../adr/0024-identity-issued-by-ehos.md), [D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md), [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-60](../../adr/0060-ehos-database-apart-and-confined.md), [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)

**Known gaps:** [G-16](../../ADR.md#g-16)

<!-- /generated -->

The target is that the parts EHOS runs on can be swapped without touching an application's contract
or what it records: a company's own sign-in, a cloud's managed cluster or database, a cloud's store
for secrets. One seam has two implementations: the databases applications get, which can be
PostgreSQL instances in the installation or a database outside it. Each other seam runs one
implementation today, or none yet, so it is a decision, not something shown.

Two kinds of change are kept apart. **Swapping** an implementation puts another behind the same
seam. **Configuring** one points it at what an installation has, such as an external database or
another registry, and is what moves EHOS between a laptop, a server and a cloud
([D-23](../../ADR.md#d-23)).

## The seams

| Seam | What runs today | What decides it can be swapped | How far the code is ready |
| --- | --- | --- | --- |
| Where people sign in | EHOS's own sign-in, which issues every credential | [D-24](../../adr/0024-identity-issued-by-ehos.md): a company's own provider becomes configuration, behind EHOS's sign-in, with credentials unchanged | Not at all: there is no second provider and no seam for one |
| What runs the workloads | k3s on one server; k3d on a laptop | [D-23](../../ADR.md#d-23): a managed cluster in a cloud, differing only in configuration | The cluster is reached through one implementation, behind interfaces the tests replace; no managed cluster has been run |
| The databases applications get | PostgreSQL instances run by CloudNativePG in the installation, or a PostgreSQL database outside it, such as one on Cloud SQL | [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md): a resource names its provider. [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md): the second provider is a database outside the installation, which the chart lists | [A database outside the installation](../operation/resources-and-schemas.md#a-database-outside-the-installation) serves a deployment. Its check passed on Cloud SQL, and has not run on RDS |
| EHOS's own database | The same, in its own instance | [D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md), [D-60](../../adr/0060-ehos-database-apart-and-confined.md): the chart takes an external database instead | Configuration only, never run against one |
| Where secrets' values are kept | OpenBao in the installation | [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md): EHOS keeps a reference, and a second store changes its two clients, not the model | One store; secrets can be turned off, not moved |
| Where logs go | The log store and collector EHOS runs | [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md): the installation may send them to a destination of its own instead | The destination is configuration; reading logs through EHOS needs EHOS's store |
| What carries events between applications | Nothing yet ([what carries the events](../system/event-bus.md)) | [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md): the engine's bus is a seam, and EHOS supplies its implementation; [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md): NATS JetStream through a bus proxy of each application's own, and another transport is another proxy and server | The engine has the seam and a suite any bus adapter must pass; its only implementation runs inside one application ([G-16](../../ADR.md#g-16)) |

The ingress controller, the certificate issuer and the registry are configured, not swapped: the
installation names its own registry and its own certificate issuer, and expects Traefik and
cert-manager. Two seams the old design named have no code ([G-1](../../ADR.md#g-1)): a gateway for
models, which a proposed record designs
([D-182](../../adr/0182-an-application-reaches-an-ai-model-through-a-model-gateway-open-source-litellm-that-ehos-alone-configures-with-a-key-and-a-budget-that-a-model-agreement-gives-it-in-one-environment.md)),
and a gateway for outside systems, which has no record.

## Why it holds, and where it is shown

What an application depends on is its contract, its `ehos.yaml` and the credentials EHOS issues,
never the implementation behind them: `ehos.yaml` names a kind of need, never a provider, a cluster
or a hostname ([what a workload asks for](../operation/ehos-yaml.md)). So swapping a seam would
change EHOS and the installation, not the applications. The databases applications get show it
once: an application bound to a database outside the installation runs unchanged, with the same
`ehos.yaml` and the same variables it is given: its connection names another host, and its CA
file holds that database's CA
([a database outside the installation](../operation/resources-and-schemas.md#a-database-outside-the-installation)).
No other seam has a second implementation yet.

## Where what runs falls short

- **One seam has a second implementation**: the databases applications get. It serves a
  workload's connection; a person's data session through EHOS is not served there
  ([resources and schemas](../operation/resources-and-schemas.md#a-database-outside-the-installation)).
  No other seam in
  EHOS, ehos_contract or ehos-tools has one. The server under an installation can be made in four
  clouds, all running k3s, and two of them have made a real server
  ([installation and upgrade](../platform/installation-and-upgrade.md)).
- **Some of the installation assumes one implementation**: the page shown while EHOS is down is
  Traefik's, the console's route is Traefik's own and only EHOS's Traefik may reach the console
  ([`console-route.yaml`](../../../deploy/charts/ehos/templates/console-route.yaml),
  [`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml)), and the databases' and OpenBao's
  certificates need cert-manager.

Part of [Across the areas](../cross-cutting.md).
