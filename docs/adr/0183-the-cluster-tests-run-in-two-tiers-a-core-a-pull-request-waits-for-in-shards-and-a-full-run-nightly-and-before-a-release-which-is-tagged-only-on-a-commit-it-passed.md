---
status: accepted
date: 2026-11-17
decision-makers: [Emil]
consulted: []
---

# D-183 · The cluster tests run in two tiers: a core that a pull request waits for, in shards, and a full run nightly and before a release, which is tagged only on a commit that run passed

*Amends [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md),
[D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md),
the Confirmations of [D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)
and [D-177](0177-a-session-opened-alone-signs-in-within-2-seconds-and-50-opened-together-within-30-seconds-while-cloudnativepg-makes-their-roles.md),
and [releases.md](../releases.md) ([D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).*

*Amended by [D-200](0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md) (accepted, 25 November 2026):* the core runs in two shards, a run with `full` runs Cluster alone, and each shard restores the dependencies' build from a cache.

*Amended by [D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md) (accepted, 27 November 2026):* the release's version comes through a pull request, and the release workflow starts the full run on its merge commit.

## Context and problem statement

CI's Cluster job took 24 minutes a run when D-74 was written, 48 to 58 minutes on 15 October 2026
(#501), and 110 to 122 minutes in every run that passed between 12 and 16 November 2026. Runs that
failed did so after about 100 minutes. The other code jobs run beside it: Check takes 10 to 15
minutes, Conformance and Image less than 6.

One run on 16 November (CI run 43866365004) spent its time as follows:

| Part | Time |
| --- | --- |
| Setup: compile, fetch `ehosctl` and ehos-ledger, bring up the cluster | about 10 minutes |
| `mix test --only cluster`: 274 tests | 84 minutes, `284.4s async, 4747.4s sync` |
| `mix test --only public_certificates`: 29 tests, after the others | 21 minutes |

Since D-176, a pull request that touches what Cluster installs or runs cannot merge until this
job passes on its head. A step of a plan often goes through two or three heads, so it waits four
to six hours for Cluster, and a red run costs another two. Each test added makes it longer: the
whole suite runs on one runner, one module after another.

Not every module checks the same kind of thing. Some show that a part works: a deployment
rolls out, a role is bound, a request is refused. Others measure a budget under load (D-177's 50
sessions opened together), stop and restart parts of the platform (the keeper, a stopped
governance plane), or switch the installation's certificates to Pebble and back, which is why
the `public_certificates` step must run alone. The second kind changes when its own code changes,
not with most pull requests, and costs the most time.

## Decision drivers

- A pull request in D-176's scope still reaches `main` only after the cluster tests that show the
  platform works passed on its head.
- Every cluster test still runs on a commit before that commit is released. No test is deleted
  or moved out of CI.
- The wait for a pull request is about the time of the other code jobs, not hours.
- A break is found and tied to a change on the day it is merged, not at release time.
- CI's minutes are paid (D-74). More runners in parallel cost more minutes; that is accepted only
  where it shortens the wait that blocks work.
- Which tier a test is in is visible in the test itself and checked, not kept in a list in the
  workflow.

## Considered options

1. Two tiers. A core suite that a pull request waits for, split into shards that run at once; a
   full suite that adds the tagged load, failover and public-certificate modules, run on `main`
   every night and on a release's commit; a tag only on a commit whose full run passed.
2. Only shards: every pull request in scope waits for the whole suite, split over four to six
   runners.
3. A self-hosted runner on company hardware for the Cluster job, with the suite as it is.
4. A `develop` branch that pull requests merge into, and `main` for releases: the full suite runs
   only on the pull request from `develop` to `main`.
5. Test selection by changed paths: a pull request runs only the modules mapped to the files it
   changes.

## Decision outcome

Chosen option: **1**, because it cuts the wait that blocks a pull request to the core's time
without dropping any test before a release, and it combines with option 3 later.

- **Tags.** A cluster test module that measures a budget under load is tagged `:cluster_load`;
  one that stops, restarts or scales down a part of the platform, or waits out a stall, is tagged
  `:cluster_failover`; one that is only slow, and is no guard, `:cluster_full`;
  `:public_certificates` keeps its meaning. A module takes one of these tags only when its time
  in the full run's report is above 3 minutes. The rest stay `:cluster` and form the core. A test
  moves to another tier by moving into a module of its own, since a module carries one tag.
- **The first list.** It comes from an audit of the 58 modules that read their code, on 17
  November 2026, before a run had printed the report below: the measured run had no time per
  module. The audit gave each module what it proves, what it waits for, whether it repeats
  another, and whether it could run at once with others. The list is checked against the first
  full run's report, and a module that the report shows under 3 minutes moves back to the core.
  The audit also removed what other tests already prove, and made modules that share nothing
  `async: true`; both are recorded on the record's issue. The tests that left the core for the full
  run include those that the Confirmations of D-53 (a stalled rollout), D-60 (the governance
  database's replication), D-64 (a binding removed while a person is signed in, FM-20), D-67, D-99
  (OpenBao stopped), D-100 (an ephemeral environment's expiry) and D-148 name: each still runs
  before every release.
- **One tag per module.** `Ehos.ClusterCase` tags every module that uses it `:cluster`, and an
  `--only cluster` run includes a module with that tag whatever it excludes: ExUnit's include
  wins over its exclude. So a module of another tier does not carry `:cluster`.
  `Ehos.ClusterCase` takes the tier as an option (`use Ehos.ClusterCase, tier: :cluster_load`)
  and sets that tag in place of `:cluster`, as `public_certificates_test.exs` already avoids
  `:cluster` today.
- **What the threat model cites stays in the core.** A module that
  [the threat model](../architecture/cross-cutting/threat-model.md) cites as the proof of a guard,
  such as `keeper_test.exs` for the keeper's access to the data instances, stays `:cluster`
  whatever its time: a pull request that weakens that guard must fail before it merges. A module
  that a property of [TESTING.md](../TESTING.md) cites may move, and the property's row then says
  that the full run shows it.
- **The core on a pull request.** The Cluster job runs `mix test --only cluster` in a matrix of
  shards, with ExUnit's `--partitions N` and `MIX_TEST_PARTITION`. Each shard brings up its own
  cluster. N is chosen from the measured times so that each shard ends within about 20 minutes.
  D-176's gate waits for all shards. Its paths, its job names and its rule for drafts stay as
  they are.
- **The full run.** The Cluster job runs the core's shards and one shard for each of
  `:cluster_load`, `:cluster_failover`, `:cluster_full` and `:public_certificates`: the certificate
  modules still need a cluster of their own. It is one job with a matrix, named `Cluster (<shard>)`,
  which a job `Cluster plan` chooses for the run's event, so the full run and the core share one
  set of steps. It runs on `main` only: on a schedule each night, skipped when every
  shard of the last full run on `main`'s head passed, and when started by hand with the input
  `full`. A run by hand also takes the input `commit`: the job checks out that commit, checks
  that it is on `main`, and names it in the run's `run-name`, since `workflow_dispatch` takes a
  branch and `main` may move before the run starts. A `schedule` event is admitted on
  `refs/heads/main` only, as D-74 admits a run by hand. A full run has a concurrency group of
  its own, keyed by its commit, so the core runs that `Cluster on main` starts after a merge, and
  a release's version commit starts one since it changes `deploy/charts/ehos/Chart.yaml`, neither
  wait for it nor replace it. On `main` the full run replaces the run that D-176 starts after a
  merge for the tagged modules, and a merge in scope still starts the core there. A red shard of
  a full run on `main` opens or updates the issue "Cluster fails on `main`": the job that does it
  now changes its `if` to cover `schedule`, and alone holds
  `issues: write`.
- **On a pull request, by label.** A pull request that changes a tagged module, or what it
  tests, can run the full suite: while it has the label `cluster-full`, `Cluster plan` gives each
  of its runs every shard, and D-176's gate waits for all of them. The label starts no run of its
  own: a `labeled` run would make every job's check run again, skipped, and hide on the pull
  request's page a check that failed before. The author adds the label and pushes, or adds it
  before the push it is for. The run is the pull request's own, under `pull_request`, never
  `pull_request_target`, which would run its code with the base's secrets and a token that writes.
- **The release.** The release job refuses a tag whose commit has not passed a full run on
  `main`: in a run of `.github/workflows/ci.yml` on `refs/heads/main`, with the event `schedule`
  or `workflow_dispatch` and that commit as its head or its input `commit`, every shard job of
  the full run has the conclusion `success`, one for each tier among them; `skipped` does not count, and neither does the
  run's own conclusion. A `pull_request` run never counts: the pull request defines its
  `ci.yml`. The job that checks gets `actions: read` to list the runs and their jobs. This is one
  more check in [releases.md](../releases.md#making-a-release), "Making a release", step 4. In
  eh-os the release's version commit goes to `main` directly, and no nightly run has tested it,
  so step 2 starts the full run by hand with that commit as `commit`, beside the run by hand of
  the release job, and waits for it.
- **Every Cluster step reports its slowest modules.** The formatter `Ehos.ModuleTimes` prints,
  when the run ends, the 25 modules that took longest, `setup_all` included. ExUnit's own
  `--slowest-modules` is not used: it turns on `--trace`, which sets every test's timeout to
  `:infinity` and runs one module at a time. When a module grows past the bound, it is seen in the
  run that grew it.

### Consequences

- Good, because a pull request in scope waits for the core in shards, estimated at 20 to 30
  minutes with the first list. It waited about 120 minutes before. The estimate is checked
  against the first runs and recorded on the record's issue.
- Good, because every test still runs on every release's commit, and on `main` every night.
- Good, because a test's tier is written in the test, and the workflow names only tags.
- Bad, because a pull request that breaks a load budget, failover or the certificates is found
  on `main`, up to a day later, not before its merge. Mitigated by the nightly issue, by the label
  `cluster-full`, which the author adds when the change is in that area (`CONTRIBUTING.md` says
  so), and by keeping in the core every module the threat model cites as a guard's proof.
- Bad, because shards cost minutes: each shard repeats the setup, about 10 minutes. Four shards
  use about 30 minutes more than one run of the core. The nightly full run adds about two hours
  of runner time, plus the setup of each of its shards, on each night that `main` changed: less
  than D-176's run after each merge in scope on a day of several merges, more on a quiet one.
  Mitigated by caching the build and the images, and later by option 3.
- Bad, because a release waits for a full run on its version commit, which no nightly run has
  tested, about the time of the longest shard. The version commit changes only the version and
  the changelog, so a red run there points at `main` as it was, which the nightly run already
  reports.
- Bad, because ExUnit's partitions split by test file, not by time; here a file holds one module.
  One slow module can make one shard much longer than the others. Mitigated by the 3-minute bound for the core and by the
  report in each run.
- Neutral: D-177's confirmation, the 50 sessions opened together, runs in the full tier. It still
  runs before every release.

### Confirmation

- `test/ci_test.exs` fails when the full run does not run every tag, when it runs on any event
  but `schedule` and `workflow_dispatch` on `main` or a pull request's own run, when a label starts
  a run, when D-176's gate does not need every shard, and when a Cluster step lacks the formatter `Ehos.ModuleTimes` or uses
  `--slowest-modules` or `--trace`.
- `test/ehos/cluster_tiers_test.exs` fails when a module under `test/cluster/` has not exactly
  one of the tags `:cluster`, `:cluster_load`, `:cluster_failover`, `:cluster_full` and
  `:public_certificates`, and when a module that
  `threat-model.md` cites has a tier tag but `:cluster`.
- `release.yml` stops before it publishes when a shard of the full run on the tag's commit was
  skipped or failed, and when the only full run of that commit is a pull request's. The pull request
  that adds the check runs the release job by hand on a commit without such a run and shows that
  it stops.
- The first pull requests after the change show the core's time per shard in their runs. If a
  shard takes more than 30 minutes, the list of tags or N changes.

## Pros and cons of the options

### Two tiers

- Good, because the blocking wait depends on the core, which the 3-minute bound keeps small.
- Good, because nothing is removed from CI, and each test's tier is visible in the test.
- Bad, because the tests for load, failover and certificates no longer block a merge.

### Only shards

- Good, because every pull request in scope still runs every test.
- Bad, because the `public_certificates` modules need a cluster of their own, and the longest
  modules set the lower bound: the measured run suggests 35 to 45 minutes with five or six
  shards, at about six times the setup minutes.
- Bad, because the wait grows again with each slow test added.

### A self-hosted runner

- Good, because a company machine has more cores and memory than GitHub's runner for a private
  repository (2 vCPU), and its minutes are not billed.
- Bad, because most of the suite's time is waiting for rollouts, not CPU, so one faster runner
  alone shortens it by an unknown factor.
- Bad, because it adds a machine, a VM image and a runner to the supply chain (D-74's option 3).
  This needs a record of its own. It combines with option 1: the shards run on it.

### A `develop` branch

- Good, because `main` is then what was released, and the full suite runs once per release.
- Bad, because a break is found when a release's pull request is red, mixed with every change
  since the last release, which is what D-176 was written to prevent.
- Bad, because every rule, skill and workflow that names `main` changes: the default branch,
  D-176's ruleset, `release.yml`'s check that a commit is on `main`, and the direct commits that
  change no code.

### Test selection by changed paths

- Good, because a pull request runs only what it can break.
- Bad, because the platform's parts meet in most cluster tests. A map from files to modules is
  kept by hand, and a missing entry skips a test without anyone seeing it. One of D-74's drivers
  says: "forgetting to list a directory costs minutes, never a missed failure."

## More information

Decided under [#501](https://github.com/EmpoweredHouse/eh-os/issues/501), with the maintainer, on
16 and 17 November 2026. #501 asked to measure each module's time in CI and to run independent
modules at once. The pull request that adds this record adds the formatter `Ehos.ModuleTimes`,
the tiers, the shards, the audit's changes to the tests and the release's check.

A self-hosted runner for the shards is the next step, with a record of its own.

Revisit when the core takes more than 30 minutes per shard again, or when the nightly full run
finds a break that a pull request in scope made more than once a month. Then the tagged modules
should be shortened, or the label `cluster-full` should be required for their areas.
