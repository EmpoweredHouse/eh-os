---
status: accepted
date: 2026-10-11
decision-makers: [Emil]
consulted: []
---

# D-91 · Every component releases the same way and says which interfaces it produces and accepts; EHOS's API moves to `/api/v1` and describes itself; `ehosctl` judges compatibility from the installation and what is newer from the releases

*Amended by [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md) (accepted, 17 November 2026):* in eh-os, the release job also stops when no run of CI on `main` passed every tier of the cluster tests on the release's commit.

*Amended by [D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md) (accepted, 27 November 2026):* `main` keeps the last released version, with no `-dev`, and a build says what it is by its commit, which `GET /api/v1` reports beside its `version`; `requires.ehosctl` names a released `ehosctl`, released before EHOS raises it; a workflow opens one release pull request from changelog fragments, which replace `## [Unreleased]`, and tags its merge; each repository's release job stays.

## Context and problem statement

EHOS is built from components in three repositories, each released on its own:

| Component | Repository | What it is |
| --- | --- | --- |
| `ehos` | eh-os | the platform: the governance plane and the operator, one image |
| `ehosctl` | ehos-tools | the CLI, a binary installed with mise |
| `ehos_app` | ehos-tools | the template an application is generated from and kept up to date with ([T-02](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0002-a-project-takes-a-later-ehos-app-by-running-the-installer-again.md)) |
| `ehos_design` | ehos-tools | the design system, a library of the console and of every application ([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)) |
| `eh_os_contract` and its packages | eh-os-contract | the contract engine, the credential verifier and the application's routes, inside every application |

They meet at interfaces:

- **EHOS's API** (`/api`), called by `ehosctl`, and by an application's workload reading the people
  ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
- **`ehos.yaml`**, written from `ehos_app`'s template and checked by EHOS
  ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)).
- **The manifest**, written by `eh_os_contract` and checked by EHOS.
- **The credential**, issued by EHOS ([D-33](0033-credential-format-and-keys.md)) and verified
  by `eh_os_contract_auth`.
- **An application's routes**, `/api/commands|records|queries/<app>.<name>`, served by
  `eh_os_contract` and called by `ehosctl call`
  ([T-10](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0010-ehosctl-call-reaches-an-application-through-eh-os-contract-s-routes-found-through-ehos-s-api.md)).

Stage 7's step 13 gives a developer `ehosctl versions`, `ehosctl changelog` and a notice when
something newer exists. Stage 13's `ehosctl upgrade` will move an installation to a later EHOS.
Both need to know which releases exist, what each changed, and which work together.

Newer is not always better: the newest `ehos_app` may write an `ehos.yaml` the installation an
application deploys to does not accept yet.

