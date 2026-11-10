---
status: proposed
date: 2026-11-10
decision-makers: []
consulted: []
---

# D-165 · Each EHOS repository keeps its dependencies current with Renovate run in a workflow of its own under one GitHub App, a weekly scan checks the images installations run, and a generated application uses Dependabot

## Context and problem statement

EHOS is built from three private repositories: eh-os, ehos-tools and eh-os-contract. Each pins its
dependencies: Hex packages in `mix.lock`, actions by commit or tag, base images by digest, tools in
`.tool-versions`, OpenTofu providers in `.terraform.lock.hcl`, and the images the chart runs by
digest in `deploy/charts/ehos/values.yaml`. Some pins are in no file that an ecosystem tool reads:
the `ARG`s of eh-os's `Dockerfile` that name its base images, and versions held in Elixir module
attributes, such as `@unittest_version` in `tools/ehos_dev/lib/ehos/dev/chart.ex` and the pins of
`Ehosctl.Template` in ehos-tools. Except in one place, nothing tells anyone that one of these pins has
a newer version or a fix.

That one place is ehos-tools'
[T-24](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0024-acme-dns-s-image-is-kept-current-by-renovate-run-in-a-workflow-of-ehos-tools-under-a-github-app-of-its-own.md)
(proposed). It runs Renovate in a workflow of ehos-tools, `.github/workflows/renovate.yml`, under a
GitHub App of its own, *ehos-tools Renovate*, for acme-dns's image only. It also scans the pinned
digest of that image every week (`.github/workflows/acme-dns-scan.yml`). T-24 says that widening
Renovate is decided on its own, and that eh-os's dormant configuration is eh-os's decision. eh-os
has had `.github/renovate.json5` since September 2026. It never ran: no Renovate app is installed in
the EmpoweredHouse organisation, and T-24's App is not installed yet either. eh-os-contract has no
update tool. On all three repositories, GitHub's code scanning, secret scanning and Dependabot
security updates are disabled. The organisation is on GitHub Team.

Scanning has the same gap in time. eh-os's CI scans the `ehos` image with Trivy (`HIGH,CRITICAL`,
`ignore-unfixed`) before it is published, and never again. An installation runs that digest, and the
third-party images `values.yaml` pins, for months, while advisories against them are published. The
[threat model](../architecture/cross-cutting/threat-model.md) lists "a dependency to the build"
with the lock, the digests, `deps.audit`, `hex.audit` and Trivy as its guards. Each of these guards
looks only at the day of a build. Applications that `ehos_app` generates publish a private image to
GHCR from the template's `ci.yml` with no scan at all, and pin part of their actions by tag, not
commit.

The decision spans the three repositories and what a generated application gets, so it is EHOS's
decision ([README](README.md), "Whose decision"). ehos-tools records only what it does about it.

## Decision drivers

- Every pin moves, including those that no ecosystem file holds: `ARG`-based image references,
  digests in Helm values, and versions in Elixir module attributes.
- An update is a pull request that runs CI like any other, and a person merges it
  ([CONTRIBUTING.md](../../CONTRIBUTING.md)).
- The credential that writes to a repository can do as little as possible, and as little
  third-party code as possible holds it. All three repositories and their images are private.
- One set of rules to keep, not three that drift apart.
- Costs stay within what GitHub Team includes, or the record names them.
- A standard, community-proven tool, not one of our own.

## Considered options

Dependency updates:

1. Renovate run self-hosted under T-24's App, with one workflow in each repository
2. Dependabot
3. The hosted Mend Renovate app (Community Cloud)

Scanning:

1. Trivy before publish, and a weekly scan of the digests installations run, as one reusable workflow
2. GitHub Advanced Security (Code Security and Secret Protection) on the private repositories

Generated applications:

1. Dependabot, Trivy before the image is pushed, and actions pinned by commit
2. Renovate, as in the three repositories

## Decision outcome

Chosen options: **"Renovate run self-hosted under T-24's App, with one workflow in each
repository"**, **"Trivy before publish, and a weekly scan of the digests installations run"**, and
**"Dependabot, Trivy before the image is pushed, and actions pinned by commit"** for generated
applications. Renovate is the only tool that moves every pin. One workflow in each repository keeps
each job's write token to its own repository. Paid scanning of private repositories gives little for
code that is mostly Elixir. A generated application cannot assume a GitHub App in its owner's
organisation.

Dependency updates:

- The *ehos-tools Renovate* App of T-24 is installed on eh-os, ehos-tools and eh-os-contract.
- Each repository has its own `.github/workflows/renovate.yml`, as ehos-tools has. The token that
  the workflow mints with `actions/create-github-app-token` gives access to that repository only
  (`repositories: <its own name>`). The App's Client ID and private key are secrets of a GitHub
  environment, `renovate`, in each repository, whose deployment branches are `main` only. The cron
  of the workflow says when Renovate runs; `renovate.json5` has no `schedule` of its own.
