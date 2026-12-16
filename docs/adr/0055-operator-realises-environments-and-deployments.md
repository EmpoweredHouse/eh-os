---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [ehos-knowledge architecture/api-gateway.md]
---

# D-55 · The operator realises an environment as a namespace it creates and labels, and a deployment as a workload pinned to its digest behind a route EHOS assigns; it reads Secrets only in those namespaces, and admission policies confine every write it makes

*Amended by [D-237](0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md) (accepted, 15 December 2026, not built yet):* the image policy's prefixes also hold `ghcr.io/<owner>/` when the chart names the organization that owns the GitHub App, and the governance plane refuses a build, a deployment or a promotion whose image the policy would refuse, before it decides it; a pipeline's `ghcr.io` image must also be of the repository it runs in. The policy itself is still made from the chart alone.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* the operator writes one more kind of Job, in `ehos-data`, which provisions, checks and removes on a database outside the installation, and realises one more object, `EhosResource`. It still connects to no database.

*Amended by [D-172](0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md) (accepted, 12 November 2026):* the operator labels each namespace it makes with its `EhosEnvironment`'s uid, and a namespace is an environment's only when that uid matches. When the object is deleted, and in a sweep the leader runs every 30 seconds, the operator deletes a namespace whose object of that name and uid is gone, once no deployment names the environment.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* in `ehos-data` the operator also writes, for a person's database session, a role that is a member of one group role of its binding's schema, with its Secret, and the role the keeper signs in as; it no longer writes `ehos_sessions`, and the admission policy admits that role only disarmed, to be dropped.

*Amended by [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)
(accepted, 4 November 2026, not built yet):* in a production environment, a public entry can be
mapped to a domain of the company's own; once its mapping is active, the entry answers there alone
and its route under the environment's name is withdrawn.

*Amended by [D-150](0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md) (accepted, 29 October 2026):* the admission policy lets the operator delete one more object in `ehos-data` per instance, the managing role's `DatabaseRole` with `retain`, so the role stays; it still never lets it delete the role's Secret. One write it admits is not confined: the operator may make that object again, and CloudNativePG then takes from the role its hold on every open session's role. No admission rule can refuse it, since the mark that says the role was made is on another object.

*Amended by [D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md) (accepted, 28 October 2026):* the admission policy also admits a `DatabaseRole`'s membership of `pg_use_reserved_connections`, so each instance's reserved connections are kept for its applications and `ehos_sessions`.

*Amended by [D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md) (accepted, 22 October 2026):* a further admission policy holds the network rules the operator writes in an environment's namespace: each egress peer the environment's own pods, or pods the chart names in one named namespace (DNS, the ingress controller, the log collector) or a data resource's instances, never an address; and the namespace's `ehos-default-deny` is never deleted or changed.

*Amended by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) (accepted, 22 October 2026, not built yet):* the operator also writes, by a clause of its admission policy, in `ehos-egress`, a namespace the chart makes that is not an environment: a proxy per application and environment that names a host outside the installation, and its rules. The environment-images policy covers that namespace too. In an environment's namespace, the pods of an application that names a host also get a rule of their own, `ehos-egress-<application>`, admitting them to their proxy on 3128, beside the default-deny rules.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* an application's public address is written in `ehos-addresses`, not its environment's
namespace, as an Ingress and an `ExternalName` Service naming the address's own Service; the policy
ties its host to its environment by label; and the environments' network rules name
`ehos-ingress` as the ingress controller's namespace.

