---
status: accepted
date: 2026-10-17
decision-makers: [Emil]
consulted: ["#579 and its comment", "the local cluster's RBAC, asked as every service account on 17 October 2026", "Traefik v3.6's Kubernetes providers, pkg/provider/kubernetes/ingress, crd and gateway, client.go", "the Traefik chart 40.1.0's rbac/role.yaml, _podtemplate.tpl and values.yaml", "the cloudnative-pg chart 0.29.1", "the cert-manager chart v1.21.2 and cert-manager's best-practice page", "k3s's packaged-components page", "ehos-tools' EhosPlatform.Install on main", "two rounds of two reviews of this record's pull request"]
---

# D-117 · The ingress controller reads only namespaces of its own and passes the console's address through; cert-manager and CloudNativePG's operator are counted as the platform

*Amended by [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)
(accepted, 4 November 2026, not built yet):* admission admits the console's DNS-01
issuer in `ehos-system` for the console's host and the host a move goes to alone, and the
addresses' HTTP-01 issuer for names of two labels under the host, never the host itself or a
wildcard.

*Amended by [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)
(accepted, 4 November 2026, not built yet):* admission admits the addresses' HTTP-01
issuer for names under a domain the installation administrator allows too, and cert-manager's
solver in `ehos-addresses`; the chart adds a route on port 80 that redirects those names to HTTPS.

*Amended by [D-148](0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md) (accepted, 28 October 2026):* k3s 1.37's `gateway-api-crd` chart is
disabled beside its Traefik, and Kubernetes 1.37's `storage-version-migrator-controller` is counted
among Kubernetes' own controllers.

*Amended by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) (accepted, 22 October 2026, not built yet):* beside `ehos-addresses`, the chart makes `ehos-egress`, with Helm's managed-by label, a Role for the operator and a policy that refuses every other writer, for the proxies through which applications reach hosts outside the installation.

