---
status: proposed
date: 2026-10-17
decision-makers: []
consulted: ["#579 and its comment", "the local cluster's RBAC, asked as every service account on 17 October 2026", "Traefik v3.6's Kubernetes providers, pkg/provider/kubernetes/ingress, crd and gateway, client.go", "the Traefik chart 40.1.0's rbac/role.yaml and values.yaml", "the cloudnative-pg chart 0.29.1", "the cert-manager chart v1.21.2 and cert-manager's best-practice page", "k3s's packaged-components page", "ehos-tools' EhosPlatform.Install on main", "the two reviews of this record's pull request"]
---

# D-117 · The ingress controller reads only namespaces of its own and passes the console's address through; cert-manager and CloudNativePG's operator are counted as the platform

Would amend, once accepted, [D-45](0045-local-cluster-serves-ehos-over-tls.md) (k3s's bundled
Traefik, its 8443 and the name rewrite to it),
[D-55](0055-operator-realises-environments-and-deployments.md) (where the operator writes an
address, and the rule that ties its host to its environment),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) (where an
address's certificate is issued, and the authority's policy) and
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
(what k3s is configured with).

## Context and problem statement

An installation brings three controllers it did not write: k3s's bundled Traefik, which k3s installs
in `kube-system`; cert-manager, with trust-manager, in `cert-manager`; and CloudNativePG's operator in
`cnpg-system`. The installer (`EhosPlatform.Install` in ehos-tools) installs the last two from their
charts at pinned digests with their default roles, which are cluster-wide
([D-30](0030-distribution-chart-waits-and-encrypts.md), [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)),
so each reads every Secret in every namespace
([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). Asked of the local cluster on
17 October 2026, as each controller's service account:

| Service account | Secrets, in every namespace | What else, beyond its own namespace |
| --- | --- | --- |
| `kube-system:traefik` | get, list, watch | nothing it can write but an Ingress's status |
| `cert-manager:cert-manager` | get, list, watch, create, update, delete | create and delete pods in every namespace (its ACME role), `kube-system` included, which carries no Pod Security label |
| `cert-manager:cert-manager-cainjector` | get, list, watch | patch every webhook configuration, CustomResourceDefinition and APIService |
| `cnpg-system:cnpg-cloudnative-pg` | get, list, watch, create, update, delete | create pods and run commands in them (`pods/exec`); create Deployments, Jobs, ServiceAccounts, Roles and RoleBindings; patch every webhook configuration |

trust-manager reads Secrets in `cert-manager` alone. Besides EHOS's own two roles and the installation
administrator, three of Kubernetes' own controllers list every Secret (the garbage collector, the
namespace controller and the quota controller), and so do `kube-system:helm-traefik` and
`helm-traefik-crd`, through which k3s installs its Traefik, bound to `cluster-admin`.

