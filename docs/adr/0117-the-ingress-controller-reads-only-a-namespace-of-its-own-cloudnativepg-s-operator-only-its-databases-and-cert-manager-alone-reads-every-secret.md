---
status: proposed
date: 2026-10-17
decision-makers: []
consulted: [#579 and its comment; the local cluster's RBAC, asked as each controller's service account on 17 October 2026; Traefik v3.6's Kubernetes providers (pkg/provider/kubernetes/{ingress,crd,gateway}/client.go); the Traefik chart 40.1.0's rbac/role.yaml and values.yaml; the cloudnative-pg chart 0.29.1's rbac.yaml, config.yaml and deployment.yaml; the cert-manager chart v1.21.2 and cert-manager's best-practice page; k3s's packaged-components page; ehos-tools' EhosPlatform.Install on main]
---

# D-117 · The ingress controller reads only a namespace of its own, CloudNativePG's operator only its databases', and cert-manager alone reads every secret

Would amend, once accepted, [D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)
(where an address's Ingress and certificate are made) and
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
(what k3s is configured with).

## Context and problem statement

An installation brings three controllers it did not write: k3s's bundled Traefik, which k3s installs
in `kube-system`; cert-manager, with trust-manager, in `cert-manager`; and CloudNativePG's operator in
`cnpg-system`. The installer (`EhosPlatform.Install` in ehos-tools) installs the last two from their
charts at pinned digests with their defaults, which are cluster-wide
([D-30](0030-distribution-chart-waits-and-encrypts.md), [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)).
Each controller's role is a `ClusterRole` bound cluster-wide, so each reads every Secret in every
namespace ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). Asked of the local cluster
on 17 October 2026, as each controller's service account:

| Service account | Secrets in `ehos-system`, `ehos-data`, `ehos-env-*`, `cert-manager`, `kube-system` | Also, in every namespace |
| --- | --- | --- |
| `kube-system:traefik` | get, list, watch | nothing else it can write but an Ingress's status |
| `cert-manager:cert-manager` | get, list, watch, create, update, delete | create and delete pods (its ACME solvers) |
| `cert-manager:cert-manager-cainjector` | get, list, watch | — |
| `cnpg-system:cnpg-cloudnative-pg` | get, list, watch, create, update, delete | create pods and `pods/exec`, Deployments, Jobs, ServiceAccounts, Roles and RoleBindings; patch every admission webhook's configuration |
| `cert-manager:trust-manager`, `cert-manager:cert-manager-webhook` | only in `cert-manager`, or none | — |

What that reaches:

- **In `ehos-system`**: the keys that sign every credential (`ehos-governance-signing-keys`), so a
  reader can speak to any application as any person
  ([D-33](0033-credential-format-and-keys.md)); OpenBao's seal key; the governance plane's session
  key; the governance database's passwords and its replication certificate.
- **In each environment's namespace**: each application's session key, both its database roles'
  passwords, its client key, every secret it declares and the pull credential
  ([D-56](0056-what-a-workload-is-given-at-start.md), [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
- **In `ehos-data` and `cert-manager`**: the data instances' passwords and certificate authorities,
  the data authority's key, and the installation's own authority's key.
- **In `kube-system`**: k3s's API server's serving key.

Traefik faces the internet: every request any application receives is parsed by it first. One flaw
in it that runs code or reads its service account's token reaches all of the above, and needs no
insider. cert-manager and CloudNativePG's operator are not reachable from outside (the installation
issues from its own authorities, so cert-manager starts no ACME solver), but they may write those
Secrets, and CloudNativePG's operator may run a command in any pod, the governance plane's included.
A compromised one of them reaches as far as a compromised governance plane
([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)),
and further, since it also reads every database. The architecture's pages name three of them
([the governance plane's trust boundary](../architecture/cross-cutting/governance-plane-trust.md));
cert-manager's cainjector is a fourth.

What makes this a decision rather than a setting:

- **Kubernetes' RBAC grants, never denies, and cannot narrow a `list` or a `watch` by name.** A
  controller that lists Secrets in a namespace reads all of them. So a controller kept from EHOS's
  Secrets must be kept from the namespaces that hold them, and must itself only watch the
  namespaces it is granted, or its cache never fills and it stops.
- **Traefik watches Secrets wherever it watches routes.** Each of its Kubernetes providers (Ingress,
  CRD and Gateway API) starts one Secret informer per watched namespace, and watches all of them when
  none is named. Its chart's `rbac.namespaced` makes Roles in the namespaces it is given *and its
  release's own*. Watched namespaces are a static list; there is no label selector for them.
- **Environments' namespaces are made at runtime**, ephemeral ones by a pipeline
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
  and today each holds the Ingress of each public address and the Secret of its certificate
  ([D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)).
- **CloudNativePG's operator can watch a list of namespaces** (`WATCH_NAMESPACE`, comma-separated),
  but its chart's namespaced mode watches only the chart's own namespace. The governance database is
  a CloudNativePG cluster in `ehos-system`, beside the signing keys.
- **cert-manager has no mode between one namespace and all of them**, and issues in `ehos-system`
  (the console's and OpenBao's certificates), `ehos-data`, `cert-manager` and wherever an address is.
  Its upstream guidance is to treat it as part of the platform's control plane.

## Decision drivers

1. **What faces the internet reads nothing it does not serve.** A flaw in the ingress controller
   must not reach the keys that sign credentials, any application's secrets or any database.
2. **Nothing beyond EHOS's own two roles reads EHOS's own namespace**, apart from what must be
   counted as part of the platform, and the records say which that is.
3. **Standard, upstream-supported configuration** of each controller, so an upgrade of one is its
   chart's upgrade, not a fork or a patch EHOS carries.
4. **Environments are still made at runtime** without restarting anything that serves traffic, and
   without the operator holding a lever over the ingress controller's configuration.
5. **An existing installation can be upgraded in place**, `taxvision` included, without making its
   server again.

## Considered options

1. **Accept and say so**: count the three controllers, and cainjector, as part of the platform.
2. **Narrow each controller to the namespaces it serves**: Traefik installed by EHOS's installer in a
   namespace of its own that holds every public address and its certificate; CloudNativePG's
   operator watching only its databases' namespaces, with the governance database moved out of
   `ehos-system`; cert-manager left cluster-wide and counted as part of the platform.
3. **Traefik watching a list of environments the operator keeps current**, with a Role for it in
   each environment's namespace.
4. **Keep the controllers as they are and take EHOS's own keys out of Kubernetes' Secrets**: the
   signing keys in OpenBao's transit engine, which signs without ever giving the key out.
5. **Replace Traefik with a Gateway API implementation whose proxies hold no cluster credential**,
   such as Envoy Gateway.

## Decision outcome

Proposed: **"Narrow each controller to the namespaces it serves"**, because it is the only option
that takes Traefik, the one reachable from the internet, away from every Secret but the
certificates it serves (driver 1) while environments are still made at runtime (driver 4), using
settings each chart supports (driver 3). Option 4 protects the signing keys but leaves every
application's secrets and databases to Traefik; option 3 restarts the ingress controller for every
environment and gives the operator a hand in its configuration; option 5 rebuilds how every address
is made to leave the controller as wide as it is now.

What it is:

- **Traefik.** The installer installs Traefik from its chart, pinned by digest as the other
  prerequisites are, into a namespace of its own (`ehos-ingress`), with `rbac.namespaced` and its
  Ingress and CRD providers watching that namespace alone; k3s's bundled Traefik is disabled
  (`disable: [traefik]` in k3s's configuration, and in k3d's). Every public address, the console's and
  each application's, is an Ingress in `ehos-ingress`, its certificate's Secret beside it, routed to
  its Service in its own namespace through an `ExternalName` Service there. The operator writes these
  objects; the admission policies that now tie an address to its environment's namespace
  (the operator's, and the installation authority's) tie it to the environment its labels name. The
  `Middleware`s Traefik applies (the unavailable page's, and #578's HSTS) live in `ehos-ingress` too.
  Traefik then reads the keys of the certificates it serves and nothing else.
- **CloudNativePG's operator.** Installed with its chart's cluster-wide `ClusterRole` and binding
  turned off (`rbac.create: false`) and `WATCH_NAMESPACE` set to `ehos-data` and the governance
  database's namespace; the installer grants it a `Role` in each, and a `ClusterRole` only for what
  is cluster-scoped (nodes, image catalogues, its own webhooks' configuration). The governance database
  moves out of `ehos-system` into a namespace of its own (`ehos-governance-db`); the chart writes its
  roles' passwords into both namespaces, and gives `ehos-system` its authority's public half.
- **cert-manager.** Left cluster-wide, as its upstream supports, and counted as part of the platform
  alongside the operator and the installation administrator: it reads and writes every Secret,
  EHOS's own included. Nothing exposes it outside the cluster.

### Consequences

- Good, because a flaw in Traefik reaches the public addresses' certificate keys and nothing else:
  not the signing keys, not OpenBao's seal key, no application's secrets, no database password, and
  not `kube-system`'s.
- Good, because a compromised CloudNativePG operator reaches the databases it runs, as it must, and
  not `ehos-system`, the environments, or a command in any other pod.
- Good, because Traefik's version becomes EHOS's choice, pinned and tested with each release, not
  whatever a k3s upgrade brings.
- Bad, because cert-manager still reads and writes every Secret, the signing keys included: the
  trust boundary names it beside the operator. Mitigated by its not being reachable from outside;
  taking the signing keys out of Secrets (option 4) would close what is left for them, and is a
  later record.
- Bad, because EHOS now follows Traefik's security releases itself; k3s no longer upgrades it.
- Bad, because an existing installation changes on upgrade:
  - **its server's k3s configuration** must disable the bundled Traefik, which today only a new
    server's first boot writes ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md));
    the installer would edit it over SSH and restart k3s, a short outage while the new Traefik takes
    ports 80 and 443;
  - **every address is made again** in `ehos-ingress`, and its certificate issued again from the
    local authority, a short interruption per address;
  - **the governance database moves namespace**, a copy of its data into a new CloudNativePG cluster
    and a switch of the governance plane to it, in a maintenance window. It overlaps with how the
    governance database is kept on uninstall ([#584](https://github.com/EmpoweredHouse/eh-os/issues/584)).
- Bad, because an `ExternalName` Service can name any host; the admission policy holds each one in
  `ehos-ingress` to the Service of the Ingress's own application in its own environment, and only
  the operator writes there.
- Bad, because Traefik reaches a workload through its Service's cluster address rather than its
  pods directly; nothing EHOS uses depends on the difference.
- Neutral: the chart's `environments.ingressController.namespace`, which the environments' network
  rules admit, becomes `ehos-ingress`; an installation that brings its own ingress controller still
  sets it as today.

### Confirmation

- **A cluster test, `test/cluster/controller_access_test.exs`, to be written**, asks the API server
  as each controller's service account, as `test/cluster/operator_access_test.exs` does for the
  operator: Traefik and CloudNativePG's operator are refused `get` and `list` on Secrets in
  `ehos-system` and in an environment's namespace; CloudNativePG's operator is refused `pods/exec`
  there; no service account outside EHOS's own, cert-manager's and the installation administrator's
  may list Secrets in `ehos-system`.
- **The installer's values** for Traefik and CloudNativePG are held by
  `EhosPlatform.Install.prerequisite_releases/0`'s tests in ehos-tools.
- **The existing address tests** (`test/cluster/ingress_test.exs`, `test/cluster/tls_test.exs`,
  `test/cluster/unavailable_page_test.exs`) pass with the addresses in `ehos-ingress`, and the
  upgrade test (`test/cluster/upgrade_test.exs`) upgrades an installation made the old way.

## Pros and cons of the options

### Accept and say so

- Good, because it costs nothing, and the pages already say most of it.
- Bad, because the part that faces the internet keeps every key in the installation: one Traefik
  flaw mints a credential for any person in any application, with no insider.

### Narrow each controller to the namespaces it serves

- Good, because it closes the internet-facing path to everything but the certificates, and keeps
  CloudNativePG's operator to the databases.
- Good, because every setting is one its chart or binary supports.
- Bad, because it changes where addresses are made, the operator's admission policies and the
  installation authority's, and how the governance database is kept; an existing installation needs
  a migration with downtime.
- Bad, because cert-manager stays as wide as it is.

### Traefik watching a list of environments the operator keeps current

- Good, because addresses stay in their environments' namespaces, as D-62 has them.
- Bad, because Traefik's watched namespaces are its startup arguments: every environment made or
  removed restarts the controller every request goes through.
- Bad, because the operator would write Traefik's configuration and a Role in each namespace for it,
  a lever over the ingress controller the operator is meant not to hold
  ([D-55](0055-operator-realises-environments-and-deployments.md)).
- Bad, because the chart's namespaced mode always adds Traefik's own release namespace, which for
  k3s's bundled Traefik is `kube-system`.

### Keep the controllers and take EHOS's own keys out of Secrets

- Good, because the signing keys could not be read by anything in the cluster, cert-manager
  included, and a compromised governance plane could still sign but not take a key away.
- Bad, because Traefik still reads every application's secrets, database passwords and client key,
  and CloudNativePG's operator still runs commands in any pod.
- Bad, because it changes how credentials are signed and keys rotated (D-33), and OpenBao's seal key
  is still a Secret in `ehos-system`.

### Replace Traefik with a Gateway API implementation whose proxies hold no cluster credential

- Good, because the process facing the internet holds no Kubernetes token at all; only its
  controller, which is not exposed, reads Secrets.
- Bad, because that controller still reads every Secret in every namespace it serves, so the reach
  of a compromised controller is unchanged.
- Bad, because every address becomes a Gateway listener and a route, an address's own certificate
  needs listeners on a shared Gateway that the operator would write or `ListenerSet`, which is still
  experimental; the unavailable page and #578's HSTS are Traefik middlewares to be rebuilt.

## More information

Decided under [#579](https://github.com/EmpoweredHouse/eh-os/issues/579): proposed on 17 October
2026, for the user to accept, change or reject. Found by the security review of #573's pull request.

Revisit when Traefik can select the namespaces it watches by label, when cert-manager can be
confined to a list of namespaces, or when the signing keys leave Kubernetes' Secrets (option 4).
