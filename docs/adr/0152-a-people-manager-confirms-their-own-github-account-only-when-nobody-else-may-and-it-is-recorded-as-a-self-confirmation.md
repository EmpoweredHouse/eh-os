---
status: superseded by D-222
date: 2026-10-29
decision-makers: [Emil]
consulted: [D-110, D-128]
---

# D-152 · A people manager confirms their own GitHub account only when nobody else may, and it is recorded as a self-confirmation

*Superseded by [D-222](0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md) (accepted, 11 December 2026, not built yet):* a person links their GitHub account by signing in with GitHub, and no one confirms it.

Amends [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
which is accepted and is not rewritten. How an account is claimed, what a confirmation names and
when it is refused stand; this record changes who may confirm a claim when only its own person
could.

## Context and problem statement

A pipeline deploys on behalf of the person its GitHub account is linked to (D-110). Linking takes
two people: the person claims the account from one of their own refused runs, and a people manager
who is not them, someone holding `ehos.people.manage`, confirms it. Confirming one's own claim is
refused as `self`.

An installation of one person has nobody to confirm. Its pipelines are refused as `actor_unknown`
until it invites someone, so previews of pull requests never deploy and CI never registers a build
([D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
The trial of 29 October 2026 ([#1089](https://github.com/EmpoweredHouse/eh-os/issues/1089)) got
past it only by inviting a second account of the same person, which proves nothing the rule wants
proved. D-128 met the same problem for promotions and turned four eyes off unless an installation
turns it on ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)); linking a GitHub account has no such answer.

## Decision drivers

1. An installation of one person links its GitHub account and deploys from CI without a second
   account and without a setting it has to know about.
2. Where a second person could confirm, a people manager still cannot link an account to
   themselves alone.
3. Nothing D-110 refuses otherwise becomes allowed: a claim is still made only from a run GitHub
   signed, by the person it is for, and a confirmation still names the exact claim.
4. The record tells a self-confirmation from a confirmation by someone else.

## Considered options

1. **Only when nobody else may confirm.** A people manager may confirm their own claim when no
   other person, not disabled, holds `ehos.people.manage`.
2. **Follow four eyes.** With `governance.promotion.fourEyes` off (D-128), any people manager may
   confirm their own claim.
3. **A setting of its own** for confirming a GitHub account, off for a new installation as four
   eyes is.
4. **Keep two people**, and say in the installing guide and the golden path that pipelines need a
   second person holding `ehos.people.manage`.
5. **Proved through a sign-in with GitHub**, which D-110 left to a later record.

## Decision outcome

Chosen option: **"Only when nobody else may confirm"**, because it lifts the rule exactly where
there is nobody to apply it and nowhere else, and turns itself off when a second people manager is
bound, with nothing to set or remember. The user chose it on 29 October 2026.

- **Who may confirm their own claim.** A person holding `ehos.people.manage` on the whole platform,
  when no other person holds it there and is not disabled. Agents do not count, as they cannot
  confirm. Anyone else confirming their own claim is refused as `self`, as before.
- **Checked under [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)'s lock.** The confirmation takes the bindings' lock shared, as it already
  does, so a people manager bound at the same moment either waits for it or is seen by it.
- **Recorded as a self-confirmation.** `github_account.confirm` records `"self_confirmed": true`
  in its details, and false otherwise, as a promotion's approval records `self_approved` ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
  The account itself shows it: its `confirmed_by_id` is its `person_id`.
- **The database no longer refuses it.** The check constraint `confirmed_by_another`, which held
  a link's confirmer apart from its person, is dropped: whether anyone else could confirm is read
  from the bindings, which a check constraint cannot see. The rule is the context's alone, as who
  may confirm someone else's claim already was.
- **Shown where a claim waits.** The console and `GET /api/v1/github-accounts` list the person's
  own claim among those they may confirm only when they may confirm it, and the count of claims
  waiting for them ([#1094](https://github.com/EmpoweredHouse/eh-os/issues/1094)) counts it then.
- **Unchanged from D-110.** How a claim is made and from what, what a confirmation names, the
  refusals `changed` and `already_linked`, and who may remove a link.

### Consequences

- Good, because an installation of one person links its account from its first refused run, and
  its pipelines deploy and register builds.
- Good, because an installation with two people managers is exactly as D-110 made it.
- Bad, because a stolen session of the only people manager can link an account of the thief's to
  them. Mitigated: the thief needs a run of that account in a repository the installation trusts,
  and the same session could already deploy, trust another repository, or invite a second person
  of the thief's to confirm; a second person was never a defence against it. The audit records the
  self-confirmation.
- Bad, because the only people manager of an installation with other people can claim a
  colleague's account from a run of the colleague's and confirm it, so the colleague's runs are
  attributed to them and the colleague cannot link it. Mitigated: they hold every right already, the
  claim and the self-confirmation are recorded, the colleague sees their runs refused as
  `actor_unknown` and their account offered no more, and binding a second people manager restores
  D-110's rule.
- Bad, because a people manager can disable every other, confirm their own claim alone, and
  enable them again. Mitigated: each step is recorded with its principal, disabling ends the
  others' sessions, and the same people manager could as well invite a second account of their
  own to confirm, which D-110 never stopped either. The console does not mark a link as
  self-confirmed; the audit record and the account's `confirmed_by_id` do.
- Neutral: a person invited as a people manager who has not signed in yet counts as another who
  may confirm, so a claim waits for them, as it would for anyone who holds the right.
- Neutral: an installation that wants a second person for every link binds a second people
  manager, as one that wants four eyes turns them on.

### Confirmation

- `test/ehos/deployment_identities/github_accounts_test.exs`: the only people manager confirms
  their own claim, recorded with `self_confirmed`, and its pipeline is exchanged; with another
  people manager, or another who is disabled, the first is refused as `self` or allowed; a person
  without the capability is refused whatever the count; the count of claims waiting counts one's
  own only when one may confirm it.
- `test/ehos_web/controllers/github_account_controller_test.exs`: the API's answer for one's own
  claim, `self` and allowed.
- `test/ehos_web/live/github_accounts_live_test.exs`: the console offers the only people manager
  their own claim to confirm, and does not offer it to one of two.

## Pros and cons of the options

### Only when nobody else may confirm

- Good, because the rule holds wherever it can be applied, with no setting.
- Bad, because the answer depends on the bindings at the moment of confirming, so a confirmation
  allowed today is refused tomorrow once a second people manager is bound. That is the intent: a
  link already confirmed stays.

### Follow four eyes

- Good, because one setting answers both questions an installation of one person meets.
- Bad, because four eyes is off for every new installation (D-128), so a company of several people
  managers that never turned it on would let each of them link an account alone.
- Bad, because a setting about promotions would decide something about people.

### A setting of its own

- Good, because an installation says what it wants.
- Bad, because it is one more setting a new installation has to know about, which D-128 decided
  against for four eyes, and its default would have to be off to help an installation of one
  person, with the same cost as following four eyes.

### Keep two people

- Good, because D-110 stays as it is.
- Bad, because an installation of one person keeps a second account only to confirm itself, which
  D-128 already called a sign-in more, not a second person.

### Proved through a sign-in with GitHub

- Good, because it is the strongest proof that an account is the person's, alone or not.
- Bad, because every installation would register an OAuth application with GitHub and keep its
  secret, the reason D-110 left it to a later record.

## More information

Decided under [#1092](https://github.com/EmpoweredHouse/eh-os/issues/1092), on 29 October 2026.

Revisit when an installation's proof of a GitHub account moves to a sign-in with GitHub, or when a
requirement asks for a second person for every link.
