---
status: accepted
date: 2026-11-27
decision-makers: [Emil]
consulted: []
---

# D-205 · A release is one pull request a workflow opens from changelog fragments and tags on its merge; `main` keeps the last released version, and between releases a component pins another by a commit

*Amended by [T-34](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0034-d-205-s-release-workflow-is-ehos-release-a-package-and-a-reusable-workflow-tagged-ehos-release-v-that-a-repository-calls-around-its-own-costly-checks.md) (ehos-tools, accepted, 27 November 2026, not built yet):* the maintainer raises a release's version with the release workflow's input `version`, not in the release pull request, since only the App may push to `release/*`, and a pull request with the wrong version is closed and the release started again; two jobs, the one that opens the pull request and the one that tags, each mint the App's token; a caller runs its costly checks between the workflow's stages, and the tag waits for those checks, not for CI on `main`; and ehos-tools calls its own copy of the workflow, at the commit its caller workflow runs on.

## Context and problem statement

[D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)
made eh-os, ehos-tools and ehos_contract release the same way: a line under `## [Unreleased]` in
each pull request; a release pull request that sets `X.Y.Z` and moves the lines under it; a tag the
maintainer pushes; and a second pull request that moves to the next `-dev`. In eh-os both are
direct commits to `main` since the user chose so on 12 October 2026 (`CONTRIBUTING.md`). Eight
weeks of it show where it breaks:

- **Releases are how a change gets from one repository to another.** eh-os pins `ehos_design`,
  `ehos_tunnel`, `ehos_platform` and `ehos_diagrams` from ehos-tools, and `ehos_contract_graph`
  from ehos_contract, to the commits their tags name (`mix.exs`, `tools/ehos_dev/mix.exs`);
  `ehosctl` pins `ehos_app` to the commit its tag names
  ([`Ehosctl.Template`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehosctl/lib/ehosctl/template.ex));
  and a release job refuses a tag that is not on `main`. A change one repository needs from another
  is therefore released first. From 1 October to 27 November 2026 the three repositories published
  175 releases, about four each working day: 123 in ehos-tools (51 of `ehosctl`, 35 of `ehos_app`,
  28 of `ehos_platform`), 27 of EHOS and 25 of ehos_contract. Most were made because a consumer
  needed something, not because a user was waiting.
- **What a release carries is whatever `main` holds.** Several sessions work in parallel, and the
  pull requests of one piece of work merge one by one. A release cut for one of them carries the
  finished work of one and half of another, with its changelog lines, and nothing shows which line
  belongs to unfinished work.
- **The bookkeeping is a large share of the work.** In ehos-tools, 300 pull requests merged from
  30 October to 27 November (`gh pr list --state merged`); 233 of them changed a `CHANGELOG.md`,
  most of them the same `## [Unreleased]` section, and 105 were a release (81, from `release/*`
  branches) or a move to `-dev` from another branch (24).
- **The costliest checks run more than once per release.** `ehosctl`'s `e2e` runs on macOS, at ten
  times the price of Linux, when CI is started by hand on `main` to preview a release, and again on
  the tag: $167 of macOS minutes in October.

D-91 drivers 2 (true during development) and 3 (one way across the three repositories) still hold,
and this record keeps them. Driver 4 (the changelog is written by hand and reviewed with the
change) holds too, except its last clause, "they do not regenerate it": here a release assembles
the section from lines each reviewed in its own pull request. Driver 2 needs `-dev` less than it
seems: a build already carries its commit (EHOS's image as `EHOS_COMMIT`, `ehosctl --version`
beside its version); the one check that reads a version between components, `requires.ehosctl`, is
answered under "Versions".

D-91 rejected one shared workflow for two reasons: ehos-tools would have to open its workflows to
the other repositories, and "a release should not depend on another repository's workflow anyway".
ehos-tools has since become public, and its `ehos-service.yml` is called from other repositories,
pinned by the commit of `ehosctl`'s tag
([T-27](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0027-a-utility-service-s-pipeline-is-a-workflow-of-ehos-tools-released-by-ehosctl-s-tag-which-installs-the-ehosctl-of-that-tag.md));
pinned the same way, the release depends on a reviewed commit of ehos-tools, as it already depends
on `ehosctl` and `ehos_platform`. D-91's own "Revisit" names the case where the job "written three
times, starts to differ between repositories": `ehosctl`'s is part of `ci.yml`, the other
ehos-tools packages' is `release-package.yml`, and eh-os's waits for an image and a full cluster run
([D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md)).

