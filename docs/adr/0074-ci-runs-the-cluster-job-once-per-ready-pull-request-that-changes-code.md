---
status: accepted
date: 2026-10-05
decision-makers: [Emil]
consulted: []
---

# D-74 · CI runs the Cluster job once a pull request is ready and changes code, and the code jobs skip a change of prose alone

*Amended by [D-107](0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md) (accepted, 16 October 2026):* `docs/architecture/**` and
`docs/adr/**` get a filter output of their own, `architecture`, which starts the Check job alone, and
`test/ci_test.exs` accepts a page the code reads in either list.

*Amended by [D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md) (accepted, 13 November 2026):* a branch ruleset, which admins
bypass, has `main` require the commit status `Cluster gate` from GitHub Actions, which passes for a pull request that touches what Cluster installs or runs only once
Cluster passed on its head, and a merge that touches those paths starts Cluster on `main` by hand.

*Amended by [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md) (accepted, 17 November 2026):* the Cluster job runs in shards: on a pull request the core, the modules tagged `:cluster`, and on `main` each night, by hand with `full` or on a pull request with the label `cluster-full`, every tier.

*Amended by [D-200](0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md) (accepted, 25 November 2026):* Cluster on a pull request runs only when D-176's gate waits for it, and on a push to `main` the code jobs run only when the push changes code, as on a pull request.

*Amended by [D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md) (accepted, 27 November 2026):* Cluster does not run on a pull request into an integration branch; it runs on the pull request that merges that branch into `main`.

Takes up what [D-25](0025-one-repository-for-specification-and-code.md) left open: "CI can skip
code jobs for changes under `docs/` alone".

## Context and problem statement

The repository is private, so every minute CI runs is paid. Over the forty runs before 5 October
2026, CI used about 1,150 minutes, and the `Cluster` job, which brings up k3d, installs EHOS and
runs `mix test --only cluster`, used 845 of them: about 24 minutes a run, seven to bring the
cluster up and twenty-two for the tests. Three things multiplied it:

- every push to `main` ran it again, on the merge of a pull request that had just passed it: about
  420 minutes, 37% of the total;
- a pull request changing only prose, such as a plan's status section, ran it like any other;
- every push to a pull request started it, and the next push cancelled it part-way: about 130
  minutes went to runs that were cancelled.

Fanning the cluster tests out over several jobs would shorten the wait but add minutes, since
each job brings up its own cluster. The cost is in how often the job runs, not how long.

## Decision drivers

