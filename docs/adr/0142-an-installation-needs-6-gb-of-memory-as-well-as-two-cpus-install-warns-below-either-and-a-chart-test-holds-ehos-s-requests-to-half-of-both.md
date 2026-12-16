---
status: accepted
date: 2026-10-23
decision-makers: [Emil]
consulted: [D-84, D-138, "#892", "#952", "ehos-tools#446"]
---

# D-142 · An installation needs 6 GB of memory as well as two CPUs, install warns below either, and a chart test holds EHOS's requests to half of both

*To be superseded by [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md) (proposed, 16 December 2026, not accepted yet):* each pod requests its measured peak, a memory limit caps one pod and no longer adds up to a budget, k3s keeps memory of its own, and an installation needs 4952 MiB of memory, 130% of the measured peak, and, as proposed, 2 CPUs for its requests.

## Context and problem statement

[D-138](0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)
sizes an installation by CPU alone: `ehosctl install` and `upgrade` warn below 2000m of
allocatable CPU. It names two weaknesses of its own and asks to be revisited for each:

- memory is not checked, so `--ocpus 2 --memory-gb 2` on Oracle, or a 2 GiB `t4g.small` on AWS,
  passes in silence ([ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446));
- the 2000m is set in ehos-tools while what it stands for, the requests of EHOS's own pods, is set
  in eh-os, and nothing holds the two together ([#952](https://github.com/EmpoweredHouse/eh-os/issues/952)).

Memory matters more than CPU. Short of CPU, a pod is slowed down or not scheduled, and #935's
status says why. Short of memory, a pod that was scheduled is OOM-killed when it reaches its limit
or evicted when the node runs low, and the console, the operator or a database restarts with
nothing in a deployment's status saying why.

What EHOS's own pods ask for, rendered with `helm template` from `main` on 29 October 2026, read
from ehos_platform as its 0.12.1 installs them, and from k3s:

| | Memory request | Memory limit | CPU request |
| --- | --- | --- | --- |
| The chart's long-running pods: governance, operator, OpenBao, egress proxy, log collector, log store, and the governance, shared and trial database instances | 1248 Mi | 3200 Mi | 560m |
| Traefik, installed by ehos_platform | 64 Mi | none | 100m |
| cert-manager's controller, cainjector and webhook, trust-manager and CloudNativePG's operator, installed by ehos_platform, with requests from 0.12.1 ([ehos-tools#576](https://github.com/EmpoweredHouse/ehos-tools/issues/576)) | 336 Mi | none | 70m |
| k3s's CoreDNS and metrics-server | 140 Mi | 170 Mi (CoreDNS only) | 200m |
| **Together** | **about 1.75 GiB** | **about 3.3 GiB, with Traefik, metrics-server and the five controllers unbounded: 3.75 GiB counting each of those at its request** | **930m** |
| A grants or reclaim Job, while it runs | 128 Mi | 256 Mi | 50m |

k3s itself, its API server, datastore and kubelet, runs outside any pod and reserves nothing by
default, so no request counts it; k3s's own requirements name 2 GB for a server node with nothing
on it ([docs.k3s.io](https://docs.k3s.io/installation/requirements)). The applications come on
top: each one's pods, a rollout's second pod, and a Job per deployment.

Every provider's default size has enough: 12 GB on Oracle, 8 GiB for AWS's `t4g.large`, 8 GB for
GCP's `e2-standard-2` and OVHcloud's `d2-8` (`deploy/tofu/*/variables.tf`). Only a size an operator
chose smaller is affected. The second installation ran on 6 GB with 1 OCPU, and #892 found it
short of CPU, not of memory.

## Decision drivers

1. **No installation that fails in silence**: as in D-138, an operator learns of a server too
   small before it fails, here before pods are killed rather than before they wait.
2. **An installation that runs stays upgradable**: nothing here refuses a server that serves
   applications today (D-138's second driver).
3. **One number, said once, and held**: the size EHOS needs is stated in one record, checked by the
   code that installs, and a change to what EHOS requests, or a larger limit, turns a test red
   rather than drifting past the size unnoticed.
4. **A floor, not a comfortable size**: the number is the least that runs EHOS with room for a
   small application, not what a busy installation wants.

## Considered options

1. **Keep CPU only**, as D-138 has it, and rely on every provider's default having enough.
2. **A 4 GB floor**, warned of below about 3.5 GiB of allocatable memory.
3. **A 6 GB floor**, warned of below 5 GiB of allocatable memory.
4. **An 8 GB floor**, warned of below 7 GiB of allocatable memory: every provider's default.
5. **Any floor, refused** rather than warned of. D-138 weighed refusing for CPU and turned it down;
   the same reasons hold for memory, so this record does not reopen it.

And for holding what EHOS asks for to the floor (#952):

- **A. A test in eh-os over `helm template`**, which adds up the default requests of every
  long-running pod the chart makes, with the requests of the prerequisites ehos_platform installs
  and of k3s's add-ons, and holds the sums to half of each floor: 1000m of CPU and 3 GiB of memory.
  It adds up the same pods' memory limits too, counting a pod with no limit at its request, and
  holds that sum to the memory floor less k3s's own 2 GB: 4 GiB, read as the 3 GiB is, with a
  6 GB floor taken as 6 GiB. The floors, and the prerequisites' requests, are read from
  ehos_platform, which eh-os already depends on (`mix.exs`), once ehos_platform exposes them; until
  then the test states them and cites this record.
- **B. No test**: the record's "Revisit" condition, as D-138 has it.

## Decision outcome

Chosen options: **"A 6 GB floor"** and **"A. A test in eh-os"**.

A 6 GB floor holds the limits of EHOS's own pods (3.75 GiB, counting a pod with no limit at its
request) and k3s's own 2 GB together at a full 6 GiB, with 256 Mi left, so EHOS fits when its pods
use what their limits allow; not at the 5 GiB its warning allows, which the consequences say.
Option A's second sum keeps EHOS within what k3s leaves of the floor, but not the 256 Mi for an
application. A 4 GB floor holds the requests (about 1.75 GiB) beside k3s only at a full 4 GB, not
at the 3.5 GiB its warning would allow, and never the limits: under load the node runs out and the
kubelet evicts. An 8 GB floor is every default, but would warn about the size the second
installation runs on, and it is a comfortable size, not a floor.

- `ehosctl install` and `upgrade` add up the memory the cluster's nodes have to allocate, as they
  add up CPU (D-138). Below 5 GiB they print a warning naming this record, and go on. 5 GiB of
  allocatable memory stands for a 6 GB server, since the kernel keeps part of what a server is sold
  with; the margin is measured on a 6 GB server when the check is written.
- The warning names the whole size, not one half of it. On Oracle, below either floor, it says
  `ehosctl server up --ocpus 2 --memory-gb 12`, since `up` keeps a size it was given (D-84) and
  `--ocpus 2` alone leaves a small server's memory as it was. That is ehos-tools#446's second half,
  and it holds for the CPU warning D-138 already prints.
- On Oracle, the size the warning names stays the whole free tier, as D-138 has it; the floor only
  decides when the warning is printed.
- The chart's requests are held to half of each floor by option A, and its memory limits to the
  memory floor less k3s's own. Raising a budget means revisiting this record and ehos_platform's
  floors together.
- The CPU budget stays 1000m although EHOS's own pods come within 70m of it once eh-os pins
  ehos_platform 0.12.1. Half of D-138's 2000m is what that floor leaves an application; a larger
  share for EHOS would give an application less than the floor promises. The next component or
  larger request that passes 1000m is the point at which this record and D-138's 2000m are
  revisited, or a request trimmed, which is what the test is for.
- The limits' budget is 4 GiB, which the 3.75 GiB of today's limits leave 256 Mi of. A larger
  limit, or a request of a pod with none, or a component added, that passes it is revisited the
  same way, or a limit lowered.

### Consequences

- Good, because a server too small in memory is named when it is installed, before the first
  OOM-kill rather than after.
- Good, because the fix the warning names is a size that works, rather than one that keeps the
  memory a server was made with.
- Good, because a new component of the chart, or a larger request or limit, turns a test red in
  eh-os before it moves the size an installation needs.
- Bad, because a warning can be ignored, and an OOM-kill does not show in a deployment's status as
  #935's CPU case does. Mitigation: `docs/INSTALLING.md`'s troubleshooting table gains a row for
  pods restarted with `OOMKilled`.
- Bad, because the sum over nodes says nothing about how pods fit, as for CPU in D-138. EHOS's own
  servers are one node each (D-77).
- Bad, because 5 GiB of allocatable memory is an estimate of what a 6 GB server reports; a server
  that reserves more for its kernel would be warned of wrongly. Mitigation: measured when the check
  is written, and the warning only warns.
- Bad, because the warning's 5 GiB is less than the 5.75 GiB that EHOS's limits and k3s's own 2 GB
  need together, so a server that reports between the two is not warned of, and can evict under
  load. Mitigation: none in this record. The measurement ehos-tools#446 makes says how far a 6 GB
  server is from 5.75 GiB, and raising the threshold toward it is this record's revisit.
- Bad, because a pod with no limit counts at its request, so a limit removed lowers the sum, and
  the pods ehos_platform and k3s install, Traefik, metrics-server and the five controllers, may use
  any memory. Mitigation: every pod of the chart's own has a limit today, and a review of the chart
  keeps it so; the others are measured with the rest when the check is written.
- Bad, because until ehos_platform exposes its floors, option A's test states them a second time.
  Mitigation: it cites this record, and moving to ehos_platform's value is part of the same
  ehos-tools change that adds the memory check.
- Bad, because the budgets leave 70m of CPU of headroom once eh-os pins ehos_platform 0.12.1, about
  1.25 GiB of memory requests, and 256 Mi of limits against the floor less k3s's, so the test is
  likely to go red with the next component that requests CPU or adds to the limits. Mitigation:
  that is the moment the record asks to be revisited, with D-138's 2000m beside it, rather than a
  drift found later.

### Confirmation

- In ehos-tools, `packages/ehos_platform/test/ehos_platform/install_test.exs` holds the memory
  warning just under and at 5 GiB, with several nodes, and with no answer, as it holds the CPU
  warning (ehos-tools#431); the warning's text holds `--memory-gb 12`.
- In eh-os, a chart test (#952) fails when the default requests of EHOS's long-running pods, with
  those of ehos_platform's prerequisites and k3s's add-ons, pass 1000m of CPU or 3 GiB of memory,
  and when their memory limits, a pod with none counted at its request, pass 4 GiB.
- `docs/INSTALLING.md` names 6 GB as an installation's least memory and the troubleshooting row
  names the whole size. No test holds that text.

## Pros and cons of the options

### Keep CPU only

- Good, because nothing is to be built, and every default size has enough.
- Bad, because a size chosen smaller passes in silence, and memory short fails worse than CPU short.
- Bad, because the fix the CPU warning prints keeps a small server's memory.

### A 4 GB floor

- Good, because at a full 4 GB it holds EHOS's requests and k3s, and warns of nothing anyone is
  likely to run.
- Bad, because it does not hold EHOS's limits beside k3s: a server at the floor runs until its pods
  use what they are allowed to, then evicts.

### A 6 GB floor

- Good, because at a full 6 GiB it holds EHOS's limits and k3s together, with 256 Mi left, and
  room for a small application's requests.
- Good, because a server sized as D-84 once advised, 1 OCPU and 6 GB, passes the memory check and is
  warned of only for its CPU, which is what #892 found.
- Bad, because it is still tight once there are several applications; it is a floor.

### An 8 GB floor

- Good, because it is every provider's default, so the warning means "you chose smaller than the
  default".
- Bad, because it warns about 6 GB servers that run, which teaches operators to ignore the warning.

### Refused rather than warned of

- Good, because no installation too small in memory comes up.
- Bad, for the reasons D-138 gives for CPU: `upgrade` would strand an installation that runs, and
  `install` would need an override flag it does not have.

### A. A test in eh-os over `helm template`

- Good, because the numbers EHOS's requests and limits must fit under are checked where they are
  set, on every pull request.
- Bad, because until ehos_platform exposes its floors, the numbers are written twice.

### B. No test

- Good, because nothing is to be built.
- Bad, because drift is found only by a reviewer who remembers this record, which is what #952 is
  about.

## More information

Decided under [#892](https://github.com/EmpoweredHouse/eh-os/issues/892), whose follow-ups
[ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446) and
[#952](https://github.com/EmpoweredHouse/eh-os/issues/952) implement it. It amends D-138, which
points here from under its title and in the index, and [installation and
upgrade](../architecture/platform/installation-and-upgrade.md) names the memory floor beside the CPU
one. Its table was corrected while it was proposed, on 29 October 2026, for the
requests ehos_platform 0.12.1 gives its prerequisites
([ehos-tools#576](https://github.com/EmpoweredHouse/ehos-tools/issues/576)), and Emil accepted it
the same day, with option A holding the limits as well as the requests.

Revisit when one of the chart test's budgets is reached, when the measurement on a 6 GB server
leaves room to raise the warning toward 5.75 GiB, when an installation at 6 GB is shown to be
evicted with one small application, or when k3s is run with memory reserved for itself, which would
move what a 6 GB server reports as allocatable.
