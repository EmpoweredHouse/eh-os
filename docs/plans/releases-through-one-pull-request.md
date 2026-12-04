# A release is one pull request a workflow opens and tags

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue, and those that span the plan on
[#1900](https://github.com/EmpoweredHouse/eh-os/issues/1900) (`CONTRIBUTING.md`, "Where the work is
recorded"). Everything this plan opens goes under the
[Releases through one pull request milestone](https://github.com/EmpoweredHouse/eh-os/milestone/29).
The plan runs beside the stages. It builds
[D-205](../adr/0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md),
accepted on 27 November 2026 in [#1893](https://github.com/EmpoweredHouse/eh-os/pull/1893), in
eh-os, ehos-tools and ehos_contract. A step's work in ehos-tools or ehos_contract is an issue there,
linked from the step's issue here.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The settings D-205 needs first | ☑ | [#1901](https://github.com/EmpoweredHouse/eh-os/issues/1901) |
| 1 · ehos-tools records how the shared workflow is built | ☑ | [#1902](https://github.com/EmpoweredHouse/eh-os/issues/1902), [EmpoweredHouse/ehos-tools#1191](https://github.com/EmpoweredHouse/ehos-tools/issues/1191), [EmpoweredHouse/ehos-tools#1198](https://github.com/EmpoweredHouse/ehos-tools/pull/1198) |
| 2 · The release workflow in ehos-tools | ☑ | [#1914](https://github.com/EmpoweredHouse/eh-os/issues/1914), [EmpoweredHouse/ehos-tools#1201](https://github.com/EmpoweredHouse/ehos-tools/issues/1201), [EmpoweredHouse/ehos-tools#1211](https://github.com/EmpoweredHouse/ehos-tools/pull/1211), [EmpoweredHouse/ehos-tools#1214](https://github.com/EmpoweredHouse/ehos-tools/pull/1214), [EmpoweredHouse/ehos-tools#1216](https://github.com/EmpoweredHouse/ehos-tools/pull/1216), [EmpoweredHouse/ehos-tools#1221](https://github.com/EmpoweredHouse/ehos-tools/pull/1221) |
| 3 · ehos-tools releases through it | ☑ | [#1940](https://github.com/EmpoweredHouse/eh-os/issues/1940), [EmpoweredHouse/ehos-tools#1228](https://github.com/EmpoweredHouse/ehos-tools/issues/1228), [EmpoweredHouse/ehos-tools#1233](https://github.com/EmpoweredHouse/ehos-tools/pull/1233), [EmpoweredHouse/ehos-tools#1235](https://github.com/EmpoweredHouse/ehos-tools/pull/1235), [EmpoweredHouse/ehos-tools#1239](https://github.com/EmpoweredHouse/ehos-tools/pull/1239), [EmpoweredHouse/ehos-tools#1240](https://github.com/EmpoweredHouse/ehos-tools/pull/1240), [EmpoweredHouse/ehos-tools#1248](https://github.com/EmpoweredHouse/ehos-tools/pull/1248) |
| 4 · eh-os releases through it | ☑ | [#1981](https://github.com/EmpoweredHouse/eh-os/issues/1981); [#2059](https://github.com/EmpoweredHouse/eh-os/pull/2059), [#2067](https://github.com/EmpoweredHouse/eh-os/pull/2067) |
| 5 · ehos_contract releases through it | ☑ | [#1982](https://github.com/EmpoweredHouse/eh-os/issues/1982), [EmpoweredHouse/ehos_contract#709](https://github.com/EmpoweredHouse/ehos_contract/issues/709), [EmpoweredHouse/ehos-tools#1257](https://github.com/EmpoweredHouse/ehos-tools/issues/1257), [EmpoweredHouse/ehos-tools#1288](https://github.com/EmpoweredHouse/ehos-tools/issues/1288), [EmpoweredHouse/ehos-tools#1295](https://github.com/EmpoweredHouse/ehos-tools/pull/1295), [EmpoweredHouse/ehos-tools#1298](https://github.com/EmpoweredHouse/ehos-tools/pull/1298), [EmpoweredHouse/ehos-tools#1321](https://github.com/EmpoweredHouse/ehos-tools/pull/1321), [EmpoweredHouse/ehos-tools#1324](https://github.com/EmpoweredHouse/ehos-tools/pull/1324), [EmpoweredHouse/ehos_contract#712](https://github.com/EmpoweredHouse/ehos_contract/pull/712), [EmpoweredHouse/ehos_contract#727](https://github.com/EmpoweredHouse/ehos_contract/pull/727), [EmpoweredHouse/ehos_contract#728](https://github.com/EmpoweredHouse/ehos_contract/pull/728), [EmpoweredHouse/ehos_contract#729](https://github.com/EmpoweredHouse/ehos_contract/pull/729) |
| 6 · A month later, measured | ☐ | |

**Current:** steps 0 to 5 are done. eh-os's `main` requires a pull request and its checks, with no
approval, and lets only administrators past it; its push restriction lets the administrators and four named
accounts, and no App, merge; every package tag in ehos-tools is protected.
ehos-tools' [T-34](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0034-d-205-s-release-workflow-is-ehos-release-a-package-and-a-reusable-workflow-tagged-ehos-release-v-that-a-repository-calls-around-its-own-costly-checks.md)
is accepted, with six decisions; the ones that shape the next steps:

- the logic is a package, `ehos_release`, released by its own tag;
- a repository's caller workflow calls `ehos-release.yml` in stages (`open`, `merged`, `tag`), and
  runs its own costly checks between `merged` and `tag`; a second workflow, `ehos-pins.yml`, checks
  pins on every pull request;
- eh-os and ehos_contract pin both by the commit an `ehos_release-v*` tag names; ehos-tools calls
  its own copy;
- ehos-tools' `e2e` runs once in the release run, and a `v*` tag publishes the binaries that run
  tested;
- each repository has an App whose key is in an environment `release-app` on `main`.

Step 2 released `ehos_release` 0.1.0: the tag `ehos_release-v0.1.0` names
`e268ec84e3f9f2c9330e6c9c19b8c1bfa46a4f93`, which eh-os and ehos_contract pin. The prefix is in
ehos-tools' two tag rulesets and in the tag patterns of its environment `release`. How a repository
creates its App, `release-app` and its rulesets is
[`packages/ehos_release/docs/set-up-a-repository.md`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_release/docs/set-up-a-repository.md).
Step 3 made ehos-tools the first caller. Its App `ehos-tools-release` holds its key in the
environment `release-app`. `release-pull-request.yml` released `ehos_release` 0.1.1, then
`ehosctl` 0.55.0 and 0.56.0, each through one pull request and with no `-dev` after it. The tag
`ehos_release-v0.1.1` names `5a41d3002bc19db1fd6471860437c9c825f3b379`, which steps 4 and 5 pin.
`ehosctl` and `ehos_app` keep their pins in `priv/pins.json`, which the release checks against
protected tags. What the first runs showed is on
[#1940](https://github.com/EmpoweredHouse/eh-os/issues/1940).

**Next:** step 6, which starts a month after step 5 ended on
30 November 2026. Step 4 released EHOS 0.35.0 through
`release-pull-request.yml` on 3 December 2026: the App `eh-os-release` opened #2067, Cluster ran
once on its merge commit, and the App tagged `v0.35.0`. What the first run showed is on #1981. Ask
the user before a step starts.

Steps 0 and 1 run side by side. Step 2 needs step 1's record. Step 3 needs step 2, and ends in a
release of ehos-tools through the workflow, which steps 4 and 5 pin. Step 4 also needs step 0, since
the workflow and the integration branches' skip of Cluster both rely on `main` requiring the Cluster
gate. Steps 4 and 5 may run side by side. Step 6 starts a month after step 5.

## Context

A release today is a pull request that sets the version and moves the changelog's lines, a run of
CI by hand, a tag pushed by hand, and a second pull request that sets the next `-dev`. A repository
that needs another's fix waits for that release, so releases follow other repositories' needs, and
each carries what else reached `main`, finished or not. In four weeks of October and November 2026,
ehos-tools merged 300 pull requests: 233 changed a changelog, and 105 were releases or moves to
`-dev`. The costly tests (`ehosctl`'s `e2e` on macOS, eh-os's full cluster run) run for every
release.

D-205 makes a release two acts of the maintainer, starting a workflow and merging the pull request it
opens, keeps the last released version on `main`, and lets a repository pin another by a commit of
its `main` between releases. What exists is reused:

- each repository's release job, run by the tag, with its checks (D-91, D-183);
- the tag rulesets "Only admins create release tags" and "Release tags stay what they were";
- `ehos-service.yml`, the reusable workflow eh-os and generated applications already pin by commit,
  as the pattern for the release workflow;
- D-197's `ci-token.yml` and its test, as the pattern for an App whose key only one workflow on
  `main` reaches.

## Steps

### 0 · The settings D-205 needs first

The maintainer changes two settings; no code changes.

- eh-os's `main` requires a pull request and its checks, `Cluster gate` among them, refuses force
  pushes and deletion, and lets only admins past it.
- ehos-tools' two tag rulesets also cover `ehos_tunnel-v*` and `ehos_diagrams-v*`.

Ends when `gh api` reads both back as the issue says. From then on, eh-os's release commits go through
a pull request too, until step 4.

### 1 · ehos-tools records how the shared workflow is built

A `T-xx` in ehos-tools decides what D-205 leaves to it: where the code that collects fragments,
computes the version and reads every pin runs (Mix is the only entry point); how a caller chains its
costly checks to the workflow on the merge commit; which tag callers pin the workflow by; how
`ci.yml` runs `e2e` on the merge commit and publishes those binaries on the tag; each repository's
App, its environment and the `release/*` ruleset; and changie's configuration for a repository of
several packages.

Ends when the maintainer accepts the record and it is merged.

### 2 · The release workflow in ehos-tools

Builds what step 1 decides: the package and its tests, the reusable workflow (the job that collects
and holds no key, the job that opens the pull request with the App's token, the check of who merged,
the re-check of pins and fragments on the merge commit, the tag, the issue on refusal), the check of
pins on every pull request, and the test that only the release workflow receives the App's key. The
maintainer creates the Apps and their environments from what this step gives.

Ends when the workflow's tests pass and it is tagged by hand once, so that callers can pin it.

### 3 · ehos-tools releases through it

Two pull requests:

- `ehosctl` reads the commit a build reports where it read `-dev`: `Ehosctl.InitService`'s pipeline
  pin, `ehosctl versions`, the docs' links.
- Every package becomes a changie project; `mix review.changelog` checks fragments instead of
  `## [Unreleased]`; the versions go back to the last release; `e2e` runs on the merge commit; and
  `AGENTS.md`, `CONTRIBUTING.md`, `ehos-dev:release` and `ehos-dev:pre-pr-review` say how it works.

Ends with a release of `ehosctl` and one other package through the workflow, with no pull request that
sets a `-dev`.

### 4 · eh-os releases through it

One pull request. `Ehos.Version`, `EhosWeb.Docs.url/3`, `release.yml` and `changelog.yml` drop what
they read of `-dev` and `## [Unreleased]`, and the version goes back to 0.33.0; changie; the full
cluster run moves to a reusable `cluster.yml`, which the release run calls once on the merge commit;
a release pull request and a pull request into `feature/*` run no Cluster, and a release's merge
starts no Cluster on `main`; the check of pins; the App's test; `docs/releases.md`,
`CONTRIBUTING.md`, `.claude/review.md`, the pull request template and the threat model say how it
works. The maintainer creates the App, `release-app` and the rulesets, and restricts pushes to `main`
so that no App can merge.

Ends with a release of EHOS through the workflow, its full cluster run once on the merge commit.

### 5 · ehos_contract releases through it

Every package becomes a changie project with its own section; the engine's computed version names the
one tag; a fragment field `Moves a verdict` writes the line's mark and raises the minor; its
`CONTRIBUTING.md` and the rule atop the engine's changelog say how it works.

Ends with a release of ehos_contract through the workflow.

### 6 · A month later, measured

The billing API's numbers for the month after step 5: the count of releases, `e2e`'s macOS minutes and
the full cluster runs per release, against October and November 2026, on #1900.
