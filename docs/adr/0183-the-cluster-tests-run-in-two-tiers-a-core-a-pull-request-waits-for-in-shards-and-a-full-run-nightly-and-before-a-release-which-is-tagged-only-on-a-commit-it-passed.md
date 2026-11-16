---
status: proposed
date: 2026-11-16
decision-makers: []
consulted: []
---

# D-183 · The cluster tests run in two tiers: a core that a pull request waits for, in shards, and a full run nightly and before a release, which is tagged only on a commit that run passed

*Would amend [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md)
and [D-176](0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md),
and [releases.md](../releases.md) ([D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).*

## Context and problem statement

CI's Cluster job took 24 minutes a run when D-74 was written, 48 to 58 minutes on 15 October 2026
(#501), and 110 to 122 minutes in every run that passed between 12 and 16 November 2026. Runs that
failed did so after about 100 minutes. The other code jobs, Check, Conformance and Image, take
10 to 15 minutes and run beside it.

One run on 16 November (CI run 43866365004) spent its time as follows:

| Part | Time |
| --- | --- |
| Setup: compile, fetch `ehosctl` and ehos-ledger, bring up the cluster | about 10 minutes |
| `mix test --only cluster`: 274 tests in 58 modules | 84 minutes, `284.4s async, 4747.4s sync` |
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
  one that stops, restarts or scales down a part of the platform is tagged `:cluster_failover`;
  `:public_certificates` keeps its meaning. A module takes one of these tags only when its time
  in the full run's report is above 3 minutes. The rest stay `:cluster` alone and form the core.
  The first list is chosen from the `--slowest-modules` report that CI prints from this record's
  pull request onward. It is not chosen by guess.
- **The core on a pull request.** The Cluster job runs
  `mix test --only cluster --exclude cluster_load --exclude cluster_failover` in a matrix of
  shards, with ExUnit's `--partitions N` and `MIX_TEST_PARTITION`. Each shard brings up its own
  cluster. N is chosen from the measured times so that each shard ends within about 20 minutes.
  D-176's gate waits for all shards. Its paths, its job names and its rule for drafts stay as
  they are.
- **The full run.** A job `Cluster full` runs the core, `:cluster_load`, `:cluster_failover` and
  `:public_certificates`, each tag group in its own shard: the certificate modules still need a
  cluster of their own. It runs on `main` on a schedule each night, when started by hand, and on
  the commit of a release's pull request. On `main` it replaces the run that D-176 starts after a
  merge. A merge in scope still starts the core on `main`. A red full run on `main` opens or
  updates the issue "Cluster fails on `main`", as D-176's job does now.
- **The release.** The release job refuses a tag whose commit has no successful `Cluster full`
  run. This is one more check in [releases.md](../releases.md#making-a-release), "Making a
  release", step 4. Step 2 waits for that run on the release's commit, beside Publish index.
- **Every run prints `--slowest-modules`.** When a module grows past the bound, it is seen in
  the run that grew it.

### Consequences

- Good, because a pull request in scope waits for the core in shards, estimated at 20 to 30
  minutes with the first list. It waited about 120 minutes before. The estimate is checked
  against the first runs and recorded on the record's issue.
- Good, because every test still runs on every release's commit, and on `main` every night.
- Good, because a test's tier is written in the test, and the workflow names only tags.
- Bad, because a pull request that breaks a load budget, failover or the certificates is found
  on `main`, up to a day later, not before its merge. Mitigated by the nightly issue. Also, a pull
  request that changes one of those modules or what it tests can be given the label
  `cluster-full`, which runs the full job on it, and the author adds the label when the change
  is in that area. `CONTRIBUTING.md` says so.
- Bad, because shards cost minutes: each shard repeats the setup, about 10 minutes. Four shards
  use about 30 minutes more than one run of the core. Mitigated by caching the build and the
  images, and later by option 3.
- Bad, because a release can wait for a full run of about two hours on its commit when the
  nightly run did not test that commit. Mitigated by tagging a commit that a nightly run already
  passed, which the release's pull request can wait for.
- Bad, because ExUnit's partitions split by module, not by time. One slow module can make one
  shard much longer than the others. Mitigated by the 3-minute bound for the core and by the
  report in each run.
- Neutral: D-177's confirmation, the 50 sessions opened together, runs in the full tier. It still
  runs before every release.

### Confirmation

- `test/ci_test.exs` fails when the Cluster job on a pull request does not exclude
  `cluster_load` and `cluster_failover`, when `Cluster full` does not run every tag, when D-176's
  gate does not need every shard, and when a Cluster step lacks `--slowest-modules`.
- A test in `test/ci_test.exs` fails when a module under `test/cluster/` has none of the tags
  `:cluster`, `:cluster_load`, `:cluster_failover` or `:public_certificates`.
- `release.yml` stops before it publishes when the tag's commit has no successful
  `Cluster full` run. The pull request that adds the check runs the release job by hand on a
  commit without such a run and shows that it stops.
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
  kept by hand, and a missing entry skips a test without anyone seeing it. D-74 rejects that:
  "forgetting to list a directory costs minutes, never a missed failure."

## More information

No issue yet. The discussion took place in a session with the user on 16 November 2026. It
continues #501, which asked to measure each module's time in CI and to run independent modules at
once. The pull request that adds this record also adds `--slowest-modules` to both Cluster steps,
so the first list of tags comes from a measured run.

`async: true` for cluster modules that share nothing, and a self-hosted runner for the shards,
are the next steps after this one. Each needs its own change and, for the runner, its own record.

Revisit when the core takes more than 30 minutes per shard again, or when the nightly full run
finds a break that a pull request in scope made more than once a month. Then the tagged modules
should be shortened, or the label `cluster-full` should be required for their areas.
