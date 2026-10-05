---
status: proposed
date: 2026-10-05
decision-makers: [Emil]
consulted: []
---

# D-74 · CI runs the Cluster job once a pull request is ready and changes code, and the code jobs skip a change of prose alone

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

- A change that reaches `main` has passed every check that applies to it, the cluster tests
  included ([TESTING.md](../TESTING.md#where-it-runs)).
- A path nobody thought about is checked, not skipped: forgetting to list a directory costs
  minutes, never a missed failure.
- Nothing a developer runs changes: `mix check` and `mix test --only cluster` stay as they are.
- `main` requires no status checks, so a job that is skipped blocks nothing.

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
  `docs/`, Markdown at the root, under `.claude/`, or `.github`'s own files outside `workflows/`.
  `docs/ehos-yaml.md` and `docs/manifest.md` are code, because the test suite reads them.
- Check, Conformance and Image run on a pull request that changes code, and on every push to
  `main`, where Image publishes the image.
- Cluster runs on a pull request that changes code and is not a draft, on its merge with `main`.
  Marking a draft ready (`ready_for_review`) starts it. It does not run on a push to `main`.
- Docs and Workflows run on every event.

### Consequences

- Good, because Cluster no longer runs on the push that merges a pull request, about a third of
  CI's minutes.
- Good, because a pull request of prose alone runs Docs and Workflows, about two minutes, instead
  of about thirty-five.
- Good, because a pull request opened as a draft can be pushed to as often as needed without
  starting Cluster.
- Bad, because two pull requests that each pass Cluster can break it together, and nothing runs
  it on `main` to say so. The next pull request that changes code runs it on the merge with
  `main` and fails there. Mitigated by the low rate of parallel work today; option 2 removes it.
- Bad, because a file the test suite starts to read outside the code paths, a new page under
  `docs/` for instance, is skipped when changed alone until it is added to `read_by_tests`.
  Mitigated by the comment over the filter, and by `mix check` locally, which reads it.
- Bad, because marking a draft ready runs Check, Conformance and Image again on the same commit,
  about nine minutes, as GitHub starts the whole workflow for the event.
- Neutral: the filter applies to pull requests only. Every push to `main` still runs Check,
  Conformance and Image, and publishes the image, as before.

### Confirmation

- `actionlint` and `zizmor` in the Workflows job check the conditions and the action's pin.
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

Revisit when parallel pull requests are common enough that a broken `main` is likely (then option
2), or when the remaining minutes still cost too much (then option 3, which combines with this
one).
