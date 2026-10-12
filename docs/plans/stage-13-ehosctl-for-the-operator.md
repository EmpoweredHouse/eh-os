# Stage 13 · `ehosctl` for the operator

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 13 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/6); a step's issue is opened when the step
starts, in eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, D-92, the stage in ROADMAP.md and TESTING.md | ☑ merged on 11 October 2026 (`006c700f`); [D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md) accepted by the user on 11 October 2026 | PR #390; this row's pull request (D-92 accepted); [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/6) |
| 1 · EHOS releases what installs it | ☑ released on 12 October 2026: [EHOS 0.5.0](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.5.0) | [#392](https://github.com/EmpoweredHouse/eh-os/issues/392); PR #398 (the release job), PR #400 (0.5.0) |
| 2 · The installation code in one place | ☑ merged on 12 October 2026; Cluster passed on `main` | [#404](https://github.com/EmpoweredHouse/eh-os/issues/404); ehos-tools#143, PR ehos-tools#145 (the package), `ehos_platform-v0.1.0`; PR #409 (the pin) |
| 3 · The platform plane's foundation and `doctor` (ehos-tools) | ☑ merged on 12 October 2026; T-13 accepted by the user the same day | [#406](https://github.com/EmpoweredHouse/eh-os/issues/406); ehos-tools#146, PR ehos-tools#147 |
| 4 · `server up`, `down`, `status`, `tunnel` (ehos-tools) | ☑ merged on 12 October 2026; run on Oracle Cloud the same day | [#415](https://github.com/EmpoweredHouse/eh-os/issues/415); ehos-tools#153, PR ehos-tools#156 |
| 5 · `install` (ehos-tools) | ☑ merged on 12 October 2026; run on Oracle Cloud the same day | [#421](https://github.com/EmpoweredHouse/eh-os/issues/421); ehos-tools#161, PR ehos-tools#163 |
| 6 · `upgrade` (both) | ☑ merged on 12 October 2026; Cluster passed on PR #426; run on Oracle Cloud the same day | [#422](https://github.com/EmpoweredHouse/eh-os/issues/422); ehos-tools#164, PR ehos-tools#166 (`upgrade`), `ehos_platform-v0.2.0`; PR #426 (the pin and the Cluster job's upgrade) |
| 7 · The Mix tasks go, and the server check drives `ehosctl` | ☑ merged on 12 October 2026; Cluster passed on PR #436; D-95 accepted | [#429](https://github.com/EmpoweredHouse/eh-os/issues/429); `ehos_platform-v0.3.0`, ehosctl `v0.6.0` (ehos-tools#178, #179); PR #436 |
| 8 · The closing test | ☑ passed on Oracle Cloud on 12 October 2026, from the user's machine; Cluster passed on `main` (run 38302796081) | [#437](https://github.com/EmpoweredHouse/eh-os/issues/437); PR #443 (D-95's test); the workflow's first run is #438 |
| 9 · Close the stage | ☑ the evidence record, [stage-13.md](../evidence/stage-13.md); no release of EHOS; the open follow-ups stay under the milestone | [#444](https://github.com/EmpoweredHouse/eh-os/issues/444) |

**Current: the stage is closed** on the merge of its evidence record,
[stage-13.md](../evidence/stage-13.md), without a release of EHOS (#444). An operator makes a
server, installs EHOS by version and upgrades it with the released `ehosctl` 0.6.0 alone, as
`docs/INSTALLING.md` says; `mix ehos.server` and `mix ehos.install` are gone. The closing test did
all of it on Oracle Cloud in one unattended run of 12 minutes, 0.5.0 upgraded to 0.6.0 and the way
back refused (#437), and every pull request's Cluster job upgrades the newest release to its build.

**Next:** nothing in this stage. Its follow-ups are taken up by priority (`CONTRIBUTING.md`), the
Server check workflow's first run (#438) among them.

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

[D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md) answers what D-87 left to this stage. The user chose on 11 October 2026 and
accepted the record the same day.

- **Where the code lives:** a package in ehos-tools (`ehos_platform`, unless step 2 finds a better
  name) holds `Server`, `Provider`, `Install` and the command runner. `ehosctl` compiles it in, and
  eh-os depends on it as it depends on `ehos_design` (D-72), so `mix ehos.cluster` and the Cluster
  job keep testing it. A package in eh-os, and the code only in `ehosctl`, lost.
- **How `ehosctl` gets what it installs:** EHOS's release pushes the chart to GHCR by digest and
  attaches the OpenTofu modules with their SHA-256. `release.json` names them, with `migrates` for a
  release that changes the governance database. Embedding them in `ehosctl` lost.
- **The tools:** OpenTofu, Helm and kubectl, pinned, run through `mise exec`; `doctor` names what is
  missing.
- **The running version:** `install` writes it into the Helm release; `upgrade` reads it back
  through the kubeconfig, never through `GET /api/v1`.

## Work in other repositories

- **`ehos-tools`**: steps 3 to 6, each with an issue there; the package of option A in step 2; a
  `T-xx` for what is the tool's own (how platform commands run tools, where `ehosctl` keeps
  `~/.ehos`); `ehosctl` 0.5.0 with the platform plane (0.4.0 was released on 12 October 2026 without it).
- **eh-os-contract**: nothing.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, D-92, the stage in ROADMAP.md and TESTING.md

This file; D-92, with its amendments to D-27, D-77, D-79 and D-91; the plan's link in
`docs/ROADMAP.md`; Stage 13's row in `docs/TESTING.md`'s "What closes each stage"; the milestone.
Ends with it merged and D-92 accepted.

### 1 · EHOS releases what installs it

- The release job (D-91) publishes the chart and the OpenTofu modules beside the image, and names
  both in `release.json`:
  - A job that compiles nothing packages the chart and pushes it to a registry of its own to
    learn the digest GHCR will give it; the release pushes the same package to
    `oci://ghcr.io/empoweredhouse/charts/ehos` and stops if the digest differs.
  - The modules are `deploy/tofu`, the cloud-init template with them, as one archive from
    `git archive`, attached with its SHA-256, so a preview and the release of a commit agree.
  - `release.json`'s `migrates`: whether `priv/repo/migrations` changed since the previous
    published release in the commit's history; `true` with none.
- `mix ehos.release.file` and `Ehos.Version.release/1` write the three fields; `docs/releases.md`
  says what they are and how to read them. The amendment of D-91 is in D-92.
- A run by hand on `main` shows the chart's digest, the archive's SHA-256 and `migrates`, and
  publishes nothing.
- **EHOS 0.5.0**, the first GitHub release of eh-os, with what Stages 7 and 9 merged so far: a
  release pull request, then the tag, which is the user's. `install` and `upgrade` need a release
  to read, and the closing test needs two.
- Depends on nothing of this stage. Reading the fields is steps 5 and 6; the package's access for
  other repositories' CI is step 6's.
- Ends with a published release whose `release.json` names an image, a chart and modules that
  `helm pull` by digest and a checksum check accept.

### 2 · The installation code in one place

- A package `ehos_platform` in ehos-tools takes `Ehos.Dev.Server`, `Server.Provider`, `Install`,
  `CommandRunner` and `TmpDir`, with their tests, as `EhosPlatform.*`, and the two manifests the
  installer applies, the installation's CA and the CoreDNS rule (`deploy/k3d/`). It depends on
  nothing of EHOS's.
- What it installs comes from a source: a directory (an eh-os checkout: `deploy/charts/ehos`,
  `deploy/tofu`), or a release (the chart by digest, and the modules' archive checked by its
  SHA-256 before it is unpacked). A test refuses an archive whose SHA-256 differs.
- Two known faults are fixed on the way: #220 (every prerequisite upgraded on every run, and
  CloudNativePG pinned by version only) and #291 (SSH control commands without a timeout).
- eh-os depends on it as on `ehos_design`, pinned by the commit of the tag `ehos_platform-v0.1.0`,
  and `EHOS_PLATFORM_PATH` points it at a checkout of ehos-tools to test a change before the pin
  moves. `Ehos.Dev.Cluster`, `Ledger`, `ServerCheck` and the checks stay in eh-os and call it with
  the checkout as their source.
- Two pull requests: the package in ehos-tools (its own issue), then the pin in eh-os.
- Ends with `mix ehos.cluster` and the Cluster job passing on the moved code, and `mix ehos.server`
  and `mix ehos.install` still working, now as thin callers, until step 7.

### 3 · The platform plane's foundation and `doctor` (ehos-tools)

- [T-13](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0013-ehosctl-runs-the-platform-plane-s-tools-pinned-through-mise-and-keeps-an-installation-s-server-under-the-name-its-governed-commands-use.md)
  (ehos-tools, proposed): the tools run as `mise exec <tool>@<pin> --` with the pins in
  `ehos_platform` (`EhosPlatform.Tools`), and a server stays in `~/.ehos/<name>/` under T-07's
  name (`--installation`, `EHOSCTL_INSTALLATION`, the current one, else `trial`), so one made with
  Mix is taken over as it is.
- `ehosctl` compiles in `ehos_platform` and runs it through `Ehosctl.PlatformRunner`.
- `ehosctl doctor`: each tool against its pin (`mise where`, installing nothing) with the command
  that installs it, `ssh`, and the cloud credentials it sees, never printed. Exit 0 when every tool
  is there and one provider's credentials are seen.
- `Ehosctl.CommandTest` lists `doctor` as `:platform`.
- Depends on step 2's package. Ends with `ehosctl doctor` reporting this machine, and its pull
  request merged in ehos-tools.

### 4 · `server up`, `down`, `status`, `tunnel` (ehos-tools)

- `ehosctl server up | down | status | tunnel [--close]` on the platform plane: `mix ehos.server`'s
  four subcommands, with its flags, its prompt before `down` (`--yes`) and its passphrase
  (`EHOS_STATE_PASSPHRASE`), on `EhosPlatform.Server` run through `Ehosctl.PlatformRunner` (T-13).
- The installation is named as T-13 says: `--installation`, `EHOSCTL_INSTALLATION`, the current
  one, else `trial`; a name the OpenTofu module refuses is refused before anything runs.
- The OpenTofu modules come from an EHOS release, never a checkout: `--version V`, by default the
  release `up` last used for the installation, else the newest. The archive `release.json` names is
  downloaded through the GitHub API and checked by its SHA-256 (`EhosPlatform.Source.release/1`)
  before anything is unpacked, and `up` records the version, so `down`, `status` and `tunnel`
  plan against the modules that made the server.
- `server status` also reports the node's CPU and memory, read over SSH, and works with EHOS
  stopped (D-87).
- Depends on steps 2 and 3. Stage 10's server, made with Mix, is read by `server status` as it is.
- Ends with the commands tested on a fake runner, and a server made, reached, read and removed on
  Oracle Cloud with the binary, by hand, with the user's consent.

### 5 · `install` (ehos-tools)

- `ehosctl install [--installation N] [--version V] [--host H]` on the platform plane, on
  `EhosPlatform.Install` through `Ehosctl.PlatformRunner`, into the server `ehosctl server` made
  and its tunnel.
- `--version V`, the newest release by default, is resolved through its `release.json`: the image
  by digest and the chart by digest, so nobody copies a digest. The registry credential as today
  (`GHCR_TOKEN`), needed only until the cluster holds it.
- The version, the image's digest and the chart's digest go into the Helm release's values
  (D-92), and `install` reads them back first: the same version again installs it again, another
  is refused and left to `upgrade` (step 6).
- The installation goes into `config.json` under its name, with the console's URL and the
  installation's CA (T-13, T-14), so `ehosctl login --installation N` needs no `EHOSCTL_CA_FILE`.
- A local k3d cluster stays `mix ehos.cluster`'s, from a checkout: the Cluster job's upgrade test
  (step 6) runs through Mix, and nothing in this stage installs k3d with `ehosctl`.
- Ends with EHOS installed by version on a server made with `ehosctl server up` on Oracle Cloud,
  signed in to with `ehosctl login`, and the server removed, by hand, with the user's consent.

### 6 · `upgrade` (both)

- `ehosctl upgrade [--installation N] [--to V] [--allow-downgrade] [--yes]` on the platform plane,
  on `EhosPlatform.Install` through `Ehosctl.PlatformRunner`, as `install` runs it.
- **What runs, from the cluster:** `EhosPlatform.Install.installed/1` reads the Helm release's
  history, takes `installed` from its last `deployed` revision, and says what the last attempt was
  when it is not that one. A last revision `pending-*` (an operation running, or one that was
  interrupted) is refused with how to find out which; a `failed` one is said, and the upgrade starts
  from what last deployed. `install` reads the same, so a first install that failed no longer reads
  as running its version (#421).
- **The versions after it and their notes,** read as `ehosctl changelog` reads them, then the same
  install as `install`'s with the newer release, by digest, waiting until the console's certificate
  is issued. `--to V` names the release, the newest by default.
- **A downgrade is refused** unless `--allow-downgrade`, since migrations do not run backwards; the
  same version is `install`'s, and `upgrade` says so.
- **Migrations and backups:** when a release after the running one up to the target says
  `migrates: true` in its `release.json`, or says nothing, `upgrade` says that the governance
  database will change and that EHOS keeps no backup of it (#249), and asks; `--yes` answers for a
  run without a terminal.
- **An EHOS that `mix ehos.install` installed** records no version. Its image's digest, which the
  chart's values hold, is matched against the releases' images; what the issue decides covers one
  that matches no release, as Stage 10's does.
- `ehosctl versions`' row for EHOS names `ehosctl upgrade` instead of "does not exist yet".
- **In eh-os,** the Cluster job installs the newest release on k3d first, from GHCR by digest, with
  a person invited into it, then upgrades to the build under test, whose cluster tests then run: every
  pull request shows its migrations run over the last release's data. This needs `ehos_platform`
  0.2.0 (`installed/1`, a release's chart with a registry credential), pinned by its tag's commit.
- Depends on step 5. Ends with `upgrade` tested on a fake runner in ehos-tools, the Cluster job's
  upgrade passing on eh-os's pull request, and, with the user's consent, EHOS 0.5.0 upgraded to
  0.6.0 on a server on Oracle Cloud and a downgrade refused there.

### 7 · The Mix tasks go, and the server check drives `ehosctl`

- **ehos-tools first:** `ehos_platform` 0.3.0 (with `pull_credential/1`, ehos-tools#174) and
  `ehosctl` 0.6.0, the first release with `install` and `upgrade` (0.5.0 went out with `server`
  alone), released after a preview of `main` with e2e on its four platforms.
- `mix ehos.server` and `mix ehos.install` are removed, with their tests; `mix ehos.cluster` and
  the developer's `mix ehos.doctor` stay. `mix ehos.cluster deploy` takes `pull_credential/1`,
  which closes ehos-tools#174.
- **The server check checks a release, not a commit** (the user, 12 October 2026; D-85 amended
  by a record): `mix ehos.server.check --version V` and the workflow's `version` input in place of
  `--digest`. It drives a pinned `ehosctl`, checked by its SHA-256 as Stage 7's closing test does
  (`Ehos.Ehosctl`, moved to 0.6.0): `doctor`, `server up`, `tunnel`, `status`, `install
  --version`, the ledger, the governance plane stopped and the restart as today, and `server
  down`. With `--upgrade-to W` it also runs `upgrade --to W --yes` with the ledger still serving
  and its data kept, and a downgrade refused: step 8's run. A commit before a release is checked
  by the Cluster job alone; a release that fails on a server is followed by a patch.
- `docs/INSTALLING.md` is rewritten for `ehosctl`, with no checkout of eh-os; `docs/DEVELOPMENT.md`,
  the chart's README and the OpenTofu comments follow.
- Depends on step 6. Ends with the Mix tasks gone, `mix precommit` and the Cluster job passing on
  its pull request, and the server check's workflow taking a version; its run on Oracle Cloud is
  step 8's.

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
