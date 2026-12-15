---
status: accepted
date: 2026-10-12
decision-makers: [Emil]
consulted: []
---

# D-93 · Every workload's logs and traces go to an OpenTelemetry Collector EHOS runs, and logs are kept in the installation per application and environment and read through EHOS by a capability scoped like a role binding

*Amended by [D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md) (accepted, 13 December 2026):*
the audit record, OpenBao's audit, the API server's audit log, the ingress controller's access
log, the server's journal for sshd, sudo and k3s, and EHOS's own logs are evidence, not telemetry.
When the installation names a receiver for evidence, they go there, and a loss is counted, not
prevented.

*Amended by [D-102](0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md) (accepted, 14 October 2026):* an
application's logs are read with `ehos.telemetry.read` through `ehos.application_administrator` or
a role of its own, `ehos.log_reader`; `ehos.platform_operator` no longer holds it, and reads EHOS's
own logs with `ehos.platform_telemetry.read`, which reads no application's.

*Amended by [D-96](0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md) (accepted, 13 October 2026):* the collector
keeps its read offsets in a writable directory on the node, which an init step running as root
with `CAP_CHOWN` alone hands to it, so it is not wholly read-only as this record says.

*Amended by [D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md) (accepted, 12 October 2026):* the store is VictoriaLogs; the
applications share one tenant, and every query is narrowed to one application × environment by a
filter the store enforces, since neither candidate can take a tenant from a log's attribute.

## Context and problem statement

[REQ-01](../REQUIREMENTS.md#req-01) asks that platform operators "follow work across applications,
understand outcomes and failures, and manage health", and [PE-01](../REQUIREMENTS.md#pe-01) that
they explain the outcome of an action and follow work across a second application. Today nobody can
do that without a kubeconfig: an application's logs are its pods' standard output, read with
`kubectl logs` by whoever holds cluster access, and gone when the pod is replaced. A developer who
deploys through EHOS ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md))
cannot see why their application failed to start. Stage 8 makes this sharper: every candidate runs
in an ephemeral environment of its own, and the person trying it is not the person who runs the
cluster.