EHOS is in heavy development: every stage changes the API, and before 1.0 a minor version may break
what the one before it offered (`CHANGELOG.md`). An audit of the three repositories on
11 October 2026 (under [#358](https://github.com/EmpoweredHouse/eh-os/issues/358)) found that none
of them can answer "what works with what" today.

**Versions**

- eh-os keeps the last release's version on `main`. Every build since 0.4.0 calls itself 0.4.0
  while serving Stage 7's routes.
- `ehos_design`'s version was raised to 0.3.0 inside a feature's pull request, with no release.
- eh-os-contract's packages are `-dev` between releases, except `eh_os_contract_web`.

**Interfaces**

- `ehos.yaml` and the manifest carry a schema version (`ehos.yaml/v1`–`v3`, `ehos.manifest/v1`–`v3`).
- The API and the credential carry none.
- EHOS has no dependency on `eh_os_contract`: it checks the documents an application sends, not
  the libraries that wrote them.

**Releases**

- eh-os has tags and no releases, and CI does not run on a tag.
- ehos-tools releases `ehosctl` with GitHub's generated notes, a list of pull requests from all its
  packages. Its `ehos_app-v…` and `ehos_design-v…` tags publish nothing, and `ehos_app` 0.5.1 has a
  changelog section and no tag.
- eh-os-contract has two tags and no releases. Generated applications follow its `main`
  ([T-05](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0005-a-generated-project-follows-eh-os-contract-main-while-it-tags-no-release.md)),
  1450 commits past its last tag.
- mise installs `ehosctl` as `github:EmpoweredHouse/ehos-tools` and resolves `latest` to the
  release GitHub marks latest. So which releases ehos-tools publishes decides what
  `mise upgrade ehosctl` installs.

**Changelogs**

- Every package keeps one by hand, as the user wants to keep doing (11 October 2026), but not the
  same way:
  - **eh-os** follows Keep a Changelog. It missed two user-visible changes since 0.4.0, and its
    link references are stale.
  - **ehos-tools** follows it fully.
  - **eh-os-contract's engine** has unbracketed headings, two sections of unreleased changes, and
    subsections of its own.
- Each repository words the rule differently: "user-visible", "moves a verdict", "a consumer can
  see".
- No CI checks it.

## Decision drivers

1. **What is accepted is what the code accepts.** A declaration configured or written beside the
   code drifts from it. A declaration about something a component cannot check is a guess.
2. **True during development.** Builds between releases (the local cluster, CI, every installation
   upgraded by digest) say what they are, and are judged correctly.
3. **One way across the three repositories.** A contributor, or an assistant, who released one
   component can release any other, and a reader finds a release's notes in the same place.
4. **The changelog is the one source of what changed.** It is written by hand for a reader and
   reviewed with the change (the user's choice). Releases publish it; they do not regenerate it.
5. **A developer is never stopped by the check.** Offline, without a token, or against an older
   installation, the answer that cannot be had is said, and the command runs.
6. **Nothing new in the governance plane's path out of the cluster.** It calls nothing outside
   today.
7. **Standard tools keep working.** mise installs `ehosctl` as it does now, an installation is
   installed by its image's digest ([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)),
   and Keep a Changelog stays the format.

## Considered options

**How compatibility is expressed**

1. **Named, versioned interfaces.** Each release says which interface versions it produces and
   accepts. Where an interface cannot carry a version, a minimum version of the component that
   consumes it stands in.
2. **Version ranges between components only**: each names the versions of the others it works with.
3. **Nothing declared**: `ehosctl` calls and explains a failure when it gets one.

**How EHOS's API says what it is**

1. **A version in the URL, `/api/v1`, and a discovery document at `GET /api/v1`** generated from the
   router (the user's suggestion, 11 October 2026).
2. **`/api` as it is, with an API level** raised by hand and an oldest level still served.
3. **`/api` as it is, with EHOS's version only.**

**How releases are made**

1. **The same release job in each repository**, with notes taken from the changelog by a standard
   parser and published with `gh`.
2. **One reusable workflow in ehos-tools**, called by the other two.
3. **release-please**, with versions and changelogs from Conventional Commits.

**How `ehosctl` decides**

1. **The installation says what is accepted; GitHub's releases say what exists and what changed.**
2. **GitHub's releases alone.**
3. **The installation alone**, passing GitHub's releases on.

## Decision outcome

Chosen options:

- **"Named, versioned interfaces"**;
- **"`/api/v1` and a discovery document"**;
- **"The same release job in each repository"**;
- **"The installation says what is accepted; GitHub's releases say what exists"**.

Together, they are computed from code (driver 1), honest between releases (driver 2), the same in
three repositories (driver 3), built on the changelog the user keeps (driver 4), and need no call
out of the cluster (driver 6).

### Versions

- **Every released package follows SemVer.** Before 1.0, a minor version may break what the one
  before it offered, and says so.
- **Between releases, a package's version is the next minor version with `-dev`**: 0.5.0-dev after
  0.4.0, as Elixir itself and eh-os-contract's engine already do.
  - A release pull request sets `X.Y.Z` and moves `Unreleased` under it.
  - Once the tag is pushed, the next pull request sets the next `-dev`.
  - A feature's pull request never changes the version. That rule is where it is broken today:
    ehos-tools' `sync-design-system` skill and `ehos_design`'s README.
- **A build says what it was built from.**
  - EHOS's image carries its commit, given by CI at build time.
  - `ehosctl --version` prints its commit beside a `-dev` version.

  SemVer orders `0.5.0-dev` before `0.5.0` and after `0.4.0`, so a requirement `>= 0.5.0-dev` is
  met by the builds on the way to 0.5.0 and by 0.5.0 itself.

### Interfaces

Each interface has a name and a version, written `<name>/v<N>` as the documents already are:

| Interface | Produced by | Accepted by | Version today |
| --- | --- | --- | --- |
| `ehos.api` | `ehos` | `ehosctl`, a workload reading the people | `v1` from this record, at `/api/v1` |
| `ehos.yaml` | `ehos_app`'s template (`v2`), the developer | `ehos` (`v1`–`v3`) | in the document, `schema:` |
| `ehos.manifest` | `eh_os_contract` (`mix eh_os_contract.manifest`) | `ehos` (`v1`–`v3`) | in the document, `schema:` |
| `ehos.credential` | `ehos` (D-33) | `eh_os_contract_auth` | `v1` from this record, named only in releases |
| `eh_os_contract.api` | `eh_os_contract` (its `Plug`) | `ehosctl call` | `v1` from this record, named only in releases |

- **A document's version changes when a consumer would read it wrongly**, as `ehos.yaml/v3` did.
  An accepting component lists every version it still reads, and conversion stays its business
  (D-51).
- **The API's version is in its URL, and before 1.0 `v1` may still change.**
  - A route added to `v1` is found through the discovery document (below).
  - A route changed or removed in `v1` is a breaking change. It is written in the changelog as
    such, and raises the oldest `ehosctl` EHOS accepts.
  - `/api/v2` is opened only when old clients must keep working past a break, which before 1.0
    they need not.
- **`ehos.credential/v1` and `eh_os_contract.api/v1` carry no version on the wire.** They are named
  in releases, so that a break is said and its consumers can be told apart. A break raises the
  version in the producing release and in the accepting one at the same time.

### What EHOS says about itself: `GET /api/v1`

EHOS's API moves from `/api/…` to `/api/v1/…`. `GET /api/v1` answers any credential for EHOS's
API: a person's, and an application's workload's (D-81), which is a client of the API too, with or
without an agreement to read the people; agents hold no credential yet (D-31). It needs no capability, because it says nothing about what the
installation holds. It is built from the running code:

```json
{
  "component": "ehos",
  "version": "0.5.0-dev",
  "commit": "<the commit the image was built from>",
  "produces": ["ehos.api/v1", "ehos.credential/v1"],
  "accepts": ["ehos.yaml/v1", "ehos.yaml/v2", "ehos.yaml/v3",
              "ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3"],
  "requires": {"ehosctl": ">= 0.3.0-dev"},
  "routes": [{"method": "GET", "path": "/api/v1/installation"}]
}
```

- **`accepts`** is exactly what the checks take: `Ehos.Applications.EhosYaml`'s versions and
  `Ehos.Applications.Manifest.versions/0`.
- **`routes`** is read from the router, so a route added is listed without anyone remembering.
- **`requires.ehosctl`** is the one value written by hand. It is raised in the pull request that
  breaks a route `ehosctl` uses, beside that change's breaking line in the changelog.
- **One function** builds this document and the eh-os release's `release.json` (below), so the two
  cannot disagree.
- **The old paths keep answering.** Applications' workloads already call `GET /api/people`, and
  `/api/…` keeps answering as `/api/v1/…` for the rest of 0.5 and is removed in 0.6. The changelog
  says so under "Deprecated".

### What every release publishes

**The tags.** A tag names what is released together:

| Repository | Tag | Released together |
| --- | --- | --- |
| eh-os | `vX.Y.Z` | EHOS: the image and the chart |
| eh-os-contract | `vX.Y.Z`, following the engine's version | every package at the tag's commit, each at its own version: applications take `eh_os_contract` and `eh_os_contract_auth` from one commit, so one tag names one consistent set |
| ehos-tools | `vX.Y.Z` | `ehosctl`, whose tags stay as they are for mise (driver 7) |
| ehos-tools | `ehos_app-vX.Y.Z`, `ehos_design-vX.Y.Z` | that package alone |

**The release job.** Every tag of that form runs the same job in its repository's CI, which:

1. checks the tag equals the version in the package's `mix.exs` and names a commit on `main`;
2. takes the version's section from the package's `CHANGELOG.md` with
   [parse-changelog](https://github.com/taiki-e/parse-changelog), the parser
   `create-gh-release-action` uses, and stops if the section is missing or empty;
   - for eh-os-contract, each package's section, under the package's name;
3. writes `release.json`, with the repository's own Mix task;
4. publishes with `gh release create --notes-file … release.json`, beside whatever the release
   already carries (`ehosctl`'s binaries);
   - `--latest` only for EHOS, eh-os-contract and `ehosctl`, so `ehos_app`'s and `ehos_design`'s
     releases never become what mise installs.

The job is a few lines in each repository, not one shared workflow. ehos-tools does not let other
repositories use its workflows, and a release should not depend on another repository's workflow
anyway.

A run started by hand writes the notes and `release.json` and publishes nothing, which is how a job
is checked before its first tag.

**`release.json`** has one schema, `ehos.release/v1`, described in `docs/`, with fields only ever
added:

```json
{
  "schema": "ehos.release/v1",
  "component": "ehos_app",
  "version": "0.7.0",
  "commit": "…",
  "produces": ["ehos.yaml/v2"],
  "accepts": [],
  "requires": {"eh_os_contract": "~> 0.3.0"}
}
```

It carries, beside the common fields:

- **EHOS:** what `GET /api/v1` says, without `routes`, and `image`, the index's reference by
  digest. The release job finds the index CI already published for the tag's commit (`sha-<commit>`,
  [D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md))
  and stops if there is none.
- **`ehosctl`:** `accepts` (`ehos.api/v1`, `eh_os_contract.api/v1`) and `pins`, the `ehos_app`
  version it creates from.
- **`ehos_app`:** `produces` (the `ehos.yaml` it writes) and `requires` (the `eh_os_contract` it
  installs).
- **eh-os-contract:** `produces` (`ehos.manifest/vN`, `eh_os_contract.api/v1`), `accepts`
  (`ehos.credential/v1`), and each package with its version.
- **`ehos_design`:** the common fields.

### The changelog

The changelog stays written by hand, one per package, and the three repositories follow one rule
and one format:

- **The rule.** Every change a user of the package can see gets a line under `## [Unreleased]` in
  its own pull request. That covers a route, a command, a chart value, a document's schema, and a
  library's public API.
  - A pull request without a line says why in its description, `No changelog: <why>`.
  - A CI job in each repository fails a pull request that changes a package's code with neither.
  - eh-os-contract's own rule, that a change able to move a verdict raises the minor version, stays
    beside it.
- **The format.** Keep a Changelog 1.1.0 as written:
  - one `## [Unreleased]`;
  - `## [X.Y.Z] - YYYY-MM-DD`;
  - only its six subsections;
  - prose only between a heading and its first subsection;
  - a breaking change marked by a `**Breaking:**` line rather than a subsection of its own;
  - no link references at the end: the GitHub release is the link, and eh-os's had gone stale.
- **One skill for releasing**, shared by the three repositories, says how to cut a release and what
  a line must say, and `pre-pr-review` in each asks for the line. How the skill is shared is
  decided on #358.

eh-os-contract's engine changelog is rewritten into this format once, keeping its text.

### How `ehosctl` decides

- **What is in use.**
  - `ehosctl`: its own version.
  - EHOS: the installation's `GET /api/v1`.
  - `ehos_app`, `eh_os_contract` and `ehos_design`: the application's `mix.lock`.
  - The application's documents: `ehos.yaml`'s `schema:`, and the schema of the manifest `verify`
    last wrote.
- **What is newer, and what changed.** From each repository's GitHub releases:
  - for `ehosctl`, the release GitHub marks latest;
  - for a package, the highest version among its tags;
  - pre-releases are left out.

  `changelog` prints the notes between two versions, and `--web` opens the release.
- **What works together.** A consumer and a producer work together when what the consumer accepts
  meets what the producer produces, and each component's `requires` holds. Only the installation
  answers for the installation: a release's `release.json` is compared with the installation's
  live answer, never with another release's claim.
  - The newest `ehos_app` is accepted when the `ehos.yaml` it produces is in the installation's
    `accepts`.
  - The newest `ehosctl` is accepted when it meets the installation's `requires.ehosctl` and it
    accepts `ehos.api/v1`.
  - A newer release that is not accepted is shown as newer and not accepted, and no command to
    move to it is offered.
  - A command whose route is missing from the installation's `routes` says so before calling, and
    names the EHOS release that added it.
- **Each source can fail alone.**
  - With no installation chosen, only the releases are shown.
  - Without GitHub (offline, no token, refused), only the installation is shown.
  - An installation without `GET /api/v1` predates this record, and is said to be.

  `versions` says which source it lacks and why, and exits 0.
- **GitHub's API is read with the token the developer already gives mise**, `MISE_GITHUB_TOKEN`,
  else `GITHUB_TOKEN`, while the repositories are private.
  - It is sent only to `api.github.com` and never stored.
  - Without one, `ehosctl` says that is what is missing.
- **The notice.**
  - It is printed after a command, on stderr, at most once a day, from a cache in the user's cache
    directory.
  - It is refreshed after the command, with a short timeout.
  - It never runs in CI (`CI` set), under `--json`, or when stderr is not a terminal, and it is off
    with `EHOSCTL_NO_UPDATE_NOTICE`.
  - It says that a newer `ehosctl` exists, or that the installation no longer accepts this one.

### What follows in the other repositories

- **eh-os-contract releases 0.3.0** (the user's choice, 11 October 2026), with the release job
  above. The tag is the user's to push.
  - The engine is 0.3.0, and each other package moves to its own next version.
  - Moving `eh_os_contract_auth` from 0.1.x to 0.3.0 would break every application that requires
    `~> 0.1.0-dev`. That includes those `ehosctl` 0.2.0 generates today, which follow `main`.
- **ehos-tools' T-05 is superseded by a record of its own.** `ehos_app` pins eh-os-contract's
  release, by the commit its tag names, as it pins every other dependency. `eh_os_contract` is then
  reported like every other component, not as a commit behind `main`.

### Consequences

- Good, because what an installation accepts is computed from the code that accepts, and a build
  between releases says it is one. The local cluster is judged correctly without anyone changing a
  number.
- Good, because "newer" is never mistaken for "better". The release that would break a deployment
  is shown as such.
- Good, because each interface has a name a reader can follow across repositories, and a break is
  said in the release that makes it.
- Good, because the notes a developer reads are the changelog reviewed with each change, published
  the same way in three repositories.
- Good, because Stage 13's `upgrade` has what it needs: a release's image digest, and what that
  release would accept beside what the installation accepts now.
- Bad, because every route moves to `/api/v1`, with its tests, documents and `ehosctl`'s calls.
  Mitigations:
  - the move is cheapest now: the `ehosctl` that calls them is not released;
  - the old paths answer through 0.5, for the workloads that read the people.
- Bad, because `requires.ehosctl` and the versions of `ehos.credential` and `eh_os_contract.api`
  are raised by hand. Mitigations:
  - each is raised in the pull request that breaks it, beside a `**Breaking:**` line in the
    changelog;
  - `pre-pr-review` asks about each;
  - routes, schemas and document versions are read from code.
- Bad, because a release needs its changelog section, and a pull request needs a line or a reason.
  A tag with no section publishes nothing, and a forgotten line fails CI. That is intended: the
  audit found two user-visible changes in eh-os that nothing would have told anyone about.
- Bad, because a release now takes two pull requests: one sets the version, and one moves to the
  next `-dev` after the tag.
- Bad, because GitHub's API costs a request per repository. Without a token it is limited to 60 an
  hour per address, and while the repositories are private it does not answer at all.
  Mitigations: the notice's daily cache, conditional requests, and saying that a token is missing.
- Bad, because `GET /api/v1` tells any holder of a credential the exact build an installation runs.
  Everyone who can call the API is already a known person, agent or workload, so it is not shown
  to the world.
- Neutral: `ehosctl`'s tags stay `v…`, unlike the other ehos-tools packages, because mise resolves
  them that way. Renaming them would break `mise upgrade ehosctl` for every installed copy.

### Confirmation

- **eh-os:**
  - Controller tests show `GET /api/v1` answering a person and a workload, and refusing a call
    without a credential.
  - A test checks that `accepts` equals what the checks take, and that `routes` equals the router's
    routes under `/api/v1`.
  - The routes' tests run against `/api/v1`, and a test keeps one old path answering through 0.5.
  - The release job's run started by hand prints the notes and `release.json`.
- **Each repository:**
  - The changelog check fails a pull request that changes a package's code with no line and no
    `No changelog:` reason.
  - The release job stops on a tag whose version or section does not match.
- **`ehosctl`'s tests cover:**
  - each rule of "What works together", a missing route included;
  - each source failing alone;
  - every condition under which the notice stays silent.
- **On the local cluster**, at the step's end:
  - `ehosctl versions` prints the installation's answer beside the newest releases;
  - a binary older than the newest release prints the notice once a day.

## Pros and cons of the options

### How compatibility is expressed

#### Named, versioned interfaces

- Good, because it says what actually has to match, the document or the route, not which numbers
  happened to be released together.
- Good, because two of the five interfaces already work this way (`ehos.yaml`, the manifest).
- Bad, because three interfaces carry no version on the wire, and their versions are kept by hand
  in releases.

#### Version ranges between components only

- Good, because a version is what people already read.
- Bad, because with five components it becomes a matrix of ranges kept by hand, and it says
  nothing about which document or route broke.

#### Nothing declared

- Good, because there is nothing to keep.
- Bad, because `ehosctl` can only explain a failure after it happens, and cannot warn before a
  developer generates or deploys.

### How EHOS's API says what it is

#### `/api/v1` and a discovery document

- Good, because the API's version is where every client already looks, in its URL, and the
  discovery document lists routes from the router, with no number to raise by hand.
- Good, because it names the API as the documents are named, `ehos.api/v1` beside
  `ehos.yaml/v3`.
- Bad, because every route moves, and the old paths must answer for a while.

#### `/api` with an API level

- Good, because no route moves.
- Bad, because the level is raised by hand for every route added. A test can catch a route, but
  not a field.

#### `/api` with EHOS's version only

- Good, because it is the least to build.
- Bad, because a route added during development has no version that says so until the release.

### How releases are made

#### The same release job in each repository

- Good, because it needs nothing shared between repositories, and each job reads like the others.
- Good, because the parser is a standard one for Keep a Changelog, and `gh` already publishes
  ehos-tools' releases.
- Bad, because the job is written three times. A change to it is made in three pull requests.

#### One reusable workflow in ehos-tools

- Good, because the job is written once.
- Bad, because ehos-tools would have to open its workflows to the organisation's other
  repositories, and a release of eh-os would depend on a workflow in another repository.

#### release-please

- Good, because it is the standard tool for versions and release pull requests.
- Bad, because it writes the changelog from Conventional Commits. All three repositories would
  change how they write commits, and the changelog would become a list of commits rather than text
  for a reader (driver 4).

### How `ehosctl` decides

#### The installation says what is accepted; GitHub's releases say what exists

- Good, because each source answers only what it knows, and either can fail without losing the
  other.
- Bad, because it is two requests, one of them to GitHub with a token.

#### GitHub's releases alone

- Good, because there is one source.
- Bad, because a build between releases has no release to look up, and that is the local cluster
  and any installation upgraded by digest.

#### The installation alone

- Good, because `ehosctl` would need no GitHub token.
- Bad, because the governance plane would call GitHub from the cluster with a token (driver 6).
- Bad, because a newer `ehosctl` is news without any installation, and `init` runs without one.

## More information

Decided under [#358](https://github.com/EmpoweredHouse/eh-os/issues/358), Stage 7's step 13, where
the audit of the three repositories' changelogs and releases is recorded.

Amended by the user on 11 October 2026, after acceptance and before the record was merged:
eh-os-contract's packages keep each their own version under one tag, instead of one version for
all, for the reason given under "What follows in the other repositories". Corrected the same day,
before the merge: `GET /api/v1` answers a person and a workload, not an agent, since agents hold no
credential yet.

It builds on D-78 (the image index published per commit), D-79 (installing by digest), D-87
(`ehosctl`'s governed plane), and T-02 (moving `ehos_app` by running its installer again). It leads
ehos-tools to supersede T-05.

Revisit:

- at 1.0, when `ehos.api/v1` makes promises to clients EHOS does not build;
- when the repositories are public, when the token becomes optional;
- if the release job, written three times, starts to differ between repositories.
