# Stage 13 · `ehosctl` for the operator

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under its milestone, created with step 0; a step's issue is opened when the step
starts, in eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, D-92, the stage in ROADMAP.md and TESTING.md | ◐ the plan drafted on 11 October 2026; D-92's choice is the user's | this plan's pull request |
| 1 · EHOS releases what installs it | ☐ | |
| 2 · The installation code in one place | ☐ | |
| 3 · The platform plane's foundation and `doctor` (ehos-tools) | ☐ | |
| 4 · `server up`, `down`, `status`, `tunnel` (ehos-tools) | ☐ | |
| 5 · `install` (ehos-tools) | ☐ | |
| 6 · `upgrade` (both) | ☐ | |
| 7 · The Mix tasks go, and the server check drives `ehosctl` | ☐ | |
| 8 · The closing test | ☐ | |
| 9 · Close the stage | ☐ | |

**Current:** the plan is written; nothing is built. Stage 7 is closed, and Stage 10's installation
code is on `main`, so the stage can start beside Stage 9.

**Next:** step 0. The user chooses D-92's option (below, "The decision first"); then the record, the
stage's row in `docs/TESTING.md` and the milestone.

## Context

An operator makes a server and installs EHOS on it today from a checkout of eh-os, with Mix:

- `mix ehos.server up | tunnel | status | down` (`Ehos.Dev.Server`, 1342 lines, and
  `Ehos.Dev.Server.Provider`) runs OpenTofu on `deploy/tofu/<provider>` (OCI, AWS, GCP, D-77,
  D-83), with k3s by cloud-init, and opens an SSH tunnel to the node's API (port 6443 is never
  public). Its state is `~/.ehos/<name>/`: `installation.json`, the encrypted OpenTofu state, the
  kubeconfig, the tunnel's socket.
- `mix ehos.install --digest <sha256>` (`Ehos.Dev.Install`, 817 lines) installs the prerequisites
  (CloudNativePG, cert-manager, trust-manager), the installation's CA and the chart
  `deploy/charts/ehos` packaged from the checkout, with the image by digest (D-79). Running it again
  with another digest is the upgrade. Nothing knows the running version, refuses a downgrade or
  shows what changed.
- `mix ehos.server.check` (`Ehos.Dev.ServerCheck`) is D-85's check: a CI job started by hand makes
  a server on Oracle Cloud, installs, deploys ehos-ledger, stops the governance plane, reboots, and
  removes it, against a budget.
- `mix ehos.cluster` makes the local k3d cluster and shares `Install`'s prerequisites, CA and chart
  functions; CI's Cluster job runs it, so those functions are tested on every ready pull request.
  `Install.server/1`, `Server` and the registry credential are tested with a fake runner and by the
  server check only.

Every path is relative to the checkout: the OpenTofu modules, the cloud-init template, the chart,
`deploy/k3d/local-ca.yaml`. No release ships them. The image index is tagged `sha-<commit>` and
`main`; the release job (D-91) resolves a tag's commit to its digest and writes it into
`release.json`'s `image`, but no EHOS release has been published on GitHub yet. An operator copies
the digest from a CI job's summary (`docs/INSTALLING.md`, "3 · Install EHOS").