- One shared preset, `renovate/default.json5` in the public `EmpoweredHouse/.github` repository,
  holds the rules that the three repositories share: `config:recommended`,
  `helpers:pinGitHubActionDigests`, the labels, the `prHeader` with the `No issue:` and
  `No changelog:` lines, and how updates are grouped. Each repository's `renovate.json5` extends it
  and adds its own managers. The preset is public because it holds no secret, and because a job's
  token that reads only its own repository can then still read the preset.

Scanning:

- Trivy scans each image before it is published: as eh-os's CI and ehos-tools' `acme-dns.yml` do
  now.
- The weekly scan of `acme-dns-scan.yml` becomes a reusable workflow (`workflow_call`). It takes a
  list of image references and an issue title. It scans each image and opens or updates one issue
  when Trivy finds a HIGH or CRITICAL advisory with a fix. ehos-tools calls it for acme-dns. eh-os
  calls it for `ehos` at the digest of its latest release, and for the images pinned in
  `deploy/charts/ehos/values.yaml`.
- No paid GitHub Advanced Security now. CodeQL does not support Elixir. GitHub Code Security costs
  $30 and GitHub Secret Protection $19 for each active committer each month. Secret Protection is
  revisited on its own (see "More information").

Generated applications:

- `ehos_app`'s template writes a Dependabot configuration, `.github/dependabot.yml`. Its `review.yml`
  already skips Dependabot's pull requests.
- The template's `ci.yml` scans the image with Trivy before it pushes it, and pins all its actions by
  commit, so that Dependabot can move them.

### Consequences

- Good, because every pin in the three repositories moves by a pull request that runs CI and a
  person merges, including the pins in `ARG`s, Helm values and Elixir module attributes.
- Good, because no write credential of the three repositories leaves GitHub. Renovate reads the
  private images with the job's own `GITHUB_TOKEN`.
- Good, because eh-os's existing `renovate.json5` is already Renovate's. It runs with few changes
  once eh-os has the workflow.
- Good, because an installation learns about an advisory against what it runs within a week, not at
  the next release.
- Bad, because one App key can write to three private repositories instead of one. Mitigation: no
  single job's token reaches more than its own repository, and each copy of the key is in an
  environment that only a job on `main` can use.
- Bad, because there are three copies of the workflow and three `renovate` environments to keep,
  and an organisation admin must set up each. Mitigation: Renovate moves the pins of its own
  workflow; the shared preset keeps the rules in one place.
- Bad, because the three repositories and the generated applications use two tools. Mitigation:
  Dependabot is built into GitHub and needs nothing set up per customer organisation. Renovate stays
  where EHOS controls the organisation.
- Bad, because Dependabot in a generated application does not move the pins in its toolchain file
  (`.tool-versions`, read by `mise`), which Dependabot does not support. Mitigation: those pins come
  from the template; a new `ehos_app` release moves them.
- Bad, because the weekly runs use the Actions compute included with GitHub Team ($18 each month,
  shared with all CI in the organisation). A run is a few minutes of a Linux 2-core runner, at
  $0.006 each minute. Dependabot's runs in generated applications are free.
- Neutral: until the App is installed and T-24's first pull request is seen, nothing of this
  decision runs. Phase 0 below comes first.

### Confirmation

- The `Renovate` workflow's weekly run on `main` succeeds in each of eh-os, ehos-tools and
  eh-os-contract, and its token's installation lists that repository only.
- A Renovate pull request in eh-os moves a digest in `deploy/charts/ehos/values.yaml` or an `ARG` of
  the `Dockerfile`, and one in ehos-tools moves a pin of `Ehosctl.Template`.
- The weekly scan's run on `main` is green in eh-os and ehos-tools, or its issue is open.
- No test exists yet for the template: `ehos_app`'s installer test must check that a generated
  project has `.github/dependabot.yml`, a Trivy step before the push in `ci.yml`, and every action
  in `ci.yml` pinned by commit.

## Pros and cons of the options

### Renovate run self-hosted under T-24's App, with one workflow in each repository

- Good, because it reads every ecosystem the three repositories use: Mix, Actions, Dockerfiles,
  `docker-compose`, `.tool-versions` (`asdf`), Helm values, OpenTofu lock files, npm and pip. Its
  regex managers read the pins that no ecosystem file holds.
- Good, because the write key stays in GitHub, in an environment limited to `main`.
- Bad, because the App and three environments are ours to set up and keep.
- Bad, because one key reaches three repositories. One central workflow in ehos-tools, minting one
  token for all three, would be simpler, but would let ehos-tools' `main` write to eh-os and
  eh-os-contract. That variant is rejected.

### Dependabot

- Good, because it is built into GitHub: no App, no key, and its version updates use no Actions
  minutes.
- Good, because it supports `mix`, `docker`, `docker-compose`, `github-actions`, `helm`,
  `opentofu`, `terraform`, `npm` and `pip`.
- Bad, because it does not support `.tool-versions` or `mise`, and has no custom or regex managers.
  It cannot move the `ARG`-based image references, acme-dns's commit and version `ARG`s, or the pins
  in Elixir module attributes. T-24 rejected it for the same reason.
