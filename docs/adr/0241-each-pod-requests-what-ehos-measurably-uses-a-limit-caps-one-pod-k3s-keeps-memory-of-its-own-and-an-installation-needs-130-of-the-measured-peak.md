---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: [D-90, D-138, D-142, D-143, D-214, D-224, "#952", "#1736", "#2536", "#2546", "#2573", "#892"]
---

# D-241 · Each pod requests what EHOS measurably uses, a limit caps one pod, k3s keeps memory of its own, and an installation needs 130% of the measured peak

*Accepted by Emil on 16 December 2026, under [#2609](https://github.com/EmpoweredHouse/eh-os/pull/2609), with the minimum CPU at 2 vCPUs.*

## In short

A company that wants to run EHOS cannot know the smallest server that it can buy. The maximums of
the parts of EHOS add up to two times what the earlier rule allows. We measured EHOS with one
application in a small cluster on a laptop, at rest and during a deployment and an upgrade. Each
part will reserve what it used at its peak. A maximum will only stop one part that grows too much.
The server will keep memory for its own programs. The smallest server has 30% more than the measured
peak, a little more than 5 GB of memory. It has 2 processors. A company can then buy one that is
large enough.

## Context and problem statement

[D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md)
sizes an installation at 6 GB of memory and two CPUs. It holds the chart's requests to 1000m of CPU
and 3 GiB of memory, and the sum of its memory limits, a pod with none counted at its request, to
4 GiB, which it reads as a guarantee: if every pod reaches its limit, the node still holds them
beside k3s. [D-138](0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)'s
2000m CPU warning is the other half of the same floor. Neither number came from a measurement of
EHOS. D-142's own table is a sum of what the chart asked for on 29 October 2026.

The chart now breaks D-142. Its memory limits add up to about 7.9 GiB, and the CPU requests of the
chart, ehos_platform's controllers and k3s's add-ons to about 1325m. Each value came on its own,
often after a pod was OOM-killed at start. Since
[D-224](0224-ehos-s-release-loads-a-module-the-first-time-it-is-called-so-each-role-holds-only-the-code-it-runs.md)
runs the release in interactive mode, an EHOS BEAM pod peaks at 71 to 123 MiB in the measurement
below, the egress proxy aside, so the requests no longer say what a pod uses. D-142's 4 GiB budget
for the limits cannot hold a limit with room to spike: by the rule below, the limits of the 28 pod
replicas that D-142's sum counts (EHOS's 18, Traefik's and ehos_platform's controllers' 6, k3s's
add-ons' 4) add up to about 5.5 GiB.

The plan on #952 measured what EHOS uses instead. `mix ehos.reference_usage` makes a new k3d cluster
pinned to 2 CPUs by cpuset, with a 6 GiB memory cap. It installs EHOS with the chart's defaults and
every feature on, and ehos-ledger in production from its own `ehos.yaml`. It then runs a fixed
scenario: every console route and MCP tool once, 5 minutes of a small team's traffic (3 people in
the console, 5 ledger requests per second, 1 SQL query per second, an MCP call every 5 seconds), a
production rollout to a newer ledger, an upgrade of EHOS that restarts every pod, and one more
ephemeral environment. It reads each pod's cgroup every 5 seconds, and the k3d node container's
cgroup for the node. The metric is the working set, `memory.current` less `inactive_file`, by which
the kubelet evicts. Three runs, on 15 December 2026, are in
[`tools/ehos_dev/priv/reference_usage.json`](../../tools/ehos_dev/priv/reference_usage.json), with
the commit, chart 0.41.0, ehos_platform 0.25.0 and k3s v1.37.1+k3s1. Runs 1 and 2 give each value,
the higher of the two; run 3 checks them and is not used for them.

| Whole | Working set peak, runs 1 / 2 / 3 | Derived | Peak one-minute CPU mean, runs 1 / 2 / 3 | Derived |
| --- | ---: | ---: | ---: | ---: |
| The node | 3809 / 3747 / 3751 MiB | **3809 MiB** | 571 / 540 / 512m | **571m** |
| k3s itself | 828 / 857 / 868 MiB | **857 MiB** | 220 / 185 / 181m | **220m** |
| One more ephemeral environment, on the node | 195 / 220 / 270 MiB | **220 MiB** | | |

