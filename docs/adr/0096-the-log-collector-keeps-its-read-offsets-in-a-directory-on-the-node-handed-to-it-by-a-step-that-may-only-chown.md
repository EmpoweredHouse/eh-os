---
status: accepted
date: 2026-10-13
decision-makers: [Emil]
consulted: [D-93, D-94, the reviews of #430 and #431]
---

# D-96 · The log collector keeps its read offsets in a directory on the node, handed to it by a step that may only change its owner

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
its consequence that the collector "runs read-only as a non-root user with the `hostPath`
read-only", and its confirmation that "its `hostPath` is read-only".

## Context and problem statement

The collector reads each pod's log file on its node (D-93). As Stage 15's step 2 built it, it kept
no record of how far it had read. A restarted collector started at the end of every file, so
whatever pods wrote while it was down was lost
([#430](https://github.com/EmpoweredHouse/eh-os/issues/430)). That covers an EHOS upgrade that
changes its configuration, an out-of-memory kill and a node's reboot. It is often the last lines of
a pod that was crashing, which are the lines someone wants.

The collector's own `file_storage` keeps those offsets. The offsets must outlive the collector's
pod, since an upgrade replaces it, so they must sit on the node. That means a writable `hostPath`.
The kubelet creates such a directory owned by root, and the collector runs as uid 10001 with every
capability dropped. Something has to hand the directory to that user, and only root can.

## Decision drivers

1. **What a pod wrote is collected, even across the collector's restarts.**
2. **The most privileged reader EHOS ships stays non-root and read-only** wherever it can (D-93).
3. **No step needs EHOS's private image or restarts with every EHOS release.** A collector that
   restarts on each upgrade is what driver 1 is about.
4. **Standard parts.** The collector's own extension, no code of EHOS's.

## Considered options

1. **A writable `hostPath`, handed over by an init step that runs as root with only `CAP_CHOWN`.**
2. **An `emptyDir`.** No root and no `hostPath`, but it outlives only a container's restart, not
   the pod's replacement, so an upgrade still loses lines.
3. **Run the collector as root.** No init step, but driver 2 is lost for the whole process.
4. **Prepare the directory with the node.** For example, cloud-init creates
   `/var/lib/ehos/...` owned by 10001. That covers only servers EHOS makes, not a cluster a client
   brings, and couples the chart to the node's provisioning.
5. **Keep no offsets, as before.** Lines written while the collector is down are lost.

## Decision outcome

Chosen option: **"A writable `hostPath`, handed over by an init step that runs as root with only
`CAP_CHOWN`"** (accepted by the user, 13 October 2026). It is the only option that keeps offsets across an upgrade (driver 1) on
any cluster, and it confines root to one command that can do one thing (driver 2).

- **The directory** is `/var/lib/ehos/<release>-telemetry-collector` on each node (`DirectoryOrCreate`),
  mounted at `/var/lib/otelcol`. `file_storage` keeps the offsets there, compacts them at start,
  and remakes a database a power cut left unreadable (`recreate`).
- **The init step** runs busybox, pinned by digest under `telemetry.collector.stateOwnerImageName`:
  - `chown 10001:10001 /var/lib/otelcol`, not recursive;
  - as uid 0, with every capability dropped but `CHOWN`;
  - no privilege escalation, a read-only root filesystem, the pod's seccomp profile.

  It does not run EHOS's image, which is private and would restart the collector with every EHOS
  release (driver 3). Both images are public, so the collector's pods carry no pull credential, and
  no node gains the right to read EHOS's.
- **`file_log`** reads a file it knows from where it stopped, and one it does not from its start.
  Rotated files that are not yet compressed are read too, since a file the kubelet rotated during
  an outage would otherwise be lost; one being compressed is not. A batch the memory limiter refuses is tried again with no time
  limit.
- **The `/var/log/pods` mount stays read-only.**

### Consequences

- Good, because a restart, an upgrade or a reboot loses no line written while the collector was
  down, as long as its file is still on the node. The cluster test
  (`test/cluster/telemetry_test.exs`) writes a line while the collector is down, collects it once
  it is back, and finds a line read before the stop exactly once.
- Bad, because an offset moves when a line enters the collector's pipeline, not when the store has
  it. Lines still in its batch or its exporters' queues are lost:
  - when it stops;
  - when the store has been down longer than an exporter retries, five minutes.

  Keeping those queues on the node too is [#450](https://github.com/EmpoweredHouse/eh-os/issues/450).
- Bad, because a container running as root with `CAP_CHOWN` starts in `ehos-system` on every node
  at every collector start. Mitigation: it runs one command on one path the kubelet resolved, which
  is not recursive, and it can do nothing else. Planting a link at that path first needs root on
  the node.
- Bad, because a compromised collector can fill `/var/lib` on its node. On k3s that is usually the
  filesystem holding the images and `/var/log`. A `hostPath` is not counted against the pod's
  ephemeral storage, so the kubelet would evict other pods first. No mitigation in the chart: a
  `hostPath` has no quota. It needs a compromised collector, which D-94 already accepts reads both
  tenants.
- Bad, because a first start without offsets reads every log file on the node from its start: each
  container's current file and its last rotated one, 10 MiB each on k3s. That happens at a fresh
  install, when the node's directory is lost, and at the first upgrade from a collector that kept
  none. Lines read again are duplicated in the store and at the destination.
- Bad, because a database `recreate` remade leaves the unreadable one beside it as a `.backup`
  file, which nothing removes. It takes a power cut to make one.
- Neutral: the collector's process is unchanged: uid 10001 in group 0, every capability dropped, a
  read-only root filesystem.

### Confirmation

- The chart's tests assert the init step's image by digest, its command, its capabilities (`CHOWN`
  alone), the `hostPath` and its mount, `file_storage` with `recreate`, and `/var/log/pods`
  read-only.
- The cluster test above. Without `storage: file_storage`, the line read before the stop is read
  again and the test fails.

## Pros and cons of the options

### A writable `hostPath`, handed over by an init step with `CAP_CHOWN`

- Good, because offsets survive anything but losing the node's disk, on any cluster.
- Bad, because of the root step and the writable directory, as above.

### An `emptyDir`

- Good, because nothing runs as root and nothing on the node is written.
- Bad, because an upgrade replaces the pod and loses the offsets, which is the case #430 is about.

### Run the collector as root

- Good, because it is one container.
- Bad, because the process that parses every workload's lines would run as root.

### Prepare the directory with the node

- Good, because nothing in the cluster runs as root.
- Bad, because it holds only on servers EHOS makes, and a cluster a client brings would have no
  offsets.

### Keep no offsets

- Good, because nothing changes.
- Bad, because every restart loses lines, often the ones that matter.

## More information

Decided under [#430](https://github.com/EmpoweredHouse/eh-os/issues/430), a follow-up of Stage 15's
step 2 ([#428](https://github.com/EmpoweredHouse/eh-os/issues/428)).

Revisit if the collector gains a way to own its directory without root, if Kubernetes gives
`hostPath` volumes an owner, or if installations start their nodes from an image EHOS controls.
