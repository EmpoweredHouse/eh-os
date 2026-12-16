---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: [D-93, D-96, D-225, the comments on #450]
---

# D-238 · The log collector keeps the lines it has not sent in a queue on the node's disk, bounded in bytes, and a line a full queue drops is counted and logged by the operator

Amends [D-96](0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md):
its consequence that lines still in the collector's batch or its exporters' queues are lost when it
stops, or when the store is down longer than five minutes. Amends
[D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
the collector now writes to the node's disk a bounded queue as well as its read offsets, and serves
its own metrics to the operator.

## In short

The program that collects the log lines on each server holds the lines it has read in memory until
the log store takes them. A restart of the program loses them. A store that is down for more than
5 minutes makes the program drop them. Nobody sees the loss. Soon some of these lines are evidence
of an incident. After this decision, the program keeps the waiting lines in a file on the server's
disk. It tries again for as long as the store is down. A limit in bytes keeps the file from filling
the disk. If the limit drops a line, EHOS writes in its own logs how many lines it lost.

## Context and problem statement

D-96 keeps the collector's read offsets on the node, so a line written while the collector is down
is collected when it returns. It left one gap, which it recorded as a consequence and
[#450](https://github.com/EmpoweredHouse/eh-os/issues/450) describes. `file_log` moves its offset
once the pipeline accepts a line, and the pipeline accepted a line as soon as the `batch` processor
had it in memory. The exporters then kept up to 20 requests in memory and retried for five minutes.
So a restart lost what was in memory, and an outage of the store longer than five minutes dropped
it, with no count anywhere a person reads: the collector's metrics were off and its own lines are
not collected.

[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
makes EHOS's own logs, OpenBao's audit and the audit record evidence that leaves the server through
this collector. It asks that "evidence the collector could not send is counted, and the count
reaches the receiver once it can" ([FM-10](../TESTING.md#outages)'s new line). D-93 accepts losing
telemetry; it does not accept losing evidence silently.

A queue on the node needs a bound. The collector's directory is a `hostPath` under `/var/lib/ehos`,
which the container's `ephemeral-storage` limit does not count (D-96). On k3s that is the node's
root disk, where the governance database and the store's volume often live too. An unbounded queue
behind a store that is down for days would fill it.

What the collector does was read in its source at v0.162.0, the version the chart pins:

- The `batch` processor answers every request as accepted: it puts the data on a channel and
  returns `nil`. A failed export is only logged, at warn.
- With a persistent `sending_queue`, an exporter answers its caller with an error in one case: the
  queue, or its storage, is full. A request that fails to send stays in the queue and is tried
  again; with `max_elapsed_time: 0`, until it goes through, or until the store refuses it for good.
  `otlp_http` retries an answer of 429, 502, 503 or 504; every other refusal, 400, 401, 403, 413
  and 500 among them, is for good, and drops the request. A send cut by a shutdown stays on the disk and
  is sent after the restart. The exporter's own batching runs after the disk, and a request leaves
  the disk only once the batch that holds it was sent.
- `file_log` retries an error from the pipeline with no time limit (D-96). The routing connector
  and the fan-out to several exporters give one exporter's error back to `file_log`, which then
  sends the whole request again to every exporter.
- The metrics an exporter keeps count a request refused by a full queue
  (`otelcol_exporter_enqueue_failed_log_records`) and a request refused for good after its retries
  (`otelcol_exporter_send_failed_log_records`). Each refusal is also logged at error, with the
  number of lines.
- The component that would turn these metrics into log lines in the collector,
  `metrics_as_logs`, is not in the contrib image.

## Decision drivers

1. **A restart of the collector, or an outage of the store or the receiver, loses no line that the
   collector read**, up to the bound, while the store and the receiver accept the collector's
   credential.
2. **The node's root disk cannot fill** because a store or a receiver is down.
3. **A line the collector drops is counted where a person reads it**, in EHOS's own logs, so the
   count also leaves for the receiver with them (D-225).
4. **One destination that is down or full does not stop another.** A receiver down for a day must
   not stop EHOS's own lines from reaching the store on the server, and the reverse.
5. **Standard parts of the collector**, configured; the least code of EHOS's own.

## Considered options

For what the collector does when a queue is full:

1. **Drop new lines for that exporter only, and count them.** The exporters keep their queues on
   the node's disk, bounded in bytes, and retry with no time limit. In front of them, the `batch`
   processor stays with no timer, as a hand-off that answers at once, so a full queue drops that
   exporter's request and does not stop `file_log`.
2. **Stop reading when a queue is full.** The same queues with `block_on_overflow`, and no
   hand-off: a full queue makes the pipeline wait, `file_log` stops, and the lines wait in the
   pods' log files.
3. **Give the error back to `file_log`.** The same queues, no hand-off, no blocking.

For how a drop reaches a person:

- **A. The collector's metrics, read by EHOS's operator**, which writes a warning in EHOS's own
  logs when a count grows.
- **B. The collector's metrics alone**, with the line in EHOS's logs left for a later step.
- **C. The collector's own error lines, collected** into EHOS's tenant.

## Decision outcome

Chosen options: **"Drop new lines for that exporter only, and count them"** and **"The collector's
metrics, read by EHOS's operator"** (chosen by the user, 15 December 2026). Option 1 is the only one
that keeps one destination from stopping another (driver 4) and counts what it drops (driver 3).
Option A is the only one that puts a running total in EHOS's own logs without a loop.

- **The queue.** Each exporter keeps its `sending_queue` in `file_storage/queue`, a second storage
  extension in a directory of its own under the collector's node directory (D-96). It fsyncs each
  write, so a power cut loses no request the queue took. It is compacted at start and when it
  drains, and a compaction's leftover file is removed at start. A queue a power cut left unreadable
  is set aside and made again empty, as the offsets are, rather than stop collection on the node.
  The collector has five minutes to start, a compaction included, before its liveness probe counts.
  Requests are measured in bytes (`sizer: bytes`). The exporters batch inside the queue, after the
  disk, in batches of at most 4 MiB, two sent at once. A queue that replays then holds two batches
  in flight, one it fills, under 512 KiB, and the one request it read back from the disk: about
  10 MiB of encoded lines while the requests are a few MiB, as most are. Four queues hold about 40 MiB, and each send encodes its batch again,
  so the heap reaches about 70 to 100 MiB, below the memory limiter's threshold, about 154 MiB, and the
  256 MiB limit.
- **The retry.** Each exporter retries with no time limit (`max_elapsed_time: 0`). A request the
  store or the receiver refuses for good is dropped and counted.
- **The bound.** `telemetry.collector.queue.diskSize`, 2Gi by default, is the most of the node's
  disk that the queues take together. The chart gives each queue a bound of
  `diskSize / (2 × (queues + 1))`: the factor 2 is the room the storage's pages may take beyond the
  bytes it counts, and the one more queue is the room a compaction takes while it copies one. The
  queues are one for each tenant of the store and one for each signal the destination takes, logs
  and traces; a later exporter, such as D-225's receiver for evidence, adds its own. The chart
  refuses a size that is not in `Mi` or `Gi`, and one under 256Mi. A lower `diskSize` bounds new
  lines only: a queue that already holds more keeps its lines until they are sent. To free the
  disk sooner, stop the collector on the node and remove its queue's directory, which loses the
  lines in it.
- **The hand-off.** `batch/handoff`, with no timer and no size, sends each request on at once and
  answers the pipeline before the exporters do. A full queue makes it drop that request for that
  exporter alone, which the exporter counts. Each pipeline that sends to the exporters has one.
- **The count.** The collector serves its own metrics on its pod's address, port 8888, to the
  operator alone (a network rule). The operator's leader reads each collector's two counters of
  dropped log records every minute, per exporter. When one has grown since the last reading, or is
  not zero for a collector it has not read before, it writes a warning in its own log with the
  node, the collector's pod, the exporter, the lines dropped since the last reading and the lines
  dropped since that collector started. A count that went down is a collector that started again
  in the same pod: the operator writes once the last total it read of the run before. While a
  count is above zero, it writes the totals again every hour. The operator's lines are EHOS's own,
  so they reach the store and, once a receiver is set, leave with the evidence.

### Consequences

- Good, because a restart, an upgrade or a power cut of the collector loses no request the queue
  took, and an outage of the store or the receiver backs up on the node until the bound.
- Good, because the root disk holds at most `diskSize` of queues, whatever is down, but for a
  queue set aside as unreadable (below), and for a backlog a queue held before `diskSize` was
  lowered, which stays until it is sent or removed.
- Good, because a full queue costs only its own exporter's lines. EHOS's own lines keep reaching
  the store while a receiver is down, and the reverse.
- Good, because each line a full queue drops is counted, and the count shows in EHOS's logs a minute
  later. A warning the full queue of EHOS's own tenant drops is not lost for good: the counter
  keeps its total, and the hourly repeat carries it once the queue drains.
- Bad, because a refusal the exporter takes as for good drops the whole queue, not one line. A
  store or a receiver that refuses the collector's credential, after a password changed without a
  restart of the collector or a token expired at the receiver, empties the queue into drops in a
  few minutes. The operator warns within a minute, but the lines are gone. Mitigation: the chart's
  README says to restart the collector after a change of the store's credentials. Risk accepted by
  the user (15 December 2026): the collector has no setting that keeps such a request on the disk.
- Bad, because the hand-off answers before the request is on the disk. A kill of the collector,
  for memory, by its liveness probe, by an eviction or by a power cut, loses the requests on the
  hand-offs' channels after `file_log` moved its offsets, and nothing counts them: at most the
  node's number of cores plus one requests of up to 100 lines, for each pipeline. `file_log`'s own
  batch of the last 100 milliseconds, as before (D-96), is lost too. A restart or an upgrade loses
  none: the collector stops its receivers first, and each hand-off empties its channel into the
  queues before the exporters stop. Mitigation: the memory limiter keeps the collector from being
  killed for memory.
- Bad, because a full queue drops the newest lines, not the oldest. A long outage keeps its start
  and loses its end. Mitigation: the count says how many, and the bound is a value the
  installation can raise.
- Bad, because the destination is one exporter for both tenants, so one queue: an application that
  writes a lot can fill it, and the destination then drops EHOS's own lines as well as the
  application's. Risk accepted by the user (15 December 2026) until D-225's receiver for evidence,
  which takes EHOS's own lines alone, comes with a queue of its own.
- Bad, because delivery is at least once. A request whose send a stop cut is sent again after the
  restart, and one the store took but answered too late is sent again too, so the store and the
  receiver can hold a line twice.
- Bad, because fsync after each write costs the node's disk a few writes a second more. Mitigation:
  `file_log` sends requests of up to 100 lines, and the exporters batch only after the disk.
- Bad, because the bound counts the bytes of the requests, not the file. The factor 2 is an
  estimate of the storage's overhead, not a limit the storage enforces. The storage can refuse a
  write when its file reaches a size, but a file at its limit may then refuse the writes that would
  drain it; so the chart sets no such limit. After a write the disk refused, the queue counts the
  bytes it did not keep, and refuses below its bound until it drains.
- Bad, because a queue the storage cannot read is set aside whole, its lines uncounted, and its
  file stays beside the new one, outside the bound, until a person removes it. The same holds for
  one request the queue cannot read back. Mitigation: fsync makes an unreadable queue rare.
- Bad, because a counter starts again at zero when its collector restarts. A drop between the
  operator's last reading and the restart is not shown. A drop the counter shows in the seconds a
  collector stops can be a request that stays on the disk and is sent after the restart, so the
  count can be higher than the loss. Mitigation: a reading each minute.
- Bad, because an operator that restarts, or a new leader, does not remember the totals it wrote,
  and writes each total above zero again as new. Each warning names the collector's pod and its
  total since it started, so a reader can tell.
- Bad, because the operator now reaches every collector on port 8888, and the collector serves
  its metrics there: how many lines it read, sent and dropped, by exporter, and its process's
  memory. No line's content. Of the cluster's pods, no other may connect to that port; the node,
  and a pod on its network, can.
- Bad, because a request read back from the disk is held whole until its batches are sent, and
  nothing bounds it in bytes: `file_log` sends up to 100 lines in one, each up to 1 MiB, and the
  number is fixed in the collector. Four queues replaying such requests can hold 400 MiB, past the
  collector's limit, so it restarts and replays them again. The collection already holds such a
  request in memory before the queue, as it did before. Risk accepted by the user, 15 December
  2026, as typical lines are small; [#2576](https://github.com/EmpoweredHouse/eh-os/issues/2576)
  measures it.
- Bad, because a record larger than a batch, 4 MiB less its resource's and scope's attributes, is dropped by
  the queue and not counted: the collector logs a warning, and its own lines are not collected.
  An OTLP request of up to 4 MiB can hold such a record, and so can a line of up to 1 MiB whose
  JSON grows when it is flattened. A larger batch would double what a replay holds in memory.
- Bad, because a destination that takes a request but refuses some of its lines, an OTLP partial
  success, is not counted: the exporter logs a warning with the number of lines refused and takes
  the request as sent.
- Bad, because lines wait longer on the node's disk. D-225 accepts that a person with root on a
  node can change the lines not yet sent; a queue that holds an outage of days makes that window
  days long.
- Bad, because a compromised collector can still fill `/var/lib` on its node (D-96): it does not
  have to obey its own configuration. The bound holds for a collector that runs as configured.
- Bad, because the destination's queue outlives a change of its endpoint or its credential: the
  lines queued for the old receiver go to the new one, which matters when the new one belongs to
  another organisation. Before, a new collector started with an empty queue.
- Bad, because a change of the store's password, done as the chart's README says, restarts the
  proxy and the collector one after the other. Between the two, the proxy refuses the collector's
  writes, and the exporter takes the refusal as for good, so it drops the lines it sends then, from
  the disk queue too. They are counted.
- Bad, because the operator keeps a collector's totals by its pod: when the pod is replaced, the
  hourly repeat of what it dropped ends. Its total was said at least once, when it grew.
- The three risks above are accepted by the user, 15 December 2026;
  [#2581](https://github.com/EmpoweredHouse/eh-os/issues/2581) holds what would remove each.
- Bad, because the queues take room on the disk of the stores' volumes where the two share one,
  as on a single server with k3s, which does not enforce a volume's size. Each store bounds only
  its own data ([D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)), so lines that wait during an outage, up to `diskSize`, can fill a disk
  sized for the stores alone, and a full disk turns a store read-only: it refuses new lines, EHOS's
  audit among them, until a person makes room. A disk with room for both stores' `maxSize` and
  `diskSize` avoids it, as `values.yaml` says. Risk accepted by the user, 16 December 2026; also
  held by [#2581](https://github.com/EmpoweredHouse/eh-os/issues/2581).
- Bad, because a single line larger than a batch's 4 MiB is dropped before the exporter counts
  it: the collector logs it, but the operator does not see it. A line can grow that large inside
  the collector, as its JSON fields are flattened under their parents' names. Risk accepted by the
  user, 16 December 2026; [#2605](https://github.com/EmpoweredHouse/eh-os/issues/2605) holds the
  fix, a bound on each line before the exporters.
- Neutral: the offsets stay in `file_storage` as D-96 built it, and `file_log` still retries what
  the memory limiter refuses with no time limit.
- Neutral: the operator reads only the counters of log records. A span the destination's queue
  drops is counted by the collector, not written in EHOS's logs: traces stay telemetry (D-93).

### Confirmation

- The chart's tests (`deploy/charts/ehos/tests/telemetry_test.yaml`): every exporter's queue in
  `file_storage/queue`, measured in bytes, with the bound the chart computes from `diskSize` for
  the store alone, the destination alone and both; retry with no time limit; `batch/handoff` with
  no timer in front of the exporters and no other `batch`; the metrics on port 8888; the network
  rules that let only the operator reach it (`operator_network_test.yaml` too); the refusals of a
  malformed and a too small `diskSize`.
- [FM-10](../TESTING.md#outages) on the local cluster (`test/cluster/telemetry_failover_test.exs`):
  with the store down for 10 minutes and the collector's pod deleted at once meanwhile, a line the
  collector read before, from a pod deleted since, reaches the store. Before the stop and after it,
  the collector's queue for EHOS's own lines holds bytes. A crash that leaves the queue's file half
  written is not tried.
- The same cluster test reads a real collector's metrics from the operator's pod, through the
  network rules, and finds the platform exporter's queue under the `exporter` label the operator
  keys its counts by. The two counters of dropped lines show only once they count one, which the
  test does not cause: the operator's test holds their names, from the collector's source at the
  version the chart pins.
- The operator's test (`test/ehos/operator/collector_losses_test.exs`), on a sample of the
  collector's own metrics: a count that grows is logged with its node, pod, exporter and numbers;
  a count that does not grow is not, until an hour has passed, when its total is said again; a new
  collector with a count above zero is logged; a count that went down is logged as a new run, with
  the last total of the run before; a collector that does not answer keeps its count; only the
  leader reads.

## Pros and cons of the options

### Drop new lines for that exporter only, and count them

- Good, because one destination's outage costs only its own lines, and every drop of a full queue is counted.
- Bad, because of the hand-off's window on a kill, as above.

### Stop reading when a queue is full

- Good, because the collector itself drops nothing, and nothing waits in its memory.
- Bad, because every exporter stops when one is full: a receiver down for a day stops EHOS's own
  lines to the store too.
- Bad, because the lines then wait in the pods' log files, which the kubelet keeps to 10 MiB each
  and rotates away. That loss is counted nowhere.
- Bad, because a workload that sends over OTLP is made to wait for its request.

### Give the error back to `file_log`

- Good, because nothing waits in memory before the queue.
- Bad, because `file_log` sends the whole request again to every exporter, on each retry: the ones
  that are not full receive it again and again.
- Bad, because `file_log` stops while it retries, as in option 2.

### The collector's metrics, read by EHOS's operator

- Good, because the count is a line in EHOS's own logs, which a person reads in the console and
  which leaves for the receiver.
- Good, because the counter keeps a running total, which a warning dropped on the way does not
  take away.
- Bad, because it is code of EHOS's own, and a network rule from the operator to the collector.

### The collector's metrics alone

- Good, because it is configuration only.
- Bad, because nobody sees a drop without reading the metrics, which nothing in EHOS reads.

### The collector's own error lines, collected

- Good, because it is configuration only, and each error line gives the number of lines refused.
- Bad, because a full queue drops the error line too, which makes another one: a loop for as long
  as the queue is full.
- Bad, because each line counts one request, not a total: an error line dropped on the way takes
  its count with it.

## More information

Decided under [#450](https://github.com/EmpoweredHouse/eh-os/issues/450), step 1.3 of the plan
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md). The red team's report is on
[the issue](https://github.com/EmpoweredHouse/eh-os/issues/450#issuecomment-7738262413).

Revisit when:

- the collector's contrib image ships `metrics_as_logs`, or a hand-off that answers once the
  request is on the disk, which would close the window on a kill;
- an exporter can keep a request the destination refused for its credential on the disk;
- the storage enforces a size on its file without refusing the writes that drain it;
- a queue set aside as unreadable is found on a node;
- an installation's logs come in faster than its queues hold through a usual outage of its
  receiver.
