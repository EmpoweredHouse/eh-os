---
status: accepted
date: 2026-11-30
decision-makers: [Emil]
consulted: []
---

# D-165 · Each EHOS repository keeps its dependencies current with Renovate run under a GitHub App of its own, a weekly scan checks what installations run, and a generated application uses Dependabot

*Amended on 28 December 2026 ([#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622)):* eh-os has no
`ci-token.yml` any more ([D-197](0197-ci-gets-its-read-tokens-from-one-workflow-on-main-whose-environment-alone-holds-the-ci-github-app-s-key.md)),
so no workflow on its `main` gives a branch a read token. The Mix manager stays off in eh-os until a
plan turns it on.

## Context and problem statement

EHOS is built from three repositories: eh-os, which is private, and ehos-tools and ehos_contract,
which are public. Each pins its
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
eh-os's decision. T-24's workflow runs every week, and every run since 16 November 2026 has failed
at its first step: the App is not created yet, and the `renovate` environment holds no secrets.
eh-os has had `.github/renovate.json5` since September 2026. It never ran: no Renovate app is
installed in the EmpoweredHouse organisation. ehos_contract has no update tool.

GitHub's security features are on in some repositories and off in others (30 November 2026):

| | eh-os | ehos-tools | ehos_contract |
| --- | --- | --- | --- |
| Secret scanning and push protection | off | on | on |
| Dependabot alerts | off | on | on |
| Dependabot security updates | off | off | on |
| Code scanning | off | off | off |

Secret scanning and code scanning are free on a public repository. On eh-os they are paid. `main`
of each repository has branch protection: required status checks and no force push. ehos_contract
alone requires an approving review, and none of the three enforces the rules for admins
([#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393)). Release tags cannot move or be
deleted, and releases are immutable. No repository holds a repository or organisation secret: each
key is the secret of an environment that only `main` or a release tag may use. ehos-tools'
`renovate` environment is the exception: it admits every branch, and holds no secret yet. The CI
App's key is
in eh-os's `ci-app` environment alone
([D-197](0197-ci-gets-its-read-tokens-from-one-workflow-on-main-whose-environment-alone-holds-the-ci-github-app-s-key.md)).
The organisation is on GitHub Team.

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
  possible runs next to it. eh-os and its images are private. ehos-tools and ehos_contract are
  public, and anyone can fork them. `main` requires status checks, but not always a review, and
  admins can bypass it.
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

GitHub's scanning:

1. The free features on the public repositories, nothing paid for eh-os now
2. GitHub Advanced Security on eh-os too (Code Security and Secret Protection)

Generated applications:

1. Dependabot in generated applications
2. Renovate in generated applications

## Decision outcome

Chosen options: **"Renovate run self-hosted, each repository under a GitHub App of its own"**, **"A
weekly scan of the latest release, in one reusable workflow"**, **"The free features on the public
repositories, nothing paid for eh-os now"**, and **"Dependabot in generated applications"**. Of the
options, Renovate is the only one that moves every pin. An App for each repository makes a leaked
key reach one repository, whatever the workflow says. Paid scanning gives little for code that is
mostly Elixir. A generated application cannot assume a Renovate App in its owner's organisation.

Dependency updates:

- Each repository has a GitHub App of its own, installed on that repository alone: *ehos-tools
  Renovate* (T-24's), *eh-os Renovate* and *ehos_contract Renovate*. Each App may read and write
  contents, pull requests, issues and workflows, and read Dependabot alerts.
- Each repository has its own `.github/workflows/renovate.yml`, as ehos-tools has. Its App's Client
  ID and private key are secrets of a GitHub environment, `renovate`, in that repository, whose
  deployment branches are `main` only. The cron of the workflow says when Renovate runs;
  `renovate.json5` has no `schedule` of its own.
- eh-os and ehos_contract fetch Mix dependencies by git: eh-os from ehos-tools and ehos_contract,
  ehos_contract from ehos-tools. ehos-tools reads ehos_contract's tags to move the pin of
  `ehos_contract` in `Ehosctl.Template`. These repositories are public, so Renovate and `mix` read
  them with no token. Each Renovate job holds one token: the write token of its own repository.
- Renovate's Mix manager runs `mix` on the repository and on the new version of each dependency, in
  the job that holds the write token. Renovate runs in its action's container, which gets only
  `RENOVATE_*` variables and no Docker socket, and the App's key reaches only the step that mints
  the token. No workflow sets Renovate's `allowedCommands`, `allowScripts` or `exposeAllEnv`. The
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

- Dependabot alerts are on in each of the three repositories; eh-os is the one to turn on. They are
  included in every GitHub plan, with the dependency graph. When GitHub reviews an advisory that
  matches a dependency on the default branch, it raises an alert. It mails the people who can write
  to the repository and watch it for security alerts.
- Dependabot security updates are off where Renovate runs, so that one tool proposes updates in a
  repository. They stay on in ehos_contract until its Renovate runs.
- GitHub's dependency graph reads npm and the OpenTofu lock files, but not `mix.lock`. It reads the
  workflows too, but an action pinned by commit, as every action of EHOS is, gets no alert.
- In each of the three repositories, a workflow on each push to `main` submits the Mix dependencies
  to the graph with the Erlang Ecosystem Foundation's `erlef/mix-dependency-submission`, pinned by
  commit, so that the alerts cover Hex packages too. eh-os's test applications (`test/apps`) are
  left out (`ignore`). The action loads each `mix.exs` and reads `mix.lock` without `mix deps.get`
  (`install-deps: false`). So it fetches and runs no dependency, and needs no key. It downloads its own release binary and verifies the binary's attestation. Its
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

GitHub's scanning:

- Secret scanning and push protection stay on in ehos-tools and ehos_contract, at no cost. They are
  turned on in `EmpoweredHouse/.github` too, which is public.
- Code scanning stays off. CodeQL does not support Elixir, and on these repositories it would read
  only the workflows and the JavaScript.
- No paid GitHub Advanced Security on eh-os now. GitHub Code Security costs $30 and GitHub Secret
  Protection $19 for each active committer each month. Secret Protection on eh-os is revisited on
  its own (see "More information").

Generated applications:

- `ehos_app`'s template writes a Dependabot configuration, `.github/dependabot.yml`, with a
  `cooldown`, Dependabot's delay before it proposes a new release. Its `review.yml` already skips
  Dependabot's pull requests.
- The template's `ci.yml` fetches `ehos_contract` and `ehos_design`, and downloads `ehosctl`, from
  public repositories with no token. Today it mints a token from the CI App for them, which it no
  longer needs. So Dependabot needs no secret, and no step of `ci.yml` reads the CI App's key on a
  Dependabot pull request. The CI App's key is never a Dependabot secret, so a new dependency never
  runs next to it.
- The template's `ci.yml` scans the image with Trivy before it pushes it, and pins all its actions by
  commit, as every workflow of EHOS does, so that a moved tag cannot change what runs.

### Consequences

- Good, because every pin in the three repositories moves by a pull request that runs CI and a
  person merges, including the pins in `ARG`s, Helm values and Elixir module attributes.
- Good, because a leaked Renovate key writes to one repository, not three, and no write credential
  of the three repositories leaves GitHub. Renovate reads eh-os's private images with the job's own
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
  its repository. `main` requires status checks, but in eh-os and ehos-tools no review, and an admin
  can bypass it (#1393). Mitigation: the key reaches one repository. How `main` is protected is
  #1393's decision.
- Bad, because `mix` runs code of a newly published dependency in a job that holds a write token.
  That code can read the token from Renovate's process and, while the token lives, push a workflow
  to any branch of the repository that `main`'s protection does not cover. A workflow on such a
  branch gets no secret, because each key is in an environment that admits only `main` or a release
  tag. It gets a `GITHUB_TOKEN` with the permissions it asks for. In eh-os, that token can start
  `ci-token.yml` on `main`, which gives a token that reads the private repositories D-197 names for
  an hour. A separate App for each repository does not limit this. Mitigation: `minimumReleaseAge`
  for the proposed release, no commands run by Renovate, Renovate in its container away from the
  key, and tokens that expire within the hour. Renovate's Mix manager stays off in each repository
  until one of the conditions in "More information" holds.
- Bad, because the public preset can change what Renovate does in the three repositories without a
  pull request in any of them. Mitigation: it is extended by a protected tag, and `RENOVATE_FORCE`
  keeps `automerge` off whatever it says.
- Bad, because a Renovate pull request carries upstream release notes, which an agent may read
  before it merges. The rule for such text is [#1395](https://github.com/EmpoweredHouse/eh-os/issues/1395)'s.
- Bad, because the reusable scan in `EmpoweredHouse/.github` is code that runs with each caller's
  `issues: write`. Mitigation: each caller pins it by commit, and the repository is reviewed as the
  preset is.
- Bad, because the three repositories and the generated applications use two tools.
- Bad, because Dependabot in a generated application does not move the pins in its toolchain file
  (`.tool-versions`, read by `mise`), which Dependabot does not support. Mitigation: those pins come
  from the template; a new `ehos_app` release moves them.
- Bad, because the weekly runs use the Actions compute included with GitHub Team ($18 each month,
  shared with all CI in the organisation). A run is a few minutes of a Linux 2-core runner, at
  $0.006 each minute. Dependabot's runs in generated applications are free.
- Neutral: an installation on an older release is not scanned; it learns of an advisory when it is
  installed again with a newer release.
- Neutral: until T-24's App is installed and its first pull request is seen, nothing of this
  decision runs, and T-24's workflow fails each week. Phase 0 below comes first.

### Confirmation

- The `Renovate` workflow's weekly run on `main` succeeds in each of eh-os, ehos-tools and
  ehos_contract. Each App's installation has `repository_selection: selected` with that repository
  alone (`GET /app/installations` with the App's JWT), and a token minted without `repositories:`
  lists that repository alone on `GET /installation/repositories`.
- A Renovate pull request in eh-os moves a digest in `deploy/charts/ehos/values.yaml` or an `ARG` of
  the `Dockerfile`. Once its Mix manager is on, one in eh-os moves a Mix dependency and regenerates
  `mix.lock`, including the git dependencies from ehos-tools. One in ehos-tools moves a pin of
  `Ehosctl.Template`.
- The weekly scan's run on `main` is green in eh-os and ehos-tools, or its issue is open.
- `GET /repos/{owner}/{repo}/vulnerability-alerts` returns 204 for each of the three repositories,
  and the dependency graph of each lists its Hex packages
  (`GET /repos/{owner}/{repo}/dependency-graph/sbom` has `pkg:hex/` entries). eh-os's lists
  `telemetry`, which no `mix.exs` of eh-os names.
- No test exists yet for the template: `ehos_app`'s installer test must check that a generated
  project has `.github/dependabot.yml` with a `cooldown`, a Trivy step before the push in `ci.yml`,
  every action in `ci.yml` pinned by commit, and no step of `ci.yml` that reads the CI App's
  secrets to fetch `ehos_contract`, `ehos_design` or `ehosctl`.

## Pros and cons of the options

### Renovate run self-hosted, each repository under a GitHub App of its own

- Good, because it reads every ecosystem the three repositories use: Mix, Actions, Dockerfiles,
  `docker-compose`, `.tool-versions` (`asdf`), Helm values, OpenTofu lock files, npm and pip. Its
  regex managers read the pins that no ecosystem file holds.
- Good, because GitHub, not the workflow, limits each key to one repository.
- Bad, because three Apps and three environments are ours to set up and keep.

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

- Good, because it is free and runs nothing in our Actions.
- Good, because eh-os's `renovate.json5` was written for it.
- Bad, because the free plan runs one job at a time for the organisation, schedules each active
  repository every 4 hours, and stops a job after 30 minutes.
- Bad, because a third party holds write access to all three repositories and reads eh-os's code
  on its servers. To read eh-os's private GHCR images, Mend must store a long-lived token. T-24
  rejected it for ehos-tools because of the write access, which holds for all three.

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

### The free features on the public repositories, nothing paid for eh-os now

- Good, because it costs nothing.
- Good, because push protection blocks a pushed secret before it lands in ehos-tools,
  ehos_contract and `EmpoweredHouse/.github`, which no other guard here does.
- Bad, because nothing blocks a pushed secret before it lands in eh-os.

### GitHub Advanced Security on eh-os too (Code Security and Secret Protection)

- Good, because Secret Protection blocks a pushed secret before it lands in eh-os too.
- Bad, because CodeQL supports no Elixir. On eh-os it would scan only the workflows and the
  JavaScript, and `zizmor` already lints eh-os's workflows for free. It does not scan images.
- Bad, because Code Security costs $30 and Secret Protection $19 for each active committer each
  month, counted across the organisation over 90 days.

### Dependabot in generated applications

- Good, because it needs no Renovate App in the owner's organisation, and its runs are free.
- Good, because the template already expects it: `review.yml` skips Dependabot's pull requests.
- Good, because it needs no secret: the dependencies it reads from EHOS are public.
- Bad, because it does not move the toolchain pins.

### Renovate in generated applications

- Good, because it would use the same tool and the same preset as the three repositories.
- Bad, because each customer organisation needs a Renovate App and a `renovate` environment set up
  by its admin before the first update.

## More information

No issue. Related: ehos-tools [#872](https://github.com/EmpoweredHouse/ehos-tools/pull/872)
(T-24), ehos-tools [#875](https://github.com/EmpoweredHouse/ehos-tools/issues/875) and
[#876](https://github.com/EmpoweredHouse/ehos-tools/issues/876), and eh-os
[#1469](https://github.com/EmpoweredHouse/eh-os/issues/1469), #1393 and #1395, and D-197. ehos-tools
records what it does about this decision in a `T-xx` of its own, or in an amendment to T-24 while
T-24 is proposed. Once this record is accepted, the threat model's row "A dependency to the build"
names the weekly scan as a guard, and Renovate's job as a place where upstream code runs next to a
write token.

The rollout is in phases. Each phase ends in a pull request that a person merges, and waits for the
user's go:

0. **T-24's admin setup.** An organisation admin creates the *ehos-tools Renovate* App, installs it
   on ehos-tools alone, and creates T-24's `renovate` environment and its two secrets. A run of
   `Renovate` by hand opens T-24's first pull request. This must be confirmed before anything is
   widened. The `renovate` environment admits `main` alone. The admin also turns on the dependency
   graph and Dependabot alerts in eh-os, and gives *ehos-tools Renovate* read access to Dependabot
   alerts. Phases 4 and 5 create their Apps with that access. Push protection is turned on in
   `EmpoweredHouse/.github`.
1. **This record**, accepted on 30 November 2026.
2. **The shared preset** in `EmpoweredHouse/.github`, with its first tag and a ruleset that keeps its
   tags from moving. ehos-tools' `renovate.json5` extends it. Its behaviour does not change: the
   release delay does not apply to acme-dns's pin, which is ours. Before this phase, check what
   Renovate does with an update whose source gives no release timestamp.
3. **ehos-tools widened**: Mix, `.tool-versions`, npm, ehos_contract's tags, and a regex manager that moves `Ehosctl.Template`'s pins and the root `.tool-versions` in one pull
   request.
4. **eh-os**: the *eh-os Renovate* App, installed on eh-os alone; its own `renovate.yml` and
   `renovate` environment; and a
   `renovate.json5` that extends the preset, drops its `schedule`, and adds Helm values, the
   OpenTofu lock files, the k3s version and the `Dockerfile`'s `ARG`s.
5. **ehos_contract**: the same as eh-os, under *ehos_contract Renovate*, for Mix and its actions,
   and `postgres` in `docker-compose.yml` pinned by digest. Dependabot security updates are turned
   off there once Renovate runs.
6. **The Mix dependency submission** in the three repositories, as a workflow of its own.
7. **The weekly scan as a reusable workflow** in `EmpoweredHouse/.github`: acme-dns calls it; eh-os
   calls it for `ehos`, the chart's images and the release's `mix.lock` (`trivy fs`).
8. **The template**: Dependabot with a `cooldown`, `ci.yml` that fetches `ehos_contract`,
   `ehos_design` and `ehosctl` with no token, Trivy before the push, and actions pinned by commit,
   with a line in `ehos_app`'s changelog.
9. **Later, on its own**: GitHub Secret Protection on eh-os.

Phases 3, 4 and 5 turn on Renovate's Mix manager in a repository only when one of these holds
there. Until then, they move the other pins alone.

- `mix` runs in a job that does not hold the write token, and a later job that holds it only
  commits the result.
- A workflow on a branch that the write token can push gets no secret, and cannot start a workflow
  on `main` that gives it a token. Since D-197, no branch reads a secret in any of the three
  repositories. In eh-os, `ci-token.yml` still gives a read token to any workflow that starts it,
  so this does not hold there. Phases 3 and 5 check that no workflow on `main` of ehos-tools or
  ehos_contract does the same.

In both cases, the preset also sets a `minimumReleaseAge` in `vulnerabilityAlerts` for Mix, so that
a security fix waits as other releases do.

Revisit this decision if one of these occurs:

- Dependabot gains custom managers or support for `.tool-versions`.
- eh-os becomes public, which makes Advanced Security free for it.
- A repository that a Renovate job or a generated application reads becomes private again.
- #1393 changes how `main` is protected.
- The owner of a generated application sets up a Renovate App.

Sources, read 10 and 12 November 2026. The state of the three repositories was read again on
30 November 2026:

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
