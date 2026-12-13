# Logs and telemetry

<!-- generated: concept logs-and-telemetry -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-96](../../adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md), [D-97](../../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md), [D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)

<!-- /generated -->

What every workload writes to its standard output is collected, kept in the installation for a
while, and read through EHOS by people who may, one application in one environment at a time
([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). These are log lines, kept apart from an application's own log of events, which this page
does not cover.

## Collected

A **log collector** runs on every node. It reads each workload's standard output and error from the
node's own files, takes log lines a workload sends to it, and takes traces when a destination for
them is bound. It works out which application, environment and image a line belongs to from the
labels of the pod it came from and of its namespace, never from what the line says: a
key a workload sets that would claim otherwise is dropped, and only the operator and Kubernetes' own
controllers may set those labels ([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). Keys shaped like credentials are dropped on the way;
what an application writes beyond known shapes is the application's to keep out.

Nothing a workload does waits for the collector. Lines in flight are lost when it restarts, or
when the store is down longer than it retries ([#450](https://github.com/EmpoweredHouse/eh-os/issues/450)).

## Kept

The **log store**, VictoriaLogs, keeps lines inside the installation for a set number of days, fewer
when its disk fills, in
two tenants ([D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)):

- **applications'**, one stream per application and environment;
- **EHOS's own**: every pod in EHOS's namespace, the governance plane, the operator, OpenBao and
  EHOS's database among them.

The database instances that hold applications' data, and the cluster's own components, are not
collected. Traces are kept only by the destination the installation binds, when it binds one; the log store
keeps none.

## Read

Only through EHOS: its console, its API and `ehosctl logs`. Only the governance plane and the
collector reach the store.

- **An application's logs** need `ehos.telemetry.read` on that application in that environment. The
  application's administrators and the administrator of the whole platform hold it, and the log
  reader role, which gives nothing else
  ([D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)).
- **EHOS's own logs** need `ehos.platform_telemetry.read` for the whole platform: the administrator
  of the whole platform and the platform operator role hold it.

Each query is narrowed to the one stream it is allowed, by a filter EHOS adds from the scope it
checked. Every read is recorded, allowed or refused, without the lines. Following logs as they
arrive is checked again while it lasts; it ends after an hour, and through the API when the
credential it was opened with expires ([D-97](../../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md)).

## What it does not protect against

- **The separation is a filter, not a wall.** EHOS chooses the filter, so a compromised governance
  plane reads every application's logs.
- **The collector holds the store's one credential**, which reads and writes every tenant, and every
  workload reaches the collector. Compromised, it reads every log, EHOS's own included, and writes
  any line, attributed as it likes
  ([D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)).
- **The governance plane can add lines** to any application's logs and to EHOS's own, OpenBao's audit
  among them, because one credential writes and reads
  ([#560](https://github.com/EmpoweredHouse/eh-os/issues/560)).
- **Plain HTTP inside the installation.** Workloads send to the collector, and the collector and the
  governance plane reach the store, without TLS ([certificates](certificates.md#what-is-not-tls)).
- **One workload can crowd the others out**: the collector's queue is shared and not rationed
  ([#458](https://github.com/EmpoweredHouse/eh-os/issues/458)).
- **Evidence is not yet kept off the server.** The target is that the lines an investigation needs,
  EHOS's own, OpenBao's audit, the ingress controller's requests, the API server's actions and the
  server's own logs, are evidence, sent to a receiver for evidence the company holds
  ([D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)). Today they leave only when the installation binds a destination, and the last
  three are not collected.

## Where the detail is

The calls and their refusals: [refusals.md](../../refusals.md), and `ehosctl logs` in
[ehosctl.md](../../ehosctl.md). The collector, the store and their settings: the chart's
[README](../../../deploy/charts/ehos/README.md).

Part of [Operation](../operation.md).
