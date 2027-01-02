---
status: accepted
date: 2026-10-11
decision-makers: [Emil]
consulted: []
---

# D-92 · The installation code is a package in ehos-tools that `ehosctl` and `mix ehos.cluster` both use, and EHOS's release carries the chart and the OpenTofu modules it installs

*Amended by [D-268](0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md) (accepted, 29 December 2026, not built yet):* the
package also makes the local k3d cluster, and `release.json` names the oldest Kubernetes that a local
cluster may have for the release.

Answers the two questions
[D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
left to Stage 13. Amends
[D-27](0027-local-toolchain-and-cluster.md),
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
[D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)
and [D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md).

## Context and problem statement

An operator makes a server and installs EHOS from a checkout of eh-os, with `mix ehos.server` and
`mix ehos.install`. The code behind them is `Ehos.Dev.Server`, `Ehos.Dev.Server.Provider` and
`Ehos.Dev.Install`: about 2,200 lines, with 2,300 lines of tests. It runs `tofu` on
`deploy/tofu/<provider>`, `ssh` for the tunnel, and `helm` and `kubectl` with the chart packaged from
`deploy/charts/ehos`. Every path is relative to the checkout, and no release ships the chart or the
modules. The image index is tagged `sha-<commit>`. An operator copies its digest from a CI job's
summary, and nothing knows which version runs.

D-87 moves this behind `ehosctl`'s platform plane and removes the two Mix tasks. It requires one copy
of the code: `mix ehos.cluster` installs into k3d with the functions that install a server (D-79),
and CI's Cluster job tests them on every ready pull request. D-87 left two questions open. Where does
the code live so that both use it? And how does `ehosctl`, a binary in ehos-tools, get the chart and
the modules of the EHOS version it installs? `ehosctl upgrade` (ROADMAP, Stage 13) adds a third: how
a command that may not sign in learns the running version.

## Decision drivers

1. **One copy of the installation code** (D-87). The Cluster job keeps testing it on every pull
   request, with no release of `ehosctl` in between.
2. **What installs a version of EHOS is versioned with it.** The chart, its migrations and the server
   module change with EHOS, not with the tool. `upgrade --to` needs every version's chart.
3. **Nobody copies a digest** (ROADMAP, Stage 13): a version resolves to what it installs.
4. **The platform plane never signs in.** `Ehosctl.CommandTest` keeps a platform command away from
   the sign-in code (D-87).
5. **No Phoenix in `ehosctl`.** ehos-tools' AGENTS.md: EHOS is no package's dependency.

## Considered options

Where the code lives:

- **A.** A package in ehos-tools that `ehosctl` compiles in and eh-os depends on
- **B.** A package inside eh-os that `ehosctl` takes as a sparse git dependency
- **C.** The code moves into `ehosctl`; `mix ehos.cluster` runs a pinned `ehosctl install`

How `ehosctl` gets what it installs:

- **1.** EHOS's release carries the chart and the modules
- **2.** `ehosctl` embeds them

## Decision outcome

Chosen: **A** and **1** (the user, 11 October 2026).

- **The installation code moves into a package in ehos-tools.** It is called `ehos_platform` unless
  step 2 finds a better name. It holds the server, the providers, the installer and the command
  runner, with their tests, and depends on nothing of EHOS's.
  - `ehosctl` compiles it in.
  - eh-os depends on it as it depends on `ehos_design`
    ([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)): a sparse git
    dependency, pinned by the commit of a tag.
  - `Ehos.Dev.Cluster`, `Ehos.Dev.Ledger` and `Ehos.Dev.ServerCheck` stay in eh-os and call it.
  - The package takes the chart and the modules from a release or from a directory, so the Cluster
    job installs the checkout's chart.
- **EHOS's release publishes what installs it.** The release job (D-91) also does two things:
  - it pushes the chart to `oci://ghcr.io/empoweredhouse/charts/ehos`, by digest;
  - it attaches the OpenTofu modules, with the cloud-init template, as one archive with its SHA-256.

  `release.json` gains three fields (additive, so still `ehos.release/v1`):
  - `chart`: its reference by digest;
  - `modules`: the asset's name and SHA-256;
  - `migrates`: `true` when the release adds a migration of the governance database since the
    previous release.

  `ehosctl install --version V` and `upgrade --to V` read them through `release.json`. They check
  the chart's digest and the archive's SHA-256 before using either.
- **The tools are pinned and run through mise.**
  - `ehosctl` pins OpenTofu, Helm and kubectl at the versions eh-os's `.tool-versions` pins.
  - It runs them through `mise exec <tool>@<version>`, as `init` runs Erlang and Elixir.
  - `ehosctl doctor` says what is missing and the command that installs it, and installs nothing
    itself. `ssh` is the system's.
- **The running version is read from the cluster.**
  - `install` writes the version, the image's digest and the chart's digest into the Helm release
    it makes.
  - `upgrade` reads them back through the installation's kubeconfig, so it never calls
    `GET /api/v1`, which needs a credential.
- **The amendments:**
  - **D-27:** Mix is no longer the entry point for installing EHOS; it stays the entry point for
    building and testing it.
  - **D-77:** `ehosctl server` runs OpenTofu and k3s, not Mix.
  - **D-79:** the installer is `ehosctl install`, and the upgrade is `ehosctl upgrade`, by version.
  - **D-91:** `release.json` has the three fields above.

### Consequences

- **Good:**
  - The Cluster job keeps testing the installation code on every pull request, as today. The pin
    moves when the code changes, and a directory override tests a change before it does.
  - A version resolves to its image, chart and modules, each checked by digest. An operator needs
    no checkout of eh-os and copies no digest.
  - `ehosctl` stays free of Phoenix and of eh-os, and a release of it installs any EHOS release
    that publishes a chart.
- **Bad:**
  - A change to installing is two pull requests: the package in ehos-tools first, then the pin in
    eh-os. eh-os already pays this for `ehos_design`. The directory override lets eh-os's CI test
    the change before the pin moves.
  - The chart is published to GHCR, a second artifact besides the image. While the repositories
    are private, `helm pull` needs a registry credential, the same `GHCR_TOKEN` the installer
    already asks for.
  - Only a release made after this decision can be installed by version. Earlier digests are
    installed by `--digest`, which stays for development and for the server check of a commit.
  - mise becomes a requirement of the platform plane, as it already is of `init` and `verify`.
- **Neutral:** `mix ehos.doctor` stays the developer's check of a checkout. `ehosctl doctor` is the
  operator's check of the platform plane's tools.

### Confirmation

- **The Cluster job passes on the moved code,** with the chart from the checkout. In Stage 13 it
  also installs the newest release, then upgrades to the build under test.
- **A test in the package fails when `install` uses a chart or an archive that does not match its
  digest.**
- **`Ehosctl.CommandTest` lists `server`, `install`, `upgrade` and `doctor` as `:platform`,** and
  keeps them from the sign-in code.
- **Stage 13's closing test,** the server check (D-85) driven by the released `ehosctl`:
  - it installs the previous release by version;
  - it upgrades to the newest;
  - it is refused a downgrade.
- **eh-os's release job, run by hand,** shows the three new fields of `release.json`, and the
  published chart and archive match them.

## Pros and cons of the options

### A. A package in ehos-tools

- Good, because the code is in one place and the Cluster job tests it without a release.
- Good, because `ehos_design` set the pattern: eh-os already depends on a package of ehos-tools,
  pinned by a tag's commit, with the CI App reading ehos-tools.
- Bad, because the code moves away from the chart and the migrations it installs. Option 1 brings
  those back with EHOS's release.

### B. A package inside eh-os

- Good, because the code stays beside the chart.
- Bad, because ehos-tools' rule that EHOS is no package's dependency would go.
- Bad, because the CI App behind ehos-tools' builds does not read eh-os.
- Bad, because every `ehosctl` release would pin an eh-os commit and so name an EHOS version.

### C. The code only in `ehosctl`

- Good, because the Cluster job would test the binary itself.
- Bad, because eh-os's CI would wait for an `ehosctl` release before testing a change to installing.
  D-87 names this bad consequence.
- Bad, because a developer's local cluster would need the binary.

### 1. EHOS's release carries the chart and modules

- Good, because what installs a version is published with it, and `upgrade --to` finds every
  version's chart.
- Bad, because the release job publishes two more artifacts, and the chart needs a registry
  credential while private.

### 2. `ehosctl` embeds them

- Good, because nothing else is published.
- Bad, because each `ehosctl` release would install one EHOS version, and an upgrade would need
  another binary.
- Bad, because Burrito reuses its unpack directory for a binary of the same version
  (ehos-tools#100), so an embedded chart could be stale.

## More information

- **Decided under:** step 0 of Stage 13 (no issue; [the plan](../plans/stage-13-ehosctl-for-the-operator.md)).
- **What it follows:** D-87's "The installation code is not copied", and D-91's note that Stage 13's
  `upgrade` has what it needs once a release names its digest.
- **What will be ehosctl's own decision:** how platform commands run their tools, and where they
  keep `~/.ehos/<name>/` in relation to `ehosctl`'s installations (T-07). These are a `T-xx` in
  ehos-tools.
- **Revisit:**
  - when ehos-tools and eh-os are public, which makes the registry credential for the chart go;
  - when a GitOps controller installs EHOS (D-79's revisit), which would read the same chart and
    `release.json`.
