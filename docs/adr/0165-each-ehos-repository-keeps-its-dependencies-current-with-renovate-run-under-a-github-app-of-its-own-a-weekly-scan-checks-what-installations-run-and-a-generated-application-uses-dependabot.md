---
status: proposed
date: 2026-11-10
decision-makers: []
consulted: []
---

# D-165 · Each EHOS repository keeps its dependencies current with Renovate run under a GitHub App of its own, a weekly scan checks what installations run, and a generated application uses Dependabot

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
GitHub App of its own, *ehos-tools Renovate*, installed on ehos-tools alone, for acme-dns's image
only. It also scans the pinned digest of that image every week (`.github/workflows/acme-dns-scan.yml`).
T-24 says that widening Renovate is decided on its own, and that eh-os's dormant configuration is
eh-os's decision. eh-os has had `.github/renovate.json5` since September 2026. It never ran: no
Renovate app is installed in the EmpoweredHouse organisation, and T-24's App is not installed yet
either. eh-os-contract has no update tool. On all three repositories, GitHub's code scanning, secret
scanning, Dependabot alerts and Dependabot security updates are disabled, and `main` has no branch protection or
branch ruleset ([#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393)). The organisation is
on GitHub Team.

Scanning has the same gap in time. eh-os's CI scans the `ehos` image with Trivy (`HIGH,CRITICAL`,
`ignore-unfixed`) before it is published, and `mix check` runs `deps.audit` and `hex.audit` on each
CI run. Nothing looks again once a release is out. An installation runs that release's image, its
Hex packages and the third-party images `values.yaml` pins for months, while advisories against
them are published. The [threat model](../architecture/cross-cutting/threat-model.md) lists these as
the guards of "a dependency to the build". Applications that `ehos_app` generates publish a private
image to GHCR from the template's `ci.yml` with no scan at all, and pin part of their actions by tag,
not commit.

The decision spans the three repositories and what a generated application gets, so it is EHOS's
decision ([README](README.md), "Whose decision"). ehos-tools records only what it does about it.

## Decision drivers

- Every pin moves, including those that no ecosystem file holds: `ARG`-based image references,
  digests in Helm values, and versions in Elixir module attributes.
- An update is a pull request that runs CI like any other, and a person merges it
  ([CONTRIBUTING.md](../../CONTRIBUTING.md)).
- A key that writes to a repository reaches that repository alone, and as little third-party code as
  possible runs next to it. All three repositories and their images are private, and `main` is not
  protected.
- One set of rules to keep, not three that drift apart.
- Costs stay within what GitHub Team includes, or the record names them.
- A standard, community-proven tool, not one of our own.

## Considered options

Dependency updates in the three repositories:

1. Renovate run self-hosted, each repository under a GitHub App of its own
2. Renovate run self-hosted, all three repositories under T-24's one App
3. Dependabot
4. The hosted Mend Renovate app (Community Cloud)

Scanning of what installations run:

1. A weekly scan of the latest release, in one reusable workflow
2. Scanning only before publish, as now

Paid scanning of the private repositories:

1. No GitHub Advanced Security now
2. GitHub Advanced Security (Code Security and Secret Protection)

Generated applications:

1. Dependabot in generated applications
2. Renovate in generated applications

## Decision outcome

Chosen options: **"Renovate run self-hosted, each repository under a GitHub App of its own"**, **"A
weekly scan of the latest release, in one reusable workflow"**, **"No GitHub Advanced Security
now"**, and **"Dependabot in generated applications"**. Of the options, Renovate is the only one
that moves every pin. An App for each repository makes a leaked key reach one repository, whatever
the workflow says. Paid scanning gives little for code that is mostly Elixir. A generated application
cannot assume a Renovate App in its owner's organisation.

Dependency updates:

- Each repository has a GitHub App of its own, installed on that repository alone: *ehos-tools
  Renovate* (T-24's), *eh-os Renovate* and *eh-os-contract Renovate*. Each App may read and write
  contents, pull requests, issues and workflows, and read Dependabot alerts.
- Each repository has its own `.github/workflows/renovate.yml`, as ehos-tools has. Its App's Client
  ID and private key are secrets of a GitHub environment, `renovate`, in that repository, whose
  deployment branches are `main` only. The cron of the workflow says when Renovate runs;
  `renovate.json5` has no `schedule` of its own.
- eh-os and eh-os-contract fetch private Mix dependencies by git: eh-os from ehos-tools and
  eh-os-contract, eh-os-contract from ehos-tools. ehos-tools reads eh-os-contract's tags to move the
  pin of `eh_os_contract` in `Ehosctl.Template`. Renovate reads these repositories with a second
  token, minted in the same job by *ehos-tools CI* with `contents: read` for those repositories
  alone, as eh-os's CI does now. The lookups get it from a `hostRules` entry for each repository's
  API path, and `mix` gets it as a git `insteadOf` for each repository's URL. The write token stays
  on the job's own repository. *ehos-tools CI*'s key is already a repository secret in all three
  repositories, and it can mint read tokens (contents, packages, attestations) for every repository
  that App is installed on, not only these.
- Renovate's Mix manager runs `mix` on the repository and on the new version of each dependency, in
  the job that holds both tokens. Renovate runs in its action's container, which gets only
  `RENOVATE_*` variables and no Docker socket, and the two App keys reach only the steps that mint
  the tokens. No workflow sets Renovate's `allowedCommands`, `allowScripts` or `exposeAllEnv`. The
  shared preset sets `minimumReleaseAge` for third-party packages: Renovate proposes a release only
  some days after it is published, so that most compromised releases are retired (Hex) or yanked
  before they are proposed. It does not cover the transitive releases that `mix deps.update` picks.
  EmpoweredHouse's own images and repositories are exempt, so a pin of our own still moves at once.
- One shared preset, `renovate/default.json5` in the public `EmpoweredHouse/.github` repository,
  holds the rules that the three repositories share: `config:recommended`,
  `helpers:pinGitHubActionDigests`, `minimumReleaseAge`, the labels, the `prHeader` with the
  `No issue:` and `No changelog:` lines, and how updates are grouped. Each repository's
  `renovate.json5` extends it by a tag, `github>EmpoweredHouse/.github//renovate/default.json5#<tag>`,
  and adds its own managers. The preset is public because it holds no secret, so each job's token
  can read it. A change to it is a change to all three repositories, so it is reviewed as one, and its
  tags are protected so that they do not move.
- Each workflow forces `automerge: false` through Renovate's global configuration
  (`RENOVATE_FORCE`), which no preset can override. A person merges every update.
- Renovate reads the repository's Dependabot alerts. For an npm package with an alert, it opens a
  pull request at its next weekly run, without `minimumReleaseAge`, with the earliest version that
  has the fix (its `vulnerabilityAlerts` defaults). Renovate does not map GitHub's Hex advisories
  to its Hex datasource, so a person fixes a Hex alert by hand. Its `osvVulnerabilityAlerts`, which
  reads OSV and covers Hex, is a choice for when the Mix manager is on.

Scanning:

- Dependabot alerts are on in each of the three repositories. They are included in every GitHub
  plan, with the dependency graph. When GitHub reviews an advisory that matches a dependency on the
  default branch, it raises an alert. It mails the people who can write to the repository and watch
  it for security alerts. Dependabot security updates stay off.
- GitHub's dependency graph reads npm and the OpenTofu lock files, but not `mix.lock`. It reads the
  workflows too, but an action pinned by commit, as every action of EHOS is, gets no alert.
- In each of the three repositories, a workflow on each push to `main` submits the Mix dependencies
  to the graph with the Erlang Ecosystem Foundation's `erlef/mix-dependency-submission`, pinned by
  commit, so that the alerts cover Hex packages too. eh-os's test applications (`test/apps`) are
  left out (`ignore`). The action loads each `mix.exs` and reads `mix.lock` without `mix deps.get`
  (`install-deps: false`). So it fetches and runs no dependency, and needs no key for the private
  git dependencies. It downloads its own release binary and verifies the binary's attestation. Its
  job holds `contents: write`, which the submission API requires, and runs nothing else.
- Trivy scans each image before it is published, as eh-os's CI and ehos-tools' `acme-dns.yml` do now.
- The weekly scan of `acme-dns-scan.yml` becomes a reusable workflow (`workflow_call`) in the public
  `EmpoweredHouse/.github` repository, which each repository calls by commit. It keeps what makes
  `acme-dns-scan.yml` safe: it refuses an image reference without a digest, scans each architecture
  an installation runs, scans with only `packages: read`, and opens or updates one issue from a job
  that runs no scanner, with the advisories' text fenced. It takes the image references, the
  platforms, the issue's title and its body, and optionally a lock file to scan with `trivy fs`.
  ehos-tools calls it for acme-dns. eh-os calls it for `ehos` at the digest of its latest release,
  for the images pinned in `deploy/charts/ehos/values.yaml` at that release, and for that release's
  `mix.lock`, since an image scan does not see Hex packages. `trivy fs` reads the lock file alone: it
  needs no key and runs no `mix`.

Paid scanning:

- No paid GitHub Advanced Security now. CodeQL does not support Elixir. GitHub Code Security costs
  $30 and GitHub Secret Protection $19 for each active committer each month. Secret Protection is
  revisited on its own (see "More information").

Generated applications:

- `ehos_app`'s template writes a Dependabot configuration, `.github/dependabot.yml`, with a
  `cooldown`, Dependabot's delay before it proposes a new release. Its `review.yml` already skips
  Dependabot's pull requests.
- On a Dependabot pull request, the template's `ci.yml` fetches `eh_os_contract` and `ehos_design`
  with a read-only credential for those two repositories, a Dependabot secret, and mints no token
  from the CI App. The CI App's key is never a Dependabot secret, so a new dependency never runs
  next to it.
- The template's `ci.yml` scans the image with Trivy before it pushes it, and pins all its actions by
  commit, as every workflow of EHOS does, so that a moved tag cannot change what runs.

### Consequences

- Good, because every pin in the three repositories moves by a pull request that runs CI and a
  person merges, including the pins in `ARG`s, Helm values and Elixir module attributes.
- Good, because a leaked Renovate key writes to one repository, not three, and no write credential
  of the three repositories leaves GitHub. Renovate reads the private images with the job's own
  `GITHUB_TOKEN`.
- Good, because eh-os's existing `renovate.json5` is already Renovate's. It runs with few changes
  once eh-os has the workflow.
- Good, because EHOS's maintainers learn within a week about an advisory against the latest release
  and the images its chart pins.
- Good, because they learn about an advisory against a Hex or npm package on `main` when GitHub
  reviews it, not a week later, at no cost. For an npm package, Renovate proposes the fix.
- Bad, because an alert covers the default branch only, and a Hex package that a release still
  holds after `main` moved on is seen by the weekly scan alone. Without `mix deps.get`, the
  submission may also leave out transitive Hex packages; the weekly `trivy fs` scan of `mix.lock`
  still sees them.
- Bad, because an action pinned by commit gets no alert. Mitigation: Renovate moves the commits,
  and the threat model's guards for actions are unchanged.
- Bad, because the submission job runs the Erlang Ecosystem Foundation's release binary next to a
  `contents: write` token on each push to `main`. With that token, the binary could push a workflow
  to any branch, which then gets the repository's secrets. Mitigation: the action verifies the
  binary's attestation, fetches no dependency, and the token expires with the job.
- Bad, because a security fix skips `minimumReleaseAge`. Once the Mix manager is on, `mix` would run
  the code of a release published as a fix in Renovate's job before any person sees it.
  Mitigation: the conditions for the Mix manager in "More information" include a release delay for
  security fixes too.
- Bad, because there are three Apps, three workflows and three `renovate` environments for an
  organisation admin to set up and keep. Mitigation: Renovate moves the pins of its own workflow,
  and the shared preset keeps the rules in one place.
- Bad, because a key in a `renovate` environment is readable by any workflow that lands on `main` of
  its repository, and `main` is not protected today (#1393; the same holds for the CI App's key,
  [#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394)). Mitigation: the key reaches one
  repository. Protecting `main` is #1393's decision.
- Bad, because `mix` runs code of a newly published dependency in a job that holds a write token
  and a read token. That code can read the write token from Renovate's process and, while the token
  lives, push a workflow to any branch of the repository, not only to `main`. A workflow pushed to
  any branch runs and gets the repository's secrets, among them *ehos-tools CI*'s key, which mints
  read tokens for every repository that App is installed on. A workflow on `main` also gets the
  `renovate` environment. A separate App for each repository does not limit this, and a ruleset on
  `main` alone (#1393) does not either. Mitigation: `minimumReleaseAge` for the proposed release, no
  commands run by Renovate, Renovate in its container away from the keys, and tokens that expire
  within the hour. Renovate's Mix manager stays off in each repository until one of the conditions
  in "More information" holds.
- Bad, because the public preset can change what Renovate does in three private repositories
  without a pull request in any of them. Mitigation: it is extended by a protected tag, and
  `RENOVATE_FORCE` keeps `automerge` off whatever it says.
- Bad, because a Renovate pull request carries upstream release notes, which an agent may read
  before it merges. The rule for such text is [#1395](https://github.com/EmpoweredHouse/eh-os/issues/1395)'s.
- Bad, because the reusable scan in `EmpoweredHouse/.github` is code that runs with each caller's
  `issues: write`. Mitigation: each caller pins it by commit, and the repository is reviewed as the
  preset is.
- Bad, because the three repositories and the generated applications use two tools.
- Bad, because Dependabot in a generated application needs setup in the owner's organisation too: a
  credential that reads `eh_os_contract` and `ehos_design` from the private repositories, as a
  Dependabot secret. Dependabot uses it to fetch them, and the template's `ci.yml` uses it on
  Dependabot's pull requests. That credential is long-lived, because a Dependabot secret is not
  minted for each run, and a Dependabot pull request's CI runs the new dependency next to it.
  Mitigation: it may only read those two repositories, and the CI App's key, which can mint read
  tokens for every repository that App is installed on, is not a Dependabot secret. `cooldown`
  delays version updates only, not security updates, so it does not limit this.
- Bad, because Dependabot in a generated application does not move the pins in its toolchain file
  (`.tool-versions`, read by `mise`), which Dependabot does not support. Mitigation: those pins come
  from the template; a new `ehos_app` release moves them.
- Bad, because the weekly runs use the Actions compute included with GitHub Team ($18 each month,
  shared with all CI in the organisation). A run is a few minutes of a Linux 2-core runner, at
  $0.006 each minute. Dependabot's runs in generated applications are free.
- Neutral: an installation on an older release is not scanned; it learns of an advisory when it is
  installed again with a newer release.
- Neutral: until T-24's App is installed and its first pull request is seen, nothing of this
  decision runs. Phase 0 below comes first.

### Confirmation

- The `Renovate` workflow's weekly run on `main` succeeds in each of eh-os, ehos-tools and
  eh-os-contract. Each App's installation has `repository_selection: selected` with that repository
  alone (`GET /app/installations` with the App's JWT), and a token minted without `repositories:`
  lists that repository alone on `GET /installation/repositories`.
- A Renovate pull request in eh-os moves a digest in `deploy/charts/ehos/values.yaml` or an `ARG` of
  the `Dockerfile`, once its Mix manager is on, one in eh-os moves a Mix dependency and regenerates `mix.lock`, including the
  git dependencies from ehos-tools, and one in ehos-tools moves a pin of `Ehosctl.Template`.
- The weekly scan's run on `main` is green in eh-os and ehos-tools, or its issue is open.
- `GET /repos/{owner}/{repo}/vulnerability-alerts` returns 204 for each of the three repositories,
  and the dependency graph of each lists its Hex packages
  (`GET /repos/{owner}/{repo}/dependency-graph/sbom` has `pkg:hex/` entries). eh-os's lists
  `telemetry`, which no `mix.exs` of eh-os names.
- No test exists yet for the template: `ehos_app`'s installer test must check that a generated
  project has `.github/dependabot.yml` with a `cooldown`, a Trivy step before the push in `ci.yml`,
  every action in `ci.yml` pinned by commit, and no step of `ci.yml` that reads the CI App's
  secrets on a Dependabot pull request.

## Pros and cons of the options

### Renovate run self-hosted, each repository under a GitHub App of its own

- Good, because it reads every ecosystem the three repositories use: Mix, Actions, Dockerfiles,
  `docker-compose`, `.tool-versions` (`asdf`), Helm values, OpenTofu lock files, npm and pip. Its
  regex managers read the pins that no ecosystem file holds.
- Good, because GitHub, not the workflow, limits each key to one repository.
- Bad, because three Apps and three environments are ours to set up and keep.
- Bad, because a repository with private git dependencies needs a second, read-only token in the
  same job.

### Renovate run self-hosted, all three repositories under T-24's one App

- Good, because there is one App and one key to keep.
- Bad, because the key can mint a token for every repository the App is installed on. A
  workflow's `repositories:` limits only the token it asks for. A workflow that lands on `main` of
  any one repository can read the key and write to the other two, workflows included. A central
  workflow in ehos-tools for all three has the same reach, with one copy of the key.
- Bad, because it removes T-24's mitigation, that its App is installed on one repository.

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

### A weekly scan of the latest release, in one reusable workflow

- Good, because Trivy is free (Apache-2.0) and is already in eh-os's CI and acme-dns's workflows.
- Good, because it finds advisories published after the release was built, in its images and its
  Hex packages.
- Good, because one reusable workflow means one job to keep, not one copy for each repository.
- Bad, because it is code in another repository that runs with each caller's token (see
  "Consequences").

### Scanning only before publish, as now

- Good, because there is nothing new to keep.
- Bad, because an advisory published after a release is found only when someone builds again.

### No GitHub Advanced Security now

- Good, because it costs nothing.
- Bad, because nothing blocks a pushed secret before it lands.

### GitHub Advanced Security (Code Security and Secret Protection)

- Good, because Secret Protection blocks a pushed secret before it lands, which no other guard here
  does.
- Bad, because CodeQL supports no Elixir. On these repositories it would scan only the workflows and
  the JavaScript, and `zizmor` already lints eh-os's workflows for free. It does not scan images.
- Bad, because Code Security costs $30 and Secret Protection $19 for each active committer each
  month, counted across the organisation over 90 days.

### Dependabot in generated applications

- Good, because it needs no Renovate App in the owner's organisation, and its runs are free.
- Good, because the template already expects it: `review.yml` skips Dependabot's pull requests.
- Bad, because it needs a long-lived read credential as a Dependabot secret, and the template's
  `ci.yml` needs a path for Dependabot's pull requests that does not use the CI App (see
  "Consequences").
- Bad, because it does not move the toolchain pins.

### Renovate in generated applications

- Good, because it would use the same tool and the same preset as the three repositories, and could
  read the private dependencies with a token minted for each run.
- Bad, because each customer organisation needs a Renovate App and a `renovate` environment set up
  by its admin before the first update.

## More information

No issue. Related: ehos-tools [#872](https://github.com/EmpoweredHouse/ehos-tools/pull/872)
(T-24), ehos-tools [#875](https://github.com/EmpoweredHouse/ehos-tools/issues/875) and
[#876](https://github.com/EmpoweredHouse/ehos-tools/issues/876), and eh-os
[#1469](https://github.com/EmpoweredHouse/eh-os/issues/1469), #1393, #1394 and #1395. ehos-tools
records what it does about this decision in a `T-xx` of its own, or in an amendment to T-24 while
T-24 is proposed. Once this record is accepted, the threat model's row "A dependency to the build"
names the weekly scan as a guard, and Renovate's job as a place where upstream code runs next to a
write token.

The rollout is in phases. Each phase ends in a pull request that a person merges, and waits for the
user's go:

0. **T-24's admin setup.** An organisation admin creates the *ehos-tools Renovate* App, installs it
   on ehos-tools alone, and creates T-24's `renovate` environment and its two secrets. A run of
   `Renovate` by hand opens T-24's first pull request. This must be confirmed before anything is
   widened. The admin also turns on the dependency graph and Dependabot alerts in the three
   repositories, and gives *ehos-tools Renovate* read access to Dependabot alerts. Phases 4 and 5
   create their Apps with that access.
1. **This record**, proposed.
2. **The shared preset** in `EmpoweredHouse/.github`, with its first tag and a ruleset that keeps its
   tags from moving. ehos-tools' `renovate.json5` extends it. Its behaviour does not change: the
   release delay does not apply to acme-dns's pin, which is ours. Before this phase, check what
   Renovate does with an update whose source gives no release timestamp.
3. **ehos-tools widened**: Mix, `.tool-versions`, npm, the read token for eh-os-contract's tags, and
   a regex manager that moves `Ehosctl.Template`'s pins and the root `.tool-versions` in one pull
   request.
4. **eh-os**: the *eh-os Renovate* App, installed on eh-os alone; its own `renovate.yml` and
   `renovate` environment, with the read token for ehos-tools and eh-os-contract; and a
   `renovate.json5` that extends the preset, drops its `schedule`, and adds Helm values, the
   OpenTofu lock files, the k3s version and the `Dockerfile`'s `ARG`s.
5. **eh-os-contract**: the same as eh-os, under *eh-os-contract Renovate*, for Mix and its actions,
   with the read token for ehos-tools, and `postgres` in `docker-compose.yml` pinned by digest.
6. **The Mix dependency submission** in the three repositories, as a workflow of its own.
7. **The weekly scan as a reusable workflow** in `EmpoweredHouse/.github`: acme-dns calls it; eh-os
   calls it for `ehos`, the chart's images and the release's `mix.lock` (`trivy fs`).
8. **The template**: Dependabot with a `cooldown`, the read-only credential in `ci.yml` on
   Dependabot's pull requests, Trivy before the push, and actions pinned by commit, with a line in
   `ehos_app`'s changelog.
9. **Later, on its own**: GitHub Secret Protection on the private repositories.

Phases 3, 4 and 5 turn on Renovate's Mix manager in a repository only when one of these holds
there. Until then, they move the other pins alone.

- `mix` runs in a job that does not hold the write token, and a later job that holds it only
  commits the result.
- A workflow on a branch that the write token can push cannot read *ehos-tools CI*'s key.

In both cases, the preset also sets a `minimumReleaseAge` in `vulnerabilityAlerts` for Mix, so that
a security fix waits as other releases do.

Revisit this decision if Dependabot gains custom managers or support for `.tool-versions`, if a
repository becomes public (Advanced Security is then free for it), if `main` gets a ruleset (#1393),
or if a generated application's owner sets up a Renovate App.

Sources, read 10 and 12 November 2026:

- [GitHub security plans and prices](https://github.com/security/plans)
- [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)
  and [runner prices](https://docs.github.com/en/billing/reference/actions-runner-pricing)
- [Ecosystems Dependabot supports](https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories)
- [Dependabot's runs on Actions are free](https://github.blog/changelog/2024-04-22-dependabot-updates-on-actions-for-github-enterprise-cloud-and-free-pro-and-teams-users/)
- [Mend-hosted Renovate plans](https://docs.renovatebot.com/mend-hosted/overview/)
- [Dependency graph and Dependabot alerts are in all plans](https://docs.github.com/en/get-started/learning-about-github/about-github-advanced-security)
- [Ecosystems the dependency graph reads](https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/dependency-graph-supported-package-ecosystems)
- [`erlef/mix-dependency-submission`](https://github.com/erlef/mix-dependency-submission)
- [Renovate's `vulnerabilityAlerts`](https://docs.renovatebot.com/configuration-options/#vulnerabilityalerts)
- [Languages CodeQL supports](https://codeql.github.com/docs/codeql-overview/supported-languages-and-frameworks/)
