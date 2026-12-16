---
status: accepted
date: 2026-10-12
decision-makers: [Emil]
consulted: [D-93, Stage 15's step 1 measurements (#425)]
---

# D-94 · VictoriaLogs keeps the logs; the applications share one tenant, and every query the governance plane sends is narrowed to one application × environment by a filter the store enforces

*Amended by [D-232](0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md) (accepted, 15 December
2026):* the collector and the governance plane reach the store through vmauth, each with a
credential of its own that only inserts or only selects, and the store's administrative paths
take a key no client holds.

*Amended by [D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md) (accepted, 15 December 2026):* EHOS's
own tenant is kept in a second store, with a volume and a limit in bytes of its own, and each
store's limit counts its own data, not a share of the node's disk.

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
its bullet "The store keeps each application × environment apart as the store's own tenant", and
its second gate, "tenancy enforced by the store's query API".

## Context and problem statement

D-93 left the choice of store to a spike between VictoriaLogs and Grafana Loki, against its gates.
D-93 assumed the collector would put each application × environment's lines in a tenant of its own,
so that a query naming one tenant could not return another's. Stage 15's step 1 measured both on
the local cluster ([#425](https://github.com/EmpoweredHouse/eh-os/issues/425)) and found that
assumption does not hold for either:

- **Both stores take the tenant only from an HTTP header:** VictoriaLogs from `AccountID` and
  `ProjectID`, both numbers, and Loki from `X-Scope-OrgID`.
- **The collector cannot set that header from a log's attribute.** It can set it statically per
  exporter, or from the request's metadata (`headers_setter`). The workload controls that metadata,
  which is exactly what D-93's first driver forbids trusting.

A tenant per application × environment would therefore need one pipeline and one exporter per tenant
in the collector's configuration, rewritten and reloaded whenever an application or an environment
appears.

VictoriaLogs offers another mechanism. A query may carry `extra_stream_filters`. The store applies it
to the query and to every subquery inside it, and its documentation calls this "needed for reliable
access control". The spike measured it: with the filter for one application, a query naming the
other's text, its stream, an `or` with its name or a subquery selecting it returned none of its
lines, while the same queries without the filter returned 150 and 300.

Both stores passed the other gates. At about 860 lines a second, VictoriaLogs held 53 to 69 MiB and
Loki 111 to 146 MiB, still rising. VictoriaLogs is Apache-2.0 and Loki AGPL-3.0. Neither keeps
traces.

## Decision drivers

1. **Attribution the workload cannot forge** (D-93, driver 1): a log's application and environment
   come from the pod, never from the workload.
2. **No application reads another's lines**, whatever text a person types into a query.
3. **The collector's configuration does not change when applications and environments come and
   go.** Configuration that grows with the installation is a second registry of applications that
   can drift from EHOS's.
4. **It fits a small server** (D-93, driver 5).
5. **A licence EHOS can ship unmodified** (D-93's gate 6).

## Considered options

1. **VictoriaLogs, the applications in one tenant, every query narrowed by `extra_stream_filters`.**
2. **VictoriaLogs, a tenant per application × environment**, with a number assigned to each pair,
   and one exporter per tenant in the collector's configuration, written by the operator.
3. **Loki, a tenant per application × environment**, likewise one exporter per tenant, written by
   the operator.
4. **Loki, the applications in one tenant**, each query narrowed by label matchers that the
   governance plane writes into the LogQL text.

## Decision outcome

Chosen option: **"VictoriaLogs, the applications in one tenant, every query narrowed by
`extra_stream_filters`"** (the user's choice, 12 October 2026, on #425). It is the only option that
narrows every query inside the store (driver 2) with a collector configuration fixed for the life of
the installation (driver 3). It uses about half Loki's memory (driver 4) and is Apache-2.0
(driver 5). The user also chose to skip the measurement on a 6 GB server, since the local numbers
are far below the limits.

- **The store** is VictoriaLogs, single-node, pinned by digest per EHOS version (v1.53.0 when this
  was decided). It stores data on a volume kept on uninstall and is limited to 512 MiB of memory. It
  keeps logs for `-retentionPeriod` (seven days unless set), and drops the oldest days once the
  filesystem holding its data passes `-retention.maxDiskUsagePercent` (80 unless set). On k3s that
  filesystem is the node's own disk, since a local-path volume is a directory on it with no size
  enforced, so the limit also leaves room for everything else on the node, below the kubelet's
  eviction threshold. The limit is soft: VictoriaLogs checks it periodically and always keeps the
  last two days, so a busy application can pass it between checks, and on a full disk VictoriaLogs
  turns read-only. New logs are then lost and nothing else is (FM-10); the 20% left free is that
  margin.
- **Two tenants, neither the default.** The applications write to `AccountID 1` and EHOS's own
  workloads to `AccountID 2`, each by a fixed exporter in the collector. Nobody writes to `0:0`,
  the tenant a request without headers falls into, so a query that forgets its headers returns
  nothing.
- **The application and the environment are stream fields**, `ehos.application` and
  `ehos.environment`, set by the collector from the pod (D-93) and named in the exporter's
  `VL-Stream-Fields`. The deployment is a field of each line, not a stream field.
- **Every query is narrowed by the store.** `Ehos.Telemetry` sends the tenant's headers and
  `extra_stream_filters={"ehos.application":"…","ehos.environment":"…"}`, built from the scope it
  has just checked and never from the request. A person's text, `--grep`, `--since` and
  `--deployment` go into `query`, which the filter bounds. A live tail (`/select/logsql/tail`) is
  narrowed the same way. A read of EHOS's own logs uses tenant `2` and needs the capability at
  platform scope.
- **Only `Ehos.Telemetry` talks to the store.** A test fails if another module names its address,
  and a test of the function that builds a request fails if a request lacks the filter or the
  headers.
- **The store is reachable only from the collector and the governance plane's server**, through a
  network rule in `ehos-system`. It requires Basic Auth (`-httpAuth.*`), with a credential from a
  Secret mounted in those two places only.
- **Traces** go to a bound destination or are dropped, as D-93 says when the store does not keep
  them. VictoriaTraces is the natural candidate when reading traces is decided.

### Consequences

- Good, because the collector's configuration is written once with the chart: two exporters, one
  per tenant, whatever applications and environments exist.
- Good, because the narrowing is the store's, applied to every subquery, so a person's query text
  cannot widen it. The spike's injection attempts returned nothing beyond the application asked for.
- Good, because a query that forgets its headers lands in a tenant nobody writes to.
- Bad, because the separation between applications is a filter the governance plane must send, not
  a wall the data sits behind. A request built without it would see every application's lines.
  Mitigation: one module sends every query, and two tests hold the filter and the module boundary.
  A compromised governance plane could read every application's logs under D-93 already, so this
  adds no new reader.
- Bad, because VictoriaLogs has one Basic Auth credential for writing and querying, so a
  compromised collector could query both tenants: every application's and EHOS's logs for the
  retention period, from every node and from pods long replaced. Reading the files on its own node
  gives it only the current logs of the pods there. Accepted while an installation has one node,
  where those files hold the same applications' current logs; the collector runs read-only and
  non-root, drops every capability and opens only OTLP to the environments. Before an installation
  runs on more than one node, the collector writes through vmauth (VictoriaMetrics' authorizing
  proxy, Apache-2.0), with a credential that reaches `/insert` and nothing else.
- Bad, because LogsQL, VictoriaLogs' query language, is less widely known than LogQL. The console
  and `ehosctl` take text, a time range and a deployment, not a query language. A person who wants
  LogsQL has it only through the API.
- Neutral: VictoriaLogs' numeric tenants carry no names. EHOS's two are constants in the chart and in
  `Ehos.Telemetry`.

### Confirmation

- A unit test of `Ehos.Telemetry`'s request builder: every query and tail request carries the
  tenant's headers and an `extra_stream_filters` equal to the scope that was checked, whatever the
  person's text.
- A test that no module other than `Ehos.Telemetry` names the store's address or path.
- A cluster test, Stage 15's step 4, with #425's injection queries (`or`, a subquery, the other
  application's stream), each returning none of the other application's lines.
- A cluster test: a query without tenant headers returns nothing.
- The chart's tests: the store's retention, disk limit, memory limit and Basic Auth; the network rule
  that admits only the collector and the governance plane's server.

## Pros and cons of the options

### VictoriaLogs, one tenant, `extra_stream_filters`

- Good, because the store enforces the narrowing in every subquery, and the collector's
  configuration is fixed.
- Good, because it measured lowest in memory, and its live tail is plain chunked HTTP.
- Bad, because the separation depends on the governance plane sending the filter.

### VictoriaLogs, a tenant per application × environment

- Good, because each application's lines sit behind their own tenant.
- Bad, because the operator must keep a registry of numbers and rewrite the collector's
  configuration, and the collector must reload, at every new application × environment. A collector
  restarting loses lines in flight.
- Bad, because the operator gains a write of the collector's configuration in `ehos-system`, which
  its Role there does not allow today (D-55).

### Loki, a tenant per application × environment

- Good, because tenants are names, a request without one is refused (`401`), and Grafana reads it
  natively.
- Bad, because of the same per-tenant configuration and reload as option 2.
- Bad, because it measured about twice VictoriaLogs' memory, still rising at the end of the run,
  and it is AGPL-3.0.

### Loki, one tenant, label matchers in LogQL

- Good, because the collector's configuration is fixed.
- Bad, because the narrowing is the query text the governance plane writes, which Loki has no way to
  enforce over the rest of the query. An escaping fault in that text is a leak between applications.
- Bad, because of memory and licence, as above.

## More information

Decided under [#425](https://github.com/EmpoweredHouse/eh-os/issues/425), Stage 15's step 1, where
the measurements and the collector configuration that produced them are recorded. Amends
[D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md).

The spike also found three things that are not decisions, carried to step 2 in the plan: the pods'
log files are `root:root 0640`, so the non-root collector runs with group `0`; a JSON line keeps
what a dropped attribute held unless its body becomes its message; and the attributes a workload
sends about itself are deleted before the pod is looked up.

Revisit if VictoriaLogs drops or changes `extra_stream_filters`, if per-tenant authorization arrives
in the store itself, if a client's installation must hold an application's logs physically apart
from another's, or when an installation is to run on more than one node, which puts vmauth between
the collector and the store first.
