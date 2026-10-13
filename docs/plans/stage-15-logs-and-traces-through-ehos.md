# Stage 15 · Logs and traces through EHOS

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 15 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/8); a step's issue is opened when the step
starts, in eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md, the milestone | ☑ merged on 12 October 2026 (`b4bf8b54`) | PR #424; [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/8) |
| 1 · The store, chosen by a spike | ☑ merged on 12 October 2026 (`3e46eaad`); VictoriaLogs chosen by the user ([D-94](../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)), measured locally, the server half skipped by the user | [#425](https://github.com/EmpoweredHouse/eh-os/issues/425); PR #427 |
| 2 · The collector and the store in the chart | ☑ merged on 13 October 2026 (`4841d8ab`); follow-ups #430–#433 merged the same day (`b7d63d72`, [D-96](../adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md) accepted by the user) | [#428](https://github.com/EmpoweredHouse/eh-os/issues/428); PR #434, PR #453 |
| 3 · The operator attributes and opens the way | ◐ started on 13 October 2026 | [#454](https://github.com/EmpoweredHouse/eh-os/issues/454) |
| 4 · Reading logs through EHOS | ☐ | |
| 5 · `ehosctl logs` (ehos-tools) | ☐ | |
| 6 · The template logs JSON and sends traces (ehos-tools) | ☐ | |
| 7 · The closing test | ☐ | |
| 8 · Close the stage | ☐ | |

**Current:** step 3 (#454) is on the branch `stage-15/03-operator`, not yet a pull request. Its
first commit gives workloads the collector's address, opens the way between the environments and
the collector, and labels pods with their image (the user chose the image over the deployment's id
on 13 October 2026, so D-65 holds). Its second commit closes the first review's findings: an
admission policy guarding the labels the collector trusts, a 4 MiB cap on OTLP, empty keys dropped
around every flatten. Unit and chart tests pass; the cluster tests of that second commit have not
finished a run yet.

**Next:** run step 3's cluster tests, a mutation for the admission policy, the second review round,
then its pull request; then step 4. Open follow-ups: #450, #451, #452, #458.

## Context

Nobody reads an application's logs through EHOS today. They are each pod's standard output, read
with `kubectl logs` by whoever holds the cluster, and lost when the pod is replaced. A developer who
deploys with `ehosctl deploy` cannot see why their application failed to start.

What exists:

- **EHOS's own logs** are JSON, one object per line in the Elastic Common Schema
  (`LoggerJSON.Formatters.Elastic` in `config/prod.exs`, with `request_id`), written for a collector
  to read without parsing rules.
- **The operator's pods** carry `app.kubernetes.io/managed-by: ehos-operator`,
  `ehos.empowered.house/application` and the environment's label (`Ehos.Operator.Binding.labels/1`),
  and get `EHOS_APPLICATION`, `EHOS_ENVIRONMENT`, `EHOS_ISSUER` and `EHOS_AUDIENCE`
  (`Ehos.Operator.Workload.env/3`). No label names the deployment.
- **An environment's namespace denies everything** and then allows the same namespace, DNS and the
  ingress controller (`Ehos.Operator.Environment.contents/2`, D-55); a binding adds egress to
  `ehos-data` (`Ehos.Operator.Binding.network_policy/1`). Nothing may reach `ehos-system`.
- **The governance plane** writes EHOS objects and lists nodes, quotas and metrics, and reads no log
  ([D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)).
  Its platform capabilities are in `Ehos.Authority`'s catalogue (D-31), each action has its audit
  name in `Ehos.Audit.actions/0`, and D-82 records a refused reading as `installation.read`.
- **`ehosctl`** (ehos-tools) has governed commands, one module each in `packages/ehosctl/lib/ehosctl/`,
  calling `/api/v1` through `Ehosctl.API`; none streams.
- **The template** (`ehos_app.install` in ehos-tools) sets no logger formatter and no OpenTelemetry.
- **The servers** installations run on have 8 GB (AWS `t4g.large`, GCP `e2-standard-2`) or, two to a
  free Oracle tenancy, 6 GB (`docs/INSTALLING.md`), for EHOS, its database and the applications.

## The decision first: D-93

[D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)
decided the shape; this stage builds it.

- The upstream OpenTelemetry Collector as a DaemonSet in `ehos-system`: logs from standard output
  (`filelog`), traces over OTLP, each attributed from the pod and overwriting what the workload
  sent.
- A store in the installation, seven days unless set; an external OTLP destination may be bound as
  well or instead. Step 1 chose VictoriaLogs ([D-94](../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), amending D-93): the
  applications share one tenant, every query is narrowed by the store to one application ×
  environment (`extra_stream_filters`), and EHOS's own logs are a tenant of their own.
- `ehos.telemetry.read` at a platform role's scopes; one function, `Ehos.Telemetry`, behind the
  console, `/api/v1` and `ehosctl logs` (`--deployment`, `--since`, `--grep`, `--follow`,
  `--platform`); refusals and reads recorded as `telemetry.read`.
- Reading live logs through `pods/log` first was turned down as a half-measure.

The roadmap put the stage after Stage 8. Nothing in it needs Stage 8: the external destination's
credential is a Kubernetes Secret the installation names in the chart's values, as an external
database's is ([D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)), not a secret held by
name and scope. The closing test uses an environment as they exist today, not an ephemeral one.

## Work in other repositories

- **`ehos-tools`**: step 5 (`ehosctl logs`) and step 6 (the template), each with an issue there;
  `ehosctl`'s release with `logs`.
- **eh-os-contract**: nothing, unless step 6 finds that the correlation identifier is not reachable
  from a logger's metadata; then an issue there.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md, the milestone

This file; the plan's link and the stage's start in `docs/ROADMAP.md`; the milestone; a dated
clarification in D-93 that the destination's credential is the installation's, not Stage 8's.
`docs/TESTING.md` already has the stage's row. Ends with it merged.

### 1 · The store, chosen by a spike

- VictoriaLogs and Grafana Loki, each in its single-binary mode, on the local cluster and on a 6 GB
  Oracle server, fed by the collector with EHOS's own logs and a generator at a stated rate.
- D-93's gates in order: OTLP ingestion; tenancy enforced by the store's query API (a query naming
  one tenant returns nothing of another's, and a request without a tenant is refused); a query by
  time range and text, and a live tail; resident memory under load, which sets the chart's limit
  (proposed ceiling 512 MiB for the store, 256 MiB for the collector, to be confirmed or revised on
  the issue); retention by time; a licence EHOS can ship unmodified. Then whether it keeps traces.
- The choice, the numbers and the losing candidate's reasons go on the issue. A record only if the
  result changes something D-93 decided.
- Depends on nothing. Ends with a store chosen, its image and version, the memory limits, and the
  query the governance plane will send.

### 2 · The collector and the store in the chart

- The collector, contrib distribution pinned by digest, as a DaemonSet in `ehos-system`, configured
  as #425 measured it, with the component names of 0.162 (`file_log`, `k8s_attributes`,
  `otlp_http`): the node's pod logs (`hostPath`, read-only); the attributes a workload sends about
  itself deleted, then the pod looked up; the body of a JSON line replaced by its message, and
  credential-bearing attributes dropped; bounded queues and a 256 MiB limit; a `ClusterRole` with
  only `get`, `list` and `watch` on pods, namespaces and replica sets; non-root with group `0`, since
  the log files are `root:root 0640`, and read-only.
- VictoriaLogs (D-94): a volume kept on uninstall (`helm.sh/resource-policy: keep`), 512 MiB,
  `-retentionPeriod` from values (seven days) and `-retention.maxDiskUsagePercent` from values (80,
  below the kubelet's eviction threshold, with the margin D-94 explains), Basic Auth from a Secret, and a network rule admitting only the collector and the
  governance plane's server. The applications write to tenant `1` and EHOS to tenant `2`, each through
  a fixed exporter, with `ehos.application` and `ehos.environment` as stream fields.
- Values: `telemetry.enabled`, `telemetry.store.enabled`, `telemetry.retention`,
  `telemetry.destination.endpoint` and `telemetry.destination.secretName`; a required one checked in
  one helper. The store's credential mounted only in the governance plane's server container.
- EHOS's own pods go to tenant `2`; a pod neither EHOS's nor the operator's is dropped.
- Tests: the chart's (the `ClusterRole`, the `hostPath`, the keep policy, the values); a cluster test
  in which a line from EHOS lands in tenant `2`, a line from a pod outside EHOS lands nowhere, a JSON
  line carrying `authorization` is stored without it, and a query without tenant headers returns
  nothing; FM-10 with the collector and the store scaled to zero.
- Depends on step 1. Ends with the Cluster job passing and the store holding EHOS's own logs.

### 3 · The operator attributes and opens the way

- A label naming the deployment on each pod the operator makes, beside the application's and the
  environment's; the collector maps them to `service.name`, `deployment.environment.name`,
  `service.version` and `ehos.deployment.id`, overwriting what a workload sent.
- `OTEL_EXPORTER_OTLP_ENDPOINT` in every workload's environment, pointing at the collector on its
  node, and an egress rule in each environment's namespace to the collector's OTLP port and nothing
  else in `ehos-system`; ingress to the collector from the environments' namespaces only.
- Proof that only the operator can set those labels on a pod in an environment's namespace, since
  every query's filter now trusts them (D-55's admission policy bounds the operator; what bounds anyone else
  is checked and, if needed, added).
- Tests: a cluster test in which a workload sends OTLP naming another application and environment
  and its lines and spans are attributed to its own; a line from an application's pod is attributed
  to its application × environment.
- Depends on step 2. Ends with the ledger application's logs (`Ehos.Dev.Ledger`) attributed to it on the Cluster job.

### 4 · Reading logs through EHOS

- `ehos.telemetry.read` in `Ehos.Authority`'s catalogue, in `ehos.administrator`,
  `ehos.application_administrator` and `ehos.platform_operator`.
- `Ehos.Telemetry`: checks the capability for one application × environment, or at platform scope
  for EHOS's own; queries the store narrowed to that scope by `extra_stream_filters` and the tenant's
  headers, built from the scope checked and never from the request (D-94), with the person's filters
  (deployment, since, text, a limit and a cursor) in the query; the only module that talks to the
  store; records `telemetry.read` for a refusal and for an accepted read, with the scope and the
  time range and no line. Every call to the store has a timeout, and a reply is bounded in lines and
  bytes.
- The console: a Logs tab on an application's environment, and a platform page for EHOS's own; a
  live tail as a LiveView stream.
- `/api/v1`: the same reading, and a live tail whose transport (server-sent events or a long poll) is
  decided on the issue; each route's row in `docs/ehosctl.md`, naming step 5's issue in ehos-tools.
- `ARCHITECTURE.md`'s rows for the governance plane's reads checked against what was built.
- Tests: FM-16, FM-20 and FM-21 for reading, through the console and the API; D-94's confirmation,
  #425's injection queries among them; a store that does not answer gives a refusal that says so, not a crash.
- Depends on step 2 for the store and step 3 for the applications' attribution. Ends with a person bound on
  one application reading its logs in the console and through the API, and refused another's.

### 5 · `ehosctl logs` (ehos-tools)

- `ehosctl logs <app> --env <env>` and `ehosctl logs --platform`, governed, with `--deployment`,
  `--since`, `--grep` and `--follow`; output as lines, or JSON with `--json` as other commands do.
- A refusal printed the way `Ehosctl.Refusal` prints the others; a stopped follow says why.
- Depends on step 4's routes. Ends with `ehosctl` released with `logs`, and its row in
  `docs/ehosctl.md` naming the command.

### 6 · The template logs JSON and sends traces (ehos-tools)

- The template's production logger writes the same JSON as EHOS's, with `request_id`, the trace and
  span ids and the correlation identifier (P-8) as fields.
- `opentelemetry`, `opentelemetry_exporter`, `opentelemetry_phoenix` and `opentelemetry_ecto`,
  exporting to `OTEL_EXPORTER_OTLP_ENDPOINT` when it is set and doing nothing when it is not, so a
  laptop and CI need no collector.
- Coordinated with Stage 6, which owns the template now: this step's change lands in the template
  Stage 6 is shaping, not beside it.
- Depends on step 3 for the endpoint. Ends with an application generated by `ehosctl init` whose
  lines carry its trace id in the store, and a request's spans kept or sent on as D-93 says.

### 7 · The closing test

On the Cluster job and on a server:

1. a person bound `ehos.application_administrator` on one application deploys a version that fails
   at start, and sees why in the console and with `ehosctl logs`;
2. they are refused another application's logs and EHOS's own, each refusal recorded, and their read
   recorded without its lines;
3. a workload that claims another application's name is attributed to its own;
4. with the collector and the store stopped, every application keeps serving and committing (FM-10);
5. on the server, the collector's and the store's memory stay within the chart's limits for a day.

**It ends** when both pass and the stage's row in `docs/TESTING.md` holds.

### 8 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, and the
milestone closed.

## Not in this stage

- Reading traces through EHOS: a later decision (D-93).
- Metrics over time, dashboards and alerting (D-90's and D-93's revisits).
- Retention long enough for audit: telemetry is not evidence (§6.2).
- Secrets held by name and scope, and ephemeral environments: Stage 8.

## Risks

- **Memory on a small server.** The collector and the store come out of what the applications had.
  Step 1 measures before the chart commits to a limit; if neither store fits, D-93's revisit applies:
  a destination only, read where it is.
- **The collector reads every pod's logs on its node.** It is the most privileged reader EHOS ships;
  step 2's tests hold its `ClusterRole` and its read-only `hostPath`.
- **Tenancy rests on labels.** Step 3 proves who can set them before the governance plane trusts a
  filter to stand for an application × environment.
- **A live tail through the API** holds a connection per reader; step 4 bounds how many and for how
  long.
