---
status: accepted
date: 2026-11-13
decision-makers: [Emil]
consulted: []
---

# D-176 · A required Cluster gate holds a pull request that touches what Cluster installs or runs until its Cluster passes, and its merge starts Cluster on `main`

*Amends [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md).*

*Amended by [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md) (accepted, 17 November 2026):* the gate waits for every shard of the core, and the modules tagged `:cluster_load`, `:cluster_failover`, `:cluster_full` and `:public_certificates` run on `main` each night and before a release, not on the pull request or after its merge.

*Amended by [D-200](0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md) (accepted, 25 November 2026):* a pull request outside the list gets no Cluster run, and `Cluster on main` starts CI with `cluster_only`, so the run after a merge runs Cluster alone.

*Amended by [D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md) (accepted, 27 November 2026):* a release pull request that changes only versions and changelogs passes the gate without Cluster, and its merge does not start Cluster on `main`.

## Context and problem statement

[D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md) runs CI's
Cluster job on a pull request that is ready and changes code, and on `main` only when someone
starts it. It rests on the author waiting for the run: `main` requires no status checks.
`CONTRIBUTING.md` narrows the wait to a change that touches what Cluster installs or runs
(`deploy/`, `tools/ehos_dev/`, `lib/ehos/operator/`, `priv/repo/migrations/`, the image,
`test/cluster/`), and asks for one run on `main` when a step ends. D-74 names its own revisit
condition: "a merge that did not wait for Cluster breaks it again".

