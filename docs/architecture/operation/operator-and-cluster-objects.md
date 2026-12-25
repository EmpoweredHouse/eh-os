# The operator and EHOS's cluster objects

<!-- generated: concept operator-and-cluster-objects -->

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-23](../../ADR.md#d-23), [D-26](../../adr/0026-one-image-two-roles.md), [D-28](../../adr/0028-cluster-api.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md), [D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md), [D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), [D-173](../../adr/0173-the-operator-runs-each-periodic-pass-in-a-task-of-its-own-so-bonny-s-five-second-bound-on-the-periodic-list-never-cuts-one-short.md), [D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md), [D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-20](../../ADR.md#g-20), [G-23](../../ADR.md#g-23)

<!-- /generated -->

EHOS is one image that runs in two roles that decide and act, each under a service account of its own ([D-26](../../adr/0026-one-image-two-roles.md)):

- **the governance plane** decides: it serves the console and the API, holds EHOS's database, and
  writes what it decided to the cluster as EHOS's own objects;
- **the operator** makes those objects real: it reads them and makes the cluster's own. It holds no
  database connection and opens no port.

The same image's third role, the egress proxy, decides nothing and holds no account's token: it is
Squid, through which the governance plane reaches the hosts it names on the internet
([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
Its fourth role, the keeper, decides nothing and holds no account's token either: in the data's
namespace, it ends a database session's connections on each instance at the session's end
([reaching an application's data](data-sessions.md)). Two more roles, the data gateway and the
data relay, carry people's database sessions to the instances, and hold nothing that opens the data
([`Ehos.Role`](../../../lib/ehos/role.ex), [D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md),
[D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md)). Another role, the MCP server, decides nothing an
application's engine decides: AI assistants reach it at `mcp.<host>`, and it calls the applications
as the person who signed in ([reaching applications from an AI assistant](../authority/assistants.md)).
It holds no key and no database connection. Its own account's projected token reaches only the
governance plane's internal listener. Its network rule admits only that listener, the cluster's
DNS and the ingress controller, through which it reaches every address the ingress controller
serves: the applications', the console and EHOS's API, and the data gateway's.
A further role, the bus proxy, holds one
application's NATS user in one environment: the operator runs one for each application that publishes
or subscribes, in `ehos-bus`, which the chart makes where events run, and holds the NATS signing keys
from which their users come ([what carries the events](../system/event-bus.md)). Admission holds
what the operator writes there as it does in `ehos-egress`: each proxy's objects, labelled as its,
its Deployment EHOS's image in that role mounting only its own Secret, and its rule out to DNS and
NATS alone (`deploy/charts/ehos/templates/operator-admission.yaml`,
`test/cluster/operator_bus_admission_test.exs`). The operator reads each proxy's Secret, with its
user's seed.
The keys exist already where an installation runs events: the operator makes them on its first
start, in a Secret of EHOS's namespace, which with the server's configuration is the only Secret
there it reads.

Neither calls the other. What crosses between them is the objects, in EHOS's namespace, and
secrets' values, through OpenBao ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).

## EHOS's five kinds of object

The governance plane writes four of them. The chart writes the fifth, a Resource, described below
the table.

| Kind | What it says | What the operator makes of it |
| --- | --- | --- |
| **Environment** | Its type, and its own quota and limits where it has them | A namespace with the restricted pod security standard, a quota, limits, network rules that deny by default, what it needs to pull images when the installation's registry is private, and a Kubernetes permission that lets the operator work there |
| **Application** | Its name as people read it | Nothing |
| **Deployment** | The image by digest, its environment, what it serves, its database and secrets by reference, whether it signs people in or reads the people directory, its seed, the hosts outside the installation it reaches, which its proxy admits ([reaching a host outside the installation](hosts-outside.md)) | The schema and its roles, a network rule to its database, the Kubernetes secrets it needs, an internal address per entry, a public address per public entry, and the workload, given no credential for the cluster |
| **Session** | A person's database session: the application and environment, the level, its role's name, what verifies the password the person's client made, the session's key, and its end, which only moves earlier ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)) | The session's role on the instance its deployment's binding names, a member of one group role of its schema, which loses its sign-in and its group at the end and is then dropped ([reaching an application's data](data-sessions.md)) |

The governance plane writes what an object should be; the operator writes what it is, and keeps the
last workload that was available ([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)). The governance plane reads that back by asking every few
seconds. An object's fields are the cluster's API, generated from EHOS's code ([D-28](../../adr/0028-cluster-api.md)).

The operator puts back a workload's deployment, addresses and network rules as soon as someone
changes them, its other objects and an environment's
own objects at its next periodic pass. A pass that the API server makes slow goes on in a task of
its own, which stops if the operator loses its lease, so a slow API server neither cuts passes
short nor makes the operator restart its periodic lists in a loop
([D-173](../../adr/0173-the-operator-runs-each-periodic-pass-in-a-task-of-its-own-so-bonny-s-five-second-bound-on-the-periodic-list-never-cuts-one-short.md)).
While as many passes as the operator allows are slow, a repair waits for the next periodic pass.
While the governance plane is down, the operator keeps what
the objects say running; what a workload would need from the governance plane meanwhile is G-20's
open part ([G-20](../../ADR.md#g-20)).

The operator also watches the data instances themselves, to disarm and drop an earlier design's
role on each, bound or not, and the roles it makes for sessions there, so what CloudNativePG
says of one reaches its session at once and a role whose session is gone is ended
([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)). On each instance it also writes the keeper's
role, and lends it an ended session's role that cannot be dropped because it owns something. The
governance plane writes a session's object when it opens a session
([reaching an application's data](data-sessions.md)).

The fifth kind, a **Resource** object, says a database outside the installation that the chart
lists. The chart writes it, and the governance plane only reads it. For one, the operator writes a
Job of EHOS's image in the data's namespace that checks the database, reads the Job's result from
its pod's log, and keeps it in the object. For a deployment bound to one, once the check passes,
it writes a second Job there that makes the schema and its roles as the managing role, and reads
that Job's result from its log too. When an ephemeral environment is taken down, the same Job,
asked to remove, checks the roles before the reclaim Job drops the schema, drops those it marked
to drop after it, and the operator deletes the roles' passwords. It never reads the managing role's
password or the roles', and admission holds each Job to the pod EHOS's code makes. It deletes a
Resource object the chart has not listed for an hour, which Helm leaves since the chart writes it
as a hook
([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [resources and schemas](resources-and-schemas.md#a-database-outside-the-installation)).

## What each may do in the cluster

- **The governance plane** writes EHOS's objects and nothing else, and lists the nodes, the quotas and
  the metrics, which it shows on the console's installation page ([D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)), and the
  addresses' certificates, for the page of the installation's domain ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)).
  Where the data gateway runs, it also asks the cluster's API whose token a caller of its internal
  listener holds ([`governance.yaml`](../../../deploy/charts/ehos/templates/governance.yaml)).
- **The operator** works in two tiers ([D-55](../../adr/0055-operator-realises-environments-and-deployments.md)). Across the cluster it reads what is not secret, and
  makes and removes the namespaces it owns. Inside an environment's namespace it may do everything a
  workload needs, through a Kubernetes role it grants itself there only. In the data's namespace it makes
  database roles and schemas, and writes their passwords, which it cannot read there. For a
  database outside the installation, it starts the check Job and the provisioning Job there,
deletes a check Job, and reads the log
  of any pod there, since Kubernetes cannot narrow that right to the Job's pod: the instances'
  logs, with the text of a statement that failed, are within its reach
  ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)). It keeps a
  copy of each, with the connection, in the environment's namespace for the workload, where it
  can. In the namespace that holds every environment's addresses it writes their routes and the
  names they send to, and reads their certificates, nothing else
  ([D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
  In the namespace of the applications' egress proxies, which the chart makes and denies by
  default, it writes each proxy, its configuration, its address and its rules, and the pull
  credential's copy
  ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [#918](https://github.com/EmpoweredHouse/eh-os/issues/918)).

**Admission policies** in the cluster hold the operator to the namespaces and the kinds of object it
writes, whatever its code does: it writes only in the environments' namespaces it made, and in
EHOS's, the data's, the addresses' and the egress proxies' namespaces only the kinds it needs there,
a proxy's rule reaching only DNS and public addresses, the nodes' own among them (#920), and
admitting only its application's workload, its pods only EHOS's image; a namespace it makes
has exactly EHOS's labels; a public address is one name under its environment, sent to its entry's
internal address, both from labels it never changes; a mapped domain's route is named after its one
host, under a domain the installation allows and never the console's, sent to an address, over TLS
alone ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), `test/cluster/mapped_domains_test.exs`). Which application a
domain is sent to, admission does not hold: the operator's code does; no database role it makes can be a superuser.
In the addresses' namespace and the ingress controller's, no other service account writes but
cert-manager the addresses' certificates, the ingress controller its routes' status, and
Kubernetes' own controllers ([`addresses.yaml`](../../../deploy/charts/ehos/templates/addresses.yaml),
`test/cluster/addresses_access_test.exs`). On an installation with public certificates
cert-manager also writes there each challenge's solver, a pod of one pinned image with no volume
and no token, its internal address and its route on port 80, which admission and the network rules
hold to that ([`public-certificates.yaml`](../../../deploy/charts/ehos/templates/public-certificates.yaml),
`test/cluster/public_certificates_test.exs`, [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)); in the egress proxies', none but the operator and
kube-system's accounts, Kubernetes' own controllers among them (#921) ([`egress-proxies.yaml`](../../../deploy/charts/ehos/templates/egress-proxies.yaml),
`test/cluster/egress_proxies_test.exs`). Inside an environment's namespace,
admission checks its addresses and its own permission there, not the other objects it writes. For everyone, not only the operator: a pod in
an environment runs only an image pinned by digest from a registry the installation allows, and only
the operator and Kubernetes' own controllers set the labels that say which application and
environment a pod belongs to.
The registries allowed are the operator's alone, set with the chart. The chart gives the same list
to the governance plane, which refuses a build, a deployment or a promotion whose image they do not
admit before it decides it, so the cluster's refusal is no longer the first a developer hears of
([D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md), `EHOS_IMAGES_ALLOWED`, `Ehos.Installation.image_allowed/1`). That check
only narrows: the governance plane never widens what admission allows. When the chart names the
organization that owns the installation's GitHub App, its path on `ghcr.io` joins the registries
allowed, in admission and in the governance plane alike ([`_helpers.tpl`](../../../deploy/charts/ehos/templates/_helpers.tpl),
`ehos.allowedImagePrefixes`, `deploy/charts/ehos/tests/operator_admission_test.yaml`). `ehosctl`
writes that name when it registers an app for an organization that the installation administrator
names, and not when it registers an app under a person's account. The chart checks only the form of
the name, so a value set by hand with Helm is allowed as given. When `ehosctl` changes the owner or
drops it, it moves the old path into the registries allowed, unless the same command removes it. A pod that replaces a running one then
keeps its image until the installation administrator removes the path. Until then that path, and
the old name of an organization renamed on GitHub, stay allowed in every environment, whoever holds
the name ([D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md),
[`install.ex`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/lib/ehosctl/install.ex), `kept/3`).

## The network

What reaches the server from the internet, and what leaves it, is on
[the network and its boundaries](../cross-cutting/network.md).

![What reaches into the cluster, and what reaches out of it: anyone reaches the ingress controller, which routes to the console, the data gateway, the MCP server and each workload's public entries, and through which every workload reaches every public address; the governance plane reaches outside through its proxy and the mail relay's port and port 53 directly, a workload reaches a host outside only through a proxy of its own, and the operator connects directly only to DNS, the cluster's API, OpenBao and NATS; numbered connectors for what crosses](../img/network.svg)

- **Denied by default.** In each environment a workload reaches its own namespace, DNS, the ingress
  controller, the log collector and the database instance it is bound to, which other applications
  may be bound to too. A call to an address outside the installation is refused, but for the
  cluster's DNS, which answers by asking outside, and a new pod's first moment, below
  ([G-1](../../ADR.md#g-1)).
- **A host outside, by name.** An application names in `ehos.yaml` the hosts outside the
  installation it must reach, as authority, and reaches them only through a proxy of its own in
  `ehos-egress`, which the chart makes and the operator fills; only a deployment changes the hosts
  it admits ([reaching a host outside the installation](hosts-outside.md)).
- **Events, through a proxy of its own.** An application that publishes or subscribes reaches its
  own bus proxy in `ehos-bus`, and no other; the NATS server admits only the bus proxies and the
  operator
  ([what carries the events](../system/event-bus.md)).
- **Not by application, but for a utility service.** Inside one environment every application's
  workload reaches every other. A utility service's pods open no connection to the other pods of
  their environment; they still reach DNS, the log collector and the ingress controller, as every
  pod there does. No rule of the environment admits a pod to a utility service's pods. For each
  utility service, the operator writes one rule that admits, on the ports it serves, the workload
  pods of the applications whose service agreement holds, and names no namespace; the governance
  plane writes those applications into the service's `EhosDeployment`, and the application's
  address of the service into the caller's, each time it writes either and when a service
  agreement changes ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
  [`environment.ex`](../../../lib/ehos/operator/environment.ex),
  [`Workload.callers_policy/1`](../../../lib/ehos/operator/workload.ex),
  [`Ehos.Deployments.Calling`](../../../lib/ehos/deployments/calling.ex),
  `test/cluster/utility_service_test.exs`). Admission holds the labels the rule tells callers by,
  not the rule: only the operator's code keeps it as narrow as the service agreements
  ([D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)).
  The rules tell those pods by a label that only the
  operator, and the controllers that copy it to a workload's pods, may set or remove in an
  environment ([`operator-admission.yaml`](../../../deploy/charts/ehos/templates/operator-admission.yaml)).
  Whoever may impersonate those controllers is the cluster's administrator, whom nothing here
  bounds.
- **Every public address from everywhere.** Through the ingress controller, every environment reaches
  every address the installation serves publicly.
- **A moment unconfined.** A new pod's rules are in place a moment after it starts ([G-23](../../ADR.md#g-23)).
- **The operator connects directly only to what it uses**: DNS, the cluster's API, which it
  watches and writes, OpenBao, which it reads, where events run, the NATS server, which it
  administers, and, where logs are collected, the log collectors' metrics, which it reads; nothing
  reaches it, as it opens no port
  ([`operator-network.yaml`](../../../deploy/charts/ehos/templates/operator-network.yaml),
  `test/cluster/operator_network_test.exs`). Nor from a pod it makes in an environment: admission holds
  every network rule it writes there to the peers EHOS names, never an address, keeps the
  namespace's deny-by-default, and runs no pod there until it exists ([D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md),
  `test/cluster/environment_network_test.exs`). It also reads each log collector's own metrics,
  the counts of lines the collector dropped. Of the cluster's pods, only the operator reaches them;
  the node, and a pod on its network, reach them too ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md),
  [`telemetry-collector.yaml`](../../../deploy/charts/ehos/templates/telemetry-collector.yaml),
  `test/cluster/telemetry_failover_test.exs`). It can still publish such a pod at an address and
  serve what it read to whoever asks ([#915](https://github.com/EmpoweredHouse/eh-os/issues/915)). Whoever ran code in it still has other ways out: DNS,
  which answers by asking outside, from its pods and from any it makes; the log collector, which
  exports to the destination the installation names; a new pod's first moment, below; and the API
  server's port on any address where the chart was rendered without the cluster
  (`dataResources.apiServer`).
- **The governance plane and the ingress controller have rules of their own.** The governance
  plane reaches out to what it names, the internet through its proxy, with the mail relay's port,
  DNS, port 53 of every public address where public certificates are on ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)),
  and what the installation adds left open
  ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md);
  [the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).
  Of the cluster's pods, only those with the ingress controller's labels in its namespace reach the
  console's two listeners. Only the data gateway's and the MCP server's reach its internal listener
  ([`gateway.yaml`](../../../deploy/charts/ehos/templates/gateway.yaml)). The node, and a pod on its
  network, also reach all three. None
  of EHOS's own components makes a pod on the node's network. Whoever may create a pod, or an object
  that a controller makes into one, in a namespace that Pod Security does not restrict can make one,
  the ingress controller's among them
  ([the network and its boundaries](../cross-cutting/network.md#inside-the-cluster)). The ingress
  controller reaches DNS, the cluster's API, the environments' pods, whose own rules admit it only
  to their public entries, and in EHOS's namespace only the console's two listeners, the data
  gateway and the MCP server. With public certificates it also reaches cert-manager's solvers
  ([`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml),
  `test/cluster/ingress_controller_test.exs`).

## What a compromised one reaches

- **A compromised governance plane** can write any object: any application, any environment, any
  allowed image, any secret by reference, any database. Through the operator it reaches every
  application's data and secrets ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)). It needs no image of its own: the
  allowed images always include EHOS's, and the commands a deployment's migrations and seed run are
  the object's, so it can run any code there as the schema's owner
  ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)). Those no longer get the secrets,
  which reach the serving container only, but it chooses that container's variables
  ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576),
  [#644](https://github.com/EmpoweredHouse/eh-os/issues/644)). Its writes bypass EHOS's own record. The
  cluster's audit log shows them, under EHOS's own account and without their content
  ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). An older server has
  the log once its administrator turns it on ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)), and a flood of long requests can push lines out
  before EHOS copies them ([#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)).
- **A compromised operator** reads every secret and every application's database password, in OpenBao and in
  every environment's namespace, and so reads, changes or drops every application's data,
  production's included. It can remove every environment's namespace. Admission holds the network
  rules it writes in an environment, so no pod it makes there connects outside with that data
  ([D-136](../../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)), though it can publish one at an address
  ([#915](https://github.com/EmpoweredHouse/eh-os/issues/915)); it does not check what its
  workloads or jobs there run, nor which password
  secret a database role it changes names; the restricted pod security standard and the image rule
  still hold. Admission admits an instance's managing role, `ehos_sessions`, only disarmed, so it
  cannot give that role a sign-in again; it can delete the role's object, which drops a role that
  nothing uses. It admits a schema's two group roles only with no sign-in, no password and no
  membership, and only a session's role may be a member of a group, of exactly one, until a
  bounded end, so no role it writes is a group that signs in, and no application's role is a
  member of one; with an owner's password, which it reads, it can still grant a schema's rights by
  hand ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), `deploy/charts/ehos/templates/operator-admission.yaml`). The operator makes
  each session's role itself, and admission cannot tell a session's object from one it made up: it
  can make a session's role on any schema, with a verifier of its own, which gives it a sign-in
  that is not an application's and no data it does not already read.

## Where what runs falls short

- **An environment's own objects, changed by hand, come back only at the next pass**, and no test
  changes them ([#130](https://github.com/EmpoweredHouse/eh-os/issues/130)).

## Where the detail is

The objects' fields: the CRDs in the chart. What the chart installs, and each role's permissions:
the chart's [README](../../../deploy/charts/ehos/README.md).

Part of [Operation](../operation.md).
