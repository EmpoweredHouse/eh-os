---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: [D-93, D-233, D-238, the comments on #458, the red team of this record]
---

# D-246 · EHOS's own lines have a log collector of their own on each node, and the applications share theirs with no limit per workload

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
each node runs two collectors, not one. Amends
[D-238](0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md):
the destination gets a queue for EHOS's lines apart from the applications'.

## In short

One program on each server collects the log lines of every application and of EHOS, its audit
among them. An application that writes or sends as much as it can takes the memory and the
time of that program. EHOS's own lines then wait, or are lost when the program stops. After this
decision, each server runs a second copy of the program for EHOS's own lines alone. It has its own
memory and queues, so no application can fill them or stop it, though a busy server slows it. The applications still share
their copy. One noisy application can delay the lines of the others, and can push them out of the
queue while the log store is down.

## Context and problem statement

Every workload of an environment writes its lines to files that one collector on its node reads,
and may send lines and spans to the same collector over OTLP
([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)).
The same collector reads EHOS's own files, OpenBao's audit among them.
[#458](https://github.com/EmpoweredHouse/eh-os/issues/458) found that one misbehaving or hostile
workload can take the collector's memory and CPU, and that the other workloads, EHOS's own
components among them, then lose lines. In collector 0.162.0, as configured before this record:

- the OTLP receiver reads a request whole, up to 4 MiB, before anything can refuse it, and nothing
  bounds how many it reads at once; the `memory_limiter` processor acts only on a decoded request,
  once a second;
- the receiver accepts zstd, zlib, deflate, snappy, x-snappy-framed and lz4 as well as gzip. Its
  zstd reader is made with no bound on its window, so a small frame could make it allocate far more
  than 4 MiB (#458's second comment; not measured);
- one `file_log` receiver reads every pod's files on the node, also those of namespaces whose lines
  `filter/ehos` then drops. A poll ends once each file was read to its end, so a file that grows as
  fast as it is read holds back the next read of every other file, EHOS's among them, until the
  kubelet rotates it;
- one process, one memory limit and one CPU limit serve everything: a collector killed for memory
  stops EHOS's lines with the applications'.

[D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)
and D-238 already keep EHOS's lines apart after the collector: a store of their own, and a queue of
their own for that store. The destination's queue is still shared, which D-238 accepted as a risk.
[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
makes EHOS's lines evidence, so the part before the queues must not let an application stop them.

Collector 0.162.0, core and contrib, has no limit of rate or concurrency per source, and no queue
per source: an exporter's `sending_queue` is one queue, and `batch.partition` splits only its
batches. The `memory_limiter` extension, which refuses a request before the receiver reads it, is
in core but not in the contrib image EHOS pins: the collector refuses to start with it
(`'extensions' unknown type: "memory_limiter"`). The `telemetry_policy` processor is in
development and not in the contrib distribution.

## Decision drivers

- EHOS's own lines, OpenBao's audit among them, are collected while an application floods, in
  memory, in CPU and in the queues to the store and to the destination.
- Standard components of the collector EHOS already pins, no code or image of EHOS's own.
- What a flood costs the applications is said, and the lines it drops are counted (D-238).
- What an application can make the collector allocate is bounded.

## Considered options

1. **A collector of EHOS's own on each node**: a second DaemonSet from the same image and chart
   file, which reads EHOS's namespace alone and has no OTLP receiver; the first reads the
   environments' namespaces alone.
2. **One collector, with EHOS's files read apart and refused last**: a second `file_log` receiver
   for EHOS's namespace in a pipeline of its own, with a memory limit that refuses after the
   applications'.
3. **A collector of EHOS's own build**, with the `memory_limiter` extension and a rate limit per
   source, such as a processor outside contrib, built with the collector's builder and pinned as an
   image.
4. **A proxy of EHOS's own in front of the OTLP receiver**, which limits each pod's requests.
5. **An exporter and a queue for each environment**, rendered by the operator.
6. **An OTLP collector in each environment**, a Deployment the operator makes and the
   environment's quota pays for, which sends on to the node's collector.

## Decision outcome

Chosen option: **1, "A collector of EHOS's own on each node"**, chosen by the user on
16 December 2026, because it alone keeps EHOS's lines apart in memory, CPU and every queue, with
the pinned image and no code of EHOS's own.

As `deploy/charts/ehos/files/telemetry/collector.yaml` and `templates/_telemetry_collector.tpl`
render them:

- `<release>-telemetry-platform-collector` reads the files of EHOS's namespace, except both
  collectors' own, and sends them to EHOS's tenant and to the destination. It takes no OTLP, and
  only the operator reaches its pod, for its metrics. Its state is in
  `/var/lib/ehos/<release>-telemetry-platform-collector` on the node.
- `<release>-telemetry-collector` reads only the files of the environments' namespaces,
  `ehos-env-*`, takes the workloads' OTLP, and sends to the applications' tenant and to the
  destination.
- The OTLP receiver accepts a body with no compression or with gzip, the two that OpenTelemetry's
  SDKs send; any other is refused with 400 before it is read.
- Both collectors run with the same resources, `telemetry.collector.resources`, and their queues
  share `telemetry.collector.queue.diskSize`.
- Both carry the label `ehos.empowered.house/log-collector: "true"`, by which the operator reads
  their counts (D-238) and the store's proxy lets them in.

### Consequences

- Good, because a flood of an application's files or OTLP takes only the applications' collector's
  memory and CPU. EHOS's collector reads on, and a kill of the applications' collector for memory
  does not stop it.
- Good, because EHOS's lines have their own queue for the destination too. The risk D-238 accepted
  until D-225's receiver for evidence, that an application fills the destination's one queue and
  pushes EHOS's lines out of it, is gone.
- Good, because the applications' collector no longer reads the files of namespaces whose lines it
  drops, such as the ingress controller's, so a noisy pod there costs it nothing.
- Good, because the decompressors that #458 could not bound are gone.
- Bad, because nothing collects the applications' collector's own log, where it says what a flood
  costs it. A workload sets its rate, and its warnings may quote what the workload sent, which
  redaction by key does not see; read by EHOS's collector, it would be a way for a workload to
  delay OpenBao's audit and to write into EHOS's tenant. The operator still counts the lines its
  queues drop (D-238).
- Bad, because each node runs one more pod: 50m of CPU and 64Mi of memory requested, up to 500m
  and 256Mi, and its own share of the disk's bound for queues. With the store alone, each queue's
  share of 2Gi falls from 341 MiB to 256 MiB; with a destination too, from 205 MiB to 146 MiB.
- Bad, because the separation is by memory, by a kill and by queue, not by everything. Both
  collectors share `telemetry.collector.resources`: EHOS's is sure of its 50m CPU request only,
  and the environments' containers have no CPU limit. Both write their queues, with an fsync each,
  to the same disk. On a busy node, an application can still slow EHOS's collector. Risk for the
  user to accept; mitigation: resources of its own for EHOS's collector.
- Bad, because EHOS's collector reads every pod of EHOS's namespace in one receiver. An application
  that makes the governance plane, the store or its proxy log at its rate, through many requests
  or many errors, delays OpenBao's audit in the same collector. Risk for the user to accept;
  mitigation: a receiver of its own for OpenBao's audit.
- Bad, because the applications still share their receiver, their memory, their CPU and their
  queue. A workload that writes faster than the collector reads delays the other applications'
  lines. While the store is down, it fills the applications' queue on the disk, and the queue then
  drops the new lines of every application. The drops are counted (D-238), but they are not the
  noisy application's alone. Risk for the user to accept: the lines of applications are telemetry
  (D-93), and a limit per workload needs option 3, 4 or 5.
- Bad, because nothing refuses an OTLP request before it is read, and nothing bounds how many are
  read at once. A workload that sends many requests of 4 MiB at once can take the applications'
  collector past its memory limit, which kills it. Its lines read from files wait for its restart
  and lose none while the kubelet keeps the files; its queue on the disk survives; the lines and
  spans that workloads were sending then are refused, and an SDK that does not send again loses
  them, uncounted. Mitigation: option 3, if EHOS builds a collector image for another reason.
- Bad, because a workload that sends zstd, zlib, deflate, snappy, x-snappy-framed or lz4 is refused.
  OpenTelemetry's SDKs send gzip or nothing; one configured otherwise must change.
- Bad, because the upgrade to this version moves EHOS's files to a collector with no offsets. Each
  node's EHOS collector reads EHOS's current files from their start, so the store and the
  destination get the last 10 to 20 MiB of each EHOS container once more. Lines still queued for
  EHOS's tenant in the applications' collector's queue at that moment are not sent: its file,
  `queue/exporter_otlp_http_platform*`, stays on the node uncounted until a person removes it, as
  `values.yaml` says. The new network rules admit a collector to the store's proxy by a label the
  old pods lack, so from the upgrade until its node's pod is replaced, a few minutes, the old
  collector queues every line it reads, and its lines for EHOS's tenant are left in that file.
  The operator does not read the old pod's counts in those minutes either, since it finds the
  collectors by the same label. A line left in that file reaches the store only from EHOS's
  collector's first read, and is lost if the kubelet has rotated its file out by then.
  Mitigation: upgrade while the store is up and has taken every batch for some minutes, so that
  the old queue holds only the last minutes' lines, which EHOS's collector reads again from the
  files.
  A rollback does the same in reverse: the single collector reads EHOS's files again from the
  offsets it kept, and EHOS's collector's queue is left on each node. If the installation binds
  another destination before it upgrades again, EHOS's collector sends that queue's lines for the
  old destination to the new one, unless a person removed its directory, as `values.yaml` says.
- Bad, because the collectors share one service account and its role, so a compromised EHOS
  collector can look up every pod, as the applications' can. They also share the store's password
  and the destination's header: a compromised applications' collector, the one that reads what
  workloads send, can still write lines as EHOS's, to EHOS's tenant and to the destination. Risk
  for the user to accept; mitigation: a user of the proxy for each collector, each limited to its
  tenant.
- Bad, because the jobs the operator runs inside an environment, such as a role binding's grants,
  are read by the applications' collector and kept in the applications' tenant, as before.
- Neutral: the configuration is one file, rendered once for each role; the processors that
  attribute, filter and redact a line are the same in both.

### Confirmation

- `deploy/charts/ehos/tests/telemetry_test.yaml`: each collector's paths, pipelines and tenant,
  the EHOS collector's DaemonSet, its network rule and its own queue for the destination, the
  shares of the disk, and the compression.
- `test/cluster/telemetry_flood_test.exs`: a workload floods over OTLP and its files; EHOS's line
  written during the flood reaches its store within 60 seconds, EHOS's collector does not restart,
  another application's line still arrives, and a request in zstd is refused. CI's cluster has one
  node, so the flood and EHOS's line meet the same collectors. The flood is about 8 MiB at a time,
  so the test shows the paths are apart, not that the applications' collector was taken to its
  limit.
- `test/cluster/telemetry_failover_test.exs` and `telemetry_test.exs`: EHOS's collector carries on
  after an outage from its queue, and reaches nothing it does not need.
- [FM-10](../TESTING.md#outages) still holds: a flood of logs costs logs, never business work.

## Pros and cons of the options

### 1. A collector of EHOS's own on each node

- Good, because the separation is by process, which the kernel enforces: memory, CPU, a kill, the
  queues and the read offsets.
- Good, because it uses the pinned image and the chart's one configuration file.
- Good, because it is undone in a release, at the cost of one more read of EHOS's files and an
  unsent queue on each node.
- Bad, because of the pod and the disk's share, as above.

### 2. One collector, with EHOS's files read apart and refused last

- Good, because it costs no pod.
- Bad, because a memory limit compares the Go heap with the container's limit: the last threshold,
  for EHOS, sits at Go's own soft limit of 200 MiB, where the collector already spends its CPU on
  garbage collection, or is killed. The red team found this.
- Bad, because the CPU stays shared, and a kill of the one process stops every line.

### 3. A collector of EHOS's own build

- Good, because the `memory_limiter` extension would refuse a request before it is read, and a rate
  limit per pod could keep a noisy workload to its share.
- Bad, because EHOS would build, sign, scan and pin a collector image, and follow each release of
  the collector for it. No rate limiter is in contrib; one from outside it is code EHOS would have
  to trust.
- Neutral: if step 2.2 of the plan "Logs and audit as evidence" builds an image for the node's
  journal, this costs less, and this record should be revisited.

### 4. A proxy of EHOS's own in front of the OTLP receiver

- Bad, because the collector attributes a request by the address of its connection: behind a proxy,
  every request would come from the proxy.
- Bad, because it covers OTLP alone: the files do not pass through it.

### 5. An exporter and a queue for each environment

- Good, because one environment could no longer push out another's lines.
- Bad, because the operator would render the collector's configuration and restart it for each new
  environment, and the disk's bound would split into a share for each, too small for an outage.
- Bad, because the applications of one environment would still share.

### 6. An OTLP collector in each environment

- Good, because a workload that floods over OTLP would fill its own environment's collector and
  quota, not the node's.
- Bad, because the files, the larger part of what a workload writes, still go through the node's
  collector, and the applications of one environment still share.
- Bad, because the operator would run, upgrade and watch one more Deployment in each environment,
  with a network rule and a queue of its own, and an application's own quota would pay for EHOS's
  collector.

## More information

Decided under [#458](https://github.com/EmpoweredHouse/eh-os/issues/458), step 1.4 of
[the plan "Logs and audit as evidence"](../plans/logs-and-audit-as-evidence.md). The red team of
the first draft, which proposed option 2, is on the issue, and so is the red team of this text.

The collector's sources: `exporter/exporterhelper/internal/queuebatch/config.go`,
`config/confighttp/server.go` and `compression.go`, `pkg/stanza/fileconsumer/file.go` and
`internal/memorylimiter/memorylimiter.go`, at v0.162.0.

Revisit when an installation runs applications of more than one team on one node, when the
closing test's memory check shows pressure, or when EHOS builds a collector image of its own.
