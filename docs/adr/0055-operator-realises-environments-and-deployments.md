---
status: proposed
date: 2026-09-29
decision-makers: []
consulted: [ehos-knowledge architecture/api-gateway.md]
---

# D-55 · The operator realises an environment as a namespace EHOS labels as its own and a deployment as a workload pinned to its digest behind a route EHOS assigns, holding cluster-wide permissions that an admission policy confines to those namespaces

Extends [D-26](0026-one-image-two-roles.md) and [D-28](0028-cluster-api.md). Answers
[G-19](../ADR.md#g-19) for exposure inside one installation.

## Context and problem statement

Since Stage 3 the operator only observes `EhosEnvironment` objects, and the governance plane's pods
carry no service account token at all, because nothing writes yet
([ARCHITECTURE.md §5.8](../ARCHITECTURE.md#58-where-it-physically-runs)). Stage 5 makes both real.
The governance plane writes the spec of environments, applications and deployments. The operator
turns them into a namespace with a quota and default-deny network rules, and a workload pinned to
the image digest with readiness checks and a stable address. It reports status back, undoes a
manual change, and keeps it all running while the governance plane is stopped
([ROADMAP](../ROADMAP.md#stage-5--the-first-deployment), [P-7](../TESTING.md#a1-the-nine-properties),
[FM-11](../TESTING.md#outages)).

Three questions have more than one reasonable answer: what the operator may touch, how traffic
reaches an application, and how status comes back. The user raised the second on 29 September
2026: is EHOS a proxy to the applications, or does it only set up the cluster's routing?

## Decision drivers

1. P-7: EHOS configures the path between applications and is not on it. Applications keep serving
   while the governance plane is down.
2. The part facing the world never touches infrastructure. The governance plane writes EHOS objects
   and nothing else ([D-26](0026-one-image-two-roles.md)).
3. The operator's power is bounded by mechanism, not by its code behaving well.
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

1. **A `ClusterRole` for the kinds it writes, confined by a `ValidatingAdmissionPolicy`** to
   namespaces labelled as EHOS's.
2. **A `ClusterRole` that only creates namespaces and `RoleBinding`s**, with `bind` on one role the
   operator then holds inside each namespace.
3. **Unconfined cluster-wide permissions.**

## Decision outcome

Chosen: **routes the operator writes**, because a proxy on the governance plane would put EHOS on
the path, which P-7 forbids. Chosen: **a `ClusterRole` confined by a `ValidatingAdmissionPolicy`**,
because it is least privilege enforced by the API server, and needs no escalation through `bind`.

**An environment** `production` becomes:

- the namespace `ehos-env-production`, labelled `app.kubernetes.io/managed-by: ehos-operator` and
  `ehos.empowered.house/environment: production`, with Pod Security Admission `restricted` enforced.
  So nothing privileged and nothing mounted from the host runs there
  ([§5.8](../ARCHITECTURE.md#58-where-it-physically-runs), admission). An environment's name
  therefore has at most 54 characters;
- a `ResourceQuota` and a `LimitRange`, from the chart's defaults in Stage 5;
- `NetworkPolicy` objects that deny all ingress and egress, then allow traffic within the namespace,
  DNS, ingress from the ingress controller to the ports a deployment exposes, and egress to the
  application data instance ([D-54](0054-application-data-schema-and-two-roles.md)) and to EHOS's
  address for keys. k3s enforces them with its bundled controller.

The operator reports `Ready` on the `EhosEnvironment` once all of these are applied. That is
ARCHITECTURE's `provisioned`.

**An application** is an `EhosApplication`. Its spec is written when the governance plane first
deploys it, and it carries nothing the operator acts on in Stage 5.

**A deployment** of `ledger` in `production` becomes, in `ehos-env-production`:

- a `Deployment` named `ledger` with one replica, whose image is the spec's `repository@sha256:…`,
  never a tag. Its readiness and liveness probes come from the manifest's `health`, on the health
  port, and its rollout is `maxUnavailable: 0`, so a new copy that never becomes ready leaves the old
  one serving ([D-53](0053-stage-5-deploys-to-production-without-a-trial.md)). An init container
  runs the manifest's `migrate` command as the schema owner. The workload is given what
  [D-56](0056-what-a-workload-is-given-at-start.md) lists;
- a `Service` per served port: the stable in-cluster address;
- for each port the manifest marks `public`, where the environment allows exposure, an `Ingress` at
  `<application>.<environment>.<installation domain>`. Locally that is
  `ledger.production.ehos.localhost`, with a certificate from the installation's issuer. The health
  port is never on a Service the Ingress carries.

`EhosDeployment`'s spec gains the fields the operator needs: the served ports and which are exposed,
health, the migrate command and the data binding. The governance plane copies them from the
manifest it validated. The operator never reads a manifest.

**Status comes back through the object.** The operator writes `status.image` (the digest the running
pod reports in `imageID`) and the conditions `Available` and `Progressing`, in the convention D-28
fixed. The governance plane watches its `EhosDeployment` objects and moves the deployment to
`active` when `Available` is `True` and `status.image` equals the recorded digest, and to `failed`
when `Progressing` is `False`. Status is observation, not a decision, so it goes into the deployment
row and not into the audit record.

**A manual change is undone.** The operator watches what it made, by the managed-by label, and
reconciles its owner on any change. A `kubectl` edit of a managed `Deployment`, `Service`,
`Ingress` or `NetworkPolicy` is reverted within the reconciliation's bound, which the closing test
measures. Kubernetes itself replaces a pod that is killed.

**Permissions.**

- The governance plane's pods get a projected service account token again. Its `Role` in
  `ehos-system` may create, update, patch, delete, get, list and watch the three EHOS kinds, and
  nothing else. It still may not write their status.
- The operator's `ClusterRole` may create and manage namespaces, `ResourceQuota`, `LimitRange`,
  `NetworkPolicy`, `Deployment`, `Service`, `Ingress`, `Secret`, `ConfigMap`, `ServiceAccount` and
  `Job`, and the CloudNativePG `Cluster` and `Database` of D-54. A `ValidatingAdmissionPolicy`,
  bound to the operator's service account, refuses any write outside a namespace labelled
  managed-by `ehos-operator`, and outside `ehos-data`, where it may change only CloudNativePG's
  objects and their Secrets. Creating a namespace is allowed only with the label.
- The chart installs both, and CI's cluster tests prove the refusals, as they do for the governance
  plane since Stage 3.

### Consequences

- Good, because the path to an application is Traefik and the workload, so stopping the governance
  plane stops nothing that serves (P-7, FM-11).
- Good, because a compromised governance plane can still only write desired state, which is
  recorded, and a faulty operator cannot write outside EHOS's namespaces. The API server refuses it,
  whatever the operator's code does.
- Good, because a route is generated from what EHOS decided and nothing is configured by hand. That
  is the mechanism G-19 asked for, inside one installation.
- Bad, because the ingress controller now carries every application's traffic. It is the
  installation's single entry point, as it already is for the console.
- Bad, because `ValidatingAdmissionPolicy` is one more object whose absence would widen the
  operator's power. The chart installs it with the `ClusterRole` it confines, and a cluster test
  fails without it.
- Bad, because an application's address depends on its environment's name. Renaming an environment
  would change addresses, so environments are not renamed.
- Neutral: the certificate for `*.ehos.localhost` names needs the local CA to be usable outside
  `ehos-system`, which [D-45](0045-local-cluster-serves-ehos-over-tls.md) deliberately prevents.
  Stage 5's plan settles how, as a clarification of D-45.

### Confirmation

- Cluster tests: the operator's service account is refused a write in a namespace without the label
  and in `default`; the governance plane's is refused a pod, a secret, a network policy and a
  status, as today.
- The Stage 5 closing test: with the governance plane at zero replicas, the application answers at
  its address; a pod killed comes back; a `kubectl` change to its `Deployment` is undone; the pod
  runs the recorded digest (P-7, FM-11).
- A pod in another namespace cannot reach the application's pod, and the application's pod cannot
  reach anything but what its policies allow.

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

### A `ClusterRole` confined by a `ValidatingAdmissionPolicy`

- Good, because the confinement is enforced by the API server and needs no `bind` or `escalate`.
- Bad, because it depends on a label, so a label the operator could remove would widen it. The
  policy refuses removing it.

### Namespaces and `RoleBinding`s with `bind`

- Good, because the permissions inside each namespace are an ordinary `Role`.
- Bad, because watching what it made across namespaces still needs cluster-wide `list` and `watch`,
  and `bind` is a delegation the API server cannot confine by label.

### Unconfined cluster-wide permissions

- Good, because it is simple.
- Bad, because a faulty operator could change any namespace in the cluster.

## More information

- Kubernetes: `ValidatingAdmissionPolicy` is GA since 1.30 and Pod Security Admission since 1.25.
  The local cluster runs 1.36.4.
- Revisit when a second installation needs exposure outside itself (Stage 5 is the local cluster
  only), or when a grant to call another application needs its own network rule (the second
  application).
