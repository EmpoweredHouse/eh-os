---
status: proposed
date: 2026-11-27
decision-makers: []
consulted: []
---

# D-205 · A release is one pull request a workflow opens from changelog fragments and tags on its merge; `main` keeps the last released version, and between releases a component pins another by a commit

## Context and problem statement

[D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)
made eh-os, ehos-tools and ehos_contract release the same way: a line under `## [Unreleased]` in
each pull request, a release pull request that sets `X.Y.Z`, a tag the maintainer pushes, and a
second pull request (in eh-os a direct commit) that moves to the next `-dev`. Seven weeks of it
show where it breaks:

- **Releases are how a change gets from one repository to another.** eh-os pins `ehos_design`,
  `ehos_tunnel`, `ehos_platform` and `ehos_diagrams` to the commits their tags name (`mix.exs`,
  `tools/ehos_dev/mix.exs`); `ehosctl` pins `ehos_app` by its tag
  ([`Ehosctl.Template`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/lib/ehosctl/template.ex));
  and a release job refuses a tag that is not on `main`. A change one repository needs from another
  is therefore released first. From 1 October to 27 November 2026 the three repositories published
  175 releases, about three each working day: 123 in ehos-tools (51 of `ehosctl`, 35 of `ehos_app`,
  28 of `ehos_platform`), 27 of EHOS and 25 of ehos_contract. Most were made because a consumer
  needed something, not because a user was waiting.
- **What a release carries is whatever `main` holds.** Several sessions work in parallel, and the
  pull requests of one piece of work merge one by one. A release cut for one of them carries the
  finished work of one and half of another, with its changelog lines, and nothing shows which line
  belongs to unfinished work.
- **The bookkeeping is a large share of the pull requests.** Every release is two pull requests or
  commits that change no behaviour. In ehos-tools, 95 of the 137 pull requests merged in the four
  weeks to 27 November changed a `CHANGELOG.md`, every one of them the same `## [Unreleased]`
  section, and its branches took 64 merges of `main` in the same weeks.
- **The costliest checks run more than once per release.** `ehosctl`'s `e2e` runs on macOS, at ten
  times the price of Linux, once by hand on `main` before the tag and again on the tag: $167 of
  macOS minutes in October.

D-91 drivers 2 (true during development), 3 (one way across the three repositories) and 4 (the
changelog is written by hand and reviewed with the change) still hold, and this record keeps them.
Driver 2 does not need `-dev` to hold: a build already carries its commit (EHOS's image as
`EHOS_COMMIT`, `ehosctl --version` beside its version), and what an installation accepts is
computed from interfaces, not from versions. D-91 rejected a shared workflow because ehos-tools
would have to open its workflows to the other repositories; ehos-tools has since become public, and
its `ehos-service.yml` is already called from other repositories at `ehosctl`'s tag
([T-27](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0027-a-utility-service-s-pipeline-is-a-workflow-of-ehos-tools-released-by-ehosctl-s-tag-which-installs-the-ehosctl-of-that-tag.md)).
D-91's own "Revisit" names the case where the job "written three times, starts to differ between
repositories": ehosctl's is part of `ci.yml`, the other ehos-tools packages' is
`release-package.yml`, and eh-os's waits for an image and a full cluster run
([D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md)).

## Decision drivers

1. **The maintainer decides what is released and when, by one act they can see.** Nothing reaches
   a user without it, and nothing else needs their hands.
2. **A release carries finished work, or says before the tag what is not finished.**
3. **A component reaches another between releases without a release.**
4. **Parallel pull requests do not edit the same lines for bookkeeping.**
5. **D-91's drivers hold:** a build between releases says what it is, the changelog is written by
   hand for its reader and reviewed with the change, Keep a Changelog stays the format, and the
   three repositories release one way.
6. **The costliest checks run once per release**, on the commit that is tagged.
7. **Standard tools before our own**, and no automation that writes to `main`.