[D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
gives `ehosctl` a platform plane for this: commands that act with an account EHOS does not issue
(a cloud provider's, an SSH key, a kubeconfig), never reach an application's data, and say so in
their help. `mix ehos.server` and `mix ehos.install` are removed; the code moves, it is not copied;
the server check drives `ehosctl`. D-87 left two questions to this stage: where the code lives so
that `mix ehos.cluster` still tests it, and how `ehosctl` gets the chart and the OpenTofu modules of
the EHOS version it installs.

In `ehosctl` (ehos-tools), `Ehosctl.Command`'s `plane/0` already has `:platform`, used by no
command. `Ehosctl.CommandTest` lists every command's plane, refuses a governed command that names
`kubectl`, `helm`, `tofu` or `ssh`, and refuses any command outside the governed plane that reaches
the sign-in code. `init` and `verify` run external tools as steps built as data, with an injected
runner (`Ehosctl.Mise`). `ehosctl versions` and `changelog` already read eh-os's releases and their
`release.json` from GitHub.

The commands, as this stage leaves them:

```text
ehosctl doctor                                     # the tools the platform plane runs, and their versions
ehosctl server up [--name N] [--provider oci|aws|gcp] [--region R] [size options] [--replace]
ehosctl server status [--name N]                   # the provider's and the node's view, CPU and memory, with EHOS stopped
ehosctl server tunnel [--name N] [--close]
ehosctl server down [--name N] [--yes]
ehosctl install [--name N] [--version V]           # a released EHOS, by the digest its release names
ehosctl upgrade [--name N] [--to V] [--allow-downgrade]
```

## The decision first: D-92

Where the installation code lives, and how `ehosctl` gets what it installs. The record is written
in step 0, from the user's choice. Two questions, each with the options and a recommendation.

**Where the code lives.** It is about 2,200 lines (`Server`, `Provider`, `Install`, the command
runner) and their 2,300 lines of tests.

- **A. A package in ehos-tools** (`packages/ehos_platform`, say), with no Phoenix, which `ehosctl`
  compiles in and eh-os depends on as it depends on `ehos_design` (D-72). `mix ehos.cluster` calls
  it, so the Cluster job keeps testing the shared functions. A change to the installation code is
  an ehos-tools pull request first, then a pin moved in eh-os.
- **B. A package inside eh-os** (`eh-os/packages/ehos_platform`), which `ehosctl` takes as a sparse
  git dependency, as a generated project takes `ehos_app`. The code stays beside the chart and the
  migrations it installs. But ehos-tools' AGENTS.md says EHOS is no package's dependency, its CI
  App does not read eh-os, and every `ehosctl` release pins an eh-os commit.
- **C. The code moves into `ehosctl`; `mix ehos.cluster` runs a pinned `ehosctl install`** with the
  chart from the checkout. One copy, and the Cluster job tests the binary itself. But eh-os's CI
  waits for an `ehosctl` release to test a change to installing, which is D-87's named bad
  consequence, and a local cluster needs the binary.

**Recommended: A.** It keeps one copy, keeps the Cluster job testing the same functions on every
pull request without a release in between, and follows the precedent `ehos_design` set. Its cost,
a pin to move, is the one eh-os already pays for the design system.

**How `ehosctl` gets what it installs.**

- **1. EHOS's release carries it.** The release job publishes the chart to
  `oci://ghcr.io/empoweredhouse/charts/ehos` by digest, and the OpenTofu modules with the cloud-init
  template as a release asset with its SHA-256; `release.json` names the image, the chart and the
  modules (an amendment of D-91's `ehos.release/v1`, additive). `ehosctl install --version V` reads
  them; what installs EHOS is versioned with EHOS.
- **2. `ehosctl` embeds them,** as it embeds the design system's fonts. Each `ehosctl` release then
  installs one EHOS version, and installing another means another `ehosctl`.

**Recommended: 1.** The chart and its migrations change with EHOS, not with the tool; and
`upgrade --to` needs every version's chart, which only the releases have. A checkout's chart stays
available for development, by an environment variable as `EHOSCTL_TEMPLATE_SOURCE` is for `init`.

**Two smaller choices**, made in the same record unless the user wants them apart:

- **The tools' versions.** `ehosctl` pins OpenTofu, Helm and kubectl as eh-os's `.tool-versions`
  does, and runs them through `mise exec <tool>@<version>`, as `init` runs Erlang; `doctor` says
  what is missing and installs nothing itself. The alternative, whatever is on the `PATH`, is what
  D-85 found fragile.
- **The running version, for `upgrade`.** A platform command may not reach the sign-in code
  (`Ehosctl.CommandTest`), so it cannot call `GET /api/v1`. It reads the Helm release of the
  installation through the kubeconfig: the chart's version and the image digest it was installed
  with, which `install` records in the release's values.

## Work in other repositories

- **`ehos-tools`**: steps 3 to 6, each with an issue there; the package of option A in step 2; a
  `T-xx` for what is the tool's own (how platform commands run tools, where `ehosctl` keeps
  `~/.ehos`); `ehosctl` 0.4.0 with the platform plane, which also pins `ehos_app` 0.8.0.
- **eh-os-contract**: nothing.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, D-92, the stage in ROADMAP.md and TESTING.md

This file; D-92 from the user's choice; the amendments it needs to D-27 ("Mix is the only entry
point" for installing) and D-77 ("Mix runs both"); Stage 13's row in `docs/TESTING.md`'s "What
closes each stage"; the milestone. The row proposed:

> D-92's confirmation · the server check (D-85) driven by the released `ehosctl` · `upgrade` from
> the previous release to the build under test in the Cluster job · a downgrade refused · every
> platform command listed with its plane and kept from the sign-in code (D-87) · `doctor` refusing a
> missing or wrong tool

### 1 · EHOS releases what installs it

- The release job (D-91) also publishes the chart by digest and the OpenTofu modules with the
  cloud-init template as an asset, and names both in `release.json`, beside the image. A run by hand
  shows what a tag would publish.
- `Ehos.Version` and `docs/releases.md` say so; the amendment of D-91 is in D-92.
- **EHOS 0.5.0**, the first GitHub release of eh-os, with what Stages 7 and 9 merged so far: the
  tag is the user's. `install` and `upgrade` need a release to read, and the closing test needs two.
- Ends with a published release whose `release.json` names an image, a chart and modules that
  `helm pull` and a checksum check accept.

### 2 · The installation code in one place

- The code moves where D-92 says: `Server`, `Provider`, `Install` and the command runner, with their
  tests. `Ehos.Dev.Cluster`, `Ledger`, `ServerCheck` and the checks stay in eh-os and call it.
- It takes the chart and the modules from a release or from a directory, so the Cluster job keeps
  installing the checkout's chart.
- Two known faults are fixed on the way, since the code is touched: #220 (every prerequisite
  upgraded on every run) and #291 (SSH control commands without a timeout).
- Ends with `mix ehos.cluster` and the Cluster job passing on the moved code, and `mix ehos.server`
  and `mix ehos.install` still working, now as thin callers, until step 7.

### 3 · The platform plane's foundation and `doctor` (ehos-tools)

- A platform command runs `tofu`, `helm`, `kubectl` and `ssh` as `init` runs `mise`: steps as data,
  an injected runner, the tool's own output, its exit code.
- An installation's directory stays `~/.ehos/<name>/`, so an installation made with Mix is taken
  over as it is. How it relates to `ehosctl`'s governed installations (T-07) is the step's T-xx.
- `ehosctl doctor`: each tool, its version against the pin, and the command that installs it; the
  cloud's credentials it can see, without printing them. Exit 0 only when everything is there.
- `Ehosctl.CommandTest` lists the new commands as `:platform`.

### 4 · `server up`, `down`, `status`, `tunnel` (ehos-tools)

- The four subcommands of `mix ehos.server`, with its flags and its prompts, on the code of step 2.
- `server status` also reports the node's CPU and memory, read over SSH, and works with EHOS
  stopped (D-87).
- Ends with a server made, reached, read and removed on Oracle Cloud with the binary, by hand.

### 5 · `install` (ehos-tools)

- `ehosctl install --version V` (the newest release by default) resolves `V` to the image's digest,
  the chart and the modules through `release.json`, so nobody copies a digest. The registry
  credential as today (`GHCR_TOKEN`).
- What it installed goes into the Helm release's values, for `upgrade` to read.
- Ends with EHOS installed by version on a server made in step 4, and on a local k3d cluster.

### 6 · `upgrade` (both)

- `ehosctl upgrade [--to V]`: the running version and digest from the cluster; the versions after it
  and each one's notes (`ehosctl changelog`'s reading); then the same install with the newer
  release, waiting until the console answers.
