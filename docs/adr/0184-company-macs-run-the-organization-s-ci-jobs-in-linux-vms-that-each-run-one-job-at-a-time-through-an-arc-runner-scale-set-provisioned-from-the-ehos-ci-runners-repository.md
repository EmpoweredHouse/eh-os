---
status: proposed
date: 2026-11-17
decision-makers: []
consulted: []
---

# D-184 · Company Macs run the organization's CI jobs in Linux VMs that each run one job at a time through an ARC runner scale set, provisioned from the ehos-ci-runners repository

## Context and problem statement

A pull request that touches what eh-os's Cluster job installs or runs waits about two hours for it
([D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md),
[#501](https://github.com/EmpoweredHouse/eh-os/issues/501)). In run 43866365004 the cluster tests
took 5032 s, 4747 s of them synchronous, and the tests with public certificates another 1243 s, on
a GitHub-hosted `ubuntu-24.04` runner with 4 cores. D-183 (proposed, #1635) splits the cluster
tests into a core run for pull requests and a full run each night and before a release; a parallel
session makes the tests asynchronous where they share nothing. Asynchronous tests are faster only on
a runner with more cores.

The company has a Mac Studio, about two to three times as fast as a Mac mini, and may get more Macs.
The Macs are to serve every repository of the EmpoweredHouse organization, not eh-os alone: Linux
jobs that build and test first, and later macOS jobs, such as the macOS application ehos-tools
builds today on a GitHub-hosted macOS runner. This record chooses how a Mac runs Linux jobs, how a
Mac is made a runner and taken out, and what keeps a job away from the Mac, the office and the
other repositories' jobs. It names what macOS jobs need, and leaves their decision for later.

It is a dry run: no Mac was reachable, and no runner was registered with GitHub. "Confirmation"
names what was checked without one. The record touches a trust boundary that the threat model
names, "A pull request to CI" ([threat model](../architecture/cross-cutting/threat-model.md)), so
[D-164](0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)
applies: "Consequences" reviews it.

## Decision drivers

1. A job reaches neither the Mac, nor the office network, nor a credential that outlives it beyond
   what a job holds today.
2. A job of one repository cannot see or change a job of another.
3. Each job starts from a clean environment, as on a GitHub-hosted runner.
4. Popular, maintained open-source tools, no tool of our own where one exists (`AGENTS.md`).
5. The second Mac is a repeat of a known procedure: one inventory entry, one secret, one command.
6. A workflow keeps working when no Mac is online.

## Considered options

The runner architecture for Linux jobs:

1. **ARC on k3s in Colima VMs**: each Mac runs Linux VMs (Colima on Lima, with Apple's
   Virtualization framework). In each VM, k3s runs Actions Runner Controller (ARC) and a runner
   scale set of one runner. Each job gets a new pod: the `actions-runner` container and a
   privileged Docker-in-Docker (dind) sidecar.
2. **Tart VMs**: one Linux VM cloned per job from an image, with one ephemeral runner, and a
   runner manager on the Mac (Tartelet, Orchard or one of our own).
3. **Plain ephemeral VMs**: one Lima VM per job from a base image, given a just-in-time (JIT)
   runner configuration, and deleted after the job, by a small manager of our own, possibly on
   [`actions/scaleset`](https://github.com/actions/scaleset).

In option 1, how many jobs a VM runs: **several**, as ARC usually runs them, or **one at a time**,
with several VMs on each Mac.

The provisioning tool: **Ansible**, **nix-darwin**, or **a procedure in a document**.

Where the provisioning lives: **in eh-os** (`deploy/` and a `mix ehos.*` task), **in ehos-tools**,
or **in a repository of its own**.

## Decision outcome

Chosen: **ARC on k3s in Colima VMs, one job at a time in each VM**, **Ansible**, in a repository of
its own, **[EmpoweredHouse/ehos-ci-runners](https://github.com/EmpoweredHouse/ehos-ci-runners)**.

ARC is GitHub's own, supported controller, and its scale sets give a JIT runner per job, scaling,
and registration with no code of ours. Of the three it is the only one that needs no runner manager
we would write, or take from one maintainer. One job at a time in each VM keeps two repositories'
jobs from sharing a kernel, at the cost of a VM's memory for each job a Mac runs at once. Ansible is
the most used tool that configures a Mac declaratively over SSH, and needs nothing on the Mac but
macOS's Python. A repository of its own fits runners that serve the whole organization; its rules
are eh-os's (Mix as the only entry point, no shell scripts, the same reviews), and eh-os keeps this
record.

Against a job that turns hostile, the choice does not meet drivers 1 and 2: the job can take a
credential that outlives it, and change its VM for a later job of another repository
("Consequences"). Both are accepted for now, for a controller we do not write. Option 3 meets them,
and is the way forward when a maintained manager exists or a repository needs it.

### What a Mac runs

```text
Mac (macOS 15+, Apple silicon)                 launchd starts each VM at boot, as user ehos-ci
├─ Colima VM "ehos-ci-1" (vz, arm64 Ubuntu)    no address on the office network, no host mount
│  └─ k3s                                      NetworkPolicy: stops a runner pod's mistakes
│     ├─ arc-systems: ARC controller, listener
│     └─ arc-runners: scale set ehos-<mac>-1   one runner; a new pod for each job
│        └─ pod: runner + dind (privileged)    memory limits; bounded emptyDirs
└─ Colima VM "ehos-ci-2" …                     runner_vms VMs, one job each
```

`ansible/` in ehos-ci-runners holds the inventory, one playbook to bring Macs into service
(`apply.yml`) and one to take a Mac out (`remove.yml`), in three roles: `mac` (Homebrew packages,
Rosetta, a hashed set of Python libraries, power settings), `vm` (each VM's settings, its launchd
job, the wait for k3s) and `arc` (the controller, the App's Secret, the NetworkPolicy, the scale
set). Each Mac's entry may change the defaults, such as `runner_vms`.

`mix ci_runners check` runs with no Mac: ansible-lint at its production profile, the playbooks'
syntax, the render of every VM's files, and `helm template` with `kubeconform -strict` against
ARC's CRDs made strict. `mix ci_runners apply` and `remove --limit <mac>` run the playbooks on the
maintainer's terminal, which asks for the Mac's password. The maintainer installs `uv` alone; it
makes Ansible's environment from a lock with hashes.

### Registration and the one secret

The scale sets register with the organization (`githubConfigUrl: https://github.com/EmpoweredHouse`),
in a runner group `ehos-ci-runners` that no public repository may use, through a GitHub App of
their own:

- At organization level the App needs "Self-hosted runners: read and write" and no repository
  permission. At repository level ARC needs "Administration: read and write", which also changes
  branch protection and rulesets and deletes the repository
  ([GitHub's permissions](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps)).
- The App's private key is the one secret. The maintainer keeps it in the password manager and
  names its file in `EHOS_CI_RUNNERS_APP_KEY_FILE` for each run. Ansible reads it on the
  maintainer's computer and sends it, with pipelining, in the module's arguments to the Mac, which
  writes it only to each VM's Kubernetes API, server-side so no annotation copies it (`no_log`).
- Each Mac's account password is asked at each run and kept nowhere.

### How a job picks a runner

- Every scale set carries the label `ehos-linux-arm64` (`scaleSetLabels`, ARC 0.14.0 and later).
  Scale set names are unique within a runner group, so each VM's is `ehos-<mac>-<n>`. A job asks
  for `runs-on: { group: ehos-ci-runners, labels: [ehos-linux-arm64] }`, and whichever VM is free
  takes it.
- GitHub has no fallback from a self-hosted runner to a hosted one
  ([community discussion 20019](https://github.com/orgs/community/discussions/20019)): a job whose
  runner is offline stays queued, and fails after 24 hours. In eh-os, a job `Runner` before Cluster
  will choose (follow-up 2): it mints a token from the CI App with the organization's
  "Self-hosted runners: read", lists the group's runners, and gives Cluster `ehos-linux-arm64` when
  one is online and idle, and `ubuntu-24.04` otherwise, or when it fails itself. An idle scale set has no runner to list, so
  each VM keeps one waiting; an ephemeral runner shows no labels in the API
  ([ARC #4425](https://github.com/actions/actions-runner-controller/issues/4425)), so it is known
  by its name, which starts with its scale set's.
- D-176's `Cluster gate` follows Cluster's result, whatever runner it ran on, and changes in
  nothing. A Mac that goes offline after `Runner` chose it leaves Cluster queued and the gate
  pending; running the workflow again chooses again. Each of D-183's shards chooses for itself.

### Several Macs

Each Mac is one more entry in the inventory and `runner_vms` more scale sets in the same group, with
the same label. No Kubernetes cluster spans two VMs or two Macs.

### arm64

Every image eh-os's Cluster job pulls or builds has a `linux/arm64` build, checked on 17 November
2026 in each pinned digest's index: k3s, k3d's proxy, tools and registry, PostgreSQL,
CloudNativePG, cert-manager, trust-manager, Traefik, the OpenTelemetry collector, BusyBox,
VictoriaLogs, OpenBao, curl, Pebble, Unbound, the Dockerfile's bases, EHOS's release image,
ehos-ledger and acme-dns. k3d, Helm, kubectl, asdf, and the ehosctl release eh-os pins download for
arm64. In the job itself:

- **amd64 only:** `jdx/mise-action`'s `sha256` is that of `mise-v2026.9.12-linux-x64`; arm64's is
  `f344c6961190ed2f68e595ed7cb4f03c36c17812bd608886bec799a3082180ff`. The step takes it by
  `runner.arch`.
- `erlef/setup-beam` refuses a self-hosted runner without `ImageOS`. `actions-runner` sets
  `ImageOS=ubuntu24` and is Ubuntu 24.04, for which builds.hex.pm has an arm64 OTP 28.5.0.7.
- `actions-runner` has no Docker Compose and no C compiler, which the job uses. A runner image of
  the organization's own adds them (`ansible/image/Dockerfile` in ehos-ci-runners).

Colima's VMs have Rosetta, so an amd64-only image of another repository runs too, slower.

### macOS jobs, later

A macOS job cannot run in a Linux VM, ARC or Kubernetes. It needs a macOS VM made for the job
from a prepared image, with a JIT runner, and deleted after it: option 3, with a macOS guest.
Apple's Virtualization framework runs macOS guests, and macOS's licence allows at most two of them
on one Mac at a time. Tart (FSL-1.1-ALv2, now OpenAI's) runs them, and so do commercial tools.
A macOS runner shares the Mac's cores and memory with the Linux VMs, so `runner_vms` leaves room for
it. That choice is a record of its own when ehos-tools' macOS application moves off GitHub-hosted
runners.

### What follows acceptance

eh-os's `ci.yml` stays as it is until this record is accepted. Then:

1. ehos-ci-runners publishes the runner image by digest, and its inventory pins it.
2. eh-os's Cluster gets the `Runner` job and `runs-on: ${{ needs.runner.outputs.runs-on }}`, and
   mise-action's `sha256` by architecture; the CI App gets "Self-hosted runners: read".
3. The threat model's row "A pull request to CI" names the Macs: a job's VM outlives the job, and
   later jobs of any repository in the group run in a VM that a hostile job may have changed. The
   row's guard "tokens minted read-only for an hour" then has an exception: a job on a Mac can take
   the runner App's key, which writes the organization's runner settings and does not expire.
4. Renovate reads ehos-ci-runners' locks and pins.

### Consequences

- Good, because a Cluster job gets a large share of a Mac Studio's cores, not 4, and the
  asynchronous tests can use them.
- Good, because every piece is a maintained project with many users: ARC and `actions-runner`
  (GitHub), Colima and Lima, k3s, Ansible and its collections.
- Good, because a job's pod, its Docker and anything it starts are new for each job and gone after
  it, and no two jobs share a VM at the same time.
- Good, because a Mac is added with an inventory entry and `mix ci_runners apply --limit`, and
  taken out with `remove --limit`, which deletes its scale sets from GitHub first when their VMs
  answer; the maintainer deletes one whose VM is gone on GitHub.
- Bad, because the dind sidecar is privileged: a job that turns hostile, through a pull request's
  code or a dependency, is root in its VM. From there:
  - It reads the runner App's key in k3s's datastore. "Self-hosted runners: write" also creates
    runner groups and sets which repositories they admit, so the key can widen `ehos-ci-runners`
    and register runners of its own, off the Macs, that take later jobs of every repository the
    group admits, until the key is replaced. The organization's other secrets reach such a runner
    with the jobs it takes.
  - It removes the NetworkPolicy, and reaches what the VM reaches: the office network through the
    Mac's NAT, unless the network segment refuses it, and the Mac's own services at `192.168.5.2`.
    The policy stops a mistake; the segment's rules are the wall. The VM's DNS resolves the
    office's internal names in any case.
  - It changes its VM for every later job there, of any repository, until the VM is made again.
    That is a person's step, monthly and when a job is suspected (docs/maintaining.md); nothing
    enforces it.

  A job of eh-os already holds `EHOS_CI_APP_PRIVATE_KEY`
  ([#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394)), which reads eh-os's private
  dependencies. The runner App's key is more: a job of any repository the group admits can take
  it, also a repository that holds no organization credential today. It administers the
  organization's runners and runner groups, so it can admit every private repository to a group
  it controls. It has no expiry, and lasts until a person replaces it. Option 3 removes this
  exposure.
- Bad, because whoever signs in to a Mac as `ehos-ci`, an administrator, reads each VM's key.
- Bad, because a job runs three levels down (VM, pod, dind) where a hosted runner has one, and
  four with k3d. It was checked on Docker Desktop's VM, not on Colima's ("Confirmation").
- Bad, because Homebrew installs the newest Colima, Lima, Helm and kubectl: the playbook checks
  Colima's minimum version, and pins what a job sees (k3s, ARC's charts and controller, the
  runner and dind images, the Mac's Python libraries by hash), but a Mac set up later may run a
  newer Colima than the first.
- Bad, because no image is cached between jobs: each job pulls what a hosted runner pulls.
- Bad, because the VMs' disks are files on the Mac's disk, encrypted at rest only by FileVault,
  and FileVault stops the VMs starting at boot until someone signs in.
- Neutral: the Macs are one more place where the organization's CI runs, kept by one maintainer.

### Confirmation

Verified without a Mac on 17 November 2026:

- `mix check` in ehos-ci-runners passes: formatting, credo, Dialyzer, 14 tests, and
  `mix ci_runners check` (ansible-lint 26.11.0 at the production profile, both playbooks' syntax,
  the render of two VMs, `helm template` of ARC 0.15.1 and `kubeconform -strict` against its CRDs
  made strict). A misspelled field of the runner pod's template fails it. Its tests hold the
  findings of this record's two reviews: server-side apply of the Secret, hashed Python libraries,
  digests, Colima's settings written beside its own file, a memory limit on each container of a
  runner pod and a size limit on its volumes.
- A throwaway k3d cluster `ehos-ci-probe` (not `k3d-ehos`) ran a privileged pod with the pinned
  `docker:29.9.3-dind`, Docker's data on an emptyDir; in it, k3d 5.9.0 made a cluster of
  `rancher/k3s:v1.37.1-k3s1`, whose node was Ready and whose pods ran and reached the internet.
- The runner image built for arm64: Docker Compose 5.6.1, gcc 13.3, `ImageOS=ubuntu24`, and the
  arm64 OTP 28.5.0.7 that setup-beam installs started and loaded crypto.
- The terminal runner gave a program the terminal under a pseudo-terminal: a password read with
  echo off, the exit status returned; with no terminal it refuses.

To verify on the Mac, in this order, each a section of ehos-ci-runners' `docs/maintaining.md`:

1. `mix ci_runners apply --limit mac-studio-01` passes, and a second run changes nothing.
2. The VMs start again after the Mac restarts, from a LaunchDaemon outside any login session; if
   they do not, a LaunchAgent with automatic login is the fallback.
3. A job on `ehos-linux-arm64` runs on a pod named `ehos-mac-studio-01-…`, and cannot open the
   Mac's SSH port at `192.168.5.2`, which a pod in a namespace without the policy can.
4. eh-os's Cluster passes on the Mac, on a branch with follow-up 2, and its time is compared with
   run 43866365004.
5. With the VMs stopped, `Runner` chooses `ubuntu-24.04`.
6. `mix ci_runners remove --limit mac-studio-01` takes the Mac's scale sets out of the group.

## Pros and cons of the options

### ARC on k3s in Colima VMs

- Good, because it is GitHub's supported controller: JIT runners, scaling, registration and
  removal come with it, upgraded by a chart version.
- Good, because a VM is a few lines of Colima configuration, made and kept by Ansible.
- Bad, because of the privileged dind sidecar ("Consequences").
- With several jobs in a VM: fewer VMs and less memory, but two repositories' jobs share a kernel,
  and a hostile one sees the other. With one at a time, as chosen: a VM's memory for each job a Mac
  runs at once.

### Tart VMs

- Good, because each job gets a whole VM, with Docker in it as on a hosted runner, and no
  privileged container; the same tool runs macOS guests.
- Bad, because Tart and Orchard now belong to OpenAI, Cirrus Labs stopped Cirrus CI on 1 June 2026,
  and no team has committed to their roadmap; the licence is FSL-1.1-ALv2
  ([Tart's licence](https://github.com/openai/tart/blob/main/LICENSE)).
- Bad, because no maintained manager runs Linux Tart VMs for GitHub Actions: Tartelet runs macOS
  VMs, and Orchard has no GitHub integration. The manager would be ours.

### Plain ephemeral VMs

- Good, because each job gets a whole VM that is deleted after it, and the App's key stays outside
  every job's VM: the strongest boundary of the three, between jobs and between repositories.
- Good, because `actions/scaleset` gives scale-set semantics without Kubernetes, and the same
  manager could run macOS guests.
- Bad, because the manager is ours to write and keep, on a client library in public preview, and
  no maintained project does it today.
- Bad, because a VM per job starts slower than a pod, and its base image is ours to build.

### Ansible

- Good, because it is the most used tool for this, declarative and idempotent, with modules for
  Homebrew, launchd, Helm and Kubernetes, a check mode and a linter.
- Good, because the Mac needs only SSH and macOS's own Python.
- Bad, because Ansible 2.22 needs Python 3.13 on the maintainer's computer, which uv provides.

### nix-darwin

- Good, because the whole Mac is one reproducible flake, rolled back as a whole.
- Bad, because it owns the Mac's configuration and needs Nix installed on it, and a language few
  maintainers know.

### A procedure in a document

- Good, because there is nothing to install.
- Bad, because a second Mac is new work each time, and nothing checks that two Macs are the same.

### Where the provisioning lives

- In eh-os: reviewed with the `ci.yml` that uses it, but every repository of the organization would
  depend on eh-os for its runners, and its paths would start eh-os's Cluster job.
- In ehos-tools: beside other developer tools, but ehos-tools will be public, and the inventory names
  the company's Macs.
- In a repository of its own: its own CI, review and release for a few hundred lines, and a place
  for the macOS runners later. Chosen.

## More information

Decided under [#501](https://github.com/EmpoweredHouse/eh-os/issues/501), "The Cluster job takes
nearly an hour, and grew ten minutes in a day". The implementation is ehos-ci-runners' first pull
request.

- The audit of the Cluster job's images and tools, and the research on ARC, Tart, Colima and the
  fallback, are in the pull request that adds this record.
- `pull_request_target` is in none of eh-os's workflows. Pull requests from forks stay off in the
  organization's Actions settings for private repositories, and the group admits no public
  repository.
- A runner on macOS itself was not considered for Linux jobs: it cannot run Linux containers, and
  nothing stands between a job and the Mac.

Revisit when: the dind sidecar can run without privilege; `actions/scaleset` leaves preview and a
VM-per-job manager on it is maintained by others (option 3, which also serves macOS); a job's
measured time on a Mac is not much shorter than on a hosted runner; or a repository needs a job
isolated from the others' state.
