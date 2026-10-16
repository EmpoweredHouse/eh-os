---
status: accepted
date: 2026-10-15
decision-makers: [Emil]
consulted: [D-16, G-17, D-31, D-52, D-53, D-57, D-98, D-99, D-100, D-103, "#515"]
---

# D-105 · Production is reached only by promoting a candidate, and a promotion is a record of its own, approved by the application's process owner with four eyes

Supersedes [D-53](0053-stage-5-deploys-to-production-without-a-trial.md) once production is
reachable only by promotion, and answers the question
[D-57](0057-several-production-environments-and-resources-apart.md) left to Stage 8.

## Context and problem statement

Every deployment goes straight to production today. [D-53](0053-stage-5-deploys-to-production-without-a-trial.md)
accepted that until Stage 8, against [D-16](../ADR.md#d-16) and ARCHITECTURE's rule "Nothing is
verified in production". D-53 also promised that the lifecycle states it left out, `trialled` and
`approved`, would arrive "without renaming" the ones it built.

Stage 8 has what promotion needs. An ephemeral environment belongs to one application and is made
by whoever may deploy it ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).
It is taken down whole ([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
It resolves secrets of its own ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md),
[D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)).
What is missing:

- the rule that production is reached only by promotion;
- a record of the approval, which [G-17](../ADR.md#g-17) says has no store;
- a role that may approve: `ehos.release.approve` is in the catalogue, but only `ehos.administrator`
  holds it and nothing asks for it.

On 13 October 2026 the user decided that promotion comes in this stage without D-16's build stage,
as an interim; that a role per application stands for the process owner; and that four eyes is the
default. On 15 October 2026 they decided the four questions this record had open: the first
deployment, where a waiting promotion lives, where four eyes is turned off, and several production
environments. They are on [#515](https://github.com/EmpoweredHouse/eh-os/issues/515), with the
options that lost. The rest of this record is proposed.

## Decision drivers

1. **One path into production.** A version reaches production after it has run somewhere a person
   could watch it, and a person accountable for the process has approved it
   ([ARCHITECTURE §5.5](../architecture/ARCHITECTURE-legacy.md#55-how-a-change-reaches-production)). A second path,
   however narrow, becomes the usual one.
2. **What is approved is what runs.** The approval names the candidate's image digest, its
   manifest's digest and the authority it carries. Production then runs exactly that
   ([FM-26](../TESTING.md#environments-and-promotion)).
3. **Production decides against production.** Names, bindings, authority and secrets are checked
   and resolved for production when it is decided, never carried over from the candidate's
   environment ([FM-23](../TESTING.md#environments-and-promotion),
   [FM-27](../TESTING.md#environments-and-promotion),
   [P-6](../TESTING.md#a1-the-nine-properties)).
4. **Duties apart.** Whoever deploys a version does not also approve it, and nobody can give
   themselves the right to approve.
5. **Honest about the interim.** What this stage does not check is written where a reader of the
   approval will see it.

## Considered options

The shape of the decision is where a promotion that waits for its approval lives:

1. **A promotion is a record of its own.** It holds the candidate, the production environment, who
   asked, who approved or refused, and what the approval binds to. The production deployment is
   decided only once it is approved.
2. **The production deployment is made at once and held** in new deployment states,
   `trialled → approved`, before `activating`.

The other questions, each with the options that were weighed, are under "Pros and cons".

## Decision outcome

Chosen option: **1, a promotion is a record of its own** (decided by the user). Its reasons:

- A deployment row then means one thing: a version decided for an environment.
- `trialled` would otherwise mean "running as a candidate" on an ephemeral deployment, and
  "waiting for approval" on a production one.
- The approval gets the store G-17 asks for, for a deployment.

### A candidate

A **candidate** is a deployment that is `active` in an ephemeral environment belonging to its
application (D-98).

- It is shown on the application's page with its environment and its link.
- An ephemeral environment made before D-98, which belongs to no application, has no candidates.
- A deployment's states are unchanged: no `trialled`, no `approved` (see *The lifecycle*).

### Production only by promotion

- **`Ehos.Deployments.deploy/5` refuses an environment of type `production`** as
  `promotion_required`, and records the refusal (decided by the user: no exception, the first time
  included).
- **The first time an application reaches production, it is promoted too.** It is registered
  (`submit_manifest`, as today), given an ephemeral environment, deployed there and promoted.
- **Applications already in production keep running.** Their next version is promoted.
- **What is not a promotion and stays as it is:**
  - D-99's rotation of a production deployment's secrets. It keeps the promoted image and manifest
    and changes only which version of a secret is given, by people who hold `ehos.secret.manage`.
  - The activation of a manifest version without a deployment
    ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)). It changes authority, not
    code, and still needs `ehos.application.register`.
- **A rollback is a promotion**, of a candidate built from the earlier version; there is no other
  path (driver 1).

### A promotion

A promotion is a row of its own, one candidate to one production environment.

- **It is requested by** a person who holds `ehos.application.deploy` for the application in that
  production environment.
- **Its request is refused** when:
  - the candidate is not `active`;
  - the target is not a production environment;
  - production's decision would be refused today.

  That last check is production's decision as a preview, without recording a deployment, so a
  request that cannot be approved says so at once.
- **It records:**
  - the candidate deployment, and the candidate's environment;
  - the production environment;
  - the image digest, the manifest version and its digest, the authority digest;
  - the digest of the version in force in production when it was requested, or none;
  - who requested it, and when.
- **Its states are** `requested → approved | refused | withdrawn`:
  - `approved` once production's deployment is decided from it;
  - `refused` when an approver declines it, with their reason;
  - `withdrawn` when its requester withdraws it, when a newer promotion of the same application to
    the same production environment is requested, or when its candidate stops being `active`.
    That covers a candidate superseded or failed, and its environment taken down, which withdraws
    in the same transaction as D-100's teardown.
- **A promotion never changes after its terminal state.** Each move is in the audit record
  ([D-39](0039-audit-record-of-platform-decisions.md)), as `promotion.request`,
  `promotion.approve`, `promotion.refuse` and `promotion.withdraw`.

### Its approval

Approving decides production's deployment, in one transaction, under the locks a deployment takes
today:

- **The candidate must still be `active`.** Otherwise the approval is refused as
  `candidate_gone`, and the promotion is withdrawn.
- **What is in force in production must be what it was at the request.** Otherwise the approval
  is refused as `changed`, as a deployment confirmed from a preview is today. The approver sees the
  difference from the version in force before they approve, and the approval binds to it.
- **The requester must still hold `ehos.application.deploy` there.** The production deployment is
  theirs (`deployed_by`). The promotion records the approver.
- **The approver holds `ehos.release.approve`** for the application in that production environment.
  When the manifest's authority differs from the version in force there, they also hold
  `ehos.application.register` there, as D-52 asks of a deployment today. Until someone who holds
  both approves it, the promotion stays `requested` (P-6: "stays waiting for approval").
- **Production's decision runs again**, as `decided/5` runs it for a deployment. That covers its
  entries' names, its object, its hosts, its bindings and what it keeps, the authority it puts in
  force, and production's own secrets, resolved for production, never the candidate's (FM-23). It
  takes the same image digest and the same manifest (FM-26).
- **When that decision is refused**, the approval is refused with its reason, recorded, and the
  promotion stays `requested`. Production may change, and the approval can be tried again.
- **An approval is a person's.** An agent's credential is refused, since the approval is a person's
  judgement, as a deployment's decision is a person's today.
- **The production deployment** then moves as every deployment does,
  `pending → activating → active`, and names its promotion.

### The process owner

A platform role, **`ehos.process_owner`**, holds `ehos.release.approve` alone.

- It is bound at an application, for every production environment of it, or at an application in
  one production environment. Bound at the whole platform, it approves for every application.
- **`ehos.administrator` holds it**, as every capability.
- **`ehos.application_administrator` does not** (driver 4). D-31's escalation rule then keeps an
  application's administrators from binding it, themselves included, since they do not hold what
  it grants. Only someone who holds `ehos.release.approve` binds it, in practice an installation's
  administrator.
- `ehos.platform_operator` does not hold it either.

### Four eyes

- **Who may not approve.** By default, a promotion is approved by neither:
  - the candidate's deployer;
  - the promotion's requester.

  The refusal is `self_approval`. When step 5's deployment identity deployed the candidate, its
  record names the person a deployment by it is attributed to, and four eyes excludes that person.
- **Turned off only by the chart.** An installation turns four eyes off with the chart value
  `governance.promotion.fourEyes: false`, set when it is installed (decided by the user). The
  default is `true`. No console setting or route changes it.
- **Every self-approval is recorded as one.** Each promotion records whether four eyes held when it
  was approved, and whether the approval was a self-approval. The console's approval page shows
  the installation's setting.

### Several production environments

**One approval per production environment** (decided by the user). Promoting the same candidate to
two production environments is two promotions, each requested and approved on its own, as D-57
already describes. One approval names exactly one production environment.

### The lifecycle

D-53's promise of `trialled` and `approved` "without renaming" is kept by not adding them to the
deployment at all:

- a deployment keeps the states it has;
- what `trialled` meant is a candidate, an `active` deployment in an ephemeral environment;
- what `approved` meant is the promotion's state;
- `verifying` and `verified` remain D-16's build stage, still owed.

ARCHITECTURE's "Deployment" lifecycle and §5.5 say so in the same pull request as this record.

### What stays interim

- **Promotion trusts the trial, not a verification.** Until D-16's build stage exists, nothing
  checks that the running image serves the specifications its manifest names; D-52's mitigation
  stays the only one. The approval page says so.
- **The collision check at promotion is production's decision as it exists**: names, hosts,
  objects, bindings, authority and secrets. C-3 and C-4 ([ADR.md](../ADR.md#c-3)), a reader left on
  a version no longer produced, need the dependency graph, which does not exist yet
  ([G-16](../ADR.md#g-16), D-41 proposed). FM-27 is tested for what exists, and its contract case
  waits for them.
- **An approval is of a deployment's digest and authority**, not of a contract version. Contract
  versions do not yet have their own lifecycle, so G-17 stays open for them.
- **A rollback takes the full path.** A path that re-promotes a version that was in force in
  production before, approved but not tried again, is a later record if one is needed.

### Consequences

- Good, because production has one entrance, and every version in it was running in an ephemeral
  environment and approved by a named person, recorded with what they approved (drivers 1 and 2).
- Good, because production's names, bindings, authority and secrets are decided for production at
  approval, from the same image and manifest (driver 3).
- Good, because the approval has a store, for a deployment: G-17's question is answered there.
- Good, because a deployer, step 5's CI identity included, cannot approve, and an application's
  administrators cannot give themselves the right to (driver 4).
- Good, because the deployment's lifecycle keeps the states D-53 built, as it promised.
- Bad, because every production change waits for a second person, a fix in an incident included.
  Mitigated:
  - a rollout that never becomes ready leaves the previous copy serving
    ([D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md));
  - an installation of one person turns four eyes off, and every self-approval is then recorded as
    one.
- Bad, because a rollback is a promotion too, with an ephemeral environment and an approval.
  Mitigated as above, and revisited if it costs an incident.
- Bad, because whoever can upgrade the installation's chart can turn four eyes off. Mitigated: that
  person already administers the cluster, and each approval records whether four eyes held.
- Bad, because the trial is a person watching, not a verification. The approval page, this record
  and the plan say what was not checked (driver 5).
- Neutral: an installation upgraded to this release has no process owner bound. Its administrators
  approve until one is, since `ehos.administrator` holds every capability.
- Neutral: an application already in production needs no migration of rows. Its next version is a
  promotion.

### Confirmation

Tests of `Ehos.Deployments`, the promotion's context, `Ehos.Authority` and the console, in the pull
request that makes production reachable only by promotion:

- a direct deployment to a production environment refused as `promotion_required`, and recorded;
- FM-26: the production deployment has the candidate's image digest and manifest digest, and a
  promotion cannot name another;
- FM-27, for what exists: a name taken in production, or a binding production cannot satisfy,
  refuses the request and the approval;
- FM-23: the production deployment is given production's secrets, never the candidate's
  environment's;
- P-6 across environments: a role bound in the ephemeral environment grants nothing in production,
  and a promotion whose authority expands waits until someone holding `ehos.release.approve` and
  `ehos.application.register` approves it;
- four eyes: the candidate's deployer and the requester are refused as `self_approval`, and with
  the chart's value off the self-approval is allowed and recorded as one;
- `ehos.process_owner` grants `ehos.release.approve` alone; `ehos.application_administrator` does
  not hold it, and cannot bind the role;
- the candidate superseded, failed or torn down withdraws its promotion, and a newer request
  withdraws an older one.

Stage 8's closing test tries a version in an ephemeral environment, promotes it to production with
its process owner's approval, and sees a direct deployment to production refused. This record's
status, and D-53's `superseded by D-105`, change in the pull request that makes production
reachable only by promotion.

## Pros and cons of the options

### A promotion is a record of its own

- Good, because a deployment's states keep one meaning, and the approval has a row of its own to
  attach to (G-17).
- Good, because a waiting promotion holds no production names, objects or data, so nothing in
  production is reserved for a version nobody has approved.
- Bad, because a table, a context and its states of its own.

### The production deployment held in new states

- Good, because fewer tables: the deployment is the promotion.
- Bad, because `trialled` would mean one thing for a candidate and another for production.
- Bad, because a held production deployment either reserves production's names and data before it
  is approved, or takes them only at approval, and then it is a promotion under another name.

### The first time an application reaches production

- **Promoted too, with no exception (chosen).** One path. An ephemeral environment already exists
  to try the first version in, like any later one.
- **Straight to production with approval.** Lost: a second path into production, kept open for
  every new application.
- **Straight to production by an administrator, recorded as an exception.** Lost: it skips both the
  trial and the approval.

### Where four eyes is turned off

- **A value of the chart, set when it is installed (chosen).** The people the rule binds cannot
  switch it off from the console.
- **A console setting an administrator flips.** Lost: the rule becomes something the people it
  binds can turn off.
- **No way to turn it off.** Lost: an installation of one person could never promote at all.

### One approval or one per production environment

- **One per production environment (chosen).** Each approval is of one thing: a candidate, in one
  production environment, against what is in force there.
- **One approval naming several.** Lost: it saves a click, but blurs what each approval was of,
  since each environment has its own version in force, bindings and secrets.

### Who holds the approval

- **A role of its own, `ehos.process_owner`, apart from the application's administrators
  (proposed).** Duties apart (driver 4), and D-31's escalation rule keeps it apart.
- **`ehos.application_administrator` holds `ehos.release.approve` too.** Simpler to bind. But the
  person who deploys and administers the application approves its changes, and four eyes is all
  that stands between them.

## More information

Decided under [#515](https://github.com/EmpoweredHouse/eh-os/issues/515), Stage 8's step 4. The
four questions decided by the user are on its first comment; who decided each other detail is on
the issue.

Revisit:

- when D-16's build stage is built, which adds `verifying` and `verified` before a candidate and
  ends the interim;
- when contract versions get their own lifecycle, which moves the approval to them (G-17);
- if a rollback by promotion costs an incident.
