---
status: accepted
date: 2026-11-24
decision-makers: [Emil]
consulted: []
---

# D-197 · CI gets its read tokens from one workflow on `main`, whose environment alone holds the CI GitHub App's key

*Amended on 9 December 2026 ([#1876](https://github.com/EmpoweredHouse/eh-os/issues/1876),
[#2285](https://github.com/EmpoweredHouse/eh-os/issues/2285)):* ehos-tools and ehos_contract are
public, so CI reads ehos-ledger alone with a token. `ci-token.yml` names ehos-ledger itself, and a
request carries only its name and its public key. The tests that confirm it are in
`test/ci_test.exs`: "the CI token workflow mints only on a dispatch from main, in ci-app, and checks
nothing out", "the CI token workflow takes a request's name and key, and no repository" and "the CI
token workflow checks a request's name and key before the key is used".

*Amended on 11 December 2026 ([#1879](https://github.com/EmpoweredHouse/eh-os/issues/1879)):* one
job of the Cluster workflow, `ehos-ledger`, asks for the token, holds `actions: write` alone and
checks ehos-ledger out; it hands the checkout to the full shard as an artifact for a day, which the
shard downloads by its id. The Cluster job holds `contents: read` and `packages: read`, so its job
token, the cluster's pull credential, carries no `actions: write`. The test is "only the ehos-ledger
job of the cluster tests holds actions: write, and it runs no mix".

*Amended on 28 December 2026 ([#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622)):* CI checks
out no private repository, so `ci-token.yml`, its action and the Cluster workflow's job `ehos-ledger` are
gone, with the one test that read ehos-ledger's checkout. When eh-os is public, whoever reads its runs
could read that checkout. The Cluster job and the server check still pull ehos-ledger's image, which is private,
with their job token. The key stays in the environment `ci-app`, which admits `main`, until an
administrator deletes it. The rule holds until then, and for any later token: no other workflow names
the key. The tests are "no workflow or action mints an App token or checks out another repository"
and "no job of the cluster tests, nor a job that calls them, holds actions: write".

## Context and problem statement

eh-os's CI reads three private repositories: ehos-tools and eh-os-contract for the console's
dependencies (D-72, D-123) and for the ehosctl release the Cluster job runs, and ehos-ledger for
Stage 7's closing test. Each job that reads them mints a token with the `ehos-tools-ci` GitHub App,
from the repository secrets `EHOS_CI_APP_ID` and `EHOS_CI_APP_PRIVATE_KEY`. Nine steps in five jobs
of `ci.yml`, the release's `prepare` job and three steps of the server check name the key.

A pull request from a branch of this repository runs that branch's own workflow files, with the
repository's secrets. A branch that changes a workflow can print the key, encoded past the log's
masking, or send it out
([#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394)). The tokens CI mints read one or two
repositories for an hour, and `ci.yml` accepts that the pull request's code reads them. The key is
more: it mints tokens with all of the App's permissions, on every repository the App is installed
on, until someone rotates it. Seven accounts have write access. The threat model
([where EHOS is built and installed](../architecture/cross-cutting/threat-model.md#where-ehos-is-built-and-installed))
lists this boundary as open.

Step 4 of [the bug plan](../plans/bugs-before-features.md) asks that a pull request's run has no
access to the key, and keeps CI working on pull requests.

## Decision drivers

- No job that a branch's workflow file defines can read the key, or mint a token from it.
- A pull request's jobs keep reading what they read today: the dependencies, the ehosctl release,
  ehos-ledger.
- What a token may read, and for how long, is set by code on `main`, not by the branch.
- No new service, credential or App to run; GitHub's own mechanisms where they hold.
- One place names the key, so a test can hold it there.

## Considered options

1. One workflow on `main`, started by a dispatch, in an environment only `main` may use, which
   mints a read-only token and sends it back encrypted to a key pair the requesting job made
2. Narrow the App to `contents: read` and `packages: read` and leave the key where it is
3. A second, read-only App whose key pull requests hold; the first App's key in the environment
4. A `pull_request_target` workflow that fetches the private dependencies into a cache, so a pull
   request's jobs hold no token at all
5. An exchange of the job's OIDC token for a GitHub token (octo-sts or a broker of our own)

## Decision outcome

Chosen option: **"One workflow on `main`, started by a dispatch"**, because it is the only option
where no branch reaches the key and every job keeps what it reads, with nothing to run outside
GitHub.

- `.github/workflows/ci-token.yml` runs on `workflow_dispatch` alone, in the environment `ci-app`.
  The environment's secrets are the App's id and key, and its deployment branch policy admits
  `main` alone. A dispatch runs the copy of the workflow on the ref it names, so a branch that
  changes the workflow and starts it there is refused the environment.
- It checks its inputs (a request name, repositories among the three CI reads, an RSA public key
  of 3072 bits or more), mints a token that may read those repositories, encrypts it to the public
  key, and uploads it as an artifact that lasts a day at most. It checks nothing out and runs no
  code but its own steps.
- `.github/actions/ci-token` is what a job calls: it makes a key pair, starts the workflow on
  `main`, waits for a successful run of that workflow under the request's name whose commit is on
  `main`, takes the
  artifact from that run alone, decrypts the token, masks it and deletes the artifact. Any workflow
  may upload an artifact of that name, and anyone may start a run under it, so a run that failed or
  a token that does not decrypt is passed over.
- Every job that read a private repository uses that action, on a pull request and on `main`
  alike, and the release and the server check too. A job asks once for the repositories all its
  steps read, which widens a token in the Check and Cluster jobs from one repository to the two or
  three the job reads. No other workflow or action names the key or the environment.
- The App's permissions narrow to `contents: read` and `packages: read` on the repositories CI
  reads (option 2), as a second wall: the key, if it leaks, reaches no more than the tokens do.

### Consequences

- Good, because a branch reaches only what a token reads, for an hour: the exposure `ci.yml`
  already accepted.
- Good, because the repositories and the permission a token gets are fixed on `main`; a branch
  that asks for another repository is refused before the key is used.
- Bad, because anyone who may start a workflow here may ask for a token, also without a pull
  request. That is the access they had already: whoever may push a branch could mint one.
- Bad, because a direct push to `main` changes `ci-token.yml` and reaches the key. `main` takes
  such pushes until [#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393) is decided, and
  the environment lets an administrator bypass its rule. The environment holds against a branch,
  not against a push to `main`.
- Bad, because each token costs a run of the workflow: about half a minute to a minute in a job's
  time, a run in the Actions list for each, and some fifteen calls against the repository's hourly
  limit for `GITHUB_TOKEN`, which every job here shares. A job asks once for what it reads.
- Bad, because the environment's rule admits any workflow on `main`, not this one alone: a later
  workflow on `pull_request_target` or `workflow_run` that named `ci-app` would hold the key while
  it handles a branch's data. A test holds that no other workflow names it.
- Bad, because anyone who may start a workflow can delay a job's token, by starting a run under the
  same request, until the job's five minutes end. The job takes a token only from a run of this
  workflow whose commit is on `main`, so from a copy the environment's rule admits, and only an
  installation token that decrypts with its own key. A tag named `main` reports the branch `main`,
  which is why the commit is checked; a tag ruleset that refuses such a tag is a step for an
  administrator.
- Bad, because a job that asks for a token needs `actions: write`, to start the workflow and delete
  the artifact. A branch could give its jobs that permission anyway, since it writes their
  `permissions:`.
- Bad, because the job's own token, with `actions: write`, goes further than the branch. The
  Cluster job writes it into the cluster as the pull credential for `ghcr.io`, which the operator
  copies into every environment, and the server check puts it on the server it makes. Whatever
  reads that credential until the job ends can ask this workflow for a read token, and start,
  cancel or delete runs, caches and artifacts. Before, that credential could only read packages
  and contents. A job that only fetches a token, in front of the one that runs the code, would
  keep the permission out of it, at the cost of a second way to pass the token on.
- Bad, because a job that checks out another commit than the run's own, a full Cluster run of a
  given commit or a release, reads the action from the run's own commit in a second, sparse
  checkout.
- Bad, because a pull request that changes `ci-token.yml` or the action is tested against `main`'s
  copy of the workflow; its own copy runs only once merged. The first pull request that added the
  workflow could not use it.
- Neutral: the change holds only once an administrator of the organization has put the key in the
  environment, deleted the repository secrets and rotated the key. Until then the repository
  secret still answers in every job.

### Confirmation

- `test/ci_test.exs`: "the CI token workflow mints only on a dispatch from main, in ci-app, and
  checks nothing out", "no workflow or action but the CI token workflow names the ci-app
  environment", and "the CI token workflow mints for ehos-tools, eh-os-contract and ehos-ledger
  alone", which runs the workflow's own check. The pull request that moves the jobs adds a test
  that no other workflow or action names the key or mints an App token.
- A dispatch of `ci-token.yml` on a branch whose copy drops the job's `if:` fails, refused the
  `ci-app` environment; #1394 links the run. A dispatch of the unchanged copy on a branch shows
  nothing about the environment, since its `if:` skips the job first.
- `gh api repos/EmpoweredHouse/eh-os/actions/secrets` lists neither `EHOS_CI_APP_ID` nor
  `EHOS_CI_APP_PRIVATE_KEY`, and `gh api repos/EmpoweredHouse/eh-os/environments/ci-app/secrets`
  lists both.

## Pros and cons of the options

### One workflow on `main`, started by a dispatch

- Good, because a branch's workflow never holds the key, and the environment refuses a branch's
  copy of the one that does.
- Good, because the jobs keep their shape: only where the token comes from changes.
- Bad, because of the time per token, the extra runs and `actions: write`, above.

### Narrow the App and leave the key where it is

- Good, because nothing in CI changes.
- Bad, because the key still reaches every branch, and lasts: whoever takes it reads ehos-tools,
  eh-os-contract and ehos-ledger, and pulls their packages, until someone rotates it, also after
  leaving the organization. It is kept as a second wall, not as the fix.

### A second, read-only App for pull requests

- Good, because CI changes little.
- Bad, because the read-only key is as reachable and as lasting as in option 2, and a second App
  is one more key to rotate.

### A `pull_request_target` workflow that fills a cache

- Good, because a pull request's jobs would hold no token at all.
- Bad, because it must fetch what `mix deps.get` fetches without running a branch's code: the
  sparse checkouts at the revisions of the branch's `mix.lock`, laid out as Mix expects. The image
  build reads the dependencies inside the Dockerfile and would change too, and the ehosctl release
  and ehos-ledger at their pins would each need a path. The jobs would wait on the cache with no
  event to wait for.
- Bad, because a workflow that runs on `pull_request_target` with secrets and reads a branch's
  files is the shape most of GitHub's advice warns against.

### An exchange of the job's OIDC token

- Good, because the policy of which workflow gets what lives in the repository read, and no key
  is in GitHub's secrets at all.
- Bad, because octo-sts' public instance is a third party's App installed on the organization,
  and our own broker is a service with a key to run and secure, outside GitHub.
- Bad, because the claims a pull request's run presents are the branch's to shape: a policy that
  admits pull requests admits any branch's job, which is what option 1 gives without a service.

## More information

Decided under [#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394), step 4 of
[the bug plan](../plans/bugs-before-features.md).

What a job gives up, and the steps an administrator takes, are on the issue. Revisit when `main`
requires a pull request ([#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393)), which
closes the direct push above, or when GitHub lets a pull request's jobs read another private
repository of the organization with their own token.
