---
status: accepted
date: 2026-10-23
decision-makers: [Emil]
consulted: [D-77, D-84, "#892", "#253", "ehos-tools#431"]
---

# D-138 · An installation needs two CPUs to allocate, so Oracle's free tier holds one, and an install on less warns rather than refuses

*Amended by [D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md) (accepted, 29 October 2026, not built yet):* an installation needs 6 GB of memory as well as two
CPUs, `ehosctl install` and `upgrade` warn below either, and a chart test holds EHOS's own requests
to half of both, and its memory limits to what k3s leaves of the floor.

*To be amended by [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md) (proposed, 16 December 2026, not accepted yet):* it proposes that the 2 CPUs stay the minimum, now because the requests of EHOS, its controllers and k3s's add-ons need about one CPU, and the warning's threshold comes from that record rather than from #892.

## Context and problem statement

[D-84](0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md)
lets `up` take a server's size. It says twice that two installations share one free Oracle
tenancy: its context says "a second free installation in the same tenancy fits only if each takes
1 OCPU and 6 GB", and one of its benefits is that "two installations fit one Oracle tenancy
(`--ocpus 1 --memory-gb 6` each within the free tier)". Oracle's Always Free tier is 2 OCPUs and
12 GB of Ampere for the whole tenancy
([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
`docs/INSTALLING.md` and ehos-tools' golden path passed that advice on.

The second installation ran that way, and [#892](https://github.com/EmpoweredHouse/eh-os/issues/892)
shows what happens on 1 OCPU. The pods on the node request 960m of its 1000m:

- EHOS's own, about 660m: the governance plane, its database, a shared data instance and Traefik
  at 100m each; the operator, the log collector, the log store, OpenBao and the candidates'
  database instance (D-108) at 50m each;
  the egress proxy at 10m;
- k3s's CoreDNS and metrics-server, 100m each;
- the application, 100m.

A deployment's grants Job then cannot be scheduled. The Job's ten-minute deadline runs out while
its pod is Pending, and it is run again later, so the deployment waits at `Granting` for as long
as the node is full, and every step after it waits too. A rollout's second pod does not fit
either.

The server's size stays the operator's choice (D-84). What EHOS still has to settle is two things:
what size it tells an operator an installation needs, and what `ehosctl install` does on a cluster
smaller than that.

This record is written after the fact. [ehos-tools#431](https://github.com/EmpoweredHouse/ehos-tools/pull/431) (ehos_platform 0.11.0, ehosctl 0.25.0)
already warns below two CPUs, and ehos-tools' golden path already says one free installation. The
record states what they implement, and the options they passed over, so that the choice can be
reviewed.

## Decision drivers

1. **No installation that stalls in silence**: an operator learns of a server too small before an
   application's deployment stops progressing.
2. **An installation that runs stays upgradable**: nothing EHOS adds strands a server that serves
   applications today.
3. **Requests that say what EHOS needs**: under contention, each pod's request is its share of the
   CPU, and the scheduler's view of a full node stays true.
4. **One number, said once**: the size EHOS needs is stated where an operator chooses a server, and
   checked by the code that installs.

## Considered options

1. **Keep two 1-OCPU installations per free tenancy**, as D-84 has it.
2. **Two CPUs per installation, warned of**: `ehosctl install` and `upgrade` say so and go on when
   the cluster's nodes have less than 2000m of CPU to allocate.
3. **Two CPUs per installation, refused** by `install` and `upgrade` below 2000m.
4. **Refused by `install`, warned of by `upgrade`**: a new installation needs an override flag
   below 2000m; one that runs is only warned.
5. **Shrink the requests of EHOS's long-running pods** until a 1-OCPU server has room for an
   application, its Job and a rollout.
6. **Small requests for the short-lived pods alone**: the grants and reclaim Jobs, which #892
   stalls on, ask for a few millicores.

## Decision outcome

Chosen option: **"Two CPUs per installation, warned of"**, accepted by Emil on 23 October 2026.
It tells the operator, in the command they run, before anything stalls, and it refuses nothing.
Option 4 comes closest: it stops a new installation that is too small, at the cost of a flag and a
refusal that the sum over nodes cannot always justify.

- An installation is sized at 2 CPUs or more. On Oracle's Always Free tier that is the whole
  tenancy: one installation of `--ocpus 2 --memory-gb 12`, which is also `up`'s default. A
  second installation in the same tenancy is billed beyond the free tier on a Pay As You Go
  tenancy, and refused on one that is not.
- `ehosctl install` and `upgrade` ([ehos-tools#431](https://github.com/EmpoweredHouse/ehos-tools/pull/431))
  add up the CPU the cluster's nodes have to allocate. Below 2000m they print a warning naming
  #892 and the command that gives the server 2 OCPUs, and go on.
- A deployment that waits for room says so: `GrantsUnschedulable` or `ReclaimUnschedulable`, with
  the scheduler's reason ([#935](https://github.com/EmpoweredHouse/eh-os/pull/935)). The warning
  comes before a stall; the status says why if one happens anyway.
- The fix for a server too small is `ehosctl server up --ocpus 2 --memory-gb 12` on Oracle. `up`
  keeps a size it was given (D-84), so `--ocpus 2` alone leaves a 6 GB server at 6 GB. The
  warning ehos_platform 0.11.0 prints, and `docs/INSTALLING.md`'s troubleshooting row, name only
  `--ocpus 2` until [ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446).
- This amends D-84 in both places that say two installations share a free tenancy. The rest of
  D-84 is unchanged: the size is given in the provider's own terms, kept, and changed in place.

### Consequences

- Good, because the operator is told at install time, rather than finding a deployment that waits
  with a status that says only "running".
- Good, because a 1-CPU installation that runs today can still be upgraded, including the upgrade
  that brings the warning and #935's status.
- Good, because EHOS's requests stay what EHOS needs, so the scheduler's reasons stay true.
- Bad, because a warning can be ignored, and an installation can still stall on 1 CPU. Mitigation:
  #935's status names the cause, and `docs/INSTALLING.md`'s troubleshooting table gives the fix.
- Bad, because the check adds up allocatable CPU over all nodes, so it says nothing about how pods
  fit: two 1-CPU nodes pass with 2000m and can still stall. Mitigation: #935's status. EHOS's own
  servers are one node each (D-77).
- Bad, because whoever followed D-84's advice runs two 1-OCPU installations in one tenancy, and the
  fix takes that tenancy past its free 2 OCPUs. Mitigation: move one installation to another
  tenancy or provider before resizing the other. `ehosctl server down` removes a server with its
  disk and every database on it, and there are no backups yet
  ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)), so it is for an installation
  whose data nobody needs. On a Pay As You Go tenancy, otherwise, the second 2-OCPU server is
  billed. A resize refused after the server has stopped leaves it stopped: start it from the
  provider's console, or run `up` again with the size it had (`docs/INSTALLING.md`).
- Bad, because a free Oracle tenancy no longer holds a test beside a trial, which was
  [#253](https://github.com/EmpoweredHouse/eh-os/issues/253)'s reason for sizes. Mitigation: AWS,
  GCP and OVHcloud size each server apart, and a second Oracle server is billed only for what is
  beyond the free tier.
- Bad, because the 2000m is set in ehos-tools while what it stands for, the chart's requests, is set
  in eh-os, and nothing holds them together (#952).
- Bad, because memory is not checked: `--ocpus 2 --memory-gb 2` passes, and memory, unlike CPU,
  cannot be squeezed ([ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446)). Every provider's default size has enough.
- Neutral: 2000m is a floor, not a comfortable size. EHOS and k3s's add-ons request about 860m; the
  rest is shared by applications, their Jobs, a rollout's second pod, and k3s's own control plane,
  which k3s runs without reserving CPU for it. A kubelet that reserves CPU would bring a 2-CPU
  node under 2000m allocatable, and the warning would then be wrong; k3s's defaults reserve none.

### Confirmation

- In ehos-tools, `packages/ehos_platform/test/ehos_platform/install_test.exs` holds the warning at
  1, 1930m, 2, "1 1" and no answer; mutating the threshold to 1930m or less, or above 2000m,
  turns it red (ehos-tools#431).
- In eh-os, the `GrantsUnschedulable` and `ReclaimUnschedulable` conditions are held by #935's
  tests.
- `docs/INSTALLING.md` states one free installation of 2 OCPUs from
  [#948](https://github.com/EmpoweredHouse/eh-os/pull/948) on; until then it still gives D-84's
  two installations of `--ocpus 1 --memory-gb 6`. No test holds that text.

## Pros and cons of the options

### Keep two 1-OCPU installations per free tenancy

- Good, because two installations cost nothing on Oracle.
- Bad, because 960m of the node's 1000m is requested before the first deployment's grants Job, so
  that Job is not scheduled (#892). The advice leads straight into the stall.

### Two CPUs per installation, warned of

- Good, because it names the cause and the fix before anything stalls, and blocks nothing.
- Bad, because it can be ignored, and the sum over nodes can pass a cluster that stalls; #935's
  status is the backstop for both.

### Two CPUs per installation, refused

- Good, because no installation on too small a cluster comes up.
- Bad, because `upgrade` would refuse a 1-CPU installation that runs today, including the upgrade
  that brings #935's status, until the server is resized. A resize restarts the server, and when to
  do that is the operator's choice (D-84).
- Bad, because the sum over nodes can refuse a cluster that would run, or one serving a single small
  application.

### Refused by `install`, warned of by `upgrade`

- Good, because a new installation too small is stopped before anything runs on it, and nothing
  that runs is stranded.
- Bad, because it needs an override flag, which `install` does not have today, for a cluster the sum
  misjudges or an installation meant only to try the console.
- Bad, because `install` also reinstalls an installation that runs (`ehosctl install --version`
  for a new token), so it would refuse that too unless it tells a reinstall from a first one.

### Shrink the requests of EHOS's long-running pods

- Good, because a free tenancy could again hold two installations.
- Bad, because a request is a pod's share of the CPU under contention. Understated requests let
  the scheduler pack a node that is busy, and the console and the operator slow down under load
  with nothing saying why.
- Bad, because 300m of the 960m is not EHOS's to shrink: k3s's CoreDNS and metrics-server, and the
  application's own.

### Small requests for the short-lived pods alone

- Good, because #892 stalls on the grants Job, which would then fit in the 40m left.
- Bad, because a rollout's second pod, 100m, still does not fit, unless rollouts stop the old pod
  first and the application is down for every rollout.
- Bad, because the next application, or the next environment, does not fit either: it moves the
  stall rather than removing it.

## More information

Decided under [#892](https://github.com/EmpoweredHouse/eh-os/issues/892): #935 is the "say why"
half and [ehos-tools#431](https://github.com/EmpoweredHouse/ehos-tools/pull/431) the "make room" half.
`docs/INSTALLING.md` follows this record in [#948](https://github.com/EmpoweredHouse/eh-os/pull/948), and ehos-tools'
`docs/golden-path.md` in ehos-tools#431. D-84 points here from under its title and in the index.

Revisit when EHOS's own requests change by more than a few hundred millicores (#952), when memory
is checked ([ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446)), or when a server under 2 CPUs is shown to run an application's
deployment through grants and a rollout.
