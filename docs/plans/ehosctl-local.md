# EHOS on a person's computer

Status: in progress · 2026-12-29 · target branch `main`

## In short

A visitor of the website makes a first application and wants to see it on a complete EHOS. Today
they must copy the source code of EHOS, install 10 developer tools and build EHOS on their computer.
Many people stop there. After this work, one command starts a released EHOS in Docker. Other
commands of the same group send it an image, stop it, upgrade it and remove it. Nothing else on the
network can reach it, and no token is needed. The guide for visitors then becomes shorter, because
its longest stage uses these commands. The developers of EHOS keep their own cluster, on the same
code as the one of the visitors.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). The plan runs
beside the stages, under [its milestone](https://github.com/EmpoweredHouse/eh-os/milestone/42). It
builds
[D-268](../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md),
accepted on 29 December 2026, for [#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | [#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893), [#2995](https://github.com/EmpoweredHouse/eh-os/pull/2995) |
| 1 · A release names its oldest Kubernetes | ☑ | [#2997](https://github.com/EmpoweredHouse/eh-os/issues/2997), [#2999](https://github.com/EmpoweredHouse/eh-os/pull/2999) |
| 2 · The code of the cluster is in `ehos_platform` | ☑ | [#2998](https://github.com/EmpoweredHouse/eh-os/issues/2998), [ehos-tools#1912](https://github.com/EmpoweredHouse/ehos-tools/pull/1912) |
| 3 · The developer's cluster uses that code | ☑ | [#3002](https://github.com/EmpoweredHouse/eh-os/issues/3002), [#3033](https://github.com/EmpoweredHouse/eh-os/pull/3033) |
| 4 · A server's installation path takes `local` | ☑ | [#3003](https://github.com/EmpoweredHouse/eh-os/issues/3003), [ehos-tools#1918](https://github.com/EmpoweredHouse/ehos-tools/pull/1918) |
| 5 · `up`, `invite`, `status`, `stop`, `start`, `down` | ☑ | [#3040](https://github.com/EmpoweredHouse/eh-os/issues/3040), [ehos-tools#1956](https://github.com/EmpoweredHouse/ehos-tools/pull/1956) |
| 6 · `setup`, `push`, `upgrade` and the sign-in | ◐ | [#3045](https://github.com/EmpoweredHouse/eh-os/issues/3045), [ehos-tools#1963](https://github.com/EmpoweredHouse/ehos-tools/pull/1963), [ehos-tools#1971](https://github.com/EmpoweredHouse/ehos-tools/pull/1971) |
| 7 · The release, the guide and the judge | ☐ | |

**Current:** steps 1 to 5 are done, and step 6 is open. EHOS 0.51.0 is the first release with
`oldest_kubernetes`, and `ehos_platform` 0.31.0 has the code of steps 2 and 4. The `ehosctl local`
of steps 5 and 6 and their changes to `ehos_platform` are on ehos-tools' `main`, with no release
yet: the release at the end of the plan ships them. The end-to-end job signs in, runs `setup` and
`push` and deploys an application. Its `upgrade` moves only to the release that runs, since no
second release has the field. The job also makes a second cluster and kills `up` twice, once the
cluster is made and while Helm installs EHOS. After the second kill, a next `up` refuses until the
killed Helm can no longer run. After that time, the Secrets that OpenBao waits for are still
missing after the end of the stopped install, and the install fails:
[ehos-tools#1981](https://github.com/EmpoweredHouse/ehos-tools/issues/1981). Until it is fixed, the
job makes that cluster again from nothing, and says that the end is not tested.

**Next:** step 6 closes with the fix of ehos-tools#1981. Then step 7 on the user's go. The upgrade
from the release before stays unproven until a second release of EHOS has `oldest_kubernetes`.
Beside the steps, [#3000](https://github.com/EmpoweredHouse/eh-os/issues/3000) adds a way to start
the check of an older Kubernetes by hand, before a release needs it.

Steps 1 and 2 can run at the same time: they are in two repositories. After step 2, steps 3 and 4
can run at the same time, for the same reason. Steps 5, 6 and 7 run in order. Step 5 also needs the
first release of EHOS that has the field of step 1. The `upgrade` part of the test in step 6 needs a
second one. A release that a step needs is made on the user's go.

Each step runs in its own session and ends in a stop: the user gives a go before the next one. A
step with no issue yet gets one from the "Stage step" template when it starts.

## Outcome

- A person with Docker, mise and `ehosctl`, and with no checkout of EHOS and no token, starts a
  released EHOS with one command, deploys their application on it, and removes it.
- Other clusters, tools and installations on the computer stay as they were, and nothing else on
  the network reaches this EHOS.
- The developers of EHOS keep `mix ehos.cluster`, on the same code.
- The start guide uses the commands, and its stage on EHOS needs no checkout and no build of EHOS.

## Judge

1. The end-to-end test in ehos-tools' CI, on Linux, run with the released `ehosctl` and a released
   EHOS. Step 5 builds it, step 6 completes it. The assistant starts it.
2. A person follows the start guide on a computer that never had EHOS, on macOS and on Linux. The
   user does this, or names who does: no assistant can.

No row of [TESTING.md](../TESTING.md), "What closes each stage", fits: this is no stage.

## Expected

- The test passes `up`, `login`, `setup`, `push`, a deployment, `stop`, `start`, `upgrade` and
  `down`. It finds each published port on `127.0.0.1` alone, and `~/.kube/config` unchanged.
- The person sees their application at its address on the local EHOS, with the help of the guide
  only, and `down` removes the cluster.

## Decisions

D-268 holds the design, with what lost and why. These were settled for the plan on 29 December 2026:

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | How the steps run | One session for each step, on one computer, with the user's go between them (the user) | One session for all: seven steps in two repositories are too long for one context |
| 2 | When eh-os takes the moved code | In a step of its own, 3, right after the package is released | Last: two copies of the code would live until the end, and a fault in the package would show in the Cluster job only then |
| 3 | When the guide changes | Last, after a run on a clean computer (D-268). It then loses the checkout, the tools of eh-os, the PostgreSQL on port 5434 and the push by hand (the user) | With step 6: visitors would read about commands that no release has |

## Red team

Skipped for the plan: each decision that costs more than a day to undo is in D-268, which was
red-teamed on 29 December 2026
([its report](https://github.com/EmpoweredHouse/eh-os/issues/2893#issuecomment-8185253059)). The
plan decides only the order.

## Current state

In eh-os:

- `tools/ehos_dev/lib/ehos/dev/cluster.ex` makes, starts and deletes the developer's cluster, from
  `deploy/k3d/ehos.yaml`. Its tests are `tools/ehos_dev/test/ehos/dev/cluster_test.exs`.
- `tools/ehos_dev/mix.exs` pins `ehos_platform` to a version, by the commit of its tag.
- `.github/workflows/release.yml` writes `release.json` and compares its fields.
  [releases.md](../releases.md) describes them.
- `docs/website/start-guide.md`, stage 7, tells a visitor to run a checkout of eh-os.

In ehos-tools:

- `packages/ehos_platform/lib/ehos_platform/install.ex` installs EHOS: `server/1` for a server,
  `chart/2` for `mix ehos.cluster`. `tools.ex` beside it pins kubectl and Helm.
- `packages/ehosctl/lib/ehosctl/install.ex`, `upgrade.ex` and `install_lease.ex` are the commands on
  that code, and the Lease they hold. `command.ex` gives each command its plane, held by
  `packages/ehosctl/test/ehosctl/command_test.exs`.
- `docs/local-ehos.md` is the guide around `mix ehos.cluster`. No job of its CI starts a cluster.

## Out of scope

- The installation of Docker and mise: `up` says how, and stops.
- A copy of the data to a cluster with a newer Kubernetes, as D-268 says.
- Tests on OrbStack and Colima, and `ehosctl local` on Windows.
- The stages of the start guide before EHOS runs: they do not depend on these commands.

## Step 1: A release names its oldest Kubernetes

In eh-os. Each new `release.json` names the oldest Kubernetes that a local cluster may have for it.

Done when: `mix precommit` passes, a run by hand of the release workflow shows the field, and a
release of EHOS has it. Stop after: yes.

- The code behind `mix ehos.release.file` (modified): writes the field, 1.37 today. The schema stays
  `ehos.release/v1`.
- `.github/workflows/release.yml` (modified): both lists of the fields; and, while the value is older
  than the k3s of the Cluster job, a job that installs the release on it, with a deployment and
  `test/cluster/environment_isolated_again_test.exs`. It stops the release if one fails, or if the
  field has another value than the tested one.
- Tests first: the file has the field; the condition for an equal and for an older value.
- Docs: [releases.md](../releases.md). A changelog fragment.
- [x] the tests of the release file
- [x] `mix precommit`
- [x] a run by hand of the release workflow

## Step 2: The code of the cluster is in `ehos_platform`

In ehos-tools, `packages/ehos_platform`. The package can make, start, stop and delete a k3d cluster
that parameters describe. Nobody uses it yet, and eh-os keeps its copy until step 3.

Done when: the checks of ehos-tools pass, and a version of the package with the code is released, on
the user's go. Stop after: yes.

- New modules under `lib/ehos_platform/`: the check of the ports, the registry, the push of an
  image, the repair of the address, a `KUBECONFIG` for each k3d command, and each port on
  `127.0.0.1`, the Kubernetes API included.
- The definition of the cluster: the pin of k3s, its flags, the files in the node, the audit policy,
  and the number of the definition.
- `lib/ehos_platform/tools.ex` (modified): the pin of k3d.
- Tests first: the moved tests of `cluster_test.exs`; two clusters whose names, ports and files do
  not meet; `down` of one that leaves the other. They run no Docker.
- [x] the tests of `ehos_platform`
- [x] the gate of ehos-tools

## Step 3: The developer's cluster uses that code

In eh-os. `mix ehos.cluster` calls the package, and eh-os's copy is gone. The Kubernetes API of a new
cluster is on `127.0.0.1` alone, which closes
[#2886](https://github.com/EmpoweredHouse/eh-os/issues/2886).

Done when: CI's Cluster job passes on the package, and no copy of the moved code is left. Stop after:
yes.

- `tools/ehos_dev/mix.exs` (modified): the released version of the package.
- `tools/ehos_dev/lib/ehos/dev/cluster.ex` (modified): keeps the build from the checkout,
  `--from-release`, the sizes for the tests and the database outside the installation.
- `deploy/k3d/ehos.yaml` (modified or deleted): only what is the developer's alone.
- `.github/workflows/release.yml`, `.github/workflows/cluster.yml` and `test/release_workflow_test.exs`
  (modified), if the pin of k3s leaves that file: the step "kubernetes" of Package reads the pin
  there, and the shard of the oldest Kubernetes edits it there.
- Tests first: `cluster_test.exs` keeps what is left here; the versions of k3d and k3s are equal in
  both repositories and in the OpenTofu modules.
- Docs: `docs/architecture/platform/installation-and-upgrade.md`, and what names the moved file.
- [ ] the tests of `tools/ehos_dev`
- [ ] `mix precommit`
- [ ] CI's Cluster job. It is not run on the shared local cluster

## Step 4: A server's installation path takes `local`

In ehos-tools, `packages/ehos_platform`. `Install.server/1` can install EHOS on a local cluster, and
finish an installation or an upgrade that stopped.

Done when: tests show the three options accepted for `local` and refused for every other name, a
stopped installation and a stopped upgrade finished without the loss of a database, and no pull
credential in what it applies. Stop after: yes.

- `lib/ehos_platform/install.ex` (modified): the options for the host `ehos.localhost`, the prefix of
  the local registry and the empty address of the license server; the end of a pending revision by a
  rollback to itself; no release older than the last revision's; no `GHCR_TOKEN` for `local`.
- Tests first, in `test/ehos_platform/install_test.exs`: each of these, the Lease held, and
  `ehosctl install` with no way to give the options.
- [ ] the tests of `ehos_platform`
- [ ] the gate of ehos-tools
- [ ] a release of the package, on the user's go

## Step 5: `up`, `invite`, `status`, `stop`, `start`, `down`

In ehos-tools, `packages/ehosctl`. A person starts a released EHOS, opens it, stops it and removes it.

Before it starts: a release of EHOS has `oldest_kubernetes` (step 1). `up` refuses a release without
it, so the end-to-end test has nothing to install before that release.

Done when: the first form of the end-to-end test passes in CI from `up` to `down`, with a restart of
Docker and the node's address taken between them: by a container of the cluster's own, which `start`
frees by itself, and by another, which `start` names, refusing and changing nothing. The user chose
this on [#3040](https://github.com/EmpoweredHouse/eh-os/issues/3040) over a node at another
address, which k3d's fixed address rules out and
[ehos-tools#1955](https://github.com/EmpoweredHouse/ehos-tools/issues/1955) decides. Stop after: yes.

- `lib/ehosctl/local.ex` (new) and modules under it: the checks, one consent, the tools through mise,
  the cluster `ehos-local`, its files in `~/.ehos/local`, the Lease, the link only at a terminal.
- `lib/ehosctl/cli.ex`, `command.ex` (modified): the group, and the plane of each command.
- `lib/ehosctl/config.ex` and the `server` commands (modified): the name `local` is reserved, and it
  is never the current installation.
- `.github/workflows/ci.yml` (modified): a job that runs the end-to-end test on Linux, with a
  `GHCR_TOKEN` that must not reach the cluster.
- Tests first: what D-268's *Confirmation* lists for these commands. The unit tests run no Docker.
- Docs: the pages of the commands in ehos-tools, its records T-07 and T-13 where D-268 departs from
  them, and [ehosctl.md](../ehosctl.md) here. A changelog fragment.
- [ ] the tests of `ehosctl`
- [ ] the gate of ehos-tools
- [ ] the end-to-end job

## Step 6: `setup`, `push`, `upgrade` and the sign-in

In ehos-tools, `packages/ehosctl`. A person deploys their application on the local EHOS and moves it
to a newer release.

Done when: the end-to-end test signs in, runs `setup` and `push`, deploys an application and, once a
second release has the field, upgrades from the release before. Stop after: yes.

- `lib/ehosctl/local.ex` and the modules under it (modified): `push` prints the reference that
  `deploy` takes; `upgrade` refuses an earlier release and a Kubernetes that is too old, and warns
  about an older definition; `setup` acts through the API as the person.
- Tests first: the rest of D-268's *Confirmation*, with a governed command that cannot reach the
  module of the cluster.
- Docs: as step 5.
- [x] the tests of `ehosctl`
- [x] the gate of ehos-tools
- [ ] the end-to-end job: it passes without the upgrade from the release before, which no second
  release has the field for yet, and without the end of an install that a killed Helm left pending
  (ehos-tools#1981)

## Step 7: The release, the guide and the judge

In both repositories. Visitors use the commands.

Done when: both parts of the judge show what is expected. Stop after: yes.

- `ehosctl` is released, on the user's go, after a person ran the end-to-end test on macOS with
  Docker Desktop and tried the three ports from another computer.
- `docs/website/start-guide.md` (modified): stage 7 runs `up`, `login`, `setup`, `push` and `deploy`.
  The checkout, the tools of eh-os, the PostgreSQL on port 5434 and the push by hand go. The
  assistant asks for the person's yes before `up --yes`, and the person runs `local invite` in a
  terminal of their own. `docs/website/reader-test.md` says how to try the guide with a reader.
- `docs/local-ehos.md` in ehos-tools (modified): the commands instead of the checkout.
- The pages of `docs/architecture/` say that the commands are built, and the threat model has a row
  for a local EHOS.
- [ ] the end-to-end job on the released `ehosctl`
- [ ] the guide on macOS and on Linux, by a person

## Docs

Each step names its own. When the last step is merged, `ehos-core:retro` looks back on the plan,
[#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893) is closed and the milestone too.
