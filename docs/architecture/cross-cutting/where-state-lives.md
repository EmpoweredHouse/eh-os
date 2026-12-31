# Where the state lives

<!-- generated: concept where-state-lives -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-02](../../ADR.md#d-02), [D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md), [D-33](../../adr/0033-credential-format-and-keys.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-60](../../adr/0060-ehos-database-apart-and-confined.md), [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), [D-198](../../adr/0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md), [D-202](../../adr/0202-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-resource-too-so-a-binding-on-another-resource-never-writes-over-a-kept-one.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md), [D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md), [D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)

**Known gaps:** [G-17](../../ADR.md#g-17), [G-18](../../ADR.md#g-18)

<!-- /generated -->

EHOS keeps decisions and the record of them; each application keeps its business data and what
happened in it; the values of secrets and the logs each have a store of their own. No application
reads another's store, and EHOS reads none of an application's. This page says where each kind of
state is kept, who writes and reads it, and what is lost with what.

## What EHOS keeps

| State | Kept in | Written by | Read by |
| --- | --- | --- | --- |
| People, role bindings, sign-in agreements and people agreements, application manifests and the version in force, environments, deployments, promotions, resources, deployment identities | EHOS's own database, apart from every application's ([D-60](../../adr/0060-ehos-database-apart-and-confined.md)) | The governance plane | The governance plane |
| The audit record | The same database, one row per decision, which the running server can only add to ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)) | The governance plane | Whoever may read it, through EHOS |
| The keys that sign credentials | A secret of the cluster's, never the database ([D-33](../../adr/0033-credential-format-and-keys.md)) | Generated when EHOS is installed, unless the installation supplies its own; rotated by hand by the installation administrator | The governance plane's server, and cert-manager, its cainjector and CloudNativePG's operator, which read every secret in the cluster, as does an ingress controller not yet confined ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579); [others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| The secrets that phones share with EHOS for a second factor, and the hashes of recovery codes | EHOS's own database; every secret encrypted with one key, not the one that signs sessions, which a secret of the cluster's holds, and no recovery code, only its hash ([D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)) | The governance plane; the key, generated when EHOS is installed unless the installation supplies its own | The governance plane's server, which alone is given the key; the controllers that read every secret read the key too ([others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| What EHOS decided, for the cluster | EHOS's five kinds of object, and their status | The governance plane, and the chart for a Resource; the status, the operator | The operator; the status, the governance plane |
| What verifies a data session's password, never the password | EHOS's own database while the session lasts, and the session's object and the Secret the operator writes from it until its role is dropped ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)) | The governance plane, from the person's client; the operator, in `ehos-data` | The operator and CloudNativePG's operator; whoever reads the cluster's objects in `ehos-system` |
| Secrets' values | OpenBao, in the installation; EHOS keeps their names, versions and who set them, never a value ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | The governance plane, which cannot read them back | The operator, which copies them for the workload |
| What the operator makes | Each environment's namespace: its workloads, network rules, and the secrets a workload is given | The operator | The workload, and cert-manager, its cainjector and CloudNativePG's operator, which read every secret, as does an ingress controller not yet confined ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579); [others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| An application's data on a database outside the installation | That database, which the company runs, with its schema and two roles for each deployment; EHOS keeps where the database is and its last check ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)) | The application, and a person whose role is in the schema's write group; its schema and roles, EHOS's provisioning Job; also the managing role, the role the chart names to grant the group roles, the database's own administrator, and the operator through the roles' passwords ([the threat model](threat-model.md#to-a-database-outside-the-installation)) | The application; a person whose role the installation administrator makes a member of a group; the managing role and the role the chart names to grant the group roles, which reach every schema there; the database's own administrator; and the operator, which makes the roles' passwords ([the threat model](threat-model.md#to-a-database-outside-the-installation)) |
| The managing role of a database outside the installation | A Secret in `ehos-data`, which `ehosctl resources add-database` writes | The installation administrator | EHOS's check Job, which the operator starts for each listed database, and its provisioning Job, which it starts for the deployments it names, though it never reads the Secret ([the threat model](threat-model.md#to-a-database-outside-the-installation)); the cluster's administrator; cert-manager, its cainjector and CloudNativePG's operator, which read every secret in the cluster, as does an ingress controller not yet confined ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579); [others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| The passwords of a deployment's roles there | A Secret in `ehos-data`, named after the resource, the application and the environment, and its copy in the environment's namespace, as for an instance ([D-198](../../adr/0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md), [D-202](../../adr/0202-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-resource-too-so-a-binding-on-another-resource-never-writes-over-a-kept-one.md)) | The operator | The operator, which makes them and reads their copy; the provisioning Job and the workload; whoever reads the Secrets of the environment's namespace; the cluster's administrator; cert-manager, its cainjector and CloudNativePG's operator, which read every secret in the cluster, as does an ingress controller not yet confined ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579); [others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| Events on their way between applications, and parked messages | The volume of the NATS server, in the clear: an event up to its stream's maximum age, a parked message until a person delivers it again or drops it ([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md)) | The bus proxy of the application that publishes; the operator, which parks a message | The bus proxies of the applications that subscribe; the operator; whoever reads the disk ([what carries the events](../system/event-bus.md)) |
| The keys the NATS server trusts | A Secret in `ehos-system` ([`operator.yaml`](../../../deploy/charts/ehos/templates/operator.yaml)) | The operator, at its first start | The operator, and the controllers that read every secret ([others who reach as far](governance-plane-trust.md#others-who-reach-as-far)) |
| The installation's licenses, and the private key it registers with | EHOS's own database ([D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)) | The governance plane | The governance plane ([editions and licenses](../platform/editions-and-licenses.md)) |
| Logs | Three log stores, the applications', EHOS's own and the security logs ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md), [D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)), each query narrowed to one application in one environment ([D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)) | The collector, through the log stores' proxy, which lets the governance plane only read ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)) | The governance plane, for whoever may read them |

What a deployment ran, its image digest, its manifest's digests and the decision that allowed it, is
kept on its row for good, and so is each promotion's approval. A role binding, a sign-in agreement,
a resource binding or a secret is deleted when it ends; what remains of it is the decision in the
audit record ([the things with a lifecycle](lifecycles.md)). A people agreement that is withdrawn
keeps its row, marked, until its environment is removed, so an environment template does not give
it there again ([#1361](https://github.com/EmpoweredHouse/eh-os/issues/1361)).

## What an application keeps

All of it in its own schema, which no other application's roles reach ([D-02](../../ADR.md#d-02),
[D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)):

- **its business tables**, which the business decides how long to keep;
- **its log of events**, written with each change and never rewritten by the running code, which
  conformance reads ([what gets recorded](../evidence/what-is-recorded.md));
- **the commands it was sent**, so a repeated command is answered rather than run twice, and **the
  events it received**, so one delivered twice changes nothing;
- **its decisions on calls**, allowed and refused, and **the last set of EHOS's public keys** it
  fetched, so it decides while EHOS is down ([how a command
  runs](../application/how-a-command-runs.md));
- **the sessions of the people signed in to its pages**
  ([signing in to an application](../authority/application-sign-in.md)).

The events it publishes are read from its log; there is no second table of them
([how an event crosses a boundary](../system/event-delivery.md)).

## What is lost with what

- **A pod**: nothing. Every store above outlives the pods that write it.
- **An ephemeral environment's end**: its schemas' data, its secrets' values, its role bindings, the
  events and parked messages it holds, and its sign-in and people agreements ([the things with a
  lifecycle](lifecycles.md#an-environment)).
- **Uninstalling EHOS**: nothing that holds state; its running parts and admission policies go.
  Kept are EHOS's database, with the audit record, and the network rule that confines it; EHOS's
  objects, and so the environments, their workloads and the secrets each is given, though a
  workload's pod cannot restart until a reinstall
  ([#622](https://github.com/EmpoweredHouse/eh-os/issues/622)); OpenBao's volume
  and the key that unseals it; the log stores' volumes and credentials; the NATS
  server's volumes; the keys that sign credentials
  and sessions, and the key of second factors; EHOS's runtime database password and the data's certificate authority; and the
  applications' database instances. A reinstall takes them back and finds EHOS's database as it
  was; deleting it after an uninstall is a deliberate act, by whoever may delete it in the cluster
  ([the chart](../../../deploy/charts/ehos/README.md#uninstalling)).
- **The server**: everything but the data on a database outside the installation, which the
  company backs up with its provider. Nothing backs up an application's data on an instance EHOS
  runs ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)). EHOS's database can be copied
  by hand, encrypted, to a computer outside the server, and no command restores the copy yet;
  OpenBao can be backed up by hand
  ([INSTALLING.md](../../INSTALLING.md)).
- **Time**: logs, OpenBao's audit among them, are kept for the stores' retention, a week unless the
  installation sets otherwise, fewer when a store reaches its limit in bytes
  ([logs and telemetry](../operation/logs-and-telemetry.md)).

## Where what runs falls short

- **An approval of a contract version has no store.** Only a promotion's approval of a deployment's
  digest is kept ([G-17](../../ADR.md#g-17)).
- **Conformance results are kept nowhere.** The comparison runs on request inside the application,
  and what it finds is not stored ([G-18](../../ADR.md#g-18)).
- **No graph of which application depends on which** is kept, so nothing can say what a change
  would break ([dependencies and collisions](../system/dependencies-and-collisions.md)). The
  [landscape](../system/landscape.md) decided in [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md) keeps each domain's graph document
  as deployed, as far as the format holds it, and joins them only when read; the application
  template's pipeline registers them with each [build](../operation/builds.md).

## Where the detail is

The names of each database role, secret and volume: the chart's
[README](../../../deploy/charts/ehos/README.md). The engine's tables: ehos_contract's own
documentation.

Part of [Across the areas](../cross-cutting.md).