What a Secret reader reaches:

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
with no insider. And Traefik is also where TLS ends for the console: what it serves at the console's
address, applications trust. Every workload fetches EHOS's public keys from the console's address
through it (D-55's egress rule to the ingress controller), so a compromised Traefik could hand every
application a key of its own, and sign credentials they accept, without reading any Secret. It also
sees each administrator's session and every sign-in in the clear.

cert-manager and CloudNativePG's operator are not reachable from outside: the installation issues
from its own authorities, so cert-manager starts no ACME solver. But each holds more than reading:
cert-manager may start a privileged pod in `kube-system`, which is the node, and CloudNativePG's
operator may run a command in any pod, and runs the governance database. A compromised one of them
reaches at least as far as a compromised governance plane
([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
The architecture's pages name three readers; cert-manager's cainjector is a fourth, and the pages do
not say that two of them also write
([#619](https://github.com/EmpoweredHouse/eh-os/issues/619)).

What makes this a decision rather than a setting:

- **Kubernetes' RBAC grants, never denies, and cannot narrow a `list` or a `watch` by name.** A
  controller kept from EHOS's Secrets must be kept from the namespaces that hold them, and must watch
  only the namespaces it is granted, or its cache never fills and it stops.
- **Traefik watches Secrets wherever it watches routes.** Each of its Kubernetes providers (Ingress,
  CRD and Gateway API) starts one Secret informer per watched namespace, and watches all of them when
  none is named. Watched namespaces are a static list of startup arguments; no label selects them.
  Its chart's `rbac.namespaced` makes Roles in the namespaces it is given *and its release's own*, so
  k3s's bundled Traefik would always read `kube-system`.
- **Environments' namespaces are made at runtime**, ephemeral ones by a pipeline
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
  and today each holds the Ingress of each public address and its certificate's Secret (D-62).
- **cert-manager has no mode between one namespace and all of them**, and issues in `ehos-system`,
  `ehos-data`, `cert-manager` and wherever an address is. Upstream advises treating it as part of
  the platform's control plane.
- **CloudNativePG's operator can watch a list of namespaces** (`WATCH_NAMESPACE`), but it runs the
  governance database, which holds EHOS's people and role bindings, and it keeps the right to patch
  its own webhooks' configuration, rules included, so it could widen its own webhook to every pod.

## Decision drivers

1. **What faces the internet can neither read EHOS's keys nor stand in for EHOS.** A flaw in the
   ingress controller must not reach the signing keys, any application's secrets or any database,
   nor let it serve what applications trust as EHOS.
2. **Every component that reads EHOS's own namespace is named as part of the platform**, and none is
   added.
3. **Standard, upstream-supported configuration** of each controller, so an upgrade of one is its
   chart's upgrade, not a fork or roles EHOS keeps in step by hand.
4. **Environments are still made at runtime**, without restarting anything that serves traffic and
   without the operator holding a lever over the ingress controller's configuration.
5. **An existing installation can be upgraded in place**, `taxvision` included, without making its
   server again.

## Considered options

1. **Accept and say so**: count the three controllers, and cainjector, as part of the platform.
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

Proposed: **"Confine Traefik to namespaces of its own and pass the console's address through it"**,
because it is the only option that both keeps the internet-facing process away from every Secret
but the applications' certificates and takes it out of the path of what applications trust as EHOS
(driver 1), without adding a component that reads every Secret (driver 2) or restarting the ingress
for each environment (driver 4). Confining CloudNativePG's operator (option 3) would cost a move of
the governance database and leave it reaching as far through that database and its webhooks.
Option 5 leaves every application's secrets to Traefik; option 6 is as good for the proxy but adds a
controller that reads every Secret and replaces what k3s and #578 build on.

What it is:

- **Traefik, installed by EHOS.** The installer installs Traefik from its chart, pinned by digest as
  the other prerequisites are, into `ehos-ingress`, with `rbac.namespaced` and its Ingress and CRD
  providers watching `ehos-ingress` and `ehos-addresses` alone, `allowExternalNameServices` on both,
  its dashboard and API off, and a network rule that lets it reach only DNS, the API server, the
  environments' exposed ports and the governance plane's TLS port. k3s's bundled Traefik is disabled
  (`disable: [traefik]` in k3s's configuration; `--disable=traefik` among k3d's server arguments),
  and the `helm-traefik` bindings to `cluster-admin` go with it.
- **The console's address is passed through.** In `ehos-ingress`, which only the installer and
  EHOS's chart write, a TCP route sends the console's host by SNI, unopened, to the governance plane,
  which ends TLS itself with its certificate from `ehos-system` (where D-62's policy keeps the
  console's name); its plain-HTTP route only redirects. Traefik holds no console key and sees no
  console traffic: the keys applications fetch, the sign-ins and the administrators' sessions reach
  the governance plane encrypted end to end.
- **Applications' addresses are in `ehos-addresses`.** The operator writes each public address there
  as an Ingress and an `ExternalName` Service naming its Service in the environment's namespace;
  cert-manager issues its certificate there, owned by it. The operator's role there holds Ingresses
  and Services only, no Secret and no Traefik object. An object's name is derived from its
  application, environment and entry so that two can never collide; its labels are set when it is
  made and never changed, and the admission policy holds that on delete too; the operator removes an
  environment's addresses when it takes the environment down
  ([D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)).
  The policies that tie an address's host and certificate to its environment's namespace (D-55's,
  and the installation authority's of D-62) tie them to the environment its labels name, and an
  `ExternalName` is admitted only there and only to that environment's Service.
- **cert-manager and CloudNativePG's operator are counted as the platform**, beside the operator and
  the installation administrator, with what each can do written down: cert-manager reads and writes
  every Secret and can start a pod on the node, so it is equivalent to the cluster's administrator;
  CloudNativePG's operator reads and writes every Secret, runs commands in any pod and runs the
  governance database. Neither is reachable from outside.

### Consequences

- Good, because a flaw in Traefik no longer mints credentials: it reads no signing key, holds no
  console key and cannot answer for EHOS's address, and reads no application's secrets, no database
  password and nothing in `kube-system`.
- Good, because Traefik's version becomes EHOS's choice, pinned and tested with each release, not
  whatever a k3s upgrade brings.
- Bad, because a compromised Traefik still reads and can change every application's traffic while it
  is compromised, the credentials people send to applications among it, each good for up to ten
  minutes (D-33), and the applications' session cookies. Any proxy that ends TLS does; only TLS
  passed through to each workload would avoid it.
- Bad, because the console's unavailable page goes: a passed-through connection to a stopped
  governance plane fails, and Traefik cannot answer it with a page
  (`test/cluster/unavailable_page_test.exs`). Applications still serve (FM-11).
- Bad, because the governance plane ends TLS itself, so it must take up a renewed certificate without
  a restart.
- Bad, because `ehos-addresses` holds every environment's addresses: what keeps one environment's
  name from another's certificate is a label the writer sets, not the namespace that holds it. The
  installation authority's policy still binds a name to that label, and only the operator and
  cert-manager write there.
- Bad, because an `ExternalName` can name any host. The admission policy holds each one to the
  Service of its own environment, admits none outside `ehos-addresses`, and only the operator writes
  there.
- Bad, because Traefik reaches a workload through its Service's cluster address, not its pods: a
  kept-alive connection stays with one pod and can reach it after it has left the endpoints. Traefik's
  idle timeout towards workloads is set below the pod's pause before stopping, and the rollout tests
  show it.
- Bad, because cert-manager and CloudNativePG's operator keep their reach, now said rather than
  closed. Taking the signing keys out of Secrets (option 5) would close what is left for the keys,
  and is a later record.
- Bad, because an existing installation changes on upgrade, in this order: k3s's configuration is
  edited over SSH and k3s restarted, which uninstalls the bundled Traefik and its CRDs, and with them
  every Traefik object, #578's HSTS among them; the installer installs Traefik and its CRDs; EHOS's
  chart makes its routes again, and the operator every address, each certificate issued again. The
  addresses are down for minutes. The CoreDNS rule that rewrites the installation's names (D-45)
  points at the new Service.
- Bad, because EHOS now follows Traefik's security releases itself.
- Neutral: the chart's `environments.ingressController.namespace` becomes `ehos-ingress`; an
  installation that brings its own ingress controller sets it as today.

### Confirmation

To be written, with the implementation:

- **`test/cluster/controller_access_test.exs`**, asking the API server as each service account, as
  `test/cluster/operator_access_test.exs` does: Traefik is refused Secrets in `ehos-system`, in an
  environment's namespace and in `kube-system`; no service account may list Secrets in `ehos-system`
  but EHOS's own, cert-manager's, CloudNativePG's operator's and Kubernetes' garbage collector,
  namespace and quota controllers; no binding to `cluster-admin` names a `helm-` service account.
- **The console's certificate is not Traefik's**: `test/cluster/tls_test.exs` finds the certificate
  served at the console's address only in `ehos-system`, and Traefik refused it.
- **The installer's values** for Traefik (namespaced, its two namespaces, `allowExternalNameServices`,
  no dashboard) are held by `EhosPlatform.Install.prerequisite_releases/0`'s tests in ehos-tools.
- **The addresses** keep `test/cluster/ingress_test.exs` and `test/cluster/workload_test.exs`
  passing, their names now resolving to Traefik in `ehos-ingress`; the operator's policy refuses an
  `ExternalName` outside `ehos-addresses` or to another environment, and a name or label change on an
  address; the upgrade test (`test/cluster/upgrade_test.exs`) upgrades an installation made the old
  way.

## Pros and cons of the options

### Accept and say so

- Good, because it costs nothing, and the pages already say most of it.
- Bad, because the part that faces the internet keeps every key in the installation, and serves
  EHOS's address: one Traefik flaw mints a credential for any person in any application.

### Confine Traefik to namespaces of its own and pass the console's address through it

- Good, because it closes both ways a Traefik flaw reaches EHOS's authority: the keys in Secrets and
  the console's address.
- Good, because every setting is one Traefik's chart and binary support, and the controllers that
  stay wide are named.
- Bad, because it changes where addresses are made, the operator's and the authority's policies, and
  needs a migration with downtime; and the console's unavailable page goes.

### Option 2, and confine CloudNativePG's operator too

- Good, because its silent reads of the environments' and `ehos-system`'s Secrets would end.
- Bad, because it runs the governance database: with commands in that database's pod it can make
  itself an administrator and reach as far as the governance plane does (D-115).
- Bad, because it keeps the right to patch its own webhooks' configuration, and can widen its
  webhook to every new pod, the governance plane's included; whether it runs with webhook
  certificates it is given, so that right can go, is not established.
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
  label), so it adds a component to
  those counted as the platform; and the proxy still holds every address's key in memory, as
  Traefik confined to `ehos-addresses` does.
- Bad, because it still needs the console's address passed through, and replaces the ingress k3s
  brings and #578's HSTS and redirect, which are Traefik objects.

## More information

Decided under [#579](https://github.com/EmpoweredHouse/eh-os/issues/579): proposed on 17 October
2026, for the user to accept, change or reject. Found by the security review of #573's pull request.
The two reviews of this record's pull request moved it from confining CloudNativePG's operator to
passing the console's address through.

Revisit when Traefik can select the namespaces it watches by label, when cert-manager can be
confined to a list of namespaces, when the signing keys leave Kubernetes' Secrets (option 5), or when
an installation uses a public authority, whose ACME challenges would make cert-manager reachable from
outside.
