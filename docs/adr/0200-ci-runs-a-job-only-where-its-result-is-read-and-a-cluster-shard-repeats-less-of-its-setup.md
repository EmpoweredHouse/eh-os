---
status: accepted
date: 2026-11-25
decision-makers: [Emil]
consulted: []
---

# D-200 · CI runs a job only where its result is read, and a Cluster shard repeats less of its setup

*Amends [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md),
[D-95](0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md),
[D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md)
and [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md).*

*Amended by [D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md) (accepted, 27 November 2026):* Cluster does not run on a pull request into an integration branch; it runs on the pull request that merges that branch into `main`.

## Context and problem statement

The repository is private, so every minute CI runs is paid (D-74). From 1 to 25 November 2026
eh-os used 83,600 Linux minutes and 4,200 ARM minutes, about $520, 35% more than in all of
October. The billing API and the timings of 14,210 jobs in 4,036 runs show where they went
(#1858):

| Job | Minutes | Share |
| --- | --- | --- |
| Cluster, every shard and tier | about 59,000 | 64% |
| Check | 14,400 | 16% |
| Conformance | 6,100 | 7% |
| Image, amd64 and arm64 | 7,600 | 8% |
| The rest | about 5,000 | 5% |

Much of it buys a result that no one reads, or the same work again:

- **Cluster on a pull request that its gate does not wait for.** D-74 runs Cluster on every ready
  pull request that changes code. D-176 made the gate wait only for a pull request that touches
  what Cluster installs or runs, and kept the run for the rest "on its pull request, as D-74
  says, but does not wait for it". Since 17 November about 30% of Cluster's minutes on pull
  requests went to such runs, about 600 minutes a day.
- **The code jobs on a push to `main` that changes only prose.** D-74 skips them for a pull request
  of prose alone, but runs them on every push to `main`, about 31 minutes each: Check, Conformance,
  both Image legs and both Publish legs. 399 of November's 505 commits on `main` changed only
  documentation (a plan's status, a record, the changelog). 342 of them changed `docs/`, which
  still runs Check (D-107), so the other jobs of those pushes cost about 8,000 minutes.
- **The other jobs again in a run started for Cluster.** `Cluster on main` (D-176) and the full run
  by hand (D-183) start the whole of `ci.yml`, so Check, Conformance and Image run again on a commit
  its push already checked, about 2,500 minutes. In a run by hand with `commit`, they check `main`'s
  head, not the commit tested.
- **Setup in every shard.** Each core shard frees the runner's disk, fetches and compiles the
  dependencies and brings up a cluster: about 13 minutes before its first test, in each of the
  three shards (D-183 estimated 10). Over the successful core shards of pull requests from 18
  November, the shards took 35, 24 and 35 minutes, of which 22, 12 and 23 were tests: 94 minutes
  a run for 57 minutes of tests. Before the split one Cluster run took 62 minutes.
- **Dependencies compiled from nothing.** No job caches `_build`, so Check, Conformance and each
  Cluster shard compile every dependency on every run: about three minutes in Check before
  `mix check` starts, and two more for the developer tools' own project inside it.

The failures cost as much again: 332 of about 1,290 Cluster jobs failed, 19,400 minutes, and
reruns took 6,400 more. Most of those since 17 November are one test, #1825, which this record does
not change.

## Decision drivers

- Every guarantee D-74, D-176 and D-183 give stays: a pull request in D-176's scope still waits for
  the core on its head; every test still runs on `main` each night and on a release's commit; a
  filter that cannot answer skips nothing.
- A minute is spent only on a result someone reads: a gate, a status on `main`, a release.
- A failure on `main` is still found the day it is merged.
- The wait for a pull request in scope grows by a few minutes at most.
- No warning that `mix check` shows today is hidden by a cache.

## Considered options

1. Five changes together: Cluster on a pull request only when its gate waits; the code jobs on a
   push to `main` only when the push changes code; a run for Cluster runs Cluster alone; the core
   in two shards; the dependencies' build cached.
2. Option 1 with the core kept in three shards.
3. Option 1 without the change to pull requests: Cluster on every pull request that changes code,
   as D-74 says.
4. A self-hosted runner for Cluster (D-183's option 3), with no other change.

## Decision outcome

Chosen option: **1**, because each change removes runs or work whose result no one read, the
guarantees of D-74, D-176 and D-183 stay, and together they cut, by the November figures, about
a third of eh-os's minutes.

- **Cluster on a pull request.** The Cluster job runs on a pull request on the same condition as
  D-176's gate waits: the filter `cluster` matched, or the pull request has the label
  `cluster-full` and changes code, or the filter could not answer. A pull request that changes
  `lib/`, `config/` or `mix.lock` but nothing on D-176's list gets no Cluster run. Its gate passes
  as before. A break it makes in the cluster tests is found on `main` by the nightly full run,
  which runs every tier on the commit `main` is on; the author who expects one adds the label
  `cluster-full`.
- **The code jobs on a push to `main`.** The Changes job runs on a push to `main` too. It compares
  the push's commit with the newest commit before it whose push run of CI on `main` succeeded, not
  with the commit before the push: GitHub keeps one pending run per concurrency group and replaces
  it, so a push whose run was replaced was never checked, and the next run must cover it. A later
  commit is never the base, so a rerun of an older run builds its own image again. It finds that
  commit through the API and reads the commits with `git`, in a checkout with full history, no file
  contents and no credentials. Check, Conformance and Image then run on a push as they do on a pull
  request: when the push changes code, and Check also when it changes `docs/`. When the filter
  cannot answer, or no earlier run succeeded, every job runs, as before. A push of prose alone
  publishes no image: `sha-<commit>` exists for each commit of `main` that changes code. A release's
  version commit changes `mix.exs` and the chart, so it always has one.
- **A run for Cluster.** `workflow_dispatch` takes an input `cluster_only`. When it is true, or
  `full` is true, only Cluster plan, Cluster and the job that reports Cluster on `main` run.
  `Cluster on main` starts CI with `cluster_only`. A run by hand without either input still runs
  every job.
- **The core in two shards.** `Cluster plan` gives the core two shards instead of three. By the
  measured times each runs about 29 minutes of tests after its setup, about 40 minutes in all, a
  few minutes more than the longest of the three shards today (35 minutes), for about 13 minutes of
  setup less in each run.
- **The dependencies' build cached.** Check, Conformance and each Cluster shard restore and save the
  build of the dependencies, `_build/<env>/lib` without EHOS's own applications (`ehos`,
  `ehos_dev`), for the root project and for `tools/ehos_dev`. Each directory under `lib/` is listed
  on its own, since actions/cache archives a directory it is given whole, whatever a `!` pattern
  removes below it. The key is the runner's system and architecture, the environment, the OTP and
  Elixir versions and the hash of `mix.lock` and `config/`. A key that misses restores nothing: a
  change of `mix.lock` fetches every dependency again, and Mix then compiles each anew. EHOS's own
  code is still compiled from nothing: Check runs `compile --force --warnings-as-errors` on it as
  before, so no warning of its own is hidden. A dependency's warnings are not shown when it comes
  from the cache, and `mix check` does not fail on them today.

### Consequences

- Good, because by the November figures the five changes save about 30,000 of about 88,000
  minutes a month: about 20,000 for Cluster on pull requests, 8,000 for pushes of prose, 2,500
  for runs for Cluster, and more for the shards and the cache.
- Bad, because a push that changes `docs/` alone still runs Check, the largest job after Cluster:
  the architecture's checks read every document there (D-107). Running only those checks on such a
  push needs a decision of its own.
- Good, because a run by hand with `full` and `commit` no longer runs Check on a commit other than
  the one it tests.
- Bad, because a pull request that changes `lib/` and breaks a cluster test merges, and the
  break is found on `main` by the nightly run, up to a day later, not on the pull request.
  D-176 already let such a pull request merge with Cluster red or still running, so the guarantee is
  the same; only the warning before the merge is gone. Mitigated by the nightly issue "Cluster
  fails on `main`", by the label `cluster-full`, and by D-176's list, which can grow to take a
  path that breaks Cluster often.
- Bad, because two shards make the wait for a pull request in scope a few minutes longer. ExUnit
  splits by file, not by time, so one shard can take longer than the estimate. Each run prints its
  slowest modules (D-183). If a shard grows past 45 minutes, the shard count goes back to three
  through a new record.
- Bad, because a push of prose alone to `main` publishes no image, so `main`'s image tag points at
  the last commit that changed code. Nothing EHOS ships reads that tag: a release reads
  `sha-<commit>` of its version commit.
- Bad, because the Changes job on a push now reads the run history, and it fails when the API
  cannot answer. Then every job runs, as before this record.
- Neutral: a cached dependency's build can be stale only if a dependency's compile-time settings
  change outside `mix.lock` and `config/`. A change of OTP or Elixir changes the key.

### Confirmation

- `test/ci_test.exs` fails when Cluster on a pull request does not wait on the same condition as
  the gate; when Changes does not run on a push to `main`, or Check, Conformance or Image skip a
  push without its answer; when `Cluster on main` starts CI without `cluster_only`, or a run with
  `cluster_only` or `full` runs a job but Cluster plan, Cluster and the report of Cluster on `main`;
  when the core has a shard count other than two; and when a cache of `_build` holds `ehos` or
  `ehos_dev`.
- `actionlint` and `zizmor` in the Workflows job check the jobs' conditions and permissions.
- A week of the billing API after the merge shows the saving, and the core's shards show their
  times. Both are recorded on #1858.

## Pros and cons of the options

### Five changes together

- Good, because the largest share, Cluster on pull requests no gate waits for, goes, and the other
  four remove work that is repeated.
- Bad, because a pull request outside D-176's list no longer shows a cluster failure before it
  merges.

### Three shards kept

- Good, because the wait for a pull request in scope stays at about 35 minutes.
- Bad, because each run of the core keeps about 13 minutes of setup in a third shard, about 15% of
  the core's minutes.

### Cluster on every pull request that changes code

- Good, because a pull request outside D-176's list still shows a cluster failure before its
  merge.
- Bad, because no one has to read that result: the gate does not wait for it. It is the largest
  share of what this record removes.

### A self-hosted runner

- Good, because its minutes are not billed, and it can have more cores.
- Bad, because it adds a machine, a VM image and a runner to the supply chain, which needs a
  record of its own (D-183).
- Bad, because it does not remove the runs no one reads. It combines with option 1 later.

## More information

Decided under #1858. Revisit when a break of the cluster tests from outside D-176's list reaches
`main` often enough that finding it at night is too late (then grow D-176's list, or option 3);
when a core shard takes more than 45 minutes (then three shards again); and when the repository
becomes public, which makes GitHub's runners free.