*Amended by [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (accepted, 17 October 2026):* the admission policy that refuses `createrole` and role memberships on a `DatabaseRole` admits one exception, `ehos_sessions`, with exactly `LOGIN`, `CREATEROLE`, membership in `pg_signal_backend` and a connection limit of 3.

*Amended by [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md) (accepted, 17 October 2026):* its consequence about a compromised governance plane no longer counts on the cluster's audit log, which no installation keeps, and the operator's confinement does not bound which application or environment a workload is deployed as, its migrations' commands or how many workloads it makes.

Extends [D-26](0026-one-image-two-roles.md) and [D-28](0028-cluster-api.md). Gives
[G-19](../ADR.md#g-19) its routing inside one installation, and leaves the rest of it open with
[G-2](../ADR.md#g-2), as G-19 requires.

## Context and problem statement

Since Stage 3 the operator only observes `EhosEnvironment` objects, and the governance plane's pods
carry no service account token at all, because nothing writes yet
([ARCHITECTURE.md §5.8](../architecture/operation/operator-and-cluster-objects.md)). Stage 5 makes both real.
The governance plane writes the spec of environments, applications and deployments. The operator
turns them into a namespace with a quota and default-deny network rules, and a workload pinned to
the image digest with readiness checks and a stable address. It reports status back, undoes a
manual change, and keeps it all running while the governance plane is stopped
([ROADMAP](../ROADMAP.md#stage-5--the-first-deployment), [P-7](../TESTING.md#a1-the-nine-properties),
[FM-11](../TESTING.md#outages)).

Three questions have more than one reasonable answer: what the operator may touch, how traffic
reaches an application, and how status comes back. The user raised the second on 29 September
2026: is EHOS a proxy to the applications, or does it only set up the cluster's routing?

The first matters most. The operator creates namespaces, so some of its permissions must be
cluster-wide, and a `ValidatingAdmissionPolicy` sees only writes, never `get`, `list` or `watch`.
A cluster-wide right to read Secrets would let the operator read the local CA's key, which
[D-45](0045-local-cluster-serves-ehos-over-tls.md) keeps from both of EHOS's service accounts, as
well as EHOS's own database credentials and every application's passwords.

## Decision drivers

1. P-7: EHOS configures the path between applications and is not on it. Applications keep serving
   while the governance plane is down.
2. The part facing the world never touches infrastructure. The governance plane writes EHOS objects
   and nothing else ([D-26](0026-one-image-two-roles.md)).
3. The operator's power is bounded by the API server, for reads and for writes, not by its code
   behaving well. It reads no Secret outside the namespaces it manages.
4. Kubernetes' own mechanisms, and those k3s ships (Traefik, its network policy controller), before
   anything EHOS writes itself.
5. Authorization stays in the application. A route is not a security boundary
   (`ehos-knowledge/architecture/api-gateway.md`: defence in depth).

## Considered options

For traffic:

1. **The governance plane as a proxy** in front of every application.
2. **Routes the operator writes**: an `Ingress` per exposed port, served by the installation's
   ingress controller, with traffic going straight to the workload.

For the operator's permissions:

1. **One `ClusterRole` for every kind it writes, Secrets included, confined by a
   `ValidatingAdmissionPolicy`.** Its writes are confined, but it can read every Secret in the
   cluster.
2. **Cluster-wide rights to create namespaces and read what is not secret, rights inside each
   managed namespace through a `RoleBinding` it creates, and admission policies on every write.**
3. **Unconfined cluster-wide permissions.**

## Decision outcome

Chosen: **routes the operator writes**, because a proxy on the governance plane would put EHOS on
the path, which P-7 forbids. Chosen: **option 2 for permissions**, because it is the only one in
which the API server bounds what the operator reads as well as what it writes.

**An environment** `production` becomes:

- the namespace `ehos-env-production`, labelled `app.kubernetes.io/managed-by: ehos-operator` and
  `ehos.empowered.house/environment: production`, with Pod Security Admission `restricted`
  enforced. So nothing privileged and nothing mounted from the host runs there
  ([§5.8](../architecture/operation/operator-and-cluster-objects.md), admission). An environment's name
  therefore has at most 54 characters;
- the `RoleBinding` that gives the operator its rights there (below);
- a `ResourceQuota` and a `LimitRange`, from the chart's defaults in Stage 5, sized for a rollout's
  extra copy as well as the running ones;
- `NetworkPolicy` objects that deny all ingress and egress, then allow:
  - traffic within the namespace, and DNS;
  - ingress from the ingress controller to the ports a deployment exposes;
  - egress to each data resource the environment's bindings name ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md));
  - egress to the ingress controller's pods on their TLS port (8443 in k3s, since kube-router
    evaluates after the Service's translation), so the workload can fetch EHOS's keys. That rule
    also reaches every other public route of the installation, which are public anyway.

  k3s enforces them with its bundled controller.

The operator reports `Ready` on the `EhosEnvironment` once all of these are applied. That is
ARCHITECTURE's `provisioned`.

**An application** is an `EhosApplication`. Its spec is written when the governance plane first
deploys it, and it carries nothing the operator acts on in Stage 5.

**A deployment** of `ledger` in `production` becomes, in `ehos-env-production`:

- a `Deployment` named `ledger` with one replica, whose image is the spec's `repository@sha256:…`,
  never a tag. It runs with a numeric `runAsUser`, because a release built by `mix phx.gen.release`
  names its user (`nobody`) and `restricted` requires a number. Its readiness and liveness probes
  come from the manifest's `health`, on the health port. Its rollout is `maxUnavailable: 0` with
  `progressDeadlineSeconds: 180`, so a new copy that never becomes ready leaves the old one serving
  and is reported stalled in three minutes. The operator then puts back the spec of the
  deployment that was `active`, which stops a failing migrate init container from being restarted
  against production ([D-53](0053-stage-5-deploys-to-production-without-a-trial.md)).
  An init container runs the manifest's `migrate` command as the schema owner. The workload is given
  what [D-56](0056-what-a-workload-is-given-at-start.md) lists;
- a `Service` per served port: the stable in-cluster address;
- for each port the manifest marks `public`, where the environment allows exposure, an `Ingress`
  with one host. The entry named `web` gets `<application>.<environment>.<installation domain>`;
  any other gets `<application>-<its name>.<environment>.<installation domain>`. Locally that is
  `ledger.production.ehos.localhost` and, for an entry `api`, `ledger-api.production.ehos.localhost`.
  Both sit under one wildcard per environment. A host label has at most 63 characters, which
  bounds an application's and an entry's names together, and a deployment whose host would not fit
  is refused and recorded. An entry that is not public gets its `Service` and no `Ingress`, so it is
  reachable inside the installation only. The health port is never on a Service the Ingress
  carries.

**The certificate for an application's address is not settled here.** A wildcard covers one label,
so each environment needs `*.<environment>.ehos.localhost`, or each host its own certificate. The
local CA's `Issuer` is namespaced in `ehos-system` (D-45), so it cannot sign for an `Ingress` in
`ehos-env-production`. Its name constraint admits subdomains of `ehos.localhost`, so it is not the
obstacle. The CoreDNS rule that gives pods `ehos.localhost` matches that name exactly and needs a
pattern. Stage 5's plan settles these in the step that adds the `Ingress`, as a clarification of
D-45. Whatever it chooses keeps the CA's key out of every namespace the operator can read.

`EhosDeployment`'s spec gains the fields the operator needs: the served ports and which are exposed,
health, the migrate command and the data binding. The governance plane copies them from the
manifest it validated. The operator never reads a manifest.

**Status comes back through the object.** The operator reads the workload's pods and writes
`status.image` (the digest the running pod reports in `imageID`) and the conditions `Available` and
`Progressing`, in the convention D-28 fixed. The governance plane watches its `EhosDeployment`
objects and moves the deployment to `active` when `Available` is `True` and `status.image` equals
the recorded digest, and to `failed` when `Progressing` is `False`. Status is observation, not a
decision, so it goes into the deployment row and not into the audit record.

**A manual change is undone.** The operator watches what it made, by the managed-by label, and
reconciles its owner on any change. A `kubectl` edit of a managed `Deployment`, `Service`,
`Ingress` or `NetworkPolicy` is reverted within the reconciliation's bound, which the closing test
measures. Kubernetes itself replaces a pod that is killed.

**Deletion.** The objects the operator makes live in another namespace than the EHOS object they
come from, and an owner reference cannot cross namespaces. So `EhosEnvironment` and
`EhosDeployment` carry the operator's finalizer. The operator removes what it made, by label, before
it lets the object go. The governance plane refuses to remove an environment that a deployment
still names.

**Permissions.**

- The governance plane's pods get a projected service account token again. Its `Role` in
  `ehos-system` may create, update, patch, delete, get, list and watch the three EHOS kinds, and
  nothing else. It still may not write their status.
- The operator keeps what its `Role` in `ehos-system` already gives it (its lease, its events, the
  status of EHOS objects), and gains `patch` on the three EHOS kinds, for its finalizer only.
- The operator's `ClusterRole` `ehos-operator` may:
  - get, list, watch, create and delete namespaces;
  - get, list and watch `Deployment`, `Pod`, `Service`, `Ingress`, `NetworkPolicy`,
    `ResourceQuota`, `LimitRange`, `Job` and `RoleBinding` anywhere, which are not secret;
  - create and delete `RoleBinding`s, with `bind` on one `ClusterRole`, `ehos-operator-namespace`,
    named by `resourceNames`.

  It has no right to Secrets or ConfigMaps cluster-wide.
- `ehos-operator-namespace` holds every write the operator makes in an environment, and Secrets,
  ConfigMaps, ServiceAccounts and Jobs. It reaches the operator only through the `RoleBinding` the
  operator creates in each namespace it made. So the operator reads Secrets there and nowhere else,
  and it makes a new environment in that order: the namespace, the `RoleBinding`, then the rest,
  retrying while the binding takes effect.
- In `ehos-data` the chart gives the operator a `Role` for what D-54 needs. It may get, list, watch,
  create, patch and delete CloudNativePG's `DatabaseRole` and `Database` objects, which hold no
  secret, and create and delete Secrets, but not get or list them. It writes each password once,
  into `ehos-data` and into the environment's namespace, and never reads one back in `ehos-data`: a
  create that finds the name taken says the Secret exists.
- The installation's pull credential for a private registry reaches the operator as a mounted file,
  since it may read no Secret in `ehos-system`, and the operator writes it into each namespace it
  makes.
- Admission policies, installed by the chart with the roles they confine. Those on the operator
  match every request and select it by user name:
  - a write to a namespaced object is allowed only in a namespace labelled managed-by
    `ehos-operator`; in `ehos-data` for the kinds above; and in `ehos-system` for what its `Role`
    there allows, where a change to an EHOS object may touch its finalizers and status only;
  - a namespace is created only with that label, the environment's label and every Pod Security
    label set to `restricted`. The operator changes no label on an existing namespace, and deletes
    only one that carries the managed-by label;
  - a `RoleBinding` names only `ehos-operator-namespace` and only the operator's service account;
  - a `DatabaseRole` is not named `postgres` or `streaming_replica`, has `superuser`, `createrole`,
    `createdb`, `replication` and `bypassrls` false, no `inRoles`, and a connection limit. A
    `Database` is only `apps`, owned by `apps_owner`, not a template, and the operator changes only
    its `schemas`, never its extensions, foreign data wrappers or servers;
  - a Secret in `ehos-data` is created or deleted only under the prefix `ehos-role-` with the
    managed-by label, so CloudNativePG's own Secrets are out of reach;
  - an `Ingress` names one host, `<its name>.<the namespace's environment>.<installation domain>`,
    where the operator names it `<application>` or `<application>-<entry>` as above, so no route
    claims the console's host or another application's.

  One policy matches every requester: a pod in a managed namespace runs only images pinned by
  digest from the registries the chart allows, whoever creates it, since pods are made by the
  ReplicaSet and Job controllers, not by the operator. This is the admission rule §5.8 names.
- CI's cluster tests prove each refusal, as they have done for the governance plane since Stage 3.

### Consequences

- Good, because the path to an application is Traefik and the workload, so stopping the governance
  plane stops nothing that serves (P-7, FM-11).
- Good, because a faulty or compromised operator cannot read a Secret outside EHOS's namespaces,
  cannot write outside them, cannot make a namespace privileged, and cannot mint a PostgreSQL
  superuser. The API server refuses it, whatever the operator's code does.
- Good, because a route is generated from what EHOS decided and nothing is configured by hand.
- Bad, because a compromised governance plane can still write any EHOS object directly to the API,
  and such writes bypass EHOS's own audit record. Only the cluster's audit log would show them. What
  they can cause is still bounded by the operator's confinement.
- Bad, because the operator can still read every non-secret object in the cluster: workloads, pods
  and network rules, including their environment variables that are not references.
- Bad, because the admission policies are several objects whose absence would widen the operator's
  power. The chart installs them with the roles they confine, and a cluster test fails without each.
- Bad, because the ingress controller now carries every application's traffic. It is the
  installation's single entry point, as it already is for the console.
- Bad, because an application's address depends on its environment's name. Renaming an environment
  would change addresses, so environments are not renamed.
- Neutral: exposure outside the installation, and how a caller's identity travels through the route
  ([G-2](../ADR.md#g-2)), stay open. G-19 is answered only for routing inside one installation.

### Confirmation

- Cluster tests, each seen to fail without its rule:
  - the operator's service account is refused `get` on a Secret in `ehos-system` and in
    `ehos-data`;
  - it is refused a write in a namespace without the label and in `default`;
  - it is refused adding the label to `kube-system`, and changing a managed namespace's Pod
    Security label;
  - it is refused a `RoleBinding` to another role, a `DatabaseRole` with `superuser: true`, a
    Secret in `ehos-data` outside its prefix, and an `Ingress` for `ehos.localhost`;
  - a pod with an image by tag, or from another registry, is refused in a managed namespace;
  - the governance plane's account is refused a pod, a secret, a network policy and a status, as
    today.
- The Stage 5 closing test: with the governance plane at zero replicas, the application answers at
  its address; a pod killed comes back; a `kubectl` change to its `Deployment` is undone; the pod
  runs the recorded digest (P-7, FM-11).
- A pod in another namespace cannot reach the application's pod, and the application's pod reaches
  only what its policies allow.

## Pros and cons of the options

### The governance plane as a proxy

- Good, because EHOS would see every call and could refuse centrally.
- Bad, because stopping the governance plane would stop every application, which breaks P-7, the
  property Stage 5 closes on.
- Bad, because the most exposed component would carry every application's traffic.

### Routes the operator writes

- Good, because traffic never passes through EHOS, and the controller is one the cluster already runs.
- Bad, because a route is only reachability. Authorization is the application's, through
  `eh_os_contract_auth`.

### One `ClusterRole` confined by a `ValidatingAdmissionPolicy`

- Good, because it is one role and one policy.
- Bad, because the policy never sees a read, so the operator could read every Secret in the cluster:
  the CA's key, EHOS's database credentials and every application's passwords.

### Cluster-wide reads of what is not secret, rights per namespace, admission on every write

- Good, because reads of Secrets and every write are bounded by the API server.
- Bad, because it is more objects: two roles, a binding per namespace, several policies. Each is
  tested.

### Unconfined cluster-wide permissions

- Good, because it is simple.
- Bad, because a faulty operator could read and change anything in the cluster.

## More information

- Kubernetes: `ValidatingAdmissionPolicy` is GA since 1.30, and applies to create, update, delete
  and connect, never to reads. Pod Security Admission is GA since 1.25. The local cluster runs
  1.36.4.
- A policy with a `namespaceSelector` skips the namespaces it does not select. The "only in managed
  namespaces" rule therefore matches every namespace and tests `namespaceObject`'s labels in its
  expression.
- Revisit when a second installation needs exposure outside itself (Stage 5 is the local cluster
  only), or when a grant to call another application needs its own network rule (the second
  application).
