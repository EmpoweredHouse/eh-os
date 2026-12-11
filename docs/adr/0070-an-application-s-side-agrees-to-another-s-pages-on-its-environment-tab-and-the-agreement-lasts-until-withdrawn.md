---
status: accepted
date: 2026-10-02
decision-makers: [Emil]
consulted: [D-39, D-52, D-64, D-68, D-69, the review of Stage 9's step 3a (PR #147)]
---

# D-70 · An application's side agrees to another's pages on its environment tab, the deployment that asks is not held, and the agreement lasts until it is withdrawn

*Amended by [D-88](0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md) (accepted, 9 October 2026):* the granted set is the client's own
application and every agreed application, whether or not the authorization request names them.

*Amended by [D-223](0223-the-console-is-organised-around-its-objects-a-menu-of-4-links-and-one-row-of-tabs-for-each-object.md) (proposed, 11 December 2026):*
the side agrees on the page of the environment, its card "Agreements", not on the environment tab.

Fixes what [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) leaves open about
the agreement it requires before a client gets credentials for an application other than its own.
D-64 stays in force for everything else.

## Context and problem statement

D-64 lets the pages of workload A get credentials for application B, in an environment, only when
two things hold: A declares B, in `sign_in.applications` of its `ehos.yaml/v2`
([D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)), and
"someone who could deploy that application in that environment has agreed, as a decision EHOS
records". It adds that "a later deployment whose list grows waits for the same agreement, as any
widening does". The review of step 3a (PR #147) added that the agreement cannot be inferred from
an unchanged authority digest, as an activation's is ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)):
`sign_in` is not part of a manifest's authority, so a deployment that adds B to the list can have
the very digest in force.

Three things are left open, and each changes what a person sees and what the code holds:

1. **What waits.** A's deployment, until B's side agrees, or only the credentials for B.
2. **How long an agreement lasts.** For the one deployment that asked, while A keeps naming B, or
   until B's side withdraws it.
3. **Where it is given**, and to what: to a request A's deployment made, or in advance.

The two sides are different people. A's deployer cannot agree for B unless they could also deploy
B there, and B's deployers may never deploy A.

## Decision drivers

1. Declaring is asking, never granting (D-64): no credential for B without B's side.
2. One team does not block another's unrelated work: A ships a fix while B's people are away.
3. B's side can take back what it gave, and the effect is bounded in time, as a removed binding's
   is ([FM-20](../TESTING.md#authority)).
4. Every agreement and withdrawal is a decision with a row in the audit record (D-39), and a
   refusal of either is recorded too.
5. Little new state: what the deployments already say is not kept twice.

## Considered options

For what waits:

1. **Only the credentials.** A's deployment proceeds; B is not in its client's `resources` until
   B's side agrees.
2. **The deployment.** A deployment naming an application not yet agreed is refused, or held, until
   it is.

For how long it lasts:

1. **Until withdrawn.** An agreement for A's pages × B × the environment holds across A's
   deployments until someone who could deploy B there withdraws it.
2. **While A names B.** A deployment of A whose list drops B ends the agreement, and one naming B
   again waits again.
3. **For one deployment.** Each deployment of A that names B waits for its own agreement.

For what it is given to:

1. **A request in force.** Only while A's deployment in force in the environment names B.
2. **In advance.** For any application, deployed or not, naming it or not.

## Decision outcome

Chosen options: **"Only the credentials"**, **"Until withdrawn"** and **"A request in force"**.

**What waits.** A deployment that adds `sign_in`, or names an application it did not name before,
is decided as any other, with no further capability. What waits is the client: an application of
`sign_in.applications` joins its `resources`, mapped to its audience `<application>/<environment>`
at the address [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
gives it, only while an agreement for it is recorded. Until then a request naming it is refused
with `invalid_target`, and recorded (D-64). The workload is given its address all the same: an
address is not a grant (D-68). The deploy preview says when a deployment adds `sign_in`, and which
applications it names that are not agreed there, so the deployer knows what will not work yet.

**Who agrees, and where.** Someone who holds `ehos.application.deploy` for B in the environment, as
D-64 says, on B's tab for that environment in the console: a section listing each workload whose
deployment in force there names B, agreed or not, with "Agree" and "Withdraw". The agreement is
given only to a request in force: while a deployment of A in force in the environment names B,
that is the active one, whose pages are served, or one on its way to replace it (pending or
activating, [D-53](0053-stage-5-deploys-to-production-without-a-trial.md)). So pages being served still ask while a later
deployment that drops B rolls out, and a deployment asks from its decision. Agreeing to anything
else is refused as `not_requested`, and recorded. The client grants from its active deployment
alone: one that never becomes active grants nothing, and an agreement given to it stays listed,
for B's side to withdraw.

**How long it lasts.** Until it is withdrawn, by anyone who could agree to it. It holds across A's
deployments, so A can ship without asking again, and a list that drops B and later names it again
needs no new agreement: B's side trusted A's pages, not one of its versions, and A's pages can
change in any deployment whether or not its list does. While A's deployment in force does not name
B, the agreement grants nothing, because the client's `resources` are the declared applications
that are agreed. A withdrawal takes effect at the next authorization request, code exchange or
renewal: one naming B is refused with `invalid_target`, and a code exchange naming no application
no longer picks B, though the code was issued with B in its granted set. A credential for B already issued stays
valid until it expires, at most its lifetime (ten minutes, D-33), as after a removed binding.

**What is kept.** One row per client × application × environment, with who agreed and when,
removed by its withdrawal. Who agreed and withdrew, when, and every refusal of either, is in the
audit record (D-39).

### Consequences

- Good, because no credential for B is issued without B's side, whatever A's deployers do, and a
  grown list waits without any reading of the authority digest.
- Good, because A's deployment never waits for people on B's side: a fix to A ships at once, and
  only the pages that call B wait for the agreement.
- Good, because B's side can take back its agreement, and the effect is bounded by the credential
  lifetime that bounds every other removal.
- Bad, because a deployment that names a new application is active before its pages can call it:
  the preview says so, and A's pages must handle `invalid_target` as an application that is not
  yet available to them.
- Bad, because an agreement outlives A's naming B: once given, A can drop B and name it again
  without B's side seeing a new request. The section on B's tab lists every agreement, named or
  not, so B's side sees what it has given and can withdraw it.
- Neutral: an agreement is per environment, as every grant is
  ([D-10](../ADR.md#d-10)): agreeing in staging gives nothing in production.
- Neutral: B's address is its entry `web`'s host, `<b>.<environment>.<domain>`
  ([D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)),
  which another application's entry can hold while B is not deployed there: `ledger`'s entry
  `api` is `ledger-api`, which then cannot be deployed beside it
  ([D-55](0055-operator-realises-environments-and-deployments.md)). Pages naming `ledger-api` would
  send its credential to `ledger`'s entry. No workload there accepts the audience
  `ledger-api/<environment>` while the name is `ledger`'s, and the credential lives ten minutes,
  so nothing is gained; it is said here so that nobody reads the address as proof of who serves
  it.

### Confirmation

Step 3b-2's tests:

- a client whose deployment names B without an agreement has only its own application in
  `resources`, and a request naming B is refused with `invalid_target` and recorded;
- an agreement by someone who could not deploy B there is refused and recorded, as `forbidden`;
  one to an application A's deployment in force does not name is refused as `not_requested`;
- once agreed, B's address is a key of A's client's `resources`, mapped to B's audience, and any
  other address of B is refused as `invalid_target`;
- a later deployment of A that names a new application has it out of `resources` until it is
  agreed, even with an unchanged authority digest; one that drops B leaves B out while the
  agreement stays listed;
- a withdrawal removes B from `resources`, and a renewal naming B is refused;
- each agreement and withdrawal is one decision in the audit record, with the client and the
  application.

Step 8's closing test: pages that call a second application get its credential only after its side
agreed.

## Pros and cons of the options

### Only the credentials wait

- Good, because one team's people never block another team's deployment.
- Bad, because the deployment is active before everything it declares works.

### The deployment waits

- Good, because what is active is all agreed.
- Bad, because a fix to A waits for B's people, or A's deployer drops B from the list to ship it.
- Bad, because EHOS has no held state for a deployment: it would need one, with its own
  expiry and its own page.

### Until withdrawn

- Good, because A's deployments ask nothing again of B's side, and B's side can take it back.
- Bad, because a list that drops B and names it again needs no new agreement.

### While A names B

- Good, because what is agreed is never more than what is asked.
- Bad, because a deployment that drops B by mistake, or a rollout restored to an older version
  (D-65), costs a new agreement, and ending it has to happen in the deployment's decision.

### For one deployment

- Good, because each version of A's pages is agreed.
- Bad, because every deployment of A waits for B's side, which is option "the deployment waits" in
  all but name.

### A request in force

- Good, because B's side agrees to something it can see: a named workload asking.
- Bad, because the agreement comes after the deployment, never before.

### In advance

- Good, because B's side can agree before A is deployed.
- Bad, because it is a grant to something that has not asked, and a list of agreements nobody
  requested.

## More information

- Accepted by the user on 2 October 2026, with Stage 9's step 3b-2
  ([PR #153](https://github.com/EmpoweredHouse/eh-os/pull/153)).
- The agreement is not exposed by the API in this step; the console is its only door.
- Revisit when an application wants to agree for every environment of a type at once, or when
  pages are given authority of their own (G-3).
