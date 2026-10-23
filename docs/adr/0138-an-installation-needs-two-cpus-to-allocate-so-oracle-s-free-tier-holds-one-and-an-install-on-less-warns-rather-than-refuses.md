---
status: proposed
date: 2026-10-23
decision-makers: []
consulted: [D-77, D-84, "#892", "#253", "ehos-tools#431"]
---

# D-138 · An installation needs two CPUs to allocate, so Oracle's free tier holds one, and an install on less warns rather than refuses

## Context and problem statement

[D-84](0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md)
lets `up` take a server's size, and counts as one of its benefits that "two installations fit one
Oracle tenancy (`--ocpus 1 --memory-gb 6` each within the free tier)". Oracle's Always Free tier
is 2 OCPUs and 12 GB of Ampere for the whole tenancy
([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
`docs/INSTALLING.md` and ehos-tools' golden path passed that advice on.

The second installation ran that way, and [#892](https://github.com/EmpoweredHouse/eh-os/issues/892)
shows what happens on 1 OCPU:

- The installation's own pods request 960m of the node's 1000m: CoreDNS, metrics-server, Traefik,
  the governance plane, its database, a shared data instance and the application.
- An application's grants Job then never schedules, and neither does the second pod a rollout
  starts.
- The deployment waits at `Granting`, and every step after it waits too.

The server's size is the operator's to choose (D-84). What EHOS still has to settle is two things:
what size it tells an operator an installation needs, and what `ehosctl install` does on a cluster
smaller than that.

## Decision drivers

1. **No installation that stalls in silence**: an operator learns of a server too small before an
   application's deployment waits for good.
2. **An installation that runs stays upgradable**: nothing EHOS adds strands a server that serves
   applications today.
3. **Requests that say what EHOS needs**: the scheduler's view of the node stays true, so a full
   node shows as full.
4. **One number, said once**: the size EHOS needs is stated where an operator chooses a server, and
   checked by the code that installs.

## Considered options

1. **Keep two 1-OCPU installations per free tenancy**, as D-84 has it.
2. **Two CPUs per installation, warned of**: the free tier holds one installation of 2 OCPUs.
   `ehosctl install` and `upgrade` say so and go on when the cluster's nodes have less than 2000m
   of CPU to allocate.
3. **Two CPUs per installation, refused**: as option 2, but `install` and `upgrade` stop below
   2000m.
4. **Shrink EHOS's own CPU requests** until a 1-OCPU server has room for an application, its Job
   and a rollout.

## Decision outcome

Chosen option: **"Two CPUs per installation, warned of"**. It is the only option that tells the
operator before anything stalls and still leaves every running installation upgradable. Options 1
and 4 hide the shortage; option 3 would refuse the upgrade that brings a fix.

- An installation is sized at 2 CPUs or more. On Oracle's Always Free tier that is the whole
  tenancy: one installation, `--ocpus 2 --memory-gb 12`, which is also `up`'s default. A second
  installation in the same tenancy is billed (Pay As You Go) or fails for capacity.
- `ehosctl install` and `upgrade` ([ehos-tools#431](https://github.com/EmpoweredHouse/ehos-tools/pull/431),
  ehos_platform 0.11.0) add up the CPU the cluster's nodes have to allocate. Below 2000m they
  print a warning that names #892 and the command that gives the server 2 OCPUs, and then go on.
- A deployment that waits for room says so: `GrantsUnschedulable` or `ReclaimUnschedulable`, with
  the scheduler's reason ([#935](https://github.com/EmpoweredHouse/eh-os/pull/935)). The warning
  comes before anything stalls, and the status says why if it stalls anyway.
- This amends D-84: the sentence "two installations fit one Oracle tenancy" no longer holds. The
  rest of D-84, the size in the provider's own terms, kept, and changed in place, is unchanged.

### Consequences

- Good, because the operator is told at install time, in the command they run, rather than finding
  a deployment that waits with a status that says only "running".
- Good, because a 1-CPU installation that runs today can still be upgraded, the upgrade that
  carries the warning and #935's status included.
- Good, because EHOS's requests stay as they are, so `kubectl describe node` and the scheduler's
  reasons stay true.
- Bad, because a warning can be ignored, and an installation can still stall on 1 CPU. Mitigation:
  #935's status names the cause, and `docs/INSTALLING.md`'s troubleshooting table gives the fix,
  `ehosctl server up --ocpus 2`.
- Bad, because a free Oracle tenancy no longer holds a test beside a trial, which was
  [#253](https://github.com/EmpoweredHouse/eh-os/issues/253)'s reason for sizes. Mitigation: a
  second installation on a Pay As You Go tenancy costs only what is beyond the free tier, and AWS,
  GCP and OVHcloud size each server apart.
- Neutral: the 2000m threshold counts EHOS's roughly 1000m and leaves about as much again for
  applications, a Job and a rollout's second pod. It is a floor, not a sizing for many
  applications, which the [Sizing](../ADR.md#sizing) table leaves unset.

### Confirmation

- In ehos-tools, `packages/ehos_platform/test/ehos_platform/install_test.exs` holds the warning at
  1, 1930m, 2, "1 1" and no answer. Mutating the 2000m threshold turns it red (ehos-tools#431).
- In eh-os, the deployment's `GrantsUnschedulable` and `ReclaimUnschedulable` conditions are held
  by #935's tests.
- `docs/INSTALLING.md` states one free installation of 2 OCPUs. No test holds that text: a review
  of a change to sizes reads this record.

## Pros and cons of the options

### Keep two 1-OCPU installations per free tenancy

- Good, because two installations cost nothing on Oracle.
- Bad, because the installation's own pods take 960m of 1000m, so the first application's grants
  Job never schedules (#892). The advice leads straight into the stall.

### Two CPUs per installation, warned of

- Good, because it names the cause and the fix before anything stalls, and blocks nothing.
- Bad, because it can be ignored; the status from #935 is the backstop.

### Two CPUs per installation, refused

- Good, because no installation on too small a cluster can come up at all.
- Bad, because `upgrade` would refuse a 1-CPU installation that runs today, the upgrade that brings
  #935's status among them, until the server is resized. A resize restarts the server, which is
  the operator's moment to choose (D-84).
- Bad, because the sum is over all nodes, so it says nothing about how pods fit. A cluster of
  several small nodes, or one serving a single small application, can be refused while it would
  run.

### Shrink EHOS's own CPU requests

- Good, because a free tenancy could again hold two installations.
- Bad, because a request is what the scheduler reserves. Lower requests overcommit the node rather
  than make room, so the console and the operator slow down under load with nothing saying why.
- Bad, because part of the 960m is not EHOS's to shrink: k3s's CoreDNS and metrics-server, and
  Traefik's chart.

## More information

Decided under [#892](https://github.com/EmpoweredHouse/eh-os/issues/892), where the "say why" half
is #935 and the "make room" half is ehos-tools#431. `docs/INSTALLING.md` follows this record in
EmpoweredHouse/eh-os#948, and ehos-tools' `docs/golden-path.md` in ehos-tools#431.

Once this record is accepted, D-84 gets one line under its title pointing here, and its row in the
index says "amended by D-138".

Revisit when EHOS's own requests change by more than a few hundred millicores, or when a server
under 2 CPUs is shown to run an application's deployment through grants and a rollout.