*Corrected on 19 October 2026, as Emil decided under
[#579](https://github.com/EmpoweredHouse/eh-os/issues/579):* the console's connections are not
limited per client at Traefik, whose limit counts by the address a connection comes from, which
behind k3s's load balancer may be one for every client. Traefik opens each connection to the
governance plane with a PROXY protocol v2 header naming the client, and the governance plane holds
each client to its share of connections, bounds a handshake to ten seconds and holds at most a
thousand connections in all (`EhosWeb.TLSTransport`). The installer has k3s's Traefik keep each
client's address (`externalTrafficPolicy: Local`), on a single-node server as EHOS installs; a
client entering through a node with no Traefik pod counts as that node, and where something in
front hides addresses, every client counts as one. Where this record says Traefik limits connections per client, read this.

Amends:
[D-45](0045-local-cluster-serves-ehos-over-tls.md) (the console's TLS ending at its Ingress through
k3s's bundled Traefik, HSTS and the redirect behind it, and the name rewrite to that Traefik);
[D-55](0055-operator-realises-environments-and-deployments.md) (where the operator writes an
address, the rule that ties its host to its environment, and the ingress controller's namespace in
the environments' network rules);
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) (where an
address's certificate is issued, and the authority's policy);
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
(what k3s is configured with);
[D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)
(an upgrade that changes the server's k3s configuration); and
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)
(what taking an environment down removes). P-7's "refused with a clear message"
([TESTING.md](../TESTING.md)) changes with it.

## Context and problem statement

An installation brings three controllers it did not write: k3s's bundled Traefik, which k3s installs
in `kube-system`; cert-manager, with its cainjector and trust-manager, in `cert-manager`; and
CloudNativePG's operator in `cnpg-system`. The installer (`EhosPlatform.Install` in ehos-tools)
installs the last two from their charts at pinned digests with their default roles, which are
cluster-wide ([D-30](0030-distribution-chart-waits-and-encrypts.md), [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)),
so each reads every Secret in every namespace
([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). Asked of the local cluster on
17 October 2026, as each controller's service account:

| Service account | Secrets, in every namespace | What else, beyond its own namespace |
| --- | --- | --- |
| `kube-system:traefik` | get, list, watch | nothing it can write but an Ingress's status |
| `cert-manager:cert-manager` | get, list, watch, create, update, delete | create pods, Services and Ingresses in every namespace (its ACME role) |
| `cert-manager:cert-manager-cainjector` | get, list, watch | update every webhook configuration, CustomResourceDefinition and APIService |
| `cnpg-system:cnpg-cloudnative-pg` | get, list, watch, create, update, delete | create pods and run commands in them (`pods/exec`); create Services, Deployments, Jobs, ServiceAccounts, Roles and RoleBindings; patch every webhook configuration |

Neither `ehos-system` nor `kube-system` carries a Pod Security label, so a pod made there may be
privileged, which in `kube-system` is the node; and a pod mounts any Secret of its own namespace
with no right to read Secrets. So whoever may create pods in `ehos-system` holds its Secrets: besides
cert-manager and CloudNativePG's operator, k3s's own volume provisioner may
([#631](https://github.com/EmpoweredHouse/eh-os/issues/631)). The other readers of every Secret are
Kubernetes' own garbage collector, namespace and quota controllers, the installation administrator,
and `kube-system:helm-traefik` and `helm-traefik-crd`, through which k3s installs its Traefik, bound to
`cluster-admin`. trust-manager reads Secrets in `cert-manager` alone; EHOS's operator reads them in
the namespaces it makes, and the governance plane in none.

What a reader reaches:

- **In `ehos-system`**: the keys that sign every credential (`ehos-governance-signing-keys`), so a
  reader can speak to any application as any person
  ([D-33](0033-credential-format-and-keys.md)); OpenBao's seal key; the governance plane's session
  key; the governance database's passwords and its replication certificate.
- **In each environment's namespace**: each application's session key, both its database roles'
  passwords, its client key, every secret it declares and the pull credential
  ([D-56](0056-what-a-workload-is-given-at-start.md), [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
- **In `ehos-data` and `cert-manager`**: the data instances' passwords and authorities, the data
  authority's key and the installation's own authority's key.
- **In `kube-system`**: the API server's serving key.

Traefik faces the internet: every request any application and the console receive is parsed by it
first. One flaw in it that runs code or reads its service account's token reaches all of the above,
with no insider. And Traefik is where TLS ends for the console: what it serves at the console's
address, applications trust. Every workload fetches EHOS's public keys from the console's address
through it (D-55's egress rule to the ingress controller), so a compromised Traefik could hand every
application a key of its own and sign credentials they accept, without reading any Secret. It also
sees each administrator's session and every sign-in in the clear.

cert-manager and CloudNativePG's operator are not reachable from outside: the installation issues
from its own authorities, so cert-manager starts no ACME solver. But both may start a privileged pod
in `kube-system`, cainjector may repoint any webhook, and CloudNativePG's operator runs the
governance database, which holds EHOS's people and role bindings. Each is equivalent to the
cluster's administrator. The architecture's pages name three readers and not what they write
([the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md),
[#619](https://github.com/EmpoweredHouse/eh-os/issues/619)).

What makes this a decision rather than a setting:

- **Kubernetes' RBAC grants, never denies, and cannot narrow a `list` or a `watch` by name.** A
  controller kept from EHOS's Secrets must be kept from the namespaces that hold them, and must watch
  only the namespaces it is granted, or its cache never fills and it stops.
- **Traefik watches Secrets wherever it watches routes.** Each of its Kubernetes providers (Ingress,
  CRD and Gateway API) starts one Secret informer per watched namespace, and watches all of them when
  none is named. Watched namespaces are a static list of startup arguments; no label selects them.
  Its chart's `rbac.namespaced` makes Roles in the namespaces it is given *and its release's own*, so
  k3s's bundled Traefik would always read `kube-system`; and it turns on
  `disableClusterScopeResources`, with which Traefik reads no IngressClass and ignores an Ingress that
  names one.
- **Environments' namespaces are made at runtime**, ephemeral ones by a pipeline
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
  and today each holds the Ingress of each public address and its certificate's Secret (D-62).
- **cert-manager has no mode between one namespace and all of them**, and issues in `ehos-system`,
  `ehos-data`, `cert-manager` and wherever an address is. Upstream advises treating it as part of
  the platform's control plane.
- **CloudNativePG's operator can watch a list of namespaces** (`WATCH_NAMESPACE`), but it runs the
  governance database and keeps the right to patch its own webhooks' configuration, rules included,
  so it could widen its own webhook to every pod.

## Decision drivers

1. **What faces the internet can neither read EHOS's keys nor stand in for EHOS.** A flaw in the
   ingress controller must not reach the signing keys, any application's secrets or any database,
   nor let it serve what applications trust as EHOS.
2. **Every component that reaches EHOS's own namespace is named as part of the platform**, and none
   is added.
3. **Standard, upstream-supported configuration** of each controller, so an upgrade of one is its
   chart's upgrade, not a fork or roles EHOS keeps in step by hand.
4. **Environments are still made at runtime**, without restarting anything that serves traffic and
   without the operator holding a lever over the ingress controller's configuration.
5. **An existing installation can be upgraded in place**, `taxvision` included, without making its
   server again.

## Considered options

1. **Accept and say so**: count the controllers as part of the platform.
2. **Confine Traefik to namespaces of its own and pass the console's address through it**; count
   cert-manager and CloudNativePG's operator as the platform.
3. **Option 2, and confine CloudNativePG's operator too**, with the governance database moved out of
   `ehos-system`.
4. **Traefik watching a list of environments the operator keeps current**, with a Role for it in
   each environment's namespace.
5. **Keep the controllers as they are and take EHOS's own keys out of Secrets**: the signing keys in
   OpenBao's transit engine, which signs without giving the key out.
6. **An Envoy-based ingress whose internet-facing proxies hold no cluster credential**: Contour,
   which reads the same Ingress objects, or Envoy Gateway, on the Gateway API.

## Decision outcome

Chosen option: **"Confine Traefik to namespaces of its own and pass the console's address through it"**,
because it is the option that both keeps the internet-facing process away from every Secret but the
applications' certificates and takes it out of the path of what applications trust as EHOS
(driver 1), without adding a component that reads every Secret (driver 2) or restarting the ingress
for each environment (driver 4). Confining CloudNativePG's operator (option 3) would cost a move of
the governance database and leave it reaching as far through that database and its webhooks.
Option 5 leaves every application's secrets to Traefik; option 6 is as good for the proxy but adds a
controller that reads every Secret and replaces the ingress k3s brings.

What it is:

- **Traefik, installed by EHOS.** The installer installs Traefik from its chart, pinned by digest as
  the other prerequisites are, into `ehos-ingress`, with `rbac.namespaced`, its Ingress provider
  watching `ehos-ingress` and `ehos-addresses`, its CRD provider `ehos-ingress` alone,
  `allowExternalNameServices` on both, no IngressClass, its dashboard and API off, and a network rule
  that lets it reach only DNS, the API server, the environments' exposed ports and the governance
  plane's TLS port. k3s's bundled Traefik is disabled (`disable: [traefik]` in k3s's configuration;
  `--disable=traefik` among k3d's server arguments), and the `helm-traefik` bindings to
  `cluster-admin` go with it.
- **The console's address is passed through.** In `ehos-ingress` a TCP route sends the console's
  host by SNI, unopened, to an `ExternalName` Service naming the governance plane's Service in
  `ehos-system`, limited in connections per client. The governance plane ends TLS itself, with its
  certificate from `ehos-system`, where D-62's policy keeps the console's name; it redirects plain
  HTTP and sends HSTS by its own listener's scheme, never by a header a client sends. Traefik holds
  no console key and sees no console traffic over HTTPS: the keys applications fetch, the sign-ins
  and the administrators' sessions reach the governance plane encrypted end to end.
- **Applications' addresses are in `ehos-addresses`.** The operator writes each public address there
  as an Ingress, classed by Traefik's `kubernetes.io/ingress.class` annotation rather than an
  IngressClass, and an `ExternalName` Service naming the address's own Service,
  `<entry's Service>.ehos-env-<environment>.svc.cluster.local`; cert-manager issues its certificate
  there, owned by it. Each object is named and labelled after the rows it stands for, not names that
  come back, so a name never collides and an environment made again with an old name is not its
  predecessor; its labels are set when it is made and never changed. The operator removes an
  environment's addresses when it takes the environment down.
- **Who writes the two namespaces is held by admission policy**, not by RBAC alone, since
  cert-manager and CloudNativePG's operator may write Services and Ingresses anywhere: in
  `ehos-ingress` only the installation administrator, through the installer and EHOS's chart; in
  `ehos-addresses` the operator, Ingresses and Services only and no RoleBinding, and cert-manager
  its certificates and their Secrets. Neither namespace carries the label of an environment. The
  policies that tie an address's host and certificate to its environment's namespace (D-55's, and
  the installation authority's of D-62) tie them to the labels, checked as a DNS label, and the
  operator's `ExternalName` to the address's own Service.
- **cert-manager, cainjector included, and CloudNativePG's operator are counted as the platform**,
  beside the operator and the installation administrator, each written down as equivalent to the
  cluster's administrator. Neither is reachable from outside.

### Consequences

- Good, because a flaw in Traefik no longer mints credentials: it reads no signing key, holds no
  console key and cannot answer for EHOS's address over HTTPS, and reads no application's secrets,
  no database password and nothing in `kube-system`.
- Good, because Traefik's version becomes EHOS's choice, pinned and tested with each release, not
  whatever a k3s upgrade brings.
- Bad, because a compromised Traefik still reads and can change every application's traffic while it
  is compromised, the credentials people send to applications among it, each good for up to ten
  minutes (D-33), and the applications' session cookies. Any proxy that ends TLS does; only TLS
  passed through to each workload would avoid it.
- Bad, because the console's host still answers plain HTTP at Traefik, so a compromised Traefik can
  answer a person who types the bare host before their browser has seen EHOS's HSTS; and every
  application's host is under the console's, so it can set cookies the console reads
  ([#632](https://github.com/EmpoweredHouse/eh-os/issues/632)). Workloads and `ehosctl` use HTTPS
  only.
- Bad, because when the governance plane is down, the console's address fails to connect instead of
  answering 503: the unavailable page, the API's "EHOS is unavailable." and the token endpoint's
  `temporarily_unavailable` go (`test/cluster/governance_stopped_test.exs`,
  `test/cluster/unavailable_page_test.exs`). Applications still serve (FM-11), and `ehosctl` and
  applications see a failed connection rather than a clear refusal, so P-7's wording changes.
- Bad, because the governance plane ends TLS from the internet itself, in the pod that holds the
  signing keys: every handshake costs it, a flood of them takes down the console and the keys
  workloads fetch, and it must take up a renewed certificate without a restart. Traefik's limit on
  connections per client is the first defence.
- Bad, because `ehos-addresses` holds every environment's addresses: what keeps one environment's
  name from another's certificate is a label the writer sets and a policy that checks it, not the
  namespace that holds it.
- Bad, because an `ExternalName` can name any host. The policy holds each of the operator's to its
  address's own Service, and none is admitted outside the two namespaces.
- Bad, because Traefik reaches a workload through its Service's cluster address, not its pods: a
  kept-alive connection stays with one pod, concentrates load there, and can reach it after it has
  left the endpoints. Workloads need a pause before stopping
  ([#633](https://github.com/EmpoweredHouse/eh-os/issues/633)) and Traefik retries towards them, and a
  rollout under load shows it.
- Bad, because cert-manager, cainjector and CloudNativePG's operator keep their reach, now said rather
  than closed, and k3s's volume provisioner is left to #631. Taking the signing keys out of Secrets
  (option 5) would close what is left for the keys, and is a later record.
- Bad, because an existing installation changes on upgrade, in this order: k3s's configuration is
  edited over SSH and k3s restarted, which uninstalls the bundled Traefik and its CRDs, and with them
  every Traefik object; the installer installs Traefik and its CRDs; EHOS's chart makes the console's
  route again, and the operator every address, each certificate issued again. The addresses are down
  for minutes. The CoreDNS rule that rewrites the installation's names (D-45) points at the new
  Service.
- Bad, because EHOS now follows Traefik's security releases itself.
- Neutral: the chart's `environments.ingressController.namespace` becomes `ehos-ingress`; an
  installation that brings its own ingress controller sets it, and must pass the console's TLS
  through by SNI.

### Confirmation

*Amended on 23 October 2026, proposed under
[#846](https://github.com/EmpoweredHouse/eh-os/issues/846) and waiting for Emil's acceptance:* the
first bullet below is confirmed by `test/cluster/controller_access_test.exs` as it was written, which
asks more than the bullet names and allows more of Kubernetes' own controllers. Where the bullet
differs, read this:

- **The ways to a secret in `ehos-system` it asks about**: listing Secrets, as the bullet says, and
  also getting or watching one, the signing keys by their name among them; creating or patching a
  pod, or an object that makes one (a Deployment, ReplicaSet, StatefulSet, DaemonSet, Job or
  CronJob); exec, attach, port-forward and ephemeral containers in a pod already there; a service
  account's token; impersonating a service account, user or group; creating or patching a
  RoleBinding, binding a Role or ClusterRole, or escalating a ClusterRole; and the nodes' proxy,
  through which the kubelet runs commands in any pod.
- **Who may take one**: EHOS's own service accounts, cert-manager's controller and cainjector,
  CloudNativePG's operator and k3s's volume provisioner (until
  [#631](https://github.com/EmpoweredHouse/eh-os/issues/631)), as the bullet says, and all
  of Kubernetes' controllers that keep what they make wherever it is: the garbage collector and the
  namespace and quota controllers, as the bullet says, and also the deployment, ReplicaSet,
  replication, StatefulSet, DaemonSet, Job and CronJob controllers, the ClusterRole aggregation
  controller and the persistent volume binder. Each makes pods, or the objects that make them, in
  every namespace by design, and runs in Kubernetes' controller manager.
- **One right RBAC gives that admission takes back**: EHOS's operator may create a RoleBinding in any
  namespace by its ClusterRole, and in `ehos-system` an admission policy refuses it, which
  `test/cluster/operator_access_test.exs` shows. The API server's answer to RBAC's question cannot
  show that, so the test leaves that one right out.

What the test cannot see is in
[#933](https://github.com/EmpoweredHouse/eh-os/issues/933): a right limited to objects of a given
name, and a controller that runs code for whoever writes the kinds it watches.

To be written, with the implementation:

- **`test/cluster/controller_access_test.exs`**, asking the API server as each service account, as
  `test/cluster/operator_access_test.exs` does: Traefik is refused Secrets in `ehos-system`, in an
  environment's namespace and in `kube-system`; no service account may list Secrets, create pods or
  run commands in `ehos-system` but EHOS's own, cert-manager's controller and cainjector,
  CloudNativePG's operator, and Kubernetes' garbage collector, namespace and quota controllers (and,
  until #631 is fixed, the volume provisioner); no binding to `cluster-admin` names a `helm-`
  service account.
- **The console is not Traefik's**: `test/cluster/tls_test.exs` finds the certificate served at the
  console's address only in `ehos-system`; plain HTTP to it is redirected, and HTTPS carries HSTS,
  whatever `X-Forwarded-Proto` a client sends; a renewed certificate is served without a restart.
- **The two namespaces' writers**: the policies refuse an Ingress, Service or RoleBinding in either
  from cert-manager's and CloudNativePG's service accounts, an `ExternalName` outside them or to
  another address, a label change, and an environment label that is not a DNS label.
- **Traefik's network rule** refuses it the governance database, OpenBao and the log store.
- **The installer's values** for Traefik (namespaced, its namespaces, `allowExternalNameServices`, no
  IngressClass, no dashboard) are held by `EhosPlatform.Install.prerequisite_releases/0`'s tests in
  ehos-tools.
- **The addresses** keep `test/cluster/ingress_test.exs` and `test/cluster/workload_test.exs`
  passing, their names now resolving to Traefik in `ehos-ingress`; FM-11 holds;
  `test/cluster/governance_stopped_test.exs` says what P-7 now promises; the upgrade test
  (`test/cluster/upgrade_test.exs`) upgrades an installation made the old way.

## Pros and cons of the options

### Accept and say so

- Good, because it costs nothing, and the pages already say most of it.
- Bad, because the part that faces the internet keeps every key in the installation, and serves
  EHOS's address: one Traefik flaw mints a credential for any person in any application.

### Confine Traefik to namespaces of its own and pass the console's address through it

- Good, because it closes both ways a Traefik flaw reaches EHOS's authority: the keys in Secrets and
  the console's address.
- Good, because every setting is one Traefik's chart and binary support, with Ingresses classed by
  annotation, and the controllers that stay wide are named.
- Bad, because it changes where addresses are made and who may write them, the operator's and the
  authority's policies, and how the console ends TLS; it needs a migration with downtime; and the
  console no longer answers a clear 503 while it is down.

### Option 2, and confine CloudNativePG's operator too

- Good, because its silent reads of the environments' and `ehos-system`'s Secrets would end.
- Bad, because it runs the governance database: with commands in that database's pod it can make
  itself an administrator and reach as far as the governance plane does
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- Bad, because it keeps the right to patch its own webhooks' configuration, and can widen its
  webhook to every new pod, the governance plane's included; whether it runs with webhook
  certificates it is given, so that right can go, is not established. And it may still create pods
  in `kube-system`.
- Bad, because the governance database would move namespace: a copy of its data in a maintenance
  window, its authority's public half, which CloudNativePG makes at runtime, carried into
  `ehos-system`, network rules across namespaces, and a role in its own namespace for its webhook;
  and it would amend [D-60](0060-ehos-database-apart-and-confined.md).

### Traefik watching a list of environments the operator keeps current

- Good, because addresses stay in their environments' namespaces, as D-62 has them.
- Bad, because Traefik's watched namespaces are its startup arguments: every environment made or
  removed restarts the controller every request goes through, Traefik installed by EHOS or by k3s.
- Bad, because the operator would write Traefik's configuration and a Role in each namespace for it,
  a lever over the ingress controller the operator is meant not to hold (D-55).
- Bad, because Traefik would still end TLS for the console, unless its address is passed through as
  in option 2.

### Keep the controllers and take EHOS's own keys out of Secrets

- Good, because the signing keys could not be read by anything in the cluster, cert-manager
  included, and a compromised governance plane could still sign but not take a key away.
- Bad, because Traefik still reads every application's secrets, database passwords and client key,
  and still serves EHOS's address.
- Bad, because it changes how credentials are signed and keys rotated (D-33), and OpenBao's seal key
  is still a Secret in `ehos-system`.

### An Envoy-based ingress whose proxies hold no cluster credential

- Good, because the process facing the internet holds no Kubernetes token at all; Contour keeps
  D-62's addresses where they are.
- Bad, because its controller reads every Secret in every namespace it serves (Envoy Gateway can
  select namespaces by label, but RBAC grants a role cluster-wide or one namespace at a time, not by
  label), so it adds a component to those counted as the platform; and the proxy still holds every
  address's key in memory, as Traefik confined to `ehos-addresses` does.
- Bad, because it still needs the console's address passed through, replaces the ingress k3s
  brings, and the redirect and HSTS of applications' addresses
  ([#578](https://github.com/EmpoweredHouse/eh-os/issues/578)) would be Contour's or Envoy's, not
  Traefik's.

## More information

Decided under [#579](https://github.com/EmpoweredHouse/eh-os/issues/579): proposed on 17 October
2026, and accepted by Emil on 19 October 2026; not built yet. Found by the security review of #573's pull request.
The two rounds of review of this record's pull request moved it from confining CloudNativePG's
operator to passing the console's address through, and found #619, #631, #632 and #633.

Revisit when Traefik can select the namespaces it watches by label, when cert-manager can be
confined to a list of namespaces, when the signing keys leave Kubernetes' Secrets (option 5), or when
an installation uses a public authority, whose ACME challenges would make cert-manager reachable from
outside.