That happened twice on 12 November 2026 (#1539):

- #1500 merged at 15:34 UTC. Its only Cluster run had passed at 11:44 UTC, on the merge with
  `main` as it was at 10:05 UTC. Three pull requests (#1520, #1522, #1525, two of them code) and two
  direct commits reached `main` in between. Its push run was pending in the group of `main`'s pushes
  and was replaced by the next push, so it has no job; it would not have run Cluster anyway.
- #1554 merged at 22:03 UTC with its Cluster check red. Two environment-isolation tests then failed
  on every later pull request until they were fixed on 13 November.

Both merges were in the rule's scope, and nothing stopped either. Several sessions now merge into
`main` on the same day, mostly in `lib/ehos/operator/`, `deploy/` and `test/cluster/`.

## Decision drivers

- A pull request that touches what Cluster installs or runs reaches `main` only after Cluster
  passed on its current head; a red, missing or superseded run does not count.
- A pull request outside those paths is not held for Cluster, which takes about 100 minutes
  (#501).
- A break that two pull requests make together is found on `main` soon after the merge, and
  someone is told.
- CI's minutes are paid; the Cluster job is most of them (D-74).
- The direct commits to `main` that change no code (`CONTRIBUTING.md`) stay possible.

## Considered options

1. A commit status `Cluster gate`, posted by CI on every run of a pull request into `main`, required on `main` by a
   branch ruleset; and a merge that touches the paths starts CI by hand on `main`.
2. Require the Cluster job itself as a status check.
3. Option 1 with "Require branches to be up to date before merging".
4. A merge queue (D-74's option 2).
5. Option 1 without the run on `main`, and a scheduled Cluster run on `main` once a day instead.
6. Only the words in `CONTRIBUTING.md`, as now.

## Decision outcome

Chosen option: **1**, because it closes both holes #1539 found with two small jobs and a workflow
of one step, holds only the pull requests the rule is about, and keeps merging as it is.

- The Changes job gets a filter `cluster`: `deploy/`, `tools/ehos_dev/`, `lib/ehos/operator/`,
  `priv/repo/migrations/`, `Dockerfile`, `test/cluster/`, the cluster tests' support under
  `test/support/`, the applications it deploys (`test/apps/`), the versions of its tools
  (`.tool-versions`, `docker-compose.yml`), and `.github/workflows/ci.yml`, which defines the job.
  The rest of the image (`lib/`, `config/`, `mix.lock`) is not on the list: a change there runs
  Cluster on its pull request, as D-74 says, but does not wait for it.
- Both jobs run only for a pull request into `main`: a status earned against another base would
  still stand after a retarget, which starts no run. A pull request retargeted to `main` has no
  gate until a push or a reopen starts a run: a rerun keeps the old base.
- A job `Cluster gate opens` needs Changes only and posts the commit status `Cluster gate` on the
  pull request's head: `success` when the pull request touches none of those paths, otherwise
  `pending`, and `pending` when Changes failed, since a filter that cannot answer skips nothing
  (D-74).
- A job `Cluster gate closes` needs Cluster and posts `success` when Cluster succeeded and
  `failure` when it did not. It runs only when the gate waits.
- A status, not a job, is the required check: GitHub counts a skipped required job as passed, and
  a job that needs Cluster would hold every pull request that changes code, since D-74 runs
  Cluster on all code. No job is named `Cluster gate`, which would satisfy the requirement.
- A push to a pull request starts a new run on the new head, whose gate starts again; a green run
  on an older head does not stand for it.
- A workflow `Cluster on main` runs on a push to `main` that touches the same paths and starts CI
  by hand on `main` (`workflow_dispatch`, which D-74 allows). That run's concurrency group never
  cancels a run that started: merges during a run leave one pending run, which tests the newest
  `main` when the running one ends.
- When Cluster fails in a run on `main` started by hand, a job opens an issue "Cluster fails on
  `main`", or comments on the open one: a run that `GITHUB_TOKEN` starts notifies no one.
- The user turns on a branch ruleset for `main`: "Require status checks to pass" with
  `Cluster gate` from the GitHub Actions app only, not up to date, with a bypass for the
  repository's admins, so the commits that change no code still go to `main` directly. Without
  the source, any account or app that can write a status could post the gate with `gh api`.

This changes two sentences of D-74: `main` now requires one status check, and a push to `main` now
starts Cluster, through a run started by hand, when it touches those paths.

### Consequences

- Good, because a pull request in the rule's scope cannot be merged by mistake with a red,
  missing or superseded Cluster, unless an admin bypasses the ruleset on purpose.
- Good, because a pull request outside the paths passes the gate in about a minute, whether Cluster
  runs for it or not.
- Good, because a merge in scope is cluster-tested on `main` within one or two Cluster runs, and a
  failure opens an issue.
- Bad, because each such merge costs a CI run on `main`: about 125 minutes, Cluster about 100 and
  Check, Conformance and Image about 25. Concurrency bounds it to one running and one waiting;
  on a day of many merges in scope, close to one run after another. Mitigated by the pending run
  standing for every merge that came before it. If that is still too much, option 5.
- Bad, because a pull request is still tested on its merge with the `main` of its run, not the one
  it merges into. The run on `main` finds a break after the merge, not before it.
- Bad, because the gate holds against a mistake, not against a person who can write to the
  repository: a pull request runs its own `ci.yml`, so it can change the jobs that post the gate.
  The change shows in its diff. `test/ci_test.exs` fails on the changes it names, such as a
  removed condition, not on every change.
- Bad, because a change of `ci.yml` alone, such as Renovate's weekly bump of an action's digest,
  also starts a run on `main`.
- Bad, because the ruleset's bypass that keeps direct commits possible also lets an admin merge
  past the gate (`gh pr merge --admin`). `CONTRIBUTING.md` says not to.
- Bad, because a run on `main` started by hand for a stage's evidence can be replaced while it
  waits by one that a merge starts. Both test the newest `main`, so the evidence cites the one that
  ran.
- Neutral: a draft that touches the paths shows `Cluster gate` pending, since Cluster skips a draft;
  marking it ready starts the run that settles it.

### Confirmation

- `test/ci_test.exs`: the `cluster` filter and the paths of `Cluster on main` are the same list,
  and `CONTRIBUTING.md` names each; the job that opens the gate needs Changes alone, and passes
  only when the filter answered that nothing on the list changed; the job that closes it needs
  Cluster and skips a skipped Cluster; both run for a pull request into `main` only, post the
  status `Cluster gate`, and no job of any workflow has that name.
- `actionlint` and `zizmor` in the Workflows job check the jobs' conditions and permissions.
- The pull request that introduces this record touches `.github/workflows/ci.yml`, so its own run
  shows `Cluster gate` pending until Cluster ends, then green; its merge starts `Cluster on main`.

## Pros and cons of the options

### A required commit status, and a run on `main` after a merge in scope

- Good, because it holds only what the rule is about.
- Good, because the jobs that post the status need only `statuses: write`, and none of them checks
  out code or runs anything of the pull request's.
- Bad, because the required check is a status that CI posts, not a job the reader sees fail in the
  run: its description says what it waits for.

### Require the Cluster job

- Good, because it needs no new job.
- Bad, because a skipped required job passes: a draft, a prose-only pull request and a filter that
  cannot answer would all pass, and so would a pull request in scope whose Cluster was skipped.
- Bad, because every pull request that changes code would wait for Cluster.

### Require branches to be up to date

- Good, because a pull request is tested on the merge `main` gets.
- Bad, because each merge to `main` sends every open pull request in scope back for another
  Cluster run of about 100 minutes, and several sessions merge a day.

### A merge queue

- Good, because Cluster runs once per merge, on the commit `main` becomes.
- Bad, because every merge waits in the queue, the workflow needs a `merge_group` trigger and a
  second path for the jobs D-74 skips, and a merge queue in a private repository needs a plan of
  GitHub's that EHOS may not have.

### A scheduled Cluster on `main`

- Good, because it is one run a day, whatever is merged.
- Bad, because a break is found up to a day late and is not tied to the merge that made it.

### Only the words

- Good, because nothing changes.
- Bad, because the words were there on 12 November and did not hold.

## More information

Decided under #1539. Revisit when the runs on `main` cost too much (then option 5), when two pull
requests in scope break `main` together often enough that finding it after the merge is too late
(then option 4), or when the Cluster job is fast enough (#501) that every pull request that changes
code can wait for it.