## Considered options

**How a changelog line is kept until its release**

1. **A fragment per pull request**, a small file written by hand with its kind, the issue it
   belongs to and its text, from which [changie](https://changie.dev) generates the changelog's
   section when a release is made.
2. **`## [Unreleased]` as today.**
3. **A changelog generated from history**: release-please or git-cliff from Conventional Commits,
   or GitHub's generated notes from pull request titles.
4. **Fragments collected by a Mix task of our own.**

**What the version is between releases**

1. **The last released version; a build outside a release tag adds its commit as SemVer build
   metadata** (`0.50.0+a1b2c3d`).
2. **The next minor's `-dev`, written by hand after the tag** (today).
3. **The next minor's `-dev`, written by the release workflow after the tag.**

**How a release is started and tagged**

1. **A workflow opens the release pull request; its merge is the maintainer's decision, and the
   workflow tags the merge commit.**
2. **The maintainer opens the release pull request and pushes the tag** (today).

**How a component reaches another between releases**

1. **A pin to a commit of the producer's `main`, which a release of the consumer refuses** until it
   names a tagged commit.
2. **A release of the producer** (today).
3. **The producer's `main` as a branch**, the commit held by `mix.lock`.

**Where unfinished work waits**

1. **On an integration branch when it takes more than one pull request**; a release pull request
   lists the issues its fragments belong to, open ones first.
2. **On `main`, behind feature flags.**
3. **On a `develop` branch**, merged into `main` to release.

**Where the release steps live**

1. **One reusable workflow in ehos-tools**, called by each repository at a tag of ehos-tools.
2. **One job in each repository** (today).

## Decision outcome

Chosen options: **"A fragment per pull request, from which changie generates the changelog"**,
**"The last released version, with the commit as build metadata"**, **"A workflow opens the release
pull request, and its merge tags it"**, **"A pin to a commit of the producer's `main`"**, **"An
integration branch"** and **"One reusable workflow in ehos-tools"**. Together they make a release
one pull request the maintainer merges and nothing else (drivers 1 and 6), let a consumer take a
producer's change without a release (driver 3), keep lines out of each other's way (driver 4), and
show unfinished work before the tag (driver 2), with D-91's hand-written changelog, honest builds
and single way kept (driver 5).

### The changelog

- **Each pull request that changes what a user sees adds one fragment** with `changie new`, which
  runs without prompts (`--kind`, `--body`, `--custom`), so an assistant writes it as a person does.
  A fragment holds:
  - its kind: one of Keep a Changelog's six, `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`,
    `Security`;
  - `Breaking`, yes or no;
  - `Issue`, the issue the work belongs to (`EmpoweredHouse/eh-os#1836`);
  - its text, written for the reader as D-91 says.
- **A pull request with no fragment** says `No changelog: <why>` in its description, and each
  repository's changelog check fails it otherwise, as it does today.
- **`CHANGELOG.md` is generated, and only by a release.** `changie batch` writes the fragments into
  `## [X.Y.Z] - YYYY-MM-DD` and its subsections, a breaking line starting with `**Breaking:**`, so
  the file, parse-changelog and the GitHub release's notes stay as D-91 describes them.
  `## [Unreleased]` leaves the files.
- **Each package is a changie project** with its own changelog, in every repository that has more
  than one. changie is installed through mise, pinned like every other tool.

### Versions

- **`main` holds the version of the last release.** A feature's pull request never changes it; the
  release pull request alone does. There is no `-dev`, and nothing to write after a tag.
- **A build outside a release tag says so with its commit as build metadata**: `0.50.0+a1b2c3d`.
  Each component's build adds it where it is built: EHOS's image from `EHOS_COMMIT`, `ehosctl`'s
  binary in its `mix.exs` when its commit has no release tag. A build on a release tag has none.
  "Has build metadata" replaces "ends in `-dev`" wherever code asks whether it runs a release:
  `Ehosctl.InitService`, `EhosWeb.Docs.url/3`, `Ehosctl.Api.running/1`.
- **A requirement names a released version** (`requires: {"ehosctl": ">= 0.50.0"}`, `~> 0.21` on
  a git dependency). SemVer ignores build metadata when it orders versions, so a build between
  releases meets what its last release met. A requirement on a version not yet released is never
  needed: a release waits for the components it pins (below), so the producer is released first.
- **The version a release takes is computed** from its fragments: a breaking one makes a minor
  release before 1.0 and a major one after it; `Added`, `Changed`, `Deprecated` and `Removed` a
  minor; `Fixed` and `Security` alone a patch. The maintainer may set another in the release pull
  request before merging it.

### A release

1. **The maintainer starts the release workflow** for a component, by hand or through
   `ehos-dev:release`. It collects the fragments, sets the version, and opens the pull request
   `release/<component>-X.Y.Z`. Its description holds the notes and, for each issue a fragment
   names, the issue's state; a fragment of an open issue is listed first and named as unfinished.
2. **The pull request runs the repository's ordinary checks**, as any other does.
3. **The maintainer merges it.** That merge is the release decision; no one pushes a tag by hand.
4. **The workflow runs the costly checks once, on the merge commit**: `ehosctl`'s `e2e` in
   ehos-tools, D-183's full cluster run in eh-os, which also waits for the image. When they and CI
   on `main` pass, it tags that commit `vX.Y.Z` or `<package>-vX.Y.Z`, as D-91's table says. The
   release jobs D-91 describes then run unchanged, refuse what they refuse today, and do not repeat
   those checks.

### Between releases

- **A consumer may pin a producer to a commit of the producer's `main`**
  (`{:ehos_platform, "~> 0.21", github: …, ref: "<commit>", sparse: …}`), and move the pin in its
  own pull request.
- **A release refuses a pin that no release tag names.** The release workflow checks every git
  dependency on the three repositories, and `ehosctl`'s pin of `ehos_app`, before it opens the pull
  request. A component is therefore released after the components it pins, in that order.

### Unfinished work

- **Work of more than one pull request collects on an integration branch** named after its issue
  (`feature/<issue>-<name>`). Its pull requests target that branch, and it reaches `main` in one pull
  request once the issue's work is done. CI on a pull request into it runs the checks that need no
  cluster; the Cluster gate of
  [D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md)
  applies to the pull request into `main`.
- **Work of one pull request goes to `main` directly**, as today.
- What reaches `main` anyway before its issue closes shows in the release pull request (step 1),
  and the maintainer decides there.

### The workflow

- **The release workflow lives in ehos-tools**, beside `ehos-service.yml`, and each repository calls
  it at a tag of ehos-tools, which a change to it requires, as T-27 releases `ehos-service.yml` with
  `ehosctl`'s tag.
- **What differs stays in the caller:** eh-os's wait for its image and the full cluster run,
  `ehosctl`'s binaries, ehos_contract's packages under one tag.
- **It tags with a GitHub App of its own**, in an environment whose deployment branch is `main`
  alone, allowed past the "Only admins create release tags" ruleset. A tag pushed with the job's
  `GITHUB_TOKEN` starts no workflow, so the App's token pushes it. The App never pushes a commit.

### Consequences

- Good, because a release needs one act of the maintainer, the merge, instead of two pull requests
  and a pushed tag; at the pace above that is about 175 pull requests or commits fewer in seven
  weeks, and no `-dev` to remember.
- Good, because a consumer takes a producer's change the day it merges, and releases follow users
  rather than other repositories' needs. Fewer releases also mean fewer runs of `e2e` and of the
  full cluster tests.
- Good, because two pull requests never edit the same changelog lines, and each line knows the
  issue it belongs to.
- Good, because the release pull request shows what is unfinished before anything is tagged.
- Good, because D-91's release jobs, `release.json`, the changelog format and the tags stay as
  they are; this record changes who does what, not what is published.
- Bad, because changie is one more tool in three repositories, and a fragment one more thing a
  contributor or an assistant learns. Mitigations: `changie new` takes flags, `ehos-dev:release`
  and `pre-pr-review` say when to write one, and the changelog check names what is missing.
- Bad, because the code that reads `-dev` changes, in eh-os and `ehosctl`, and `ehosctl`'s
  `mix.exs` computes its build metadata from git. Mitigation: one test per component that a build
  outside a tag carries its commit and a build on its tag does not.
- Bad, because `0.50.0+a1b2c3d` orders equal to `0.50.0`, so a requirement cannot tell a build
  between releases from the release before it. The order of releases (producer first) makes that
  distinction unnecessary, and the commit beside the version still tells a reader which build runs.
- Bad, because a GitHub App now creates tags. Mitigations: its key lives in one environment that
  only `main`'s workflow reaches; it tags only a merge commit of a release pull request whose
  checks passed; it pushes no commits; the release jobs keep every check D-91 gave them.
- Bad, because a pin to a commit says less than a tag: a consumer's `main` may run a producer's
  code no release has described. That is the point between releases, and the release check stops
  it from reaching a user.
- Bad, because integration branches live longer than a pull request, take merges of `main`, and
  find a break with `main` at their last pull request, where Cluster runs. Mitigation: one per
  issue, merged as soon as the issue's work is done, and `main` merged into it as it moves.
- Bad, because a release of eh-os or ehos_contract now depends on a workflow in ehos-tools.
  Mitigation: each calls it at a tag, and moves that tag in a reviewed pull request.
- Bad, because a release now waits for its checks after the merge before the tag, about an hour in
  eh-os. It waited as long before; the waiting is now the workflow's.

### Confirmation

- Each repository's changelog check fails a pull request that changes a package's code with
  neither a fragment nor a `No changelog:` reason, and fails one that edits a `CHANGELOG.md` or a
  version outside a release pull request.
- The release workflow refuses, in a test of its own, to open a release pull request whose
  component pins a commit no release tag names.
- EHOS's and `ehosctl`'s tests show a build outside a release tag carrying its commit as build
  metadata, and a build on its tag carrying none.
- A month after the change, the billing API shows the release count, `e2e`'s macOS minutes and
  the full cluster runs per release, measured against October and November 2026.

## Pros and cons of the options

### How a changelog line is kept

#### A fragment per pull request, from which changie generates the changelog

- Good, because each pull request writes its own file, so no two conflict.
- Good, because the line is written by hand and reviewed with the change (D-91 driver 4), and a
  fragment can carry the issue it belongs to (changie's custom fields).
- Good, because changie supports several projects in one repository, computes the next version
  from the kinds (`auto`, templated on a field since 1.25.0), and is a single binary in mise's
  registry under the MIT licence.
- Bad, because its output has to be configured into Keep a Changelog's headings; its default
  kinds already are Keep a Changelog's six.

#### `## [Unreleased]` as today

- Good, because nothing changes.
- Bad, because every pull request edits the same section, and no line says what work it belongs to.

#### A changelog generated from history

- Good, because no one writes a line: release-please and git-cliff read Conventional Commits,
  GitHub's generated notes read pull request titles and labels. release-please also names a
  monorepo's tags `<component>-v<version>` as ehos-tools does.
- Bad, because the changelog becomes a list of commits or titles, written for a reviewer rather
  than for the user who upgrades, which D-91 rejected (driver 4); all three repositories would also
  change how they write commits.
- Bad, because GitHub's generated notes are per repository, not per package, and ehos-tools
  releases six packages.

#### Fragments collected by a Mix task of our own

- Good, because it needs no new tool.
- Bad, because it rebuilds what changie does, against driver 7.

### What the version is between releases

#### The last released version, with the commit as build metadata

- Good, because nothing is written after a release, and a version changes only in the pull
  request that releases it.
- Good, because the commit says exactly which build runs, which `-dev` never did.
- Bad, because the code that asks "is this a release?" changes, and a version alone no longer
  orders a build between releases after the release before it.

#### `-dev`, written by hand

- Good, because SemVer orders `0.51.0-dev` after `0.50.0`.
- Bad, because it is a pull request or commit per release that changes no behaviour.

#### `-dev`, written by the release workflow

- Good, because no one writes it by hand.
- Bad, because a workflow then pushes to `main`, against driver 7.
- Bad, because a Burrito binary built between releases still shares one `-dev` version, and reuses
  the payload of another build (ehos-tools' AGENTS.md, "Burrito binaries run stale code"); build
  metadata from the commit ends that too.

### How a release is started and tagged

#### A workflow opens it, the merge tags it

- Good, because the maintainer's decision is one merge, which is reviewed like any change.
- Bad, because a GitHub App holds the right to tag.

#### The maintainer opens it and pushes the tag

- Bad, because the steps around the tag (`e2e` on `main` first, the tag after CI) are done by hand
  and in order, and are the steps most often done twice.

### How a component reaches another between releases

#### A pin to a commit of `main`

- Good, because it is explicit, reviewed in the consumer's pull request, and checked at release.

#### A release of the producer

- Bad, because it is what made three releases a day.

#### The producer's `main` as a branch

- Good, because `mix deps.update` moves it.
- Bad, because a consumer's next update takes whatever has merged, unreviewed by it; ehos-tools
  left this for ehos_contract once it had releases
  ([T-05](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0005-a-generated-project-follows-eh-os-contract-main-while-it-tags-no-release.md),
  [T-11](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0011-a-generated-project-pins-eh-os-contract-s-release-by-the-commit-its-tag-names.md)).

### Where unfinished work waits

#### An integration branch

- Good, because `main` holds finished work, and only the pull request into `main` runs the costly
  checks.
- Bad, because the branch lives as long as its work.

#### Feature flags

- Good, because everything merges into `main` early.
- Bad, because a CLI, an installer, a chart value or a library's function rarely has a place to
  hide behind a flag, and a flag left behind is code no one removes.

#### A `develop` branch

- Good, because it is a known model (git-flow).
- Bad, because work merged into `develop` unfinished is in the next release as surely as on `main`
  today, and every change runs CI twice, into `develop` and into `main`.
- Bad, because a release tag must be on `main` (D-91), so a component pinned between repositories
  still waits for the merge to `main`.

### Where the release steps live

#### One reusable workflow in ehos-tools

- Good, because it is written once, as T-27 does for a utility service's pipeline.
- Bad, because a release of eh-os depends on a tag of ehos-tools.

#### One job in each repository

- Bad, because the three have started to differ, the case D-91 named for revisiting.

## More information

Not decided under an issue. The numbers come from GitHub's billing and Actions APIs and the three
repositories' releases and history, read on 27 November 2026.

It amends [D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md):
"Versions" (no `-dev`; build metadata instead, and `GET /api/v1`'s `version` and `requires` with
it), "The release job" (one workflow, which opens the pull request and tags), and "The changelog"
(fragments in place of `## [Unreleased]`). It amends
[D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md)
in where the Cluster gate applies: a pull request into an integration branch does not wait for it.
Once accepted, D-91 and D-176 each get the line under their title, [releases](../releases.md) and
`ehos-dev:release` are rewritten to it, and ehos-tools decides in a `T-xx` how `ehosctl`'s
`mix.exs` computes its build metadata and where its `e2e` runs.

Revisit:

- if releases do not fall to what users need, measured a month after the change;
- if integration branches start to live for weeks;
- at 1.0, when the version a fragment computes becomes a promise to users.
