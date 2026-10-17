---
status: accepted
date: 2026-10-10
decision-makers: [Emil]
consulted: []
---

# D-90 · The governance plane lists the cluster's nodes, the quotas and the metrics API to show what the installation uses, and still writes nothing but EHOS objects

*Amended by [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md) (proposed, 17 October 2026):* a compromised console no longer "can at worst write a wrong desired state, which is recorded": what it writes reaches every application, and nothing a compromised governance plane cannot bypass records a write to EHOS's objects.

## Context and problem statement

[D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
gives the people who run the platform `ehosctl installation`, and the console the same page. It shows
where the installation runs and what it uses:

- each node, with its capacity and its current CPU and memory;
- each environment's and each application's CPU and memory, against the quota of the
  environment's namespace.

The numbers come from the cluster. Its metrics API (`metrics.k8s.io`, served by metrics-server,
which k3s runs) gives current use. The Node objects give capacity, and the `ResourceQuota` the
operator writes in each environment's namespace ([D-55](0055-operator-realises-environments-and-deployments.md))
gives the quota and what is requested against it.

Until now the governance plane has read nothing from the cluster but EHOS objects.
[D-26](0026-one-image-two-roles.md) gives it a service account that "may write only EHOS objects".
[D-55](0055-operator-realises-environments-and-deployments.md) narrows its `Role` to the three EHOS
kinds in `ehos-system`. [ARCHITECTURE.md](../architecture/cross-cutting/governance-plane-trust.md) states it as a property: "The
governance plane touches no infrastructure". The governance plane is the part facing the world. It
serves the console, the API and agents, so whatever its token may do, a compromise of it may do
too. Showing usage means someone reads the cluster. This record decides who, and what the governance
plane's token may then do.

## Decision drivers

1. **The part facing the world still cannot change the cluster.** Its only writes stay EHOS objects
   in `ehos-system`. A compromised console can at worst write a wrong desired state, which is
   recorded.
2. **It reads nothing secret and nothing of an application's.** No Secret, no ConfigMap, no pod's
   spec or environment, no logs, no exec. Capacity and use are numbers about the platform, and
   [D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)
   already shows the platform to the same people.
3. **Current numbers.** A person deciding whether a node is full, or why an application is slow,
   needs what the cluster says now, not what a loop wrote a while ago.
4. **One function for the console and the API**, so `ehosctl installation` and the page show the
   same numbers (P-4).
5. **The standard way.** The metrics API is what `kubectl top` and the Horizontal Pod Autoscaler
   read. Nothing is installed for this.

## Considered options

1. **The governance plane lists nodes, quotas and the metrics API, cluster-wide, read-only.**
2. **The operator collects, and the governance plane reads EHOS objects only.** The operator, which
   opens no port, reads the same sources every pass and writes the numbers into the status of the
   EHOS objects, or of a new `EhosInstallation` object. The governance plane reads those, as it
   reads everything else.
3. **As option 1, but pod metrics and quotas only in the environments' namespaces.** A `RoleBinding`
   per namespace `ehos-env-*`, which the operator makes with the namespace, as it binds its own
   role there. Nodes stay cluster-wide, since they belong to no namespace.
4. **A metrics stack**: Prometheus with kube-state-metrics, queried by the governance plane.

## Decision outcome

Chosen option: **"The governance plane lists nodes, quotas and the metrics API, cluster-wide,
read-only"** (the user's choice, 10 October 2026). It gives current numbers (driver 3) from one
function (driver 4) with the API every Kubernetes tool reads (driver 5). It keeps the governance
plane's writes exactly as they are (driver 1), and every list it gains is of numbers about the
platform, not of what an application holds (driver 2).

- **A `ClusterRole` `ehos-governance-usage`, bound to the service account `ehos-governance` by a
  `ClusterRoleBinding`**, holds three rules and nothing more. Each allows only the verb `list`:
  - `nodes` in the core group, for capacity and allocatable CPU and memory;
  - `resourcequotas` in the core group, for each environment's quota and what is requested against
    it;
  - `nodes` and `pods` in `metrics.k8s.io`, for current CPU and memory.

  No `get` and no `watch`: one list of each answers a reading. No `nodes/proxy`, `nodes/stats` or
  any other subresource. The token is still mounted only in the server's container
  ([D-55](0055-operator-realises-environments-and-deployments.md)).
- **The governance plane's `Role` in `ehos-system` is unchanged.** It writes the three EHOS kinds
  and nothing else, never their status.
- **The code reads less than the rule allows.** Pod metrics and quotas are listed with the label
  the operator puts on what it makes (`app.kubernetes.io/managed-by=ehos-operator`). RBAC cannot
  express a label selector, so the rule is cluster-wide and the selector is the code's.
- **Where the metrics API is absent**, as on a managed cluster without metrics-server, the reading
  says the usage is unavailable and shows the rest: the description, each node's capacity, each
  environment's quota and what is requested against it.
- **The property in ARCHITECTURE.md becomes**: the governance plane writes only EHOS objects, and
  reads from the cluster only EHOS objects, the nodes' capacity, the quotas and the metrics API. The
  same change updates its rows in §5.8 and §8.
- **Who sees it** is D-82's rule: one of the platform capabilities at any scope. A refused reading
  is recorded as `installation.read`.

### Consequences

- Good, because the console and `ehosctl` show what the cluster says at that moment, from one
  function, with three rules and no new component.
- Good, because the governance plane still cannot create, change or delete anything outside EHOS
  objects, so the promise that a compromised console can at worst write a recorded desired state
  holds.
- Bad, because a compromised console can now map the cluster:
  - each node's name, internal address, kubelet version and labels;
  - the name and labels of every pod in every namespace, `kube-system` and `ehos-system` included,
    with its CPU and memory;
  - every namespace's quota.

  This helps an attacker plan a next step, though it gives them none. Mitigation: no Secret, spec,
  environment, log or exec is readable, and the token stays only in the server's container.
  Narrowing pod metrics and quotas to the environments' namespaces is option 3, kept for when a
  cluster runs more than EHOS.
- Bad, because the governance plane gains its first cluster-scoped grant. Installing the chart
  already needs the right to create `ClusterRole`s, for the operator's, so what an installation
  needs does not change.
- Bad, because usage depends on metrics-server. A cluster without it shows capacity and quotas only.
  Mitigation: the reading says why, so nobody takes an empty number for an idle node.
- Neutral: the numbers are metrics-server's, a window of roughly 15 seconds per reading. Usage over
  time is not this record's; a metrics stack (option 4) is its own decision when someone needs
  history.

### Confirmation

- The chart's tests assert the `ClusterRole`'s three rules, each with the verb `list` only, and that
  the governance plane's `Role` still has its one rule (`deploy/charts/ehos/tests/governance_test.yaml`).
- `test/cluster/governance_access_test.exs`, as the governance plane's service account:
  - may list nodes, quotas and both kinds of metrics;
  - may not get a pod or a secret, list ConfigMaps or secrets, read `nodes/proxy`, or create a pod,
    a secret, a network policy or a namespace, as before;
  - may not write a quota.
- A controller test and a LiveView test show the same reading through `/api/installation` and the
  console's page, and a person without a platform capability refused at both and recorded as
  `installation.read` (D-82, FM-16).
- A test with the metrics API answering 404 shows capacity and quotas and says the usage is
  unavailable.

## Pros and cons of the options

### The governance plane lists nodes, quotas and the metrics API, cluster-wide

- Good, because the numbers are current and come from one function.
- Good, because it is three read-only rules and a few hundred lines, with nothing new to run.
- Bad, because the most exposed component can see the cluster's shape.

### The operator collects, and the governance plane reads EHOS objects only

- Good, because the governance plane's access does not change at all, and the property in
  ARCHITECTURE.md stays word for word.
- Bad, because the numbers are as old as the operator's last pass, up to 30 seconds on top of
  metrics-server's own window.
- Bad, because it needs a new CRD or a new part of a status, written every pass whether anyone looks
  or not, and the operator gains the same reads besides.
- Bad, because it is several times the code: a schema, the operator's writer, its tests, and an
  upgrade path for the CRD ([D-28](0028-cluster-api.md)).

### As option 1, but only in the environments' namespaces

- Good, because pods in `kube-system`, `ehos-system` and `ehos-data` stay invisible to the
  governance plane.
- Bad, because the operator must gain `bind` on one more role and make one more binding in every
  namespace, and an environment made before the change has to be reconciled to get it.
- Bad, because on a cluster that runs only EHOS, which every installation is today, it hides little:
  the other namespaces hold EHOS itself, its database and k3s's own pods.

### A metrics stack

- Good, because it gives history and alerting, which the metrics API does not.
- Bad, because every installation runs and stores another system, on servers sized for applications,
  for a number the metrics API already gives.
- Bad, because the governance plane would still need to reach it, so the question of what it may read
  stays.

## More information

Decided under [#349](https://github.com/EmpoweredHouse/eh-os/issues/349) (Stage 7, step 11). Amends [D-26](0026-one-image-two-roles.md) and
[D-55](0055-operator-realises-environments-and-deployments.md) for the governance plane's reads; its
writes are as they decided.

Revisit:

- when an installation's cluster runs workloads other than EHOS's, which is the condition for
  option 3;
- when someone needs usage over time, which is the condition for option 4.
