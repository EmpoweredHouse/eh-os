---
status: proposed
date: 2026-12-31
decision-makers: [Emil]
consulted: [D-138, D-143, D-241, "#952", "#1736", "#1984", "#3081"]
---

# D-271 · A part of EHOS with two or more replicas is rolled one pod at a time with no extra pod, and a part with one replica keeps its extra pod

## In short

When EHOS is upgraded, each part of it starts a new copy before it stops the old one. On a small
server with one node, these new copies need more processor time than the server has free. The
server then stops applications to make room, and a production application can be down for some
minutes. With this decision, a part of EHOS that runs two copies replaces them one at a time, with
no extra copy. A part that runs one copy still starts the new copy first, so the console and the
sign-in of applications never stop. An upgrade then needs less than half the room it needed before.

## Context and problem statement

On 31 December 2026 an upgrade of ehos.empowered.house, one node with 2000m of CPU to allocate,
stopped the pods of an application in production and in staging, and the application answered 502
for about 4 minutes ([#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081), whose comment
holds the times read from the cluster).

EHOS's pods run at the priority class `ehos-platform`, 1000000, with `PreemptLowerPriority`; every
workload of an environment that is not ephemeral runs at 0
([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
No Deployment of the chart named a rolling update of its own, so Kubernetes' default held:
`maxSurge: 25%` and `maxUnavailable: 25%`, which for one or two replicas is one extra pod and none
unavailable. An upgrade changes the image of every Deployment that runs EHOS's release, and Helm
applies them together, so every part surged at once: 353m of CPU, with 228m free. The scheduler
took the rest from two workloads' pods, whose new pods could not take it back from EHOS's until the
rollout ended and they started again on a busy node.

[D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)
named this risk among its consequences, with the warning at the minimum and #1736's standing state
as its mitigations. Neither keeps room for a rollout.

## Decision drivers

1. EHOS's console, its API and the sign-in of every application do not stop during an upgrade.
2. A production workload is not stopped by an upgrade on a server that has room for EHOS at rest
   and a little more.
3. It holds on one node and on several, with no setting an installer must choose.
4. The CPU requests stay what D-241 measured, with its start floors (#1984).

## Considered options

1. No extra pod for any Deployment (`maxSurge: 0`, `maxUnavailable: 1`).
2. No extra pod for a Deployment with two or more replicas; one extra pod, and none unavailable,
   for a Deployment with one replica.
3. Room for a rollout kept in the environments' quotas.
4. A priority class that does not preempt, for EHOS's pods.
5. Lower CPU requests.
6. The installation guide only.

## Decision outcome

Chosen option: **2**, chosen by Emil on 31 December 2026 under #3081, because it is the only option
that keeps every part of EHOS up and still takes most of the extra room away.

- Every Deployment of the chart that rolls its pods names its strategy. With two or more replicas:
  `maxSurge: 0`, `maxUnavailable: 1`. With one: `maxSurge: 1`, `maxUnavailable: 0`. The chart's
  helper `ehos.rollingUpdate` writes it from the replicas, so a value that changes the replicas
  changes the strategy with it.
- With the chart's defaults the gateway, the relay and the MCP server roll one pod at a time. The
  governance plane, the operator, the keeper and the two proxies keep their extra pod.
- The Deployments that already use `Recreate`, OpenBao and the log stores, keep it: they stop while
  their new pod starts, as before.
- The extra room a rollout of EHOS takes falls from 353m of CPU to 153m, and from 576 MiB of memory
  to 336 MiB, with the chart's defaults.

### Consequences

- Good, because a server with 153m of CPU and 336 MiB of memory free beside EHOS's requests is
  upgraded without a workload stopped. ehos.empowered.house had 228m and about 3 GiB.
- Good, because nothing of EHOS's stops that did not stop before.
- Good, because on several nodes it changes nothing a person sees: a part runs on one replica of two
  for some seconds, which its disruption budget already allows.
- Bad, because the gateway, the relay and the MCP server run on one replica while the other one
  starts: half their capacity, and no second pod if that one fails. Measured on #3081's upgrade, a
  new pod took 20 to 80 s to be ready.
- Bad, because a server with less room free still stops workloads. The minimum server of D-241
  holds the reference application with 8 MiB of memory left, so a rollout there still takes 336 MiB
  from a workload. Mitigation: the installation guide says what to keep free; a bound over all
  environments together, which would keep that room, is #1736's.
- Bad, because the operator's own pods in the environments (the egress and bus proxies, the grants
  Jobs) start again after an upgrade at the workloads' priority. They preempt no workload, but they
  take room a stopped workload's pod waits for.
- Neutral: an application's own rollout keeps `maxSurge: 1`, `maxUnavailable: 0` (D-143); this
  record is about EHOS's pods.

### Confirmation

- `mix ehos.chart.check`'s usage check (`Ehos.Dev.Chart.Usage`) refuses a Deployment of the chart
  with two or more replicas that adds a pod in a rollout, and a rolling Deployment with one replica
  that stops it, Kubernetes' default counted where a Deployment names none. It says the extra room
  a rollout takes. The chart's test `tests/rollout_test.yaml` holds the helper.
- The cluster test `Ehos.Cluster.RolloutRoomTest` (the load tier) fills the node to the rollout's
  room and a little more, restarts every rolling Deployment of the chart at once, and holds that no
  pod is preempted and the filling pod keeps running.

## Pros and cons of the options

### No extra pod for any Deployment

- Good, because a rollout needs no room at all.
- Bad, because each part with one replica stops from the end of its old pod to the readiness of
  its new one: the governance plane, which serves the console, the API and the sign-in of every
  application, for 1 to 2.5 minutes as measured; the operator for about 30 s.
- Bad, because on several nodes it stops those parts for no gain.

### No extra pod with two or more replicas, one extra pod with one replica

- Good, because no part of EHOS stops, and the extra room falls by more than half.
- Bad, because it does not remove the extra room, and the parts with two replicas lose their second
  one for a moment.

### Room for a rollout kept in the environments' quotas

- Good, because it would remove the preemption on a server that keeps the room.
- Bad, because each environment's quota is its own; a bound over all of them is #1736, not done.
- Bad, because deployments are refused sooner.

### A priority class that does not preempt

- Bad, because on a full node the rollout waits, and Helm's wait fails the upgrade.
- Bad, because a pod of EHOS's evicted for memory may then not get its room back, which D-143 is
  there to prevent. A class only for the extra pod is not possible: the new pod has the same spec
  as the steady one.

### Lower CPU requests

- Bad, because D-241 measured them, with floors so that every role starts together on an upgrade
  (#1984). Nothing measured supports less.

### The guide only

- Bad, because production workloads keep stopping on each upgrade.

## More information

Decided under [#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081). Revisit when #1736
bounds what all environments together ask for, or when EHOS runs on several nodes by default
([#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)).