- Every change of code is cluster-tested before it is merged
  ([TESTING.md](../TESTING.md#where-it-runs)). `main` requires no status checks, so this rests on
  the author waiting for the run, as it did before; the push to `main` was a second chance, not
  the guarantee.
- A path nobody thought about is checked, not skipped: forgetting to list a directory costs
  minutes, never a missed failure. A filter that cannot answer skips nothing.
- Nothing a developer runs changes: `mix check` and `mix test --only cluster` stay as they are.
- `main` requires no status checks, so a job that is skipped blocks nothing.
- A stage's evidence can still cite a Cluster pass on a commit of `main`.

## Considered options

1. Gate the jobs inside the one workflow: Cluster runs only for a pull request that is not a draft
   and changes code; Check, Conformance and Image run for a pull request that changes code and on
   every push to `main`.
2. A merge queue: pull requests run the fast jobs, and Cluster runs once, in the queue, on the
   exact commit `main` will become.
3. Keep every job on every event, and move Cluster to cheaper runners.

## Decision outcome

Chosen option: **1**, because it removes most of the duplicated minutes with a change to the
workflow alone, and keeps merging as it is (`gh pr merge` merges at once).

- A job `Changes` runs on pull requests only and lists the pull request's files with
  `dorny/paths-filter`. A pull request changes code unless every file it changes is prose: under
  `docs/`, Markdown at the root, under `.claude/`, directly in `.github/` or under
  `.github/assets/`, and the Docs job's configuration (`lychee.toml`, `.markdownlint-cli2.jsonc`).
  `docs/ehos-yaml.md` and `docs/manifest.md` are code, because the test suite reads them, and
  `test/ci_test.exs` fails when the code reads a page under `docs/` the filter does not list.
- Check, Conformance and Image run on a pull request that changes code, on every push to `main`,
  where Image publishes the image, and on a run started by hand.
- Cluster runs on a pull request that changes code and is not a draft, on its merge with `main`.
  Marking a draft ready (`ready_for_review`) starts it. It does not run on a push to `main`; a run
  started by hand on `main` (`workflow_dispatch`) runs it, and one on another branch does not, since
  a bot's branch would give its dependencies' `mix.exs` the job's tokens before anyone reviewed
  them. A run started by hand has a concurrency group of its own, so it neither cancels a pending
  push to `main`, whose image would then go unpublished, nor is cancelled by one.
- When `Changes` fails, the jobs it gates run, as if the pull request changed code.
- Docs and Workflows run on every event.

### Consequences

- Good, because Cluster no longer runs on the push that merges a pull request, about a third of
  CI's minutes.
- Good, because a pull request of prose alone runs Docs and Workflows, about two minutes, instead
  of about thirty-five.
- Good, because a pull request opened as a draft can be pushed to as often as needed without
  starting Cluster.
- Bad, because nothing cluster-tests `main` after a merge unless someone starts it. Two pull
  requests that each pass Cluster can break it together, a pull request merged after `main` moved
  is tested on a merge that is not the one `main` gets, and one merged before its Cluster run
  ended is not tested at all. The runs on `main` caught two such breaks in Stage 5
  ([evidence](../evidence/stage-5.md)). Mitigated by the next pull request that changes code,
  which runs Cluster on the merge with `main` and fails there, by a run started by hand after
  merges that did not wait, and, if this happens again, by option 2.
- Bad, because a stage's evidence cites a run started by hand on the commit of `main`, which
  cluster-tests that commit with an image the job builds itself, not the digest the push
  published. This was already so for the Cluster run of a push, which builds its own image too.
- Bad, because the filter looks at the whole pull request, not the push: once a pull request
  changes code, a later push of prose alone, such as a plan's status section, runs Cluster again.
- Bad, because the saving on cancelled runs comes only from pull requests opened as drafts, which
  depends on habit: CONTRIBUTING.md and the `pre-pr-review` skill say so.
- Bad, because marking a draft ready runs Check, Conformance and Image again on the same commit,
  about nine minutes, as GitHub starts the whole workflow for the event.
- Neutral: the filter applies to pull requests only. Every push to `main` still runs Check,
  Conformance and Image, and publishes the image, as before.

### Confirmation

- `actionlint` and `zizmor` in the Workflows job check the conditions and the action's pin.
- `test/ci_test.exs`, run by `mix check`, fails when a string in `lib/` or `test/` names a page
  under `docs/` that `read_by_tests` does not list; dropping `manifest` from the list fails it.
- The filter's patterns were checked with `picomatch`, the matcher `dorny/paths-filter` uses: a
  file under `docs/plans/` or `.claude/`, `README.md`, `.github/CODEOWNERS` and
  `.github/renovate.json5` are prose; `docs/ehos-yaml.md`, `.github/workflows/ci.yml`,
  `deploy/charts/ehos/README.md`, `assets/vendor/empoweredhouse/SOURCE.md`, `mix.lock` and
  `.tool-versions` are code.
- The pull request that introduces this record changes code, so its own run shows Cluster
  running; a later pull request of prose alone shows it, Check, Conformance and Image skipped.

## Pros and cons of the options

### Gate the jobs inside the workflow

- Good, because it is one file, and merging stays as it is.
- Good, because `Changes` needs no checkout and only `pull-requests: read`.
- Bad, because `main` is not checked by the cluster tests after a merge.

### A merge queue

- Good, because Cluster runs exactly once per change, on the commit `main` becomes, so nothing
  reaches `main` untested together.
- Bad, because merges wait for a twenty-five-minute run in the queue, and the workflow, branch
  protection and the habit of `gh pr merge --auto` all change.

### Cheaper runners

- Good, because it lowers the price of every minute, including ones this record does not remove.
- Bad, because a third-party runner service, or a self-hosted runner holding the job's tokens, is
  a new party in the supply chain, and it removes no duplicated run.

## More information

Revisit when parallel pull requests are common enough that a broken `main` is likely, or a merge
that did not wait for Cluster breaks it again (then option 2, or a scheduled Cluster run on
`main`), or when the remaining minutes still cost too much (then option 3, which combines with
this one).
