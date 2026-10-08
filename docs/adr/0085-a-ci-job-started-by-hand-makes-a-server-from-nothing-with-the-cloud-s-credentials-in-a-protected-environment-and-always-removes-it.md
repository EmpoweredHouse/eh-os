---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-85 · A CI job started by hand makes a server from nothing, with the cloud's credentials in a protected environment, and always removes it

## Context and problem statement

Stage 10's checks on a real server ran once, by hand, from a workstation
([evidence](../evidence/stage-10.md), "The checks are by hand"): a server made from nothing,
EHOS installed, an application deployed, a restart, the governance plane down, and G-23 measured.
A change that breaks a server made from nothing shows only the next time a person runs `up`, as
issue #237 did. Issue #259 asks for a CI job that does all of it and removes everything after.

Such a job is the first time EHOS's CI holds credentials that make billable resources in a cloud
account, and the first that leaves something running outside GitHub when it fails. Who may start
it, where its credentials live, which code sees them, and what guarantees the server is removed
are security and cost decisions a reasonable engineer could make differently, and costly to undo
once a cloud account trusts this repository.

## Decision drivers

1. **No pull request reaches the cloud's credentials**, from a fork or from this repository.
2. **No long-lived cloud key where the cloud offers federation**; where it does not (Oracle), the
   key is scoped to what the job needs and held where its use can be gated.
3. **A server made is a server removed**, whatever failed, and a run's cost is bounded.
4. **The job runs what an operator runs** (`mix ehos.server`, `mix ehos.install`, the console's
   functions), so a green run says something about the documented path, and the YAML stays thin
   ([D-27](0027-local-toolchain-and-cluster.md): Mix is the only entry point).

## Considered options

1. A `workflow_dispatch` workflow whose job takes its secrets from a GitHub environment, runs one
   Mix task, and removes the server in a step that runs always.
2. The same job on a schedule, or required before a release.
3. A step of the existing CI workflow, run on `main` after a merge.
4. A self-hosted runner in the cloud account, with an instance role instead of keys.

## Decision outcome

Chosen option: **"1"**, because it is the only one where every run is a person's decision and the
credentials are behind a gate GitHub enforces; a schedule or release gate can be added to it later,
once runs are known to pass and what they cost, which the user decides (#259).

- **Trigger:** `workflow_dispatch` alone, which needs write access to the repository. No
  `pull_request` or `pull_request_target` trigger, so no pull request, a fork's included, starts
  it or reads its secrets.
- **Secrets:** in the GitHub environment `server-check`, not the repository's: its protection rules
  (required reviewers, the branches allowed to deploy to it) gate them, and only this job names it.
  They reach the two steps that need them, not the job: the state passphrase and Oracle's API key.
  EHOS's and ehos-ledger's images are pulled with the job's own token (`packages: read`), which
  ends with the job, so no registry token is stored. Mix loads the locked dependencies in those
  steps, so whoever publishes one could read the secrets, as the Cluster job already accepts for
  its tokens.
- **Oracle:** an API key of a user in a group whose policy allows what `deploy/tofu/oci` makes in
  the tenancy, and nothing else, written to `~/.oci/config` on the runner by the task from the
  secrets and never printed. Oracle offers no OIDC federation for GitHub's tokens that the
  OpenTofu provider takes today, so this is the one long-lived key.
- **AWS and GCP**, when wired: OIDC federation, a role (AWS) or a service account through Workload
  Identity Federation (GCP) whose trust names this repository and the `server-check` environment,
  so no key is stored. Not wired yet: `Ehos.Dev.Server.Provider` takes AWS's credentials from a
  profile and strips exported ones (D-83), so AWS needs a profile that reads a web identity token,
  refreshed for each OpenTofu command. The workflow offers Oracle alone until then.
- **Teardown:** `mix ehos.server.check down` runs with `if: always()`, so also after a failure,
  a cancellation or the check's own bound, and succeeds when nothing was made. If it fails, the
  encrypted state is kept as an artifact for a week, so a person can run `down` with the
  passphrase; it opens only with that.
- **Cost ceiling:** one run at a time (a concurrency group that never cancels the run in progress),
  no step started after 35 minutes and every wait bounded so the run ends with its summary, a
  60-minute bound on the check and 120 on the job, so the
  job's bound never cuts `down` off, an installation of its own name (`check`) so a person's
  `trial` is never touched, and on Oracle the Always Free shape the module makes.

### Consequences

- Good, because a server made from nothing is checked by a command anyone can run, and each run's
  time is recorded beside Stage 10's 23.4 minutes in the job's summary.
- Good, because the job holds no registry token and, on AWS and GCP, will hold no cloud key.
- Bad, because Oracle's API key is long-lived. Mitigation: a user and policy for this alone, the
  environment's reviewers, and rotation by hand in Oracle's console.
- Bad, because Oracle's Always Free tier covers one such server per tenancy: a run while a person's
  own `trial` server is up fails on capacity, or, on a Pay As You Go tenancy, is billed. Mitigation:
  run it with no other A1 server up, or give it a tenancy of its own.
- Bad, because a runner that dies without running its last step (a GitHub outage) leaves the
  server and loses its state. Mitigation: every resource is tagged `ehos-installation: check`, and
  INSTALLING.md says how to find and remove them in the console.
- Neutral: the check is not a gate. It runs when a person starts it; whether a release waits for
  it is decided later.

### Confirmation

- `test/ehos/dev/server_check_test.exs` runs every step against fakes of the server, kubectl and
  the addresses, and shows a failed step stopping the run, the governance plane put back after a
  failure, and a console script's credentials kept out of what a failure prints;
  `Ehos.Dev.ServerCheck.oci_credentials/1` is shown never to overwrite a person's configuration.
- CI's Workflows job runs `actionlint` and `zizmor` over the workflow.
- #259's acceptance: one green run on Oracle, whose summary gives the time from nothing, and no
  resource tagged `ehos-installation: check` left in the tenancy after it.

## Pros and cons of the options

### 1 · Started by hand, environment secrets, a task, `down` always

- Good, because no event a person did not choose makes a server, and the environment gates the
  credentials.
- Bad, because nothing runs it on its own, so a breaking change is found only when someone does.

### 2 · On a schedule or before a release

- Good, because a break is found without anyone remembering.
- Bad, because it spends money and the free tier unattended, and a release gate on a check that
  has never passed would block every release. Kept for later, as the user asked.

### 3 · A step of CI on `main`

- Good, because every merge would be checked.
- Bad, because CI's workflow runs pull requests' code with the same configuration; putting cloud
  credentials in it widens who can reach them, and twenty-plus minutes of a server per merge is a
  cost no stage needs yet.

### 4 · A self-hosted runner with an instance role

- Good, because no key is stored at all.
- Bad, because a runner that is always up is a second server to keep, patch and pay for, and a
  self-hosted runner reachable by this repository's workflows is a larger risk than a scoped key.

## More information

Decided under #259, and accepted by Emil on 8 October 2026. Extends [D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)
and [D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md),
whose `mix ehos.server` the job runs, and [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md),
whose Cluster job's closing test deploys the same application the same way.

Revisit when AWS or GCP is wired, when Oracle offers federation the provider takes, or when the
user decides on a schedule or a release gate.
