---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [D-110, "#530", "#548"]
---

# D-114 · A disabled person's pipeline is refused as not permitted, a pipeline's credential is refused at the plug as `deployment_identity`, and a pipeline names the environments it makes after its application

Amends [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
which is accepted and is not rewritten, in three places where its code (#530) settled what the
record left open or said two ways. Everything else in D-110 stands.

## Context and problem statement

D-110 was accepted before its code was written. Building it in four pull requests
([#539](https://github.com/EmpoweredHouse/eh-os/pull/539),
[#541](https://github.com/EmpoweredHouse/eh-os/pull/541),
[#546](https://github.com/EmpoweredHouse/eh-os/pull/546),
[#548](https://github.com/EmpoweredHouse/eh-os/pull/548)) found three places where the record
cannot be followed as written:

1. **A disabled person.** Step 7 of *The exchange* refuses an actor linked to a disabled person as
   `actor_unknown`. *Who a deployment is attributed to* refuses the same actor as
   `actor_not_permitted`. The two cannot both hold.
2. **The plug's refusal.** *What the credential may do* has the plug answer 403 `forbidden` on every
   route outside `:deployment_identity_api`. `forbidden` is also what `Ehos.Authority` answers on
   the routes the credential may use, when it names production or another application's
   environment. A pipeline, and the person reading its log, could not tell a route it may never
   call from an environment it may not reach.
3. **The names a pipeline makes.** D-110 lets the credential make ephemeral environments of its
   application, and says nothing of their names. Environment names are the installation's, one
   each. A pipeline that tries a name and is told it is taken learns that another application has
   an environment by that name, which is the only thing its credential can learn of another
   application.

## Decision drivers

1. A refusal names one reason, and the record and the code give the same one.
2. A pipeline's credential learns nothing about other applications, its refusals included.
3. A refused call says enough for the person reading the job's log to know what to change.
4. An `actor_unknown` refusal is what a person claims their GitHub account from (D-110, *How a
   GitHub account is linked to a person*), so it means only "no person is linked to this account".

## Considered options

For each place, the record's other reading was the option set aside:

1. a disabled person as `actor_not_permitted`, or as `actor_unknown`;
2. the plug's refusal as `deployment_identity`, or as `forbidden`;
3. names after the application, `<application>-…`, or any name.

## Decision outcome

**1. A linked person who is disabled is refused as `actor_not_permitted`.** `actor_unknown` stays
for an actor no confirmed, unremoved link names. A disabled person's refused run is then no run to
claim an account from, and the refusal's row names the person. Step 7 of D-110 is read: "its actor
is a GitHub account linked, confirmed, to a person (`actor_unknown` otherwise), who is not disabled
(`actor_not_permitted` otherwise)".

**2. The plug answers 403 `deployment_identity`** on every route outside
`:deployment_identity_api`, with the sentence "A pipeline's credential may only make, deploy to and
remove its application's ephemeral environments.", as it answers `workload` for an application's
credential. The refused `api.call` row keeps the reason `forbidden`, with the identity and its
person, as D-110 says. `forbidden` stays the answer of `Ehos.Authority` on the routes the credential
may use. `deployment_identity` is in the *Refused* class of [docs/refusals.md](../refusals.md).

**3. A pipeline names the environments it makes `<application>-<anything>`**, such as
`ledger-pr-12` for `ledger`, or the request is refused with 422 `name_not_its_own`, in the
*Invalid* class. Whether a name is taken then tells a pipeline only of its own application's
environments. A person making an ephemeral environment is not bound by it. The template's generated
CI names a pull request's environment `<app>-pr-<n>` (Stage 8's step 6).

### Consequences

- Good, because the record, the code, [docs/deployment-identity-api.md](../deployment-identity-api.md)
  and [docs/refusals.md](../refusals.md) say the same.
- Good, because a disabled person's runs no longer appear among the runs anyone may claim.
- Good, because a job's log tells a route the credential may never call (`deployment_identity`) from
  an environment it may not reach (`forbidden`).
- Bad, because a pipeline cannot make an environment whose name does not start with its
  application's, a name a person could choose. Mitigation: the refusal says the form, and the
  generated CI uses it.
- Neutral: `deployment_identity` is one more reason in the *Refused* class, as `workload` is.

### Confirmation

In eh-os, from #546 and #548:

- `test/ehos/deployment_identities/exchange_test.exs`, "a disabled person is not permitted, as
  D-110's \"When the exchange is refused\" says";
- `test/ehos_web/deployment_identity_api_test.exs`, "it is refused with 403, and the refusal names
  the identity and the person" (403 `deployment_identity`);
- the same file, "it makes only names after its application, so a taken name tells it of no
  other's" (422 `name_not_its_own`).

## Pros and cons of the options

### A disabled person as `actor_unknown`

- Good, because step 7 reads simply.
- Bad, because the refusal would offer the run to be claimed, as if no one were linked, and would
  not name the person who is.

### The plug's refusal as `forbidden`

- Good, because it is the code every other refusal of authority uses.
- Bad, because a pipeline could not tell a route it may never call from an environment it may not
  reach, and the person reading its log would not know which to fix.

### Any name

- Good, because a pipeline names its environments as a person does.
- Bad, because a taken name would tell the pipeline of another application's environment.

## More information

Decided under [#530](https://github.com/EmpoweredHouse/eh-os/issues/530), where each of the three
was noted when its pull request settled it, and accepted by the user on 16 October 2026.