- Bad, because ehos-tools already uses Renovate (T-24): two tools, two configurations and two kinds
  of bot pull request across the three repositories.

### The hosted Mend Renovate app (Community Cloud)

- Good, because it is free for private repositories and runs nothing in our Actions.
- Good, because eh-os's `renovate.json5` was written for it.
- Bad, because the free plan runs one job at a time for the organisation, schedules each active
  repository every 4 hours, and stops a job after 30 minutes.
- Bad, because a third party holds write access to all three private repositories and reads their
  code on its servers. To read the private GHCR images, Mend must store a long-lived token. T-24
  rejected it for ehos-tools for these reasons, and they hold for all three.

### Trivy before publish, and a weekly scan of the digests installations run

- Good, because Trivy is free (Apache-2.0) and is already in eh-os's CI and acme-dns's workflows.
- Good, because the weekly scan finds advisories published after the image was built.
- Good, because one reusable workflow means one job to keep, not one copy for each repository.
- Bad, because a scan finds only advisories against the image's packages, not against Elixir code.
  The guards for that stay `deps.audit` and `hex.audit` in `mix check`.

### GitHub Advanced Security on the private repositories

- Good, because Secret Protection blocks a pushed secret before it lands, which no other guard here
  does.
- Bad, because CodeQL supports no Elixir. On these repositories it would scan only the workflows and
  the JavaScript, and `zizmor` already lints eh-os's workflows for free.
- Bad, because Code Security costs $30 and Secret Protection $19 for each active committer each
  month, counted across the organisation over 90 days.

### Dependabot in generated applications

- Good, because it needs no App, key or environment in the owner's organisation.
- Good, because the template already expects it: `review.yml` skips Dependabot's pull requests.
- Bad, because it does not move the toolchain pins (see "Consequences").

### Renovate in generated applications

- Good, because it would use the same tool and the same preset as the three repositories.
- Bad, because each customer organisation needs a GitHub App and a `renovate` environment set up by
  its admin before the first update.

## More information

No issue. Related: ehos-tools [#872](https://github.com/EmpoweredHouse/ehos-tools/pull/872)
(T-24), ehos-tools [#875](https://github.com/EmpoweredHouse/ehos-tools/issues/875) and
[#876](https://github.com/EmpoweredHouse/ehos-tools/issues/876), and eh-os
[#1469](https://github.com/EmpoweredHouse/eh-os/issues/1469). ehos-tools records what it does about
this decision in a `T-xx` of its own, or in an amendment to T-24 while T-24 is proposed.

The rollout is in phases. Each phase ends in a pull request that a person merges, and waits for the
user's go:

0. **T-24's admin setup.** An organisation admin creates the *ehos-tools Renovate* App, installs it
   on ehos-tools, and creates T-24's `renovate` environment and its two secrets. A run of
   `Renovate` by hand opens T-24's first pull request. This must be confirmed before anything is
   widened.
1. **This record**, proposed.
2. **The shared preset** in `EmpoweredHouse/.github`. ehos-tools' `renovate.json5` extends it, and
   its behaviour does not change.
3. **ehos-tools widened**: Mix, `.tool-versions`, npm, and a regex manager that moves
   `Ehosctl.Template`'s pins and the root `.tool-versions` in one pull request.
4. **eh-os**: the App installed on eh-os, its own `renovate.yml` and `renovate` environment, and a
   `renovate.json5` that extends the preset, drops its `schedule`, and adds Helm values, the
   OpenTofu lock files, the k3s version and the `Dockerfile`'s `ARG`s.
5. **eh-os-contract**: the same as eh-os, for Mix and its actions, and `postgres` in
   `docker-compose.yml` pinned by digest.
6. **The weekly scan as a reusable workflow**: acme-dns calls it; eh-os calls it for `ehos` and the
   chart's images.
7. **The template**: Dependabot, Trivy before the push, and actions pinned by commit, with a line in
   `ehos_app`'s changelog.
8. **Later, on its own**: GitHub Secret Protection on the private repositories.

Revisit this decision if Dependabot gains custom managers or support for `.tool-versions`, if a
repository becomes public (Advanced Security is then free for it), or if a generated application's
owner sets up Renovate's App.

Sources, read 2026-11-10:

- [GitHub security plans and prices](https://github.com/security/plans)
- [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)
  and [runner prices](https://docs.github.com/en/billing/reference/actions-runner-pricing)
- [Ecosystems Dependabot supports](https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories)
- [Dependabot's runs on Actions are free](https://github.blog/changelog/2024-04-22-dependabot-updates-on-actions-for-github-enterprise-cloud-and-free-pro-and-teams-users/)
- [Mend-hosted Renovate plans](https://docs.renovatebot.com/mend-hosted/overview/)
- [Languages CodeQL supports](https://codeql.github.com/docs/codeql-overview/supported-languages-and-frameworks/)
