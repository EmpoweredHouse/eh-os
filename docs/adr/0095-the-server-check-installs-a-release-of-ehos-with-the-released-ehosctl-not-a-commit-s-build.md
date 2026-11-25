---
status: accepted
date: 2026-10-12
decision-makers: [Emil]
consulted: []
---

# D-95 · The server check installs a release of EHOS with the released `ehosctl`, not a commit's build

*Amended by [D-200](0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md) (accepted, 25 November 2026):* CI on `main` publishes `sha-<commit>` for each commit that changes code, not for a commit of prose alone; a release's version commit always has one.

Amends [D-85](0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md):
its fourth driver, "the job runs what an operator runs", and the input it is started with.

## Context and problem statement

D-85's server check makes a server from nothing in a cloud, installs EHOS, deploys ehos-ledger, runs
Stage 10's checks and removes everything. It was started with a commit's image, by digest, from the
summary of CI's Publish index job, and installed it with `mix ehos.server` and `mix ehos.install`
from a checkout of eh-os: the operator's documented path when D-85 was written.

[D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)
moved that path to `ehosctl`, and Stage 13 removes the two Mix tasks (step 7, #429). An operator
now runs `ehosctl server up`, `ehosctl install --version V` and `ehosctl upgrade --to W`, and
`ehosctl` installs only what an EHOS release publishes: its image and chart, each by digest, from
its `release.json`. A commit's image is published, but its chart is not: the release job pushes a
chart only for a release. So the check can no longer both install a commit and do what an operator
does.

## Decision drivers

1. **The check runs what an operator runs** (D-85's fourth driver), now the released `ehosctl`.
2. **One installation path to keep**, not one for operators and another for the check.
3. **Stage 13's closing test** installs one release and upgrades to the next with `ehosctl`, on a
   server, within D-85's budget.
4. **What a commit breaks is still found before an operator meets it.**

## Considered options

1. **Releases:** the check installs a release by version with the released `ehosctl`, and can
   upgrade it to a later release.
2. **Commits and releases:** CI on `main` also publishes every commit's chart (`sha-<commit>`), and
   `ehosctl install` takes a hidden option for a commit, resolved by those tags.
3. **A hybrid:** the check drives `ehosctl` for the server and for releases, and installs a commit's
   build with `EhosPlatform` from a checkout.

## Decision outcome

Chosen option: **"Releases"** (the user, 12 October 2026, on #429), because it is the only option in
which the check does exactly what an operator does, with one installation path, and it is what
Stage 13's closing test needs anyway.

- `mix ehos.server.check --version V [--upgrade-to W]` and the workflow's `version` and
  `upgrade_to` inputs replace `--digest`. Each version must be a release whose `release.json` names
  an image and a chart, checked before anything is made.
- The check runs the `ehosctl` release eh-os pins (`Ehos.Dev.Ehosctl`), downloaded from ehos-tools
  and checked against the release's `SHA256SUMS` and the SHA-256 pinned for it: `doctor`,
  `server up`, `tunnel`, `status`, `install`, and with `--upgrade-to`, `upgrade --yes` and a
  downgrade refused; `server down` removes the server. The ledger, the governance plane down, G-23
  and the restart are checked as before, through the kubeconfig `ehosctl` wrote.
- The rest of D-85 holds: started by hand, the secrets in the `server-check` environment, one run at
  a time, the budget, and the server always removed.

### Consequences

- Good, because a green run says the released `ehosctl` and the released EHOS work together on a
  server made from nothing, which is what an operator relies on.
- Good, because the installation code has one path, and no option of `ehosctl` exists for
  developers alone.
- Bad, because a commit is no longer checked on a server before it is released. What a commit
  breaks on k3d is found by the Cluster job on its pull request, which since #422 also upgrades the
  last release to the build; what breaks only on a real server is found after the release, and
  fixed by a patch release. The check is cheap to run right after a release.
- Bad, because the check needs a token that reads ehos-tools' releases, where `ehosctl` is
  downloaded from, beside the job's own: a GitHub App token for that repository alone, minted in
  the job, as the Cluster job mints one for Stage 7's closing test.
- Neutral: the check moves to a new `ehosctl` when eh-os's pin moves, as Stage 7's closing test
  does.

### Confirmation

- `test/ehos/dev/server_check_test.exs` runs the check on a fake `ehosctl`, and fails if it no
  longer calls `server up`, `install --version`, `upgrade --to` or `server down`, or if a downgrade
  is not refused.
- `test/mix/tasks/ehos.server.check_test.exs` fails if the task takes `--digest` again.
- Stage 13's closing test (step 8) is a run of this check that installs the previous release,
  upgrades to the newest, and is refused the way back.

## Pros and cons of the options

### Releases

- Good, because it is what an operator does, with the binary an operator installs.
- Good, because nothing new is published or added to `ehosctl`.
- Bad, because a commit is checked on a server only once released.

### Commits and releases

- Good, because a commit could be checked on a server before its release.
- Bad, because every commit on `main` would publish a chart to GHCR, a second artifact per commit
  to keep and clean up.
- Bad, because `ehosctl install` would take an option no operator should use, and that option would
  be shipped in every release.

### A hybrid

- Good, because commits are still checked on a server.
- Bad, because the check would install a commit through `EhosPlatform` and a release through
  `ehosctl`: two paths, and a green run would not say which of them an operator's install takes.

## More information

Decided under #429 (Stage 13, step 7). Revisit when a commit's build is wanted on a server before
its release often enough to be worth publishing its chart: option 2 then, with the option kept out
of `ehosctl`'s help.