The table of each pod is on
[#952](https://github.com/EmpoweredHouse/eh-os/issues/952#issuecomment-7744513061) and in the file.
The node peaks in every run during the upgrade of EHOS. Its mean CPU over the upgrade phase, about
10 seconds, is 1083m to 1293m, on a node with 2 CPUs.

This record settles what the chart's numbers mean and how they follow the measurement: the
decisions the plan on #952 asked the user for (its 1, 5, 6, A, B, C and E), and what follows from
them, and one choice the plan did not foresee: the minimum CPU. It
supersedes D-142, and with it D-138's 2000m as the threshold of the warning.

## Decision drivers

1. **A server that is large enough, known before it is bought**: the minimum comes from a
   measurement that anyone can run again, not from a sum of guesses.
2. **The scheduler's view of the node stays true**: each request says what a pod uses at its
   peak, so the node is never full of pods that the scheduler thought fit.
3. **No pod can take the node down alone**: one pod that leaks or spikes is stopped before the
   node runs out of memory.
4. **Upgrades and starts are not slowed by limits on CPU**: every BEAM role restarts together on
   an upgrade, and that is when pods were OOM-killed before.
5. **One number, held**: a test turns red when the chart moves away from the measurement, in either
   direction.

## Considered options

What a memory limit means (the plan's decision 1):

1. **A limit caps one pod; the sum of limits is not held.** The requests' sum is held instead.
2. **Keep D-142's 4 GiB budget for the limits.**
3. **An 8 GB floor with a 6 GiB budget for the limits.**

How a memory request and limit are set (decision 5):

1. **Request = the pod's peak in runs 1 and 2, rounded up to 16Mi; limit = the largest of twice the
   request, the request plus 128Mi, the start peak, and the documented worst case.**
2. **Request = what the pod uses at rest.**
3. **Request = limit**, which with a CPU limit equal to the CPU request would be Kubernetes'
   Guaranteed class.

CPU (decisions 6 and A):

1. **No CPU limits; a request of the scenario's mean, at least 50m for a BEAM pod and 100m for the
   gateway.**
2. **Keep CPU limits.**
3. **A request of the mean while the pod starts.**
4. **100m for every BEAM pod.**

Memory for k3s and the system (decision B):

1. **`system-reserved` in the server's k3s configuration**, from the measured use.
2. **No reservation.**

ehos_platform's controllers (decision C):

1. **A memory limit by the same rule**, set in ehos-tools.
2. **No limits**, as today.

Where EHOS says a server is too small (decision E):

1. **`ehosctl install` and `upgrade` only**; the standing state, the advice and the refusal are
   #1736's.
2. **A standing warning here as well.**

The minimum CPU (not one of the plan's decisions):

1. **2 vCPUs, because the requests need them.**
2. **1 vCPU, the plan's 130% rule alone**, with lower CPU floors so that the requests fit.

## Decision outcome

Chosen: **a limit caps one pod**, **the measured peak for a request and the largest of four values
for a limit**, **no CPU limits with a floor for BEAM pods**, **`system-reserved` for k3s**, **limits
for the controllers**, and **the warning in `install` and `upgrade` only**. The user chose each of
them under #952 on 15 December 2026, before the measurement. The plan's decision 6 also set the
minimum CPU at 130% of the peak one-minute mean, rounded up to a whole vCPU, which gives 1 vCPU.
The user chose **2 vCPUs** instead when they accepted this record, on 16 December 2026, for the
reason in "The minimum server" below. That departs from decision 6.

### Three layers

What the chart and the server set for memory and CPU falls into three layers, each with one job.

1. **A request is what the scheduler holds for a pod.** It is the pod's measured peak, start
   included, so the scheduler places a pod only where the node has what it will use. When the node
   runs short, the kubelet evicts a pod above its request first, whatever its priority; priority
   decides within each group. The sum of the requests is what the minimum server holds.
2. **A limit is a safety cap for one pod.** It stops a pod that leaks or spikes before it takes the
   node's memory. Limits are not added up and promise nothing about the node: a node where every pod
   reaches its limit runs out. The requests, and on the reference installation the margin, are for
   that.
3. **The node's reserve is for k3s and the system.** k3s's API server, datastore and kubelet run
   outside any pod. With `system-reserved`, the scheduler no longer gives their memory to pods.

Past the minimum, a larger server is used vertically. A request stays fixed and measured. Capacity
settings that depend on the node's size, such as Traefik's connections, PostgreSQL's buffers and
the pools, grow with the node ([#2536](https://github.com/EmpoweredHouse/eh-os/issues/2536)). What
does not fit is reported and refused ([#1736](https://github.com/EmpoweredHouse/eh-os/issues/1736)).

### Memory

- **Request** = the pod's working set peak in runs 1 and 2, rounded up to the next 16Mi.
- **Limit** = the largest of: twice the request; the request plus 128Mi; the pod's start peak; the
  documented worst case, such as the MCP server's under load from `mix ehos.mcp.memory`.
- **PostgreSQL instances and the log store** are sized from their configuration (shared buffers,
  connections, retention), and measured beside it, since their working set grows with their data.
- **A short Job** that the sampler saw only once (`one_sample` in the file: the grants and reclaim
  Jobs, the upgrade check) is not sized from the measurement, which missed its peak. Its request
  and limit come from its own source, as the grants Job's 128Mi and 256Mi do today
  (`Ehos.Cluster.Room`), and the record of that source says why.
- **Run 3 checks the values.** Where run 3 is above runs 1 and 2, the value stays the one from runs 1
  and 2, so that run 3 stays a check. An EHOS pod that run 3 shows above its request (today
  `ehos-system/ehos-nats`, 17 MiB against a 16Mi request) has its request raised by one 16Mi step,
  with the reason beside the value in the chart. An application's pod is the application's own:
  ehos-ledger's in the environment that gets the MCP calls used 226 MiB in run 3, above the 208Mi
  its peak in runs 1 and 2 gives, and its request is in its `ehos.yaml`, not the chart. A
  one-sample Job that run 3 saw while it ran (the upgrade check at 65 MiB) confirms that its size must come from its source. At the node, the 30%
  margin covers run 3: its peak is under the derived one.

### CPU

- **No CPU limits** anywhere EHOS sets resources: the chart, its templates, and the operator's bus
  and egress proxies. A pod takes free CPU when the node has it. The request is still its share
  when the node is busy.
- **Request** = the pod's mean over the scenario. A BEAM pod requests at least 50m, the gateway at
  least 100m, since every BEAM role starts together on an upgrade
  ([#1984](https://github.com/EmpoweredHouse/eh-os/issues/1984)).
- **Each pod is ready within half its startup probe** during the upgrade in the scenario, on 2
  CPUs. A pod that is not has its request raised, with the reason beside the value.

### The reserve for k3s and the system

New servers run k3s with `system-reserved` memory from the measured use: k3s's derived peak is 857
MiB, and run 3 saw 868 MiB. The value is 1Gi, which covers both and leaves about 150 MiB for the
system's own services; the run on a real server measures those and confirms it. The reserve is
accounting for the scheduler, not a cap on k3s: without `enforce-node-allocatable` for it, k3s can
use more, and its memory grows with the objects and containers on the node. `docs/INSTALLING.md`
says how to add it to a server that runs.

### ehos_platform's controllers

cert-manager's controller, cainjector and webhook, trust-manager and CloudNativePG's operator get a
memory limit by the rule above, set in ehos-tools. Of the pods EHOS installs, they are the one group
that nothing bounds and nothing evicts. k3s's own metrics-server, which has no memory limit either,
is k3s's.

### The minimum server

The minimum is 130% of the measured node peak, for memory and for CPU, and the requests must fit in
it.

- **Memory: 4952 MiB** (1.3 × 3809 MiB), the memory the node reports. It replaces D-142's 6 GB
  floor. At the minimum, the node has about 3828 MiB to allocate: 4952 MiB less the 1Gi reserve and
  the kubelet's default eviction threshold of 100 MiB. By the rule above, the requests of the
  reference installation come to about 2864 MiB without the short Jobs: 1936 MiB for the 28 pod
  replicas beside the application, and 928 MiB if ehos-ledger's four environments requested their
  peaks, which its `ehos.yaml` decides. About 960 MiB is left. The databases sized
  from their configuration and the Jobs sized from their source are not in that sum yet; the
  chart's check computes it.
- **The margin is for the reference installation only.** It is not reserved: the scheduler gives
  the room that is left to any pod that requests it, and an application's requests take it.
  Production's quota alone allows 4Gi of requests. Once applications request that room, nothing is
  left above any request, and what the margin protects against comes back. Holding the
  environments' requests together to what the node has is #1736's.
- **CPU: 2 vCPUs.** By the 130% rule alone, 1.3 × 571m is 742m, which rounds up to 1 vCPU. The
  requests decide instead. EHOS's own pods, ehos_platform's controllers and k3s's add-ons request
  about one CPU together, with the floors above. On 1 vCPU, an application's pods and a deployment's
  grants Job do not fit, which is what
  [#892](https://github.com/EmpoweredHouse/eh-os/issues/892) found. The upgrade, the node's peak,
  also uses more than one core for about 10 seconds. So the minimum stays D-138's 2 CPUs,
  now for that reason, and nothing was measured on fewer. The other choice, 1 vCPU by the plan's
  rule alone, would need lower CPU floors than decision A's so that the requests fit.
- **Each ephemeral environment beyond the reference adds 220 MiB** on the node (run 3: 270 MiB,
  within the 30% margin of 286 MiB). An installation that keeps more environments needs that much
  more memory for each. Nothing holds this yet: it is the calculation #1736 makes.

`ehosctl install` and `upgrade` warn when the nodes' memory is below 4952 MiB or their CPUs below 2,
and go on, as D-138 and D-142 have it. They compare the memory the node has, not what it has to
allocate, since the reserve for k3s now comes out of the latter and is part of the minimum. Which
size each provider sells that passes is measured on a real server and written in
`docs/INSTALLING.md`. A server sold as 5 GB (4768 MiB) is below the minimum. One sold as 5 GiB
(5120 MiB) can report less than 4952 MiB, since the kernel keeps part of it. The warning names the
size to give the server, and on Oracle the command that gives it, as D-142's does.

### Where EHOS says a server is too small

Here, only in `ehosctl install` and `upgrade`. The standing state in the console and in `ehosctl`,
the advice to enlarge the server, and the refusal of an environment that does not fit are #1736's,
from one calculation over the requests and quotas that the cluster holds.

### One node

EHOS runs on one node. A second replica of a pod protects against the crash of that pod and keeps a
rollout without a gap. It never protects against the loss of the node, which stops every replica
together. A second replica also adds no throughput on one node: one BEAM pod already runs a
scheduler for each core. So a larger server is used vertically, through no CPU limits and capacity
settings that grow with the node, not through more replicas. The chart keeps its replicas (the
gateway, the relay and the MCP server at 2,
[D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)),
and the table on #952 shows what each replica costs. Redundancy across nodes is
[#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)'s.

### Consequences

- Good, because the minimum comes from a run that anyone can repeat, with its versions and host in
  the file, rather than from a sum of what the chart asked for.
- Good, because each request says what its pod uses at its peak, so the scheduler places a pod only
  where it fits, and the kubelet evicts a pod above its request before others.
- Good, because a pod with no CPU limit starts as fast as the node allows when every role restarts
  on an upgrade.
- Good, because k3s's own memory is no longer given to pods by the scheduler.
- Bad, because an upgrade that raises requests can preempt production pods on a full node. EHOS's
  own pods run at priority 1000000, production at 0 and an ephemeral environment at -1000
  ([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md),
  `deploy/charts/ehos/templates/priority-classes.yaml`). A new EHOS pod that does not fit evicts
  lower-priority pods to start: ephemeral pods first, but production pods when those do not free
  enough. Mitigation: the warning at the minimum; #1736's standing state, which shows how much room
  the node has before an upgrade.
- Bad, because a request protects a pod only against the kubelet's eviction. When the kernel runs
  out of memory before the kubelet acts, its OOM killer ranks processes by `oom_score_adj`, which
  Kubernetes sets from the pod's class and its request, and kills by that rank, not by who is above
  its request. A pod within its request can still be killed. Mitigation: the reserve for k3s and the
  kubelet's eviction threshold, so the kubelet acts first; on the reference installation, the
  margin.
- Bad, because priority does not protect EHOS's own pods from the kubelet's eviction. The kubelet
  evicts a pod above its request before any pod within its request, whatever their priorities. A
  workload that names its memory in `ehos.yaml` requests what it may use (D-143), so it is never
  above its request. An EHOS pod with a limit of twice its request is above it whenever load passes
  the reference scenario's, such as the MCP server under many assistants. On a node full by
  requests, it is evicted before such a workload, an ephemeral one included. Mitigation: none in
  this record. The requests are the reference's peaks, and #1736 holds the environments' requests
  to what the node has.
- Bad, because Traefik requests 64Mi and the internet can grow it toward its 512Mi limit, through the
  connections that
  [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)
  bounds. It runs as `system-cluster-critical`, so the kubelet never evicts it and evicts other pods
  above their requests instead, EHOS's own first by the item above. With D-142's budget gone,
  nothing counts that room in what the node holds. Mitigation: none in this record; Traefik's
  request, from its documented worst case, is for ehos-tools with the controllers' limits, or a
  risk accepted beside [#2533](https://github.com/EmpoweredHouse/eh-os/issues/2533).
- Bad, because with no CPU limits, a busy pod takes CPU from its neighbours down to their
  requests. A workload may request CPU up to its environment's quota, and EHOS's own pods request
  their means and floors. During an upgrade beside such a workload, EHOS's restarting pods get
  little more than their floors, and the confirmation below measured the upgrade on an otherwise
  idle node. Mitigation: the floors of 50m and 100m; the run on a real server, which can add a
  workload that uses its whole CPU request.
- Bad, because ehos_platform's controllers run as `system-cluster-critical`, so the kubelet never
  evicts them, and until ehos-tools gives them limits nothing bounds them. Mitigation: their limits
  by decision C, in the same plan.
- Bad, because the limits no longer add up to anything the node holds. A node where several pods
  grow to their limits at once runs out of memory, which D-142's budget was meant to prevent.
  Mitigation: the requests are measured peaks, and the limit of each pod is at most about twice
  what it used at its peak, or its documented worst case. The margin covers this only until
  applications request it, as "The minimum server" says.
- Bad, because the measurement is of a laptop: an Apple M6 under Docker, a k3d node, one
  application, a small team's traffic. The node's cgroup leaves out what a real server's system runs
  beside k3s. Mitigation: the run on an Oracle A1 server at the minimum, which agrees within the
  margin or moves the minimum; re-measuring before a release (`docs/releases.md`).
- Bad, because values move when EHOS changes, and run 3 was above runs 1 and 2 for 20 values.
  Mitigation: the chart's check turns red when a request drifts from the measurement in either
  direction, and a pod above its request in run 3 has its request raised with the reason.
- Bad, because the derived values come from a script outside the repository until
  [#2573](https://github.com/EmpoweredHouse/eh-os/issues/2573) moves it into the task. Mitigation:
  the script is on #2573, and the check reads the file's derived values only once the task writes
  them.
- Bad, because 2 vCPUs is not what the 130% rule gives, so the minimum CPU rests on the requests,
  not on use. Mitigation: the check holds the requests' sum, and #892 shows what 1 CPU does.
- Bad, because requests fail during a production rollout in the measurement. ehos-ledger failed 10
  to 18 of its 422 to 522 requests in each run, because it runs one replica: an application's own
  replicas, in its `ehos.yaml`, not the chart's. The data session failed 12 to 22 of 85 to 104,
  because a deployment ends the sessions to the application's database, by design, not because of
  the gateway's replicas. This record changes neither.
- Bad, because on one node, replicas do not protect against the loss of the node. Mitigation: none
  here; #2546.
- Neutral: the chart's replicas stay as D-214 and the chart have them.

### Confirmation

- In eh-os, `mix ehos.chart.check` gains a usage check, run by `mix check` and CI. It reads the
  chart's workloads and CNPG `Cluster` resources from `helm template`, and the operator's own specs
  from the functions that build them. It fails when a pod has no entry in the file, when a request
  is below the derived peak or above it by more than 16Mi, when a pod has no memory limit or has a
  CPU limit, and when the sum of the requests, with ehos_platform's and k3s's, passes what the
  minimum leaves after the reserve.
- `mix ehos.tofu.check` holds the new server's k3s configuration with `system-reserved`.
- In ehos-tools, ehos_platform's tests hold the warning's thresholds, 4952 MiB and 2 CPUs, and the
  controllers' limits.
- The run on an Oracle A1 server at the minimum agrees with the laptop within 30%, or the minimum
  follows the server.

## Pros and cons of the options

### A limit caps one pod

- Good, because each pod can have a limit that it can live with, at about twice what it uses.
- Bad, because nothing guarantees that the node holds every pod at its limit.

### Keep D-142's 4 GiB budget for the limits

- Good, because the node holds every pod at its limit.
- Bad, because the limits that give each pod room to spike, by the rule above, add up to about
  5.5 GiB for every pod but the application's, as D-142's own sum counts them.

### An 8 GB floor with a 6 GiB budget

- Good, because the limits come closer to a guarantee.
- Bad, because today's limits still pass it, and it makes the server a company must buy larger.

### Request = the measured peak

- Good, because the scheduler places a pod only where its peak fits, and the kubelet does not evict
  EHOS's pods first during a deployment while load stays within the reference's.
- Bad, because a pod reserves its peak all the time.

### Request = what the pod uses at rest

- Good, because more fits on the node.
- Bad, because EHOS's pods are above their requests during each deployment and are evicted first.

### Request = limit

- Good, because a pod at its request is never above it, so the kubelet evicts it after the pods
  that are; with a CPU limit too, it would be Guaranteed and killed by the kernel last.
- Bad, because every pod reserves its spike room, up to twice the memory, and has no room to spike.

### No CPU limits, with a floor

- Good, because starts and upgrades are not throttled.
- Bad, because a busy pod, an application's workload included, can slow its neighbours down to their
  requests.

### Keep CPU limits

- Good, because one pod cannot take the CPU from others beyond its limit.
- Bad, because throttling slows every start during an upgrade, when the probes wait.

### A request of the start mean

- Good, because the upgrade always has its CPU.
- Bad, because it reserves about 1.8 cores for a minute's work.

### 100m for every BEAM pod

- Good, because each start has more room.
- Bad, because it reserves about 1.3 cores on a 2-vCPU server.

### `system-reserved` for k3s

- Good, because the scheduler no longer fills the memory that k3s needs.
- Bad, because a server that runs today needs a change by hand to get it.

### No reservation

- Good, because nothing changes on a server.
- Bad, because the scheduler can fill the node while k3s needs memory, and the kernel kills
  processes.

### Limits for the controllers

- Good, because nothing on the node is both unbounded and never evicted.
- Bad, because a limit too low restarts a controller that the installation depends on.

### No limits for the controllers

- Good, because nothing changes in ehos-tools.
- Bad, because they stay the one group that nothing bounds and nothing evicts.

### The warning in `install` and `upgrade` only

- Good, because the calculation of what fits is written once, in #1736.
- Bad, because a node that becomes too small between upgrades is not warned of until #1736.

### A standing warning here as well

- Good, because the console says so at any time.
- Bad, because it is the same calculation as #1736's refusal, written twice.

## More information

Decided under [#952](https://github.com/EmpoweredHouse/eh-os/issues/952): the
[plan](https://github.com/EmpoweredHouse/eh-os/issues/952#issuecomment-7717430997) holds the
decisions the user chose, the [red team
report](https://github.com/EmpoweredHouse/eh-os/issues/952#issuecomment-7717429539) the findings
that shaped them (the upper bound in the check, the CPU floor, the measurement with the chart's
defaults, preemption and the kernel's OOM killer, the restart of EHOS in the scenario, limits from
the worst cases), and [phase 2's
comment](https://github.com/EmpoweredHouse/eh-os/issues/952#issuecomment-7744513061) the table. The
plan's red team covers the plan's decisions. The two reviews of this record's pull request added
the eviction order, how far the margin reaches, Traefik and CPU contention as consequences, and the
minimum CPU as a choice for the user, who chose 2 vCPUs. It supersedes
[D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md),
and replaces D-138's 2000m as the threshold of the warning with a reason of its own. The rest of
D-138 holds. The chart, the check, the reserve, ehos-tools' warning and limits, and the run on a real
server come in later phases of the same plan, and nothing of them is built when this record is
accepted.

Revisit when the run on a real server disagrees with the laptop by more than 30%, when a release's
re-measurement moves the node peak by more than the margin, when the number of environments grows
well past the reference's (k3s's memory grows with them), when EHOS runs on more than one node
(#2546), or when the requests' sum no longer fits 2 vCPUs.
