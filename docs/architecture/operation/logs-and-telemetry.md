# Logs and telemetry

<!-- generated: concept logs-and-telemetry -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-96](../../adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md), [D-97](../../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md), [D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md), [D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md), [D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)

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

Nothing a workload does waits for the collector. The collector keeps the lines it has not sent in
a queue on the node's disk, one for each destination, bounded in size. It tries again for as long
as a destination is down. The queue outlives a restart of the collector and an outage of any
length. The collector counts each line that a full queue drops, or that its destination refuses for
good. The operator writes each count to EHOS's own logs ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).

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

Only through EHOS: its console, its API and `ehosctl logs`. The **log store's proxy**, vmauth,
stands in front of the store, and nothing else reaches it. The proxy lets the collector only write
and the governance plane only read, each with a password of its own. The store's paths that take a
day out of every query, merge, flush or delete need a key that only the store holds
([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
For the time being, anything that fills the node's disk still pushes the oldest days out, since
the store drops them when its disk fills
([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)).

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
- **The collector writes any line**, to any application's logs and to EHOS's own, attributed as it
  likes and dated on any day the store keeps, and every workload reaches the collector. It cannot
  read the store
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
- **A line is pushed out by volume.** The store drops its oldest days when the node's disk fills,
  whoever fills it: a workload that logs a lot, or one a compromised governance plane deploys.
  EHOS's own lines and OpenBao's audit go with them
  ([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)).
- **The proxy holds both passwords.** Compromised, it reads and writes every tenant, though it holds
  no key to the store's administrative paths
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
- **Plain HTTP inside the installation.** Workloads send to the collector, and the collector and the
  governance plane reach the store through its proxy, without TLS ([certificates](certificates.md#what-is-not-tls)).
- **One workload can crowd the others out**: the collector's queue is shared and not rationed
  ([#458](https://github.com/EmpoweredHouse/eh-os/issues/458)). The destination the installation
  binds has one queue for applications' lines and EHOS's own, so applications' lines can push
  EHOS's out of it ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).
- **Some lines are lost uncounted.** A collector killed, evicted or cut from power loses the few
  requests it was handing to its queues. A queue it cannot read again is set aside whole. A
  destination that takes a request but refuses some of its lines, a partial success, has them
  logged by the collector and not counted, and so is a record larger than one batch of a queue.
  A credential the store or the destination refuses
  empties the queue into counted drops ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).
- **A new destination gets the old one's backlog.** The lines still queued on the nodes' disks
  for the destination the installation bound before go to the one it binds next, which may belong
  to another organisation ([#2581](https://github.com/EmpoweredHouse/eh-os/issues/2581)).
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