The architecture already decides the shape. [D-14](../ADR.md#d-14) ships a telemetry collector in
the distribution as a shared service, "not a sidecar of the governance plane".
[ARCHITECTURE.md §5.4](https://github.com/EmpoweredHouse/eh-os/blob/04d7e78a/docs/ARCHITECTURE.md#54-what-the-platform-already-provides) says telemetry "is
joined rather than called": every workload emits over an open standard, no workload needs an EHOS
library, and the platform injects the attributes that tie telemetry to an application, a deployment
and an environment. §5.8 says where the collector sends it "is a binding of the installation", and
[FM-10](../TESTING.md#between-applications) that a collector outage loses telemetry and nothing else.
The table in [Where the state lives](../architecture/cross-cutting/where-state-lives.md) gives telemetry to the platform
operator, with short, operational retention.

Three things are left open, and they are what this record decides: where telemetry is kept, who may
read an application's telemetry, and how a workload's telemetry is attributed to it so that nobody
can read or write another's. The third bounds the second: a scope that a workload can forge
protects nothing.

## Decision drivers

1. **Attribution the workload cannot forge.** Which application and environment a log line belongs
   to is decided by the platform, from what the operator deployed, never from what the workload
   says about itself. Otherwise the scope of reading means nothing.
2. **Read under the same rules as everything else.** Who may read an application's logs in an
   environment is decided by EHOS's role bindings ([D-31](0031-roles-and-the-union-credential.md)),
   through the console, the API and `ehosctl` alike (P-4), and a refusal is recorded
   ([FM-21](../TESTING.md#authority)). A second set of accounts in a second tool is a second
   authority that drifts from the first.
3. **Any language, no EHOS library.** A Go or Python workload's standard output is collected exactly
   like an Elixir one's (§5.4, [P-03](../archive/DECISIONS.md#p-03)).
4. **Telemetry is never on the path of business work.** A collector or store that is down, full or
   slow loses telemetry and nothing else (FM-10, [P-7](../architecture/cross-cutting/properties.md)).
5. **It fits the servers installations run on.** One node of a few gigabytes runs EHOS and the
   applications today ([Stage 10](../ROADMAP.md#stage-10--the-first-installation-outside-the-local-cluster)).
   [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)
   turned down a metrics stack for exactly that reason.
6. **Standard, replaceable parts.** OpenTelemetry on the wire, a store chosen against stated gates,
   and an installation that already has its own observability can send telemetry there instead.
7. **What leaves a workload is assumed to hold personal data and, by accident, secrets**
   ([#351](https://github.com/EmpoweredHouse/eh-os/issues/351) is such an accident). Retention is
   short and reading is scoped accordingly.

## Considered options

1. **Leave telemetry to each application.** No collector. An application that wants its logs kept
   ships them where its team chooses; the platform offers `kubectl logs` to whoever runs it. This is
   what holds today.
2. **A collector only, sending to a destination the installation binds.** EHOS runs the
   OpenTelemetry Collector and attributes what passes through it. Where it goes, how long it is
   kept and who reads it are the destination's: Grafana Cloud, Datadog, a client's own stack. With
   no destination bound, telemetry is dropped.
3. **A collector and a store in the installation, read in the backend's own interface.** As
   option 2, plus a log store and Grafana in the distribution. People read in Grafana, which signs
   them in through EHOS as one more OpenID Connect client, with a folder or data source per
   application × environment.
4. **A collector and a store in the installation, read through EHOS.** As option 2, plus a log
   store in the distribution that keeps each application × environment apart. The governance plane
   queries it on behalf of a person whose bindings allow it, and the console, `/api/v1` and
   `ehosctl logs` show the result. An installation may bind an external destination as well as, or
   instead of, the store.
5. **Live logs from the Kubernetes API first, the store later.** Before any collector, the
   governance plane reads a running pod's log through the cluster's `pods/log`, for a person whose
   bindings allow it, and `ehosctl logs` streams it. The collector and store of option 4 follow.

## Decision outcome

Chosen option: **"A collector and a store in the installation, read through EHOS"** (the user's
choice, 12 October 2026, who turned down option 5 as a half-measure). It is the only option
in which the roles bound in EHOS decide who reads an application's logs (driver 2), and it keeps the
other drivers: the collector attributes telemetry from what the operator deployed (driver 1),
standard output needs no library (driver 3), and an installation that has its own stack binds it
(driver 6). Its cost is a second stateful component on a small server (driver 5), which the store's
gates below bound.

What it consists of:

- **The collector.** The upstream OpenTelemetry Collector, contrib distribution, pinned by digest
  per EHOS version like every component (D-14). It runs as a DaemonSet in `ehos-system`, one per
  node, so it can read the node's container logs.
- **Logs come from standard output.** The collector's `filelog` receiver reads each pod's log files
  on the node, and its `k8sattributes` processor attaches the attributes from the pod the operator
  made. A workload does nothing to be collected. EHOS's own workloads, already logging JSON through
  `logger_json`, are collected the same way.
- **Traces come over OTLP.** A workload that is instrumented, as the template's will be with the
  OpenTelemetry SDK for Erlang and Elixir (`opentelemetry`, `opentelemetry_exporter`,
  `opentelemetry_phoenix`, `opentelemetry_ecto`), sends to the collector on its node. The operator
  gives every workload `OTEL_EXPORTER_OTLP_ENDPOINT`, and the default-deny network rules of an
  environment's namespace ([D-55](0055-operator-realises-environments-and-deployments.md)) gain an
  egress rule to the collector and nowhere else in `ehos-system`.
- **Attribution is the collector's, from the pod.** The operator already labels each pod it makes
  with its application (`ehos.empowered.house/application`) and environment
  (`Ehos.Operator.Environment.environment_label/0`), beside `app.kubernetes.io/managed-by:
  ehos-operator`; it adds the deployment's. The collector sets `service.name`,
  `deployment.environment.name`, `service.version` and `ehos.deployment.id` from those labels, and
  for OTLP from the pod the connection came from, **overwriting** anything the workload sent under
  those keys (driver 1). It collects the pods that carry the operator's label and EHOS's own pods
  in `ehos-system`, and drops anything else on the node. The tenant now trusts those labels, so the
  stage proves that only the operator can set them on a pod in an environment's namespace, as the
  operator's admission policy already bounds what the operator itself writes there (D-55).

  *Clarification, 13 October 2026 (the user's choice, Stage 15's step 3, #454):* the label the
  operator adds names the pod's image, `ehos.empowered.house/image`, the first 32 hex digits of its
  digest, and the collector sets `ehos.image` and `service.version` from it, not a deployment's id.
  An id on the pod would roll every workload at each deployment of the same image, which
  [D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)
  keeps from happening; `--deployment <id>` reads that deployment's image. An admission policy,
  `ehos-environment-labels`, lets only the operator and the controllers that make its workloads'
  pods set or change those labels in an environment.
- **The store keeps each application × environment apart** as the store's own tenant, so that a
  query names one tenant and cannot return another's lines. EHOS's own workloads are one more
  tenant, `ehos-system`. Retention is a setting of the installation, seven days unless set.
- **The store is chosen by a spike** at the start of the stage that builds this, against these
  gates, in order: OTLP ingestion; tenancy enforced by the store's query API; a query by time range
  and text with a live tail; it runs on the single-node server beside EHOS within a memory limit the
  spike measures and the chart states; retention by time; a licence that lets EHOS ship it
  unmodified in its distribution. The candidates are VictoriaLogs (Apache-2.0) and Grafana Loki
  (AGPL-3.0). Traces go to the same store if the chosen one keeps them; otherwise they go only to an
  external destination until a store for them is decided, and with no destination bound the
  collector drops them. A destination keeps what it receives by its own retention, not the
  store's. Either way, reading traces through EHOS
  is not part of this record: what follows governs logs, and a trace view in the console, the API
  and `ehosctl` is decided when someone needs one, under the same capability.
- **An external destination is a binding of the installation**: an OTLP endpoint and its
  credential, held as a secret (Stage 8). Telemetry then goes to both. Turning the store off leaves
  the external destination alone; EHOS then reads no logs, and the console, the API and `ehosctl
  logs` say that logs are read where the installation sends them. EHOS does not query an external
  destination.

  *Clarification, 12 October 2026 (written with Stage 15's plan):* the destination's credential is a
  Kubernetes Secret the installation names in the chart's values, as an external database's is
  ([D-30](0030-distribution-chart-waits-and-encrypts.md)), not a secret of Stage 8's, so this record
  needs nothing of Stage 8. The decision is unchanged.
- **Reading is a platform capability, `ehos.telemetry.read`**, bindable at the three scopes a
  platform role has (D-31): the whole platform, one application, or one application × environment.
  It joins `ehos.administrator`, `ehos.application_administrator` and `ehos.platform_operator`.
  Reading the `ehos-system` tenant needs it at platform scope.
- **The governance plane queries the store, not the cluster.** One function in `Ehos.Telemetry`
  checks the capability for the application × environment, queries that one tenant and returns the
  lines; the console's page, `/api/v1` and `ehosctl logs <app> --env <env>` call it, and
  `ehosctl logs --platform` and the console's platform page read the `ehos-system` tenant. Each
  takes the same filters within its one tenant: `--deployment <id>` (by `ehos.deployment.id`),
  `--since <duration>`, `--grep <text>` and `--follow` for a live tail; the console's page and
  `/api/v1` take them as fields of the query. A filter narrows a tenant and never widens past it. A
  refusal is recorded as `telemetry.read`, as D-82 records `installation.read`. An accepted read is
  recorded too, with the scope and time range and never the lines returned, because reading logs
  is reading what an application wrote about the people it served.
- **Redaction stays the workload's job, with one platform net.** The template's logger filters what
  it knows to be secret. The collector drops the attributes and headers that carry credentials
  (`authorization`, `cookie`, `set-cookie`, the `token` and `secret` keys) with its `redaction`
  processor. That net catches known shapes, not every leak, and the record says so rather than
  promise more.
- **The data path stays off the business path.** The collector and the store are workloads with
  memory limits and bounded queues. A full queue drops telemetry. Nothing in a workload waits on
  either (FM-10).

### Consequences

- Good, because a developer sees why their deployment failed in the console or `ehosctl`, scoped to
  the applications and environments they are bound to, with no kubeconfig, and Stage 8's
  ephemeral environments become usable by the people who make them.
- Good, because a role binding removed stops a person reading that application's logs at their next
  read, the same as everything else EHOS decides at the call.
- Good, because a workload in any language is collected without changing a line, and one that
  wants traces uses the standard SDK, not an EHOS library.
- Good, because an installation with its own observability binds it and loses nothing.
- Bad, because the governance plane now reads what applications write. Until this record it read
  "nothing of an application's" (D-90, driver 2). A compromised console can read every tenant's
  logs for the retention period. Mitigation: retention is short; the store's credential is held only
  in the governance plane's server container; every read is recorded with its scope. The property
  in ARCHITECTURE.md §5.8 changes to say so.
- Bad, because the collector reads every pod's logs on its node through a `hostPath` mount and
  needs cluster-wide `get`, `list` and `watch` on pods, namespaces and replica sets for
  `k8sattributes`. It is the most privileged reader EHOS ships. Mitigation: it writes nothing to the
  cluster, opens only the OTLP ports to the environments' namespaces, and runs read-only as a
  non-root user with the `hostPath` read-only.
- Bad, because the installation runs and stores one more system on a server sized for applications,
  which D-90 refused to do for metrics. Mitigation: the spike's memory gate, a limit in the chart,
  short retention, and the store can be turned off when an external destination is bound.
- Bad, because a secret or a person's data that a workload writes to its log is kept for the
  retention period and readable by anyone bound `ehos.telemetry.read` on that application. The
  redaction net does not change that; only the workload not logging it does.
- Neutral: metrics over time stay outside this record. D-90's reading of current use is unchanged,
  and a metrics store is the condition D-90 named for its own revisit.
- Neutral: the correlation identifier (P-8) and the trace id are attributes of a log line when the
  workload sets them, which is what lets a person follow one piece of work across applications. EHOS
  does not add them; the template does.

### Confirmation

Tests to be written with the stage that builds this:

- FM-10 on a cluster: the collector and the store stopped, a command still commits and its fact is
  relayed.
- A cluster test in which a workload sends OTLP with another application's `service.name` and
  `deployment.environment.name`, and its lines land in its own tenant.
- A cluster test in which a pod not managed by the operator writes to standard output and nothing of
  it reaches the store.
- FM-16 and FM-21 for reading: a person bound `ehos.telemetry.read` on one application ×
  environment reads its lines and is refused another environment of the same application, through
  the console, `/api/v1` and `ehosctl`, each refusal recorded as `telemetry.read` (P-4); each
  accepted read recorded as `telemetry.read` with its scope and time range, and no line of what it
  returned in the audit row.
- A person bound `ehos.telemetry.read` on one application is refused the `ehos-system` tenant, and
  one bound it at platform scope reads it.
- `--deployment`, `--since` and `--grep`, and the same fields of `/api/v1`, return only lines of the
  tenant asked for, and a `--grep` matching another tenant's line returns nothing.
- FM-20 for reading: the binding removed, the next read is refused.
- The chart's tests assert the collector's `ClusterRole` holds only `get`, `list` and `watch` on
  pods, namespaces and replica sets, and that its `hostPath` is read-only.
- A cluster test in which a log line carrying an `authorization` attribute is stored without it.

## Pros and cons of the options

### Leave telemetry to each application

- Good, because it costs nothing now and adds nothing to a small server.
- Bad, because REQ-01 and PE-01 cannot be met: nobody follows work across applications, and logs
  vanish with the pod.
- Bad, because every application's team solves the same problem, each with its own access rules,
  so who reads which logs is decided nowhere.
- Bad, because it contradicts D-14 and §5.4, which already put a collector in the distribution.

### A collector only, sending to a destination the installation binds

- Good, because EHOS runs one stateless component and no storage.
- Good, because it is what an installation with its own observability needs anyway, so it is part
  of the chosen option.
- Bad, because an installation without such a stack, which is every installation today, has no logs
  at all.
- Bad, because who reads them is the destination's accounts, not EHOS's bindings (driver 2).

### A collector and a store in the installation, read in the backend's own interface

- Good, because Grafana's query and dashboard tools are far richer than a console page will be.
- Bad, because Grafana's permissions are a second authority: a folder or data source per application
  × environment kept in step with EHOS's bindings by a sync that can lag or fail, and a refusal
  recorded in Grafana, not in EHOS's audit record (FM-21).
- Bad, because it makes Grafana a client of EHOS's OpenID Connect provider, which
  [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) keeps for the workloads EHOS
  deploys and nobody else, so D-64 would have to be amended.
- Bad, because `ehosctl` cannot read logs through the API, so P-4 does not hold for them.
- Bad, because it runs Grafana as well as the store on the same small server.

### A collector and a store in the installation, read through EHOS

- Good, because one authority decides reading, through every surface, recorded like every other
  decision.
- Good, because it degrades to option 2 when an installation binds its own destination.
- Bad, because the console's log page is EHOS's to build and keep, and will stay simpler than a
  dedicated tool.
- Bad, because the governance plane gains a read of application data, as above.

### Live logs from the Kubernetes API first, the store later

- Good, because `ehosctl logs` works within days, with no new component and no storage, scoped by
  EHOS's bindings from the start.
- Bad, because it shows only pods that are running, and at most the previous container of each: a
  deployment replaced, an ephemeral environment removed or a node restarted takes its logs with it,
  which is when they are wanted.
- Bad, because the governance plane gains `get` on `pods/log` in every environment's namespace: a
  read of application data straight from the cluster, which
  [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md) kept it from, and which
  option 4 replaces with a read of the store anyway.
- Bad, because every line streams through the Kubernetes API server, and the work is thrown away
  when the store arrives.

## More information

No issue yet; the stage that builds this ([Stage 15](../ROADMAP.md#stage-15--logs-and-traces-through-ehos))
opens one for its plan, and the spike's result is a comment on it.

Accepted in the pull request that proposed it, which also updated ARCHITECTURE.md: §5.8's
account of what the governance plane reads, its chart table's row for the telemetry collector,
§5.8's paragraph on the collector, and the state table's row for telemetry.

Builds on D-14, §5.4 and FM-10. Amends D-90's second driver for the governance plane's reads.

Revisit:

- if the spike finds no store that passes the memory gate on the single-node server: then option 2,
  with logs read in the destination, until servers are sized for it;
- when someone needs dashboards or alerting on logs, which a console page will not give;
- when a workload must keep logs longer than operational retention, for audit: that is a record of
  its own, since telemetry is not evidence (§6.2).