## Decision drivers

1. **The maintainer decides what is released and when, by acts they can see:** starting a release
   and merging it. Nothing reaches a user without that merge, and no one else can make it.
2. **A release carries finished work, or says before the tag what is not finished.**
3. **A component reaches another between releases without a release.**
4. **Parallel pull requests do not edit the same lines for bookkeeping.**
5. **D-91's drivers hold** as amended above: a build between releases says what it is, the
   changelog is written by hand for its reader and reviewed with the change, Keep a Changelog stays
   the format, and the three repositories release one way.
6. **The costliest checks run once per release**, on the commit that is tagged.
7. **Standard tools before our own**, and no automation that writes to `main`.

## Considered options

**How a changelog line is kept until its release**

1. **A fragment per pull request**, a small file written by hand with its kind, the issue it
   belongs to and its text, from which [changie](https://changie.dev) assembles the changelog's
   section when a release is made.
2. **`## [Unreleased]` as today.**
3. **A changelog generated from history**: release-please or git-cliff from Conventional Commits,
   or GitHub's generated notes from pull request titles.
4. **Fragments collected by a Mix task of our own.**

**What the version is between releases**

1. **The last released version**; a build says which it is by the commit it reports beside it.
2. **The next minor's `-dev`, written by hand after the tag** (today).
3. **The next minor's `-dev`, written by the release workflow after the tag.**
4. **The last released version, with the commit as SemVer build metadata** (`0.50.0+a1b2c3d`).

**How a release is started and tagged**

1. **A workflow opens the release pull request; its merge is the maintainer's decision, and the
   workflow tags the merge commit.**
2. **The maintainer makes the release change and pushes the tag** (today).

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

1. **One reusable workflow in ehos-tools**, called by each repository at a pinned commit.
2. **One job in each repository** (today).

## Decision outcome

Chosen options: **"A fragment per pull request, from which changie assembles the changelog"**,
**"The last released version, with the commit beside it"**, **"A workflow opens the release
pull request, and its merge tags it"**, **"A pin to a commit of the producer's `main`"**, **"An
integration branch"** and **"One reusable workflow in ehos-tools"**. Together they make a release
two acts of the maintainer, starting it and merging it (drivers 1 and 6), let a consumer take a
producer's change without a release (driver 3), keep lines out of each other's way (driver 4), and
show unfinished work before the tag (driver 2), with D-91's hand-written changelog, honest builds
and single way kept (driver 5).

### The changelog

- **Each pull request that changes what a user sees adds one fragment** with
  `changie new --interactive=false`, so a missing value fails rather than waits at a prompt, and an
  assistant writes it as a person does. A fragment holds:
  - its kind: one of Keep a Changelog's six, `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`,
    `Security`;
  - `Breaking`, yes or no;
  - `Issue`, the issue the work belongs to (`EmpoweredHouse/eh-os#1836`);
  - its text, written for the reader as D-91 says.
- **A pull request with no fragment** says `No changelog: <why>` in its description, and each
  repository's changelog check fails it otherwise, as it does today.
- **`CHANGELOG.md` is written only by a release.** `changie batch` assembles the fragments into
  `## [X.Y.Z] - YYYY-MM-DD` and its subsections, a breaking line starting with `**Breaking:**`, so
  the released sections, parse-changelog and the GitHub release's notes stay as D-91 describes
  them. `## [Unreleased]` leaves the files.
- **Each package is a changie project** with its own changelog, in every repository that has more
  than one. changie is installed through mise, pinned like every other tool.
- **The plugins keep their own rule**: `ehos-dev`, `ehos-app` and ehos_contract's plugin raise
  their version in the pull request that changes them, and the maintainer tags them, as
  `docs/releases.md` says today. ehos-tools' `review` package, never released, keeps no fragments.
- **ehos_contract** keeps one tag for all its packages, following the engine's version: each package
  is a changie project with its own section, the engine's computed version names the tag, and a
  fragment field `Moves a verdict` writes the line's `**Moves a verdict:**` mark and raises the
  minor, as its rule asks.

### Versions

- **`main` holds the version of the last release.** A feature's pull request never changes it; the
  release pull request alone does. There is no `-dev`, and nothing to write after a tag.
- **A build says which it is by its commit**, which every build already reports beside its version:
  EHOS's image as `EHOS_COMMIT` and `GET /api/v1`'s `commit`, `ehosctl` through `Ehosctl.Build`.
  The version stays bare, so the image a release names and the binaries `e2e` tested, both built
  from the merge commit before its tag exists, are the release as they are.
- **Code that decided from `-dev` decides from the commit**, which is right for a release and a
  build between releases alike: `EhosWeb.Docs.url/3` links the docs at the commit,
  `Ehosctl.InitService` pins a utility service's pipeline to the commit `ehosctl` was built from,
  and `ehosctl versions` prints the commit beside every version. A build that knows no commit (a
  test, a local build from a changed checkout) says so, as today. `Ehos.Version`, eh-os's
  `release.yml` and the changelog checks drop what they read of `-dev` and `## [Unreleased]`.
- **A requirement names a released version**, and the component it names is released before the
  requirement is raised. For a pin, that is the order below: producer first. For
  `requires.ehosctl`, which points from EHOS to the `ehosctl` that calls it: a change to EHOS that
  breaks a route `ehosctl` uses waits for an `ehosctl` release that no longer uses it, and raises
  `requires.ehosctl` to that release in the same pull request (D-91 raises it in the breaking pull
  request too, then to a `-dev`). A build between releases carries its last release's version, so
  it meets what that release met.
- **The version a release takes is computed** from its fragments: a breaking one makes a minor
  release before 1.0 and a major one after it; `Added`, `Changed`, `Deprecated` and `Removed` a
  minor; `Fixed` and `Security` alone a patch. It is a floor: the maintainer raises it in the
  release pull request where a repository's own rule asks for more, such as ehos_contract's rule
  that a change able to move a verdict raises the minor.

### A release

1. **The maintainer starts the release workflow** for a component, by hand or through
   `ehos-dev:release`; the component is a `choice` input. A job that holds no key and no write token
   collects the fragments, sets the version, checks the pins (below), reads each named issue's
   state with a read-only token (an issue it cannot read is listed as unknown), and hands the change
   on as an artifact; the input, fragment text and issue data reach its scripts through `env:` and
   files alone, never through `${{ }}`. A second
   job, which runs nothing from the fragments, pushes the branch `release/<component>-X.Y.Z` and
   opens the pull request with the release App's token, so that the pull request's checks run. Its
   description holds the notes and, for each issue a fragment names, the issue's state; a fragment
   of an open issue is listed first and named as unfinished.
2. **The pull request runs the repository's ordinary checks.** In eh-os, a pull request that
   changes only versions, the chart's version, changelogs and fragments runs no Cluster: the full
   run on its merge commit is its cluster run, and its merge does not start Cluster on `main`.
3. **The maintainer merges it.** That merge is the release decision; no one pushes a component's
   tag by hand. Only the App may push to `release/*`, by a ruleset, so what was opened is what is
   merged.
4. **The workflow runs on the push of that merge to `main`**, finds its pull request through the
   commit, and goes on only when an admin of the repository merged it (`merged_by` and the
   permission API), the people the tag ruleset admits today. It checks the merge commit again: the
   pins, and that no fragment of the component is left, which a pull request merged meanwhile would
   leave. Then it runs the costly checks once, on that commit: `ehosctl`'s `e2e` in ehos-tools,
   D-183's full cluster run in eh-os, which also waits for the image, chained by `needs:` rather
   than polled. When they and CI on `main` pass, a job that reads only the merge commit and the
   version tags it `vX.Y.Z` or `<package>-vX.Y.Z`, as D-91's table says.
5. **Each repository's release job runs on the tag** as D-91 describes, and refuses what it refuses
   today. It publishes what step 4 tested: EHOS's image of that commit, as today, and `ehosctl`'s
   binaries that `e2e` ran, not new ones, so the tag does not repeat `e2e`.
6. **When step 4 refuses**, the job fails and opens an issue saying why. `main` then holds a version
   no tag names. An admin either starts the tagging for that merge commit by hand, which runs the
   same checks, or reverts the release pull request.

### Between releases

- **A consumer may pin a producer to a commit of the producer's `main`**
  (`{:ehos_platform, "~> 0.21", github: …, ref: "<commit>", sparse: …}`), and move the pin in its
  own pull request. CI on every pull request checks that each such pin names a commit `main`
  contains (`compare/main...<commit>` is `behind` or `identical`): GitHub serves a fork's commit,
  or an unmerged branch's, under the parent repository's name.
- **A release refuses a pin that no protected release tag of the pinned package names.** Before it
  opens the pull request, and again on the merge commit, the workflow reads every pin into the three
  repositories: the git dependencies of every `mix.exs` (`tools/ehos_dev` included), each read from
  `mix.lock`, so a `branch:` dependency is caught too; the refs `ehos_app` writes into a new project
  (`ehos_contract`, `ehos_design`, the plugins' marketplace); `ehosctl`'s pin of `ehos_app`; the
  workflows' `uses:`; and `.claude/settings.json`'s marketplace refs. The tag must carry the pinned
  package's own prefix (`ehos_platform-v*` for `ehos_platform`), and the "Release tags stay what
  they were" ruleset must protect it. A component is therefore released after the components it
  pins, in that order.
- **What runs a released `ehosctl` still waits for its release**: eh-os's cluster tests and server
  check run the `ehosctl` release `Ehos.Dev.Ehosctl` pins
  ([D-95](0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md)),
  so a change those tests need from `ehosctl` is released first, as today.

### Unfinished work

- **Work of more than one pull request collects on an integration branch** named after its issue
  (`feature/<issue>-<name>`). Its pull requests target that branch, and it reaches `main` in one pull
  request once the issue's work is done. A pull request into it runs the checks that need no
  cluster; Cluster runs on the pull request into `main`, which the Cluster gate of
  [D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md)
  holds.
- **Work of one pull request goes to `main` directly**, as today.
- What reaches `main` anyway before its issue closes shows in the release pull request (step 1),
  and the maintainer decides there.

### The workflow and its access

- **The release workflow lives in ehos-tools**, beside `ehos-service.yml`. Each repository calls it
  pinned by the commit of an ehos-tools tag, with the tag as a comment, as `ehos-service.yml` is,
  and moves that pin in a reviewed pull request.
- **It holds the steps around the release:** collecting the fragments, checking the pins, opening
  the pull request, running the caller's costly checks on the merge commit, and tagging. **Each
  repository keeps its own release job**, run by the tag (parse-changelog, `release.json`,
  `gh release create`, eh-os's chart and modules), and what only it waits for: eh-os's image and
  full cluster run, `ehosctl`'s binaries, ehos_contract's packages under one tag.
- **Each repository has a GitHub App of its own**, installed on that repository alone, with no
  `workflows` permission. Its key is in an environment whose deployment branch is `main` alone, and
  is passed only to the pinned release workflow, whose jobs name the environment. A test in each
  repository, as D-197's does for `ci-app`, holds that one workflow calls the release workflow, on
  which events, and that no other passes the key. Its token is minted for that repository with
  `contents` and `pull_requests` write, for one job.
- **The App may create release tags and push `release/*` branches, never `main`.** It is in the
  bypass list of "Only admins create release tags" and of the ruleset that keeps `release/*` to it,
  and of no other. `main` in each repository requires a pull request and its required checks, the
  Cluster gate among them in eh-os, refuses force pushes and deletion, and lets admins alone past
  it: by branch protection, as ehos-tools and ehos_contract have today, or by a ruleset. eh-os's
  `main` has neither today; it comes before this workflow and before the integration branches'
  skip of Cluster, which both rely on the gate.

### Consequences

- Good, because a release is two acts of the maintainer, starting it and merging it, instead of two
  changes and a pushed tag; in ehos-tools alone that removes the 24 moves to `-dev` of the four
  weeks above, and the `-dev` half of many of its 81 release pull requests.
- Good, because a consumer takes a producer's change the day it merges, and releases follow users
  rather than other repositories' needs. Fewer releases also mean fewer runs of `e2e` and of the
  full cluster tests, and each release runs them once.
- Good, because two pull requests never edit the same changelog lines, and each line knows the
  issue it belongs to.
- Good, because the release pull request shows what is unfinished before anything is tagged.
- Good, because the tags, `release.json`, each repository's release job and the released sections'
  format stay as D-91 describes them.
- Bad, because changie is one more tool in three repositories, and a fragment one more thing a
  contributor or an assistant learns. Mitigations: `changie new` takes flags, `ehos-dev:release`
  and `pre-pr-review` say when to write one, and the changelog check names what is missing.
- Bad, because the code that reads `-dev` changes, in eh-os and `ehosctl`, to read the commit.
- Bad, because a version alone no longer tells a build between releases from the release before
  it. The commit beside it does, and the order of releases makes the difference unnecessary for
  requirements. Burrito binaries between two releases still share a version, as they share a
  `-dev` today.
- Bad, because a change to EHOS that breaks a route `ehosctl` uses now waits for an `ehosctl`
  release first. A release moving a change between repositories is what this record removes
  elsewhere; it stays here, for a breaking change of the API alone.
- Bad, because an App per repository can tag and push release branches. Mitigations: its key lives
  in one environment that only `main`'s workflow reaches; a ruleset keeps it off `main`; it tags
  only a merge commit of a release pull request an admin merged and whose checks passed; the job
  that holds it runs no text from a fragment or an issue; each repository's release job keeps every
  check D-91 gave it. The threat model gains this boundary
  ([D-164](0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)).
- Bad, because a pin to a commit says less than a tag: a consumer's `main`, its CI and the images
  it publishes run a producer's code no release has described, and that an admin did not tag.
  Before, only an admin's tag moved code between repositories; now a merge to the producer's
  `main` and a pin in the consumer do, and neither repository requires an approval today. CI holds
  the commit to the producer's `main`, and the release check stops it from reaching a user.
- Bad, because integration branches live longer than a pull request, take merges of `main`, and
  find a break with `main` at their last pull request, where Cluster runs. Mitigation: one per
  issue, merged as soon as the issue's work is done, and `main` merged into it as it moves.
- Bad, because a release of eh-os or ehos_contract runs a workflow of ehos-tools. Mitigation: each
  pins it by commit and moves the pin in a reviewed pull request.
- Bad, because eh-os's release becomes a pull request, where the user chose direct commits to
  `main` on 12 October 2026 (`CONTRIBUTING.md`). The pull request is what lets the workflow, not a
  person, write the version, and what makes the merge the decision; it runs no Cluster (step 2).
- Bad, because a release waits for its checks after the merge before the tag, about an hour in
  eh-os, as the full run started by hand does today.

### Confirmation

- Each repository's changelog check fails a pull request that changes a package's code with
  neither a fragment nor a `No changelog:` reason, and fails one that edits a `CHANGELOG.md` or a
  package's version outside a release pull request; a plugin's version is the exception.
- CI fails a pull request whose pin into the three repositories names a commit the producer's
  `main` does not contain.
- The release workflow's tests: it refuses to open a release pull request, and to tag its merge,
  when the component pins a commit no protected tag of the pinned package names, or a fragment of
  the component is left on the merge commit; it does not tag a pull request merged by anyone but an
  admin; its collecting job holds no key.
- A test in each repository holds that one workflow calls the release workflow, on which events,
  and that no other passes the App's key.
- `ehosctl`'s tests show `versions`, the docs' links and a utility service's pipeline naming the
  commit a build reports.
- A month after the change, the billing API shows the release count, `e2e`'s macOS minutes and
  the full cluster runs per release, measured against October and November 2026.

## Pros and cons of the options

### How a changelog line is kept

#### A fragment per pull request, from which changie assembles the changelog

- Good, because each pull request writes its own file, so no two conflict.
- Good, because the line is written by hand and reviewed with the change (D-91 driver 4), and a
  fragment can carry the issue it belongs to (changie's custom fields).
- Good, because changie supports several projects in one repository, computes the next version
  from the kinds (`auto`, templated on a field since 1.25.0), and is a single binary in mise's
  registry under the MIT licence.
- Bad, because its output has to be configured into Keep a Changelog's headings, and a rule for a
  breaking change before 1.0 into its `auto` template.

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

#### The last released version, with the commit beside it

- Good, because nothing is written after a release, and a version changes only in the pull
  request that releases it.
- Good, because what is tested before the tag (EHOS's image, `ehosctl`'s binaries) is the release
  as built, with no version to rewrite.
- Bad, because the code that asks "is this a release?" changes, and a version alone no longer
  orders a build between releases after the release before it.

#### The last released version with the commit as build metadata (`0.50.0+a1b2c3d`)

- Good, because the version string alone tells a build between releases.
- Bad, because EHOS's image and `ehosctl`'s tested binaries are built from the merge commit before
  the tag exists, so the release would carry the metadata too, or be built again untested.

#### `-dev`, written by hand

- Good, because SemVer orders `0.51.0-dev` after `0.50.0`, and a requirement can name a release to
  come.
- Bad, because it is a change per release that changes no behaviour.

#### `-dev`, written by the release workflow

- Good, because no one writes it by hand.
- Bad, because a workflow then pushes to `main`, against driver 7.

### How a release is started and tagged

#### A workflow opens it, the merge tags it

- Good, because the maintainer's decision is one merge, which is reviewed like any change, and the
  steps around it are the workflow's.
- Bad, because an App holds the right to tag, which needs a ruleset on `main` to keep it there.

#### The maintainer makes the release change and pushes the tag

- Bad, because the steps around the tag (a preview of `e2e` on `main` first, the tag after CI) are
  done by hand and in order, and are the steps most often done twice.

### How a component reaches another between releases

#### A pin to a commit of `main`

- Good, because it is explicit, reviewed in the consumer's pull request, held to the producer's
  `main` by CI, and checked at release.

#### A release of the producer

- Bad, because it is what made four releases a working day.

#### The producer's `main` as a branch

- Good, because `mix deps.update` moves it.
- Bad, because a consumer's next update takes whatever has merged, unreviewed by it; ehos-tools
  left this for ehos_contract once it had releases
  ([T-05](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0005-a-generated-project-follows-eh-os-contract-main-while-it-tags-no-release.md),
  [T-11](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0011-a-generated-project-pins-eh-os-contract-s-release-by-the-commit-its-tag-names.md)).

### Where unfinished work waits

#### An integration branch

- Good, because `main` holds finished work, and only the pull request into `main` runs Cluster.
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
- Bad, because a release of eh-os runs a commit of ehos-tools, pinned in eh-os.

#### One job in each repository

- Bad, because the three have started to differ, the case D-91 named for revisiting.

## More information

Not decided under an issue. The numbers come from GitHub's billing, Actions and search APIs and
the three repositories' releases and history, read on 27 November 2026.

It amends:

- [D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md):
  driver 4's last clause, "Versions" (no `-dev`, the commit beside the version, `GET /api/v1`'s `version` and when
  `requires.ehosctl` is raised), "What every release publishes" (one workflow opens and tags; each
  repository's job stays), and "The changelog" (fragments in place of `## [Unreleased]`);
- [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md) and
  [D-200](0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md):
  Cluster does not run on a pull request into an integration branch;
- [D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md):
  a release pull request that changes only versions and changelogs passes the gate without Cluster,
  and its merge does not start Cluster on `main`;
- [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md):
  the release's version comes through a pull request, and the workflow starts the full run on its
  merge commit.

Once accepted, each gets the line under its title; [releases](../releases.md), eh-os's
`CONTRIBUTING.md`, `.claude/review.md`, pull request template and `changelog.yml`, ehos-tools'
`AGENTS.md` and `CONTRIBUTING.md`, ehos_contract's `CONTRIBUTING.md` and the rule atop its engine's
changelog, and `ehos-dev:release` and `ehos-dev:pre-pr-review` are rewritten to it; the threat
model gains the App's boundary; and ehos-tools decides in a `T-xx` how `ci.yml` runs `e2e` on the
merge commit and publishes those binaries on the tag.

Two gaps this record depends on exist today, outside it, and are closed before it is built: eh-os's
`main` has no protection, though D-176 says the Cluster gate is required; and ehos-tools' tag
rulesets do not cover `ehos_tunnel-v*` and `ehos_diagrams-v*`, so those tags can be moved.

Revisit:

- if releases do not fall to what users need, measured a month after the change;
- if integration branches start to live for weeks;
- at 1.0, when the version a fragment computes becomes a promise to users.
