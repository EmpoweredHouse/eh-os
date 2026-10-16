---
status: superseded by D-105
date: 2026-09-29
decision-makers: [Emil]
consulted: []
---

# D-53 · Until Stage 8, a deployment goes straight to production by digest, without the trial in an ephemeral environment that D-16 requires

Superseded by [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md): production is reached only by promoting a candidate.

A deliberate, temporary deviation from [D-16](../ADR.md#d-16) and from the rule "Nothing is
verified in production" ([ARCHITECTURE.md, Rules](../architecture/ARCHITECTURE-legacy.md#rules-and-where-each-is-enforced)).

## Context and problem statement

D-16 says a candidate is verified in a throwaway environment and reaches production only by
promotion. ARCHITECTURE's deployment lifecycle
(`pending → verifying → verified → trialled → approved → activating → active`) is built on that.
Stage 5 of the [roadmap](../ROADMAP.md#stage-5--the-first-deployment) is "production only".
Ephemeral environments, secrets and promotion come in Stage 8, and Stage 5's "done when" deploys
the application to production by digest.

So Stage 5 cannot satisfy D-16 as written. It either brings Stage 8 forward, or it deploys to
production without the trial and says so. This record chooses, and states what holds in the
meantime.

## Decision drivers

1. Stage 5 proves the path from an image to a running workload, and P-7, on the smallest setup that
   is real.
2. No rule of the architecture is broken silently. A deviation says what it gives up and when it
   ends.
3. What production does hold stays enforced by mechanism: the digest, the recorded activation of
   authority, readiness before traffic.

## Considered options

1. **Bring ephemeral environments forward into Stage 5**, and deploy to production only by
   promotion.
2. **Deploy straight to production until Stage 8**, as a recorded deviation, with a subset of the
   lifecycle.
3. **Trial the candidate inside the production namespace before activating it**: run its
   migrations and readiness there, then switch traffic.

## Decision outcome

Chosen option: **"Deploy straight to production until Stage 8"**, because the roadmap puts
environments and promotion in their own stage for good reason, and a trial in production is the one
thing D-16 was written to forbid.

- **The lifecycle in Stage 5** is `pending → activating → active`, with `failed` reachable from
  `pending` and `activating`, and `superseded` when a later deployment of the same application ×
  environment becomes `active`. A deployment is `pending` from the moment it is decided until the
  governance plane has written its `EhosDeployment`, and `activating` from then until the
  operator's status confirms it or reports it stalled. `verifying`, `verified`, `trialled` and `approved` arrive in
  Stage 8 without renaming these states.
- **What holds instead:**
  - the image is pinned by digest. The `EhosDeployment` schema requires it, and the digest is
    recorded on the deployment ([D-28](0028-cluster-api.md), [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md));
  - the authority the manifest carries is activated in the same decision, with the difference from
    the version in force shown first and recorded, and only when the deployer also holds
    `ehos.application.register` there ([D-32](0032-application-manifest.md), D-52);
  - only a principal holding `ehos.application.deploy` in production can deploy there, and every
    deployment and refusal is in the audit record ([D-39](0039-audit-record-of-platform-decisions.md));
  - `active` is confirmed by the operator's status, not assumed. The new workload's readiness
    passes and its pod runs the recorded digest. A rollout that never becomes ready is `failed`,
    and the previous copy keeps serving, because the rollout never takes it down first
    ([D-55](0055-operator-realises-environments-and-deployments.md));
  - migrations are expand-only by convention ([G-5](../ADR.md#g-5)), as they would be after a trial.
- **ARCHITECTURE's rule stays in the table** with this record as its present exception. Stage 8
  supersedes this record.

### Consequences

- Good, because Stage 5 stays the size the roadmap gives it.
- Good, because the lifecycle states Stage 5 builds all appear, in the same order, in the full
  lifecycle. Nothing is renamed when Stage 8 adds the states between them.
- Bad, because a migration that fails in production leaves the database migrated while the old code
  runs, which is exactly D-16's reason. Mitigated only by expand-only migrations and by Stage 5's
  one application having no production data worth losing. It must not be used for a client's
  production before Stage 8.
- Bad, because nobody watches a candidate run before it serves. A person who can deploy can put any
  image of the registries the installation allows into production, which an admission policy
  enforces ([D-55](0055-operator-realises-environments-and-deployments.md)).
- Bad, because a migrate init container that fails is restarted by the kubelet, with back-off, and
  runs its migrations against production again each time until the rollout is reported stalled,
  when the operator puts back the previous spec ([D-55](0055-operator-realises-environments-and-deployments.md)).
  Migrations that are safe to re-run are the application's convention, as they would be anywhere.
- Bad, because with one replica, a killed pod leaves the application without a ready copy until
  its replacement passes readiness. The closing test allows for that window and measures it.
- Neutral: the running instance's specification digests are not compared with the build's until
  verification exists ([D-16](../ADR.md#d-16)).

### Confirmation

- The Stage 5 closing test deploys to production by digest and finds the pod running that digest,
  and a deployment whose readiness never passes ends `failed` with the previous one still serving.
- This record's status changes to `superseded` in the pull request that makes production reachable
  only by promotion (Stage 8, [FM-26](../TESTING.md#environments-and-promotion)).

## Pros and cons of the options

### Bring ephemeral environments forward

- Good, because D-16 holds from the first deployment.
- Bad, because it pulls Stage 8's environments, their expiry, and their separate data and secrets
  into Stage 5, doubling it before one workload has run.

### Deploy straight to production until Stage 8

- Good, because it is honest about what is missing and small.
- Bad, because production is where a bad candidate is found out.

### Trial inside the production namespace

- Good, because it looks like verification.
- Bad, because it runs migrations against production data before anyone has approved the candidate,
  which is what D-16 forbids.

## More information

Revisit if a client's production is to receive a deployment before Stage 8 closes. The answer then
is to finish Stage 8 first, not to extend this record.
