# A workload's compute and an environment's quota

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Workload compute and environment quota milestone](https://github.com/EmpoweredHouse/eh-os/milestone/20).
The plan runs beside the stages, as the user decided on 25 October 2026. It builds
[D-143](../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md),
accepted that day in [#995](https://github.com/EmpoweredHouse/eh-os/pull/995), and closes
[#983](https://github.com/EmpoweredHouse/eh-os/issues/983).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-143 in [#995](https://github.com/EmpoweredHouse/eh-os/pull/995) |
| 1 · `ehos.yaml/v7` asks for compute, and the pod carries it | ☑ | [#1004](https://github.com/EmpoweredHouse/eh-os/issues/1004); [#1005](https://github.com/EmpoweredHouse/eh-os/pull/1005) |
| 2 · A deployment that does not fit is refused | ☑ | [#1006](https://github.com/EmpoweredHouse/eh-os/issues/1006); [#1007](https://github.com/EmpoweredHouse/eh-os/pull/1007) |
| 3 · An environment's own quota | ☑ | [#1013](https://github.com/EmpoweredHouse/eh-os/issues/1013); [#1022](https://github.com/EmpoweredHouse/eh-os/pull/1022) |
| 4 · `ehosctl`, the client and the template | ☑ | [EmpoweredHouse/eh-os-contract#453](https://github.com/EmpoweredHouse/eh-os-contract/issues/453), [EmpoweredHouse/ehos-tools#481](https://github.com/EmpoweredHouse/ehos-tools/issues/481), [EmpoweredHouse/ehos-tools#486](https://github.com/EmpoweredHouse/ehos-tools/issues/486); [EmpoweredHouse/eh-os-contract#473](https://github.com/EmpoweredHouse/eh-os-contract/pull/473), [EmpoweredHouse/ehos-tools#502](https://github.com/EmpoweredHouse/ehos-tools/pull/502), [EmpoweredHouse/ehos-tools#503](https://github.com/EmpoweredHouse/ehos-tools/pull/503), [EmpoweredHouse/ehos-tools#519](https://github.com/EmpoweredHouse/ehos-tools/pull/519), [#1050](https://github.com/EmpoweredHouse/eh-os/pull/1050) |
| 5 · EHOS's own pods first | ☑ | [#1039](https://github.com/EmpoweredHouse/eh-os/issues/1039); [#1044](https://github.com/EmpoweredHouse/eh-os/pull/1044) |
| 6 · On a server: a workload that needs 1 GiB | ☑ | [#1055](https://github.com/EmpoweredHouse/eh-os/issues/1055); [#1063](https://github.com/EmpoweredHouse/eh-os/pull/1063), [#1525](https://github.com/EmpoweredHouse/eh-os/pull/1525) |

**Current:** the plan is done, on 12 November 2026. Steps 1 to 6 are done.

- A workload asks for CPU and memory in `ehos.yaml/v7`. A deployment that does not fit its
  environment's quota is refused, `no_room`, and a promotion request `would_be_refused`, each
  naming the shortfall ([#1006](https://github.com/EmpoweredHouse/eh-os/issues/1006)).
- An environment that is not ephemeral is given its own quota through the console and the API,
  within `environments.ceiling`, and the operator clamps a spec above a ceiling instead of
  refusing it ([#1013](https://github.com/EmpoweredHouse/eh-os/issues/1013), cleanups
  [#1021](https://github.com/EmpoweredHouse/eh-os/issues/1021)).
- When the server runs short of memory, EHOS's own pods come first, then production's, then an
  ephemeral environment's ([#1039](https://github.com/EmpoweredHouse/eh-os/issues/1039)). The
  controllers the installation brings beside EHOS run as `system-cluster-critical`, above EHOS's
  own, with requests of their own
  ([EmpoweredHouse/ehos-tools#500](https://github.com/EmpoweredHouse/ehos-tools/issues/500),
  [EmpoweredHouse/ehos-tools#576](https://github.com/EmpoweredHouse/ehos-tools/issues/576)).
- `ehosctl` shows what a deployment's containers ask for and whether its environment has room
  ([EmpoweredHouse/ehos-tools#503](https://github.com/EmpoweredHouse/ehos-tools/pull/503)), and
  shows, sets and clears an environment's own quota
  ([EmpoweredHouse/ehos-tools#502](https://github.com/EmpoweredHouse/ehos-tools/pull/502),
  [#1050](https://github.com/EmpoweredHouse/eh-os/pull/1050)). A generated project writes
  `ehos.yaml/v7` and pins eh-os-contract v0.12.0, which reads it
  ([EmpoweredHouse/eh-os-contract#473](https://github.com/EmpoweredHouse/eh-os-contract/pull/473),
  [EmpoweredHouse/ehos-tools#519](https://github.com/EmpoweredHouse/ehos-tools/pull/519)); an
  existing one in v3 to v6 is moved to v7 at every run, as the user decided on 28 October 2026.

**Released:** EHOS 0.22.0 carries steps 1 to 5, and ehosctl 0.28.0 carries `env quota` and
`compute` and `room` in `deploy --preview`, both on 28 October 2026. On 29 October 2026
`ehos_app` 0.22.0 carries
[EmpoweredHouse/ehos-tools#519](https://github.com/EmpoweredHouse/ehos-tools/pull/519), and
ehosctl 0.29.0 pins it, so `ehosctl init` writes `ehos.yaml/v7`; `ehos_platform` 0.12.0 carries
[EmpoweredHouse/ehos-tools#500](https://github.com/EmpoweredHouse/ehos-tools/issues/500) and
0.12.1 [#576](https://github.com/EmpoweredHouse/ehos-tools/issues/576), and eh-os pins
`ehos_platform` 0.12.1 and ehosctl 0.29.0. ehos-tools' `docs/golden-path.md` shows
`ehos.yaml/v7` and `ehos.manifest/v8` in its `verify` example since
[EmpoweredHouse/ehos-tools#663](https://github.com/EmpoweredHouse/ehos-tools/pull/663).

**Step 6:** the cluster test is [#1063](https://github.com/EmpoweredHouse/eh-os/pull/1063), green
in CI's Cluster job. The same was seen by hand on a trial server with EHOS 0.28.0 and ehosctl 0.38.1
on 12 November 2026, a node short of memory included
([#1055](https://github.com/EmpoweredHouse/eh-os/issues/1055)). `docs/architecture/maturity.yml`
names [#1044](https://github.com/EmpoweredHouse/eh-os/pull/1044) and #1063 under D-143's concepts,
and D-143 is amended on what `ehos.yaml/v7` checks. The plan's two open questions were decided
with the user on #1055.

**Left, outside this plan:**

- [#1058](https://github.com/EmpoweredHouse/eh-os/issues/1058): an environment removed while the
  operator is still making it leaves its namespace.
- [#1524](https://github.com/EmpoweredHouse/eh-os/issues/1524): a deployment refused for lack of
  room says how to make room.
- [EmpoweredHouse/ehos-tools#246](https://github.com/EmpoweredHouse/ehos-tools/issues/246):
  `ehosctl` cannot request or approve a promotion yet, so step 6 did it in the console.

`ehos.yaml/v7` went out in EHOS 0.21.0 on 26 October 2026, before step 5, where #1004's review had
asked for it to wait.

## Context

Today every container in an environment takes the `LimitRange`'s defaults, and production's quota
is the chart's `environments.quota`, the same for every production environment and changed only by
`helm upgrade` (#983). D-143 decides three changes:

- what a workload asks for, said in `ehos.yaml`;
- a check at deploy against the environment's quota;
- an environment's own quota, set through EHOS within a chart ceiling.

What is there to build on:

- How `ehos.yaml` grows (D-51): a frozen schema per version, a parser and a conversion from the one
  before. `needs.mail` (D-140, `Ehos.Applications.EhosYaml.V6`) was the latest key added end to end.
- The ephemeral quota of D-98:
  - `Ehos.Cluster.Quota`, which checks a quota and limits against a ceiling;
  - `Ehos.Environments.Ephemeral`, the chart's ephemeral settings as the governance plane reads
    them;
  - the `quota` and `limits` columns of `environments`, which only ephemeral rows fill today;
  - `Ehos.Operator.Environment.resources/2`, which refuses a quota in a production spec;
  - the template's form in the console, the API and `ehosctl`.
- `Ehos.Operator.Workload`, which writes the serving container, the migration and the seed with no
  `resources`, and rolls out with `maxUnavailable: 0, maxSurge: 1`.
- D-90's listing of the quotas and what is used, which the installation page shows.

## Steps

### 1 · `ehos.yaml/v7` asks for compute, and the pod carries it

eh-os, and eh-os-contract for the schema `eh_os_contract_auth` carries (D-111). Depends on nothing.

- `priv/schemas/ehos.yaml/v7.json` with `needs.compute`: `cpu`, a quantity of CPU, and `memory`, a
  quantity of bytes, each optional, each at most 20 characters, nothing else.
- `EhosYaml.V7` with `from_v6`, and the next `ehos.manifest` version.
- The cluster spec and the `EhosDeployment` CRD carry `compute`. The operator writes it into the
  serving container, the migration and the seed:
  - `cpu` as a request, with no CPU limit;
  - `memory` as both the request and the limit.

  Without it, the operator writes no `resources`, as today. The operator parses the values
  (`Ehos.Cluster.Quantity`) and refuses a spec whose values are not quantities.
- The deployment's review shows what is asked. `docs/ehos-yaml.md` regenerated, and a line in
  `CHANGELOG.md`.
- Done when:
  - a `v7` document is read, and a `v6` one converts to no compute;
  - a value that is not a quantity is refused with its reason;
  - the pod spec carries the values with `compute` and no `resources` without it.

### 2 · A deployment that does not fit is refused

eh-os. Depends on step 1 for the values it counts. It can count the defaults without step 1, but
only step 1 gives it something to refuse.

- The governance plane is given `environments.quota` and `environments.limits`, as
  `EHOS_ENVIRONMENT_QUOTA`, as it is given the ephemeral ones (`Ehos.Environments.Ephemeral`).
- The arithmetic is a pure module in `Ehos.Cluster`, which the operator uses for the grants Job's
  resources too, so the two read one definition of what a pod takes.
- Each deployment's row keeps its own `needs.compute` when it is recorded. The defaults are resolved
  against the environment's limits when the check runs, so it sums rows and decodes no manifest.
- A pure function computes what an environment holds, as D-143's "The check at deploy" says:
  - one copy of each application's workload in force, the new version in place of the old;
  - one extra copy, the larger of the largest of them and the copy being replaced;
  - or the grants Job (50m, 128 MiB, a 256 MiB limit), when it is larger;
  - every key the quota bounds, `ephemeral-storage` included;
  - a missing key counted at the `LimitRange`'s default.

  It is held to the environment's quota (its own, its template's, or the chart's) and to the
  `LimitRange`'s `max`.
- The check and the write run in one transaction under the advisory lock on the environment's id
  that deployments already take (`held/2` in `Ehos.Deployments`). `environment_quota.set` takes it too.
- A deployment and a promotion (D-105) that do not fit are refused before any `EhosDeployment` is
  written, and recorded (FM-21). The reason names the resource, what is needed, what is left and
  whose quota it is. The review shows whether it fits, the promotion's review too: today it
  shows nothing of `needs.compute`. A rotation (`deployment.rotate`) is never refused for room.
- `docs/architecture/operation/deployment-lifecycle.md` updated with the `ehos-dev:architecture`
  skill. A line in `CHANGELOG.md`.
- Done when the cases in D-143's Confirmation, "The check at deploy", pass. A deployment that fits
  must still be written.

### 3 · An environment's own quota

eh-os, and ehos-tools for `ehosctl`. Depends on nothing. Step 2's narrowing check uses its
function once both are in.

- A new chart value `environments.ceiling`, empty by default, meaning `environments.quota`. The
  chart's schema and the governance plane's settings read it as `environments.ephemeral.ceiling` is
  read.
- `Ehos.Environments` sets, changes and clears an environment's `quota` and `limits` with
  `ehos.environment.manage`:
  - for an environment that is not ephemeral, merged over the chart's and held to
    `environments.ceiling` with `Ehos.Cluster.Quota`;
  - recorded with what it was and what it became;
  - written into the `EhosEnvironment` spec.
- A narrowing below what the deployed workloads need is taken. The decision names the workloads
  that no longer fit their next rollout, and the console, the API and `ehosctl` show them. Naming
  them uses step 2's function, so it comes with step 2, or right after it if step 3 lands first.
- An environment's limits, the chart's and a template's, name no `cpu` under `default` or `max`:
  D-143 sets no CPU limit, and one the `LimitRange` gives makes a pod asking for more CPU invalid
  (#1004's review). `Ehos.Cluster.Quota` and the chart's check refuse it.
- The operator accepts a quota in a production spec. With a ceiling lowered under a spec,
  production's or the ephemeral one, it applies the ceiling's values and reports the quota clamped,
  rather than `QuotaRefused` (D-143 amends D-98). The `environments.ephemeral.ceiling` comment in
  `values.yaml` changes with it.
  `Ehos.Environments.Quotas.of/1` counts the clamped quota with it, so the governance plane and
  the operator keep reading one quota (#1006's review).
- The console's environment page gets a quota form, as a template's. EHOS's API gets
  `PATCH /api/v1/environments/:name` with `quota` and `limits`, its row in `docs/ehosctl.md` and
  `docs/environments-api.md`, and an issue in ehos-tools for `ehosctl`.
- `docs/architecture/operation/environments.md` updated. A line in `CHANGELOG.md`.
- Done when:
  - it is set, changed and cleared through the console and the API, each recorded as
    `environment_quota.set`;
  - it is refused without `ehos.environment.manage`, above the ceiling, and for an ephemeral
    environment;
  - the operator applies a spec within the ceiling, and clamps one above it, its limits held to the
    clamped quota.
- `docs/architecture/cross-cutting/governance-plane-trust.md` says the governance plane can set any
  environment's quota within the ceiling, down to nothing (D-143).

### 4 · `ehosctl`, the client and the template

ehos-tools and eh-os-contract. Depends on steps 1 and 3.

- `ehosctl` shows a deployment's `compute`, and a generated project writes `ehos.yaml/v7`
  ([EmpoweredHouse/ehos-tools#481](https://github.com/EmpoweredHouse/ehos-tools/issues/481)), once
  `eh_os_contract_auth` carries the schema
  ([EmpoweredHouse/eh-os-contract#453](https://github.com/EmpoweredHouse/eh-os-contract/issues/453)).
- `ehosctl env quota show | set | clear`, from step 3's issue.
- `ehosctl verify` and the generated project's `ehos.yaml` move to `v7`. The template names no
  compute, and its comment says how to add it.
- `eh_os_contract_auth` carries the v7 schema and the manifest version step 1 made.
- Done when a generated project passes CI with a `v7` file, and `ehosctl env quota set` is recorded
  as the console's change is (P-4).

### 5 · EHOS's own pods first

eh-os, the chart and the operator. Depends on nothing.

- Three `PriorityClass`es the chart installs:
  - `ehos-platform`, EHOS's own pods, its databases and OpenBao, above every workload;
  - `ehos-production`, production workloads, at 0 beside every pod that names no class, so a
    production pod never evicts the controllers the installation brings (cert-manager,
    CloudNativePG's operator);
  - `ehos-ephemeral`, ephemeral workloads, below them, and preempting nothing.
- Every pod of the chart names `ehos-platform`: the governance plane, the operator, OpenBao, the
  governance plane's egress proxy, the log collector and store, and the database `Cluster`s. A
  chart test holds every pod template of the chart to it.
- The operator names a workload's class by its `EhosEnvironment`'s type, which it already reads
  for the seed: the serving Deployment, the migration and the seed, the grants and reclaim Jobs,
  and the application's egress proxy. An admission policy refuses a pod in an environment's
  namespace or in `ehos-egress` that names a class but a workload's.
- The ingress controller, which ehos-tools' installer runs, already names Kubernetes'
  `system-cluster-critical`, above all three.
- Done when:
  - the chart test passes, and the operator's pods carry their class by the environment's type;
  - on the cluster, EHOS's pods run as `ehos-platform` and a production and an ephemeral
    workload's pods as their classes, and a pod naming `ehos-platform` in an environment is
    refused.

  What a node short of memory does with them is Kubernetes' scheduling, seen by hand in step 6.

### 6 · On a server: a workload that needs 1 GiB

eh-os, on the local cluster and in CI's Cluster job, then on a trial installation.

- A cluster test:
  - a workload asks for 1 GiB of memory;
  - its deployment to production is refused under the chart's quota, with the reason;
  - production's quota is raised through EHOS within the ceiling;
  - the deployment is written again, and the pod carries the request and the limit.
- The same by hand on a trial installation through `ehosctl`, with what was seen on #983.
- Done when the test passes in the Cluster job and on the server. D-143's concepts in
  `docs/architecture/maturity.yml` then name the pull requests.

## Not in this plan

- Replicas, a memory limit above the request, and a size for the migration of its own: each a key
  added later (D-143, "Revisit").
- A bound on the sum of all environments' quotas: [#624](https://github.com/EmpoweredHouse/eh-os/issues/624).
- `ephemeral-storage` in `needs.compute`: the `LimitRange`'s defaults stay (#586).
