---
status: proposed
date: 2026-12-31
decision-makers: [Emil]
consulted: [D-138, D-143, D-241, "#952", "#1736", "#1984", "#3081"]
---

# D-271 · EHOS's pods wait for room rather than evict an application's pod, and a part with two or more replicas is rolled one pod at a time

## In short

When EHOS is upgraded, each part of it starts a new copy before the old copy stops. On a small
server, these new copies need more processor time than the server has free. Until now, the server
then stopped applications to make room, and a production application could be down for some
minutes. With this decision, a new copy of EHOS waits for free room and stops no application. While
it waits, the old copy keeps working, so the console and the sign-in of applications do not stop. A
part that runs two copies replaces them one at a time, so it needs no extra room. On a full server,
the upgrade waits until there is room.

## Context and problem statement

On 31 December 2026 an upgrade of ehos.empowered.house, one node with 2000m of CPU to allocate,
stopped the pods of an application in production and in staging, and the application answered 502
for about 4 minutes ([#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081), whose comments
hold the times read from the cluster).

EHOS's pods ran at the priority class `ehos-platform`, 1000000, with `PreemptLowerPriority`; every
workload of an environment that is not ephemeral runs at 0
([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
No Deployment of the chart named a rolling update of its own, so Kubernetes' default held: one
extra pod for one or two replicas. An upgrade changes the image of every Deployment that runs
EHOS's release, and Helm applies them together, so every part surged at once: 353m of CPU, with
228m free. The scheduler took the rest from two workloads' pods, which could not take it back from
EHOS's until the rollout ended and they had started again on a busy node.

[D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)
named this risk among its consequences, with the warning at the minimum and #1736's standing state
as its mitigations. Neither keeps room for a rollout.

A rollout with no extra pod (`maxSurge: 0`) does not remove the need for room. Kubernetes 1.37's
Deployment controller makes the new pod as soon as the old one starts to terminate, and the
scheduler counts the old pod's requests until it is gone: 5 to 25 s for the gateway. A new pod that
may preempt does so at once. A Deployment has no field to wait for the old pod
(`podReplacementPolicy`, KEP-3973, is not in 1.37), and only `Recreate` waits, by stopping every
pod first.

## Decision drivers

1. An upgrade of EHOS stops no application.
2. EHOS's console, its API and the sign-in of every application do not stop during an upgrade.
3. It holds on one node and on several, with no setting an installer must choose.
4. The CPU requests stay what D-241 measured, with its start floors (#1984).

## Considered options

1. EHOS's pods that a rolling update makes run at a class just below EHOS's own that preempts
   nothing; a Deployment of two or more replicas rolls one pod at a time with no extra pod, and one
   of one replica keeps its extra pod.
2. No extra pod for a Deployment of two or more replicas, the class unchanged.
3. No extra pod for any Deployment, the class unchanged.
4. `Recreate` for every Deployment.
5. Room for a rollout kept in the environments' quotas.
6. Lower CPU requests.
7. The installation guide only: the room to keep free, and a warning in `ehosctl upgrade`.

## Decision outcome

Chosen option: **1**, chosen by Emil on 31 December 2026 under #3081, because it is the only option
that stops neither an application nor EHOS. Option 2 was chosen first, and set aside the same day
when the reviews showed that the old pod's termination needs the same room. The reviews of option
1 then showed that a part that stops before its new pod starts must keep the class that preempts,
or it can stay down; option 1 is that refinement.

- A new class, `ehos-platform-waits`: value 999999, `preemptionPolicy: Never`. Every Deployment of
  the chart that rolls its pods names it: its new pod is made beside the old one, and needs room
  the old one still holds. The scheduler still places such a pod before any workload, but evicts
  nothing for it. A class's `preemptionPolicy` cannot change once made, so `ehos-platform` stays
  as it was.
- Every pod made only once its old one is gone keeps `ehos-platform`, 1000000, which preempts: the
  databases (CloudNativePG's `Cluster`s), OpenBao and the log stores (`Recreate`), NATS (a
  StatefulSet) and the log collectors (DaemonSets). Such a pod needs no more room than it held.
  Its higher value puts it before a rolling pod that waits, so it gets that room back first, and it
  evicts a workload's pod that took the room meanwhile, as before. Without it, such a part could
  stay down while a waiting pod held its room.
- Every Deployment of the chart that rolls its pods names its strategy, from its replicas, through
  the chart's helper `ehos.rollingUpdate`. With two or more: `maxSurge: 0`, `maxUnavailable: 1`.
  With one: `maxSurge: 1`, `maxUnavailable: 0`. With the chart's defaults the gateway, the relay and
  the MCP server roll one pod at a time; the governance plane, the operator, the keeper and the two
  proxies keep their extra pod.
- The extra room a rollout takes, with the chart's defaults: 153m of CPU and 336 MiB of memory, for
  the extra pods of the parts with one replica.

### Consequences

- Good, because the extra pods of an upgrade stop no application, whatever the room on the node.
- Good, because a part of EHOS whose new pod waits keeps its old pod serving, and a part that
  stops before its new pod starts gets its room back: nothing of EHOS's stops longer than before.
- Good, because a part with two replicas needs no extra room: its new pod waits a few seconds for
  the old pod's.
- Bad, because on a node without 153m of CPU and 336 MiB of memory free, the new pods of the parts
  with one replica wait until there is room. `ehosctl upgrade` waits 10 minutes for Helm, then
  fails; the rollout goes on by itself once there is room. Meanwhile the parts that did roll run the
  new release beside parts of the old one, longer than a rollout lasts. Mitigation: the guide says
  what room to keep and what to do; a warning in `ehosctl upgrade` before it starts is
  [EmpoweredHouse/ehos-tools#1998](https://github.com/EmpoweredHouse/ehos-tools/issues/1998); a
  bound over all environments together, which would keep the room, is #1736's.
- Bad, because a pod of a rolling Deployment that is gone outside a rollout, evicted for memory or
  deleted, also no longer evicts a workload to start again. Its room is usually still free, since
  it held it; a workload's pod that started meanwhile can take it, and the part then waits, while
  its other replicas serve where it has any. For these parts, D-143's "EHOS first" becomes an order
  in the scheduler's queue, not a right to evict.
- Bad, because the gateway, the relay and the MCP server run on one replica while each of their two
  pods is replaced, 20 to 80 s each time as measured on #3081's upgrade: half their capacity, and
  their limits per pod (the gateway's tunnels and connections per client, the MCP server's calls)
  are those of one pod. A release whose new pod never becomes ready leaves them on one pod until
  it is rolled back, where before both old pods served.
- Bad, because a pod made once its old one is gone still preempts, when a workload's pod took its
  room in the moment between the two. In an upgrade, that is OpenBao, a log store, NATS, a log
  collector or a database instance, and a workload's pod that waited for room at that moment.
- Neutral: an application's own rollout keeps `maxSurge: 1`, `maxUnavailable: 0` (D-143).

### Confirmation

- The chart's tests `tests/priority_test.yaml` (every rolling Deployment names
  `ehos-platform-waits`, which preempts nothing; every recreated Deployment, StatefulSet, DaemonSet
  and database `ehos-platform`) and `tests/rollout_test.yaml` (the helper).
- `mix ehos.chart.check`'s usage check (`Ehos.Dev.Chart.Usage`) refuses a Deployment of the chart
  with two or more replicas that adds a pod in a rollout, and a rolling Deployment with one replica
  that stops it, Kubernetes' default counted where a Deployment names none. It says the room a
  rollout takes.
- The cluster tests `Ehos.Cluster.PriorityTest`, and `Ehos.Cluster.RolloutRoomTest` (the load
  tier): with half the rollout's room free, a restart of every rolling Deployment at once leaves a
  new pod of EHOS's waiting, keeps a pod ready in each, and preempts nothing; once the room is back,
  the rollout ends. It does not restart the parts that stop first.

## Pros and cons of the options

### A class that preempts nothing for rolling pods, and one pod at a time for two or more replicas

- Good, because no extra pod of an upgrade stops an application, and nothing of EHOS's stops
  longer than before.
- Bad, because an upgrade can wait for room, and an evicted pod of EHOS's no longer pushes a
  workload out.

### No extra pod for two or more replicas, the class unchanged

- Good, because it is the smallest change.
- Bad, because the new pod is made while the old one terminates, and it preempts for that room: the
  peak is the 353m of before.

### No extra pod for any Deployment, the class unchanged

- Bad, because it has the same peak, and each part with one replica stops: the governance plane,
  which serves the console, the API and the sign-in of every application, for 1 to 2.5 minutes as
  measured.

### `Recreate` for every Deployment

- Good, because no new pod is made before the old ones are gone.
- Bad, because every part of EHOS stops while its new pod starts, the governance plane included.

### Room for a rollout kept in the environments' quotas

- Good, because it would let a rollout preempt nothing on a server that keeps the room.
- Bad, because each environment's quota is its own; a bound over all of them is #1736, not done.

### Lower CPU requests

- Bad, because D-241 measured them, with floors so that every role starts together on an upgrade
  (#1984). Nothing measured supports less.

### The guide only

- Bad, because production applications keep stopping on a server without the room, as
  ehos.empowered.house is today.

## More information

Decided under [#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081). Revisit when a
Deployment can wait for its old pods to terminate (KEP-3973), when #1736 bounds what all
environments together ask for, or when EHOS runs on several nodes by default
([#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)).