- A downgrade is refused unless `--allow-downgrade`, since migrations do not run backwards.
- Before an upgrade whose migrations change the governance database, it asks for a backup, or says
  plainly that there is none (#249). Which release changes the database is said by its
  `release.json` (D-92), not guessed.
- `ehosctl versions`' row for EHOS names `ehosctl upgrade` instead of "does not exist yet".
- In eh-os, the Cluster job installs the newest release first, then upgrades to the build under
  test: every pull request then shows its migrations run over the last release's data.

### 7 · The Mix tasks go, and the server check drives `ehosctl`

- `mix ehos.server` and `mix ehos.install` are removed; `mix ehos.cluster` and the developer's
  `mix ehos.doctor` stay.
- `mix ehos.server.check` drives a pinned `ehosctl`, checked by its SHA-256 as the Stage 7 closing
  test does (`Ehos.Ehosctl`).
- `docs/INSTALLING.md` is rewritten for `ehosctl`, with no checkout of eh-os; `docs/DEVELOPMENT.md`,
  the chart's README and the OpenTofu comments follow.
- `ehosctl` 0.4.0 is released (the tag is the user's), and pins `ehos_app` 0.8.0.

### 8 · The closing test

The server check, started by hand on Oracle Cloud (D-85), with the released `ehosctl` and no eh-os
checkout in the steps it times:

1. `ehosctl doctor` passes;
2. `server up`, `tunnel`, `status`;
3. `install --version` the previous release;
4. ehos-ledger deployed and serving, as today;
5. `upgrade` to the newest release, ledger still serving, its data kept;
6. a downgrade refused;
7. `server down`, and nothing left at the provider.

**It ends** when that run passes within D-85's budget and the Cluster job's upgrade test passes on
`main`.

### 9 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, and the
milestone closed.

## Not in this stage

- Backups and a restore (#249): `upgrade` says there is none.
- The real runs on AWS and GCP (#273): the modules move, and the closing test runs on Oracle Cloud.
- A shared, locked OpenTofu state (#251), a client's own domain (#248), GitOps (D-79's revisit), a
  partner's installation run without us.
- `db connect` and `tunnel` to an application: Stage 14.
- Windows: `ehosctl` has no Windows build.

## Risks

- **Two repositories again.** Under option A, every change to installing is an ehos-tools pull
  request, then a pin in eh-os; a fault found by the Cluster job is fixed in the other repository.
  Step 2 keeps a directory override so eh-os can test a change before the pin moves.
- **The first EHOS release.** Step 1 is the first time eh-os's release job publishes; the closing
  test needs two releases that carry a chart, so 0.5.0 and one after it.
- **The server check costs money and time.** It stays started by hand, within D-85's ceilings.
- **An installation made with Mix.** Its `~/.ehos/<name>/` must be read by `ehosctl` as it is:
  Stage 10's server is the case to check before step 7 removes the tasks.
