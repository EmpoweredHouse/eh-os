# A second factor at sign-in

Status: planned · 2026-12-22 · target branch `main`

## In short

Today, a password or a mailed link alone lets a person in. Whoever steals the password of a
receptionist at a clinic can open every application that the receptionist uses. After this work,
each person can add a second factor of their own. It is a code from an app on their phone, or a
passkey, such as a fingerprint on a laptop. A person who loses the phone gets back in with a recovery code,
or with help from a person who manages people. With an Enterprise license, an administrator can
require a second factor of everyone from a date. A stolen password or a stolen mailbox then no
longer opens an account that has a second factor.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[A second factor at sign-in milestone](https://github.com/EmpoweredHouse/eh-os/milestone/39).
The plan runs beside the stages. It builds
[D-257](../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md),
accepted on 22 December 2026 in [#2784](https://github.com/EmpoweredHouse/eh-os/pull/2784).

**Each step runs in a new session of its own.** The user starts it, and gives a go before the next
one. A step with no issue yet gets one from the "Stage step" template when it starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · A change of email address is confirmed from both mailboxes | ☑ | [#2778](https://github.com/EmpoweredHouse/eh-os/issues/2778): [#2805](https://github.com/EmpoweredHouse/eh-os/pull/2805), [#2815](https://github.com/EmpoweredHouse/eh-os/pull/2815), [ehos-tools#1762](https://github.com/EmpoweredHouse/ehos-tools/pull/1762), [ehos-tools#1763](https://github.com/EmpoweredHouse/ehos-tools/pull/1763) |
| 2 · A session knows how the person signed in, and ends | ☑ | [#2816](https://github.com/EmpoweredHouse/eh-os/issues/2816): [#2824](https://github.com/EmpoweredHouse/eh-os/pull/2824), which closed [#1386](https://github.com/EmpoweredHouse/eh-os/issues/1386) too |
| 3 · Codes from an app: the key, the tables and the check | ☑ | [#2828](https://github.com/EmpoweredHouse/eh-os/issues/2828): [#2830](https://github.com/EmpoweredHouse/eh-os/pull/2830) |
| 4 · Every way in asks for the second factor | ☑ | [#2832](https://github.com/EmpoweredHouse/eh-os/issues/2832): [#2833](https://github.com/EmpoweredHouse/eh-os/pull/2833), [#2838](https://github.com/EmpoweredHouse/eh-os/pull/2838), [#2846](https://github.com/EmpoweredHouse/eh-os/pull/2846), which closed [#2818](https://github.com/EmpoweredHouse/eh-os/issues/2818), [#2819](https://github.com/EmpoweredHouse/eh-os/issues/2819) and [#2823](https://github.com/EmpoweredHouse/eh-os/issues/2823) too |
| 5 · A lost phone, and the page that adds a factor opens | ☑ | [#2851](https://github.com/EmpoweredHouse/eh-os/issues/2851): [#2859](https://github.com/EmpoweredHouse/eh-os/pull/2859), which closed [#2843](https://github.com/EmpoweredHouse/eh-os/issues/2843), [#2862](https://github.com/EmpoweredHouse/eh-os/pull/2862), which closed [#2831](https://github.com/EmpoweredHouse/eh-os/issues/2831), [#2863](https://github.com/EmpoweredHouse/eh-os/pull/2863), [ehos-tools#1781](https://github.com/EmpoweredHouse/ehos-tools/pull/1781), [#2867](https://github.com/EmpoweredHouse/eh-os/pull/2867) |
| 6 · The release, and the run on ehos.empowered.house | ☑ | [#2873](https://github.com/EmpoweredHouse/eh-os/issues/2873): [#2878](https://github.com/EmpoweredHouse/eh-os/pull/2878), which closed [#2869](https://github.com/EmpoweredHouse/eh-os/issues/2869), [#2879](https://github.com/EmpoweredHouse/eh-os/pull/2879) (EHOS 0.48.0) |
| 7 · Passkeys | ☑ | [#2898](https://github.com/EmpoweredHouse/eh-os/issues/2898): [#2901](https://github.com/EmpoweredHouse/eh-os/pull/2901), [#2900](https://github.com/EmpoweredHouse/eh-os/pull/2900), which closed [#2896](https://github.com/EmpoweredHouse/eh-os/issues/2896) and [#2897](https://github.com/EmpoweredHouse/eh-os/issues/2897), [#2906](https://github.com/EmpoweredHouse/eh-os/pull/2906) (EHOS 0.49.0) |
| 8 · The requirement, with an Enterprise license | ☑ | [#2952](https://github.com/EmpoweredHouse/eh-os/issues/2952): [#2955](https://github.com/EmpoweredHouse/eh-os/pull/2955), which closed [#2942](https://github.com/EmpoweredHouse/eh-os/issues/2942) too, [ehos-tools#1823](https://github.com/EmpoweredHouse/ehos-tools/pull/1823); after a lapse, [#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961): [#2982](https://github.com/EmpoweredHouse/eh-os/pull/2982), [ehos-tools#1897](https://github.com/EmpoweredHouse/ehos-tools/pull/1897) |
| 9 · The judge, and the architecture | ◐ | [#3082](https://github.com/EmpoweredHouse/eh-os/issues/3082) |

**Current:** step 8 is done, and in EHOS 0.50.0. With an Enterprise license that names
`required_second_factor`, an administrator sets a day on the installation's tab Second factor, through
EHOS's API or with `ehosctl second-factor`. From that day, a person without a second factor opens
only the page that adds one, and their terminal and applications do not sign in. After the license
ends, the requirement covers only the people whose accounts existed then, and a renewal covers
everyone again ([#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961), on `main` and in no
release yet). Follow-ups
[#2953](https://github.com/EmpoweredHouse/eh-os/issues/2953) and
[#2954](https://github.com/EmpoweredHouse/eh-os/issues/2954) are open.

**Next:** step 9, the judge and the architecture, on the user's go. It needs a release of EHOS and
of `ehosctl`, an Enterprise license with `required_second_factor` for ehos.empowered.house, and the
people there told the date first. The mailed link of the first factor, how each person without a
second factor gets back in under the requirement, works only in the session that asked for it
([#2943](https://github.com/EmpoweredHouse/eh-os/issues/2943)).

The steps run in order: nearly all of them change the same sign-in code. Step 8 also needs phases
2, 3 and 4 of [enterprise-features-off.md](enterprise-features-off.md).

EHOS can be released at any time. Before a release, the installation administrator backs up the
key of second factors (`docs/INSTALLING.md`), since people can now add phones.

## Outcome

- Each person can add a code from an app or a passkey, in every edition. A stolen password, or a
  stolen mailbox, then opens no application and no console.
- A person who lost the phone gets back in with a recovery code, or with the help of a person who
  manages people. The only administrator gets back in with a command on the server.
- With an Enterprise license, an administrator can require a second factor of everyone from a date.
  When the license lapses, the requirement stays in force for the people it covered then, and
  covers nobody who joins later until a renewal (the user's decision of 27 December 2026,
  [#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)).

## Judge

1. The tests that D-257's *Confirmation* lists, tagged `D-257`, in `mix precommit` and in CI, with
   the tests of `ehosctl` in ehos-tools' CI. The assistant runs them.
2. A run on a real installation, the one at ehos.empowered.house, at steps 6, 7 and 9. The user
   chose it instead of Kestrow ([#2873](https://github.com/EmpoweredHouse/eh-os/issues/2873)). The
   user adds a real phone and a passkey on a MacBook. The assistant reads the audit record.

No row of [TESTING.md](../TESTING.md), "What closes each stage", fits a plan outside the roadmap.
The refusals fall under [FM-21](../TESTING.md#authority).

## Expected

- The *Confirmation* tests pass in CI.
- On the installation of the run, for a person with a second factor:
  - the password alone opens neither the console, nor an application, nor `ehosctl login`;
  - the password with a code opens each of them, and so does a passkey;
  - a recovery code works once;
  - after a removal by someone else, the old password opens nothing.
- On the installation of the run, with the requirement on, a person with no factor gets only the
  page that adds one.
- The audit record names the factors of each sign-in, each removal and each refused factor. It holds
  no code and no secret.

## Decisions

D-257 holds the decisions on the feature. These are about the work:

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | This work, or sign-in through a company's identity provider, first | This work. That provider's sign-in, a proposal so far, joins later as one more kind of first factor | The provider first: a clinic waits longer, and the session is changed twice. Both at once: two sessions would change the same security code |
| 2 | The check of the Enterprise license | Step 8 waits for `Ehos.Licensing.require/1` from the plan that builds it | A copy of it here: the same mechanism built twice |
| 3 | How the work runs | Each step in a new session, with a stop after it | One long session |

The user decided 1 and 3, and approved the steps, on 22 December 2026. The outcome, the judge and
what is expected were agreed the same day.

## Red team

Skipped for the plan: it adds no decision past the threshold. The red team ran on D-257 before the
user accepted it, and two reviews ran before its pull request
([#2784](https://github.com/EmpoweredHouse/eh-os/pull/2784), "Review").

## Current state

- `lib/ehos_web/person_auth.ex`: `log_in_person/4` starts a session, and the same private function
  reissues one after 7 days, for 14 more, without end.
- `lib/ehos_web/controllers/person_session_controller.ex`: every caller of `log_in_person/4`: the
  password, the links, the reset and the change of password.
- `lib/ehos/accounts.ex`: `request_email_change/3` mails only the new address; the limit of 10
  passwords in 15 minutes; `invite_person/5`, which hands the link over where there is no mail.
- `lib/ehos/accounts/person_token.ex`: the row of a session holds the time of the sign-in and no
  factor.
- `lib/ehos/sign_in.ex` and `lib/ehos/sign_in/token.ex`: applications, terminals and assistants.
- `lib/ehos/release.ex`: `invite/1`, which prints a sign-in link on the server.
- `priv/licensing/features.json`: an empty list.

## Out of scope

- A sign-out after inactivity and shared workstations: points 1 to 3 of
  [#673](https://github.com/EmpoweredHouse/eh-os/issues/673).
- A requirement for one role or one application.
- Sign-in through a company's identity provider.
- `webauthn_components`, until EHOS is on LiveView 1.2.

## Step 1: a change of email address is confirmed from both mailboxes

The change is made only after a link in each mailbox was opened and submitted. A person who lost the
old mailbox uses a code from a person who manages people. The code works once and expires, and step
5 uses the same code for a first factor without mail. For an administrator of the platform, only
another such administrator gives it.

Done when: a test shows that the new mailbox alone changes nothing, with a password signed in, and
`mix precommit` is green. Stop after: yes.

- `priv/repo/migrations/` (new file): the state of a change that waits for its second mailbox, and
  the hashes of one-time codes.
- `lib/ehos/accounts.ex`, `lib/ehos/accounts/person_token.ex`,
  `lib/ehos/accounts/person_notifier.ex` (modified): both links, the code, their audit records.
- `lib/ehos_web/live/person_live/settings.ex`, `lib/ehos_web/live/people_live.ex`,
  `lib/ehos_web/controllers/people_controller.ex` (modified): the words, and the code for a people
  manager; `docs/people-api.md` and `docs/ehosctl.md` with its route; `ehosctl` in ehos-tools.
- Tests first: `test/ehos/accounts_test.exs`, `test/ehos_web/live/person_live/`,
  `test/ehos_web/controllers/people_controller_test.exs` (modified).
- [ ] `mix precommit`
- [ ] a changelog fragment, here and in ehos-tools

## Step 2: a session knows how the person signed in, and ends

A session records the kind of the first factor, the kind of the second or none, and when it was
given. A code for an application and its refresh tokens carry the same. A new sign-in and a reissue
become two functions, as D-257, "Where a sign-in asks", says. A console session ends 14 days after
its sign-in, or at the installation's absolute limit for applications where that is longer. Its
open pages close then.

Done when: a session reissued on day 8 is refused on day 15, its open page closes, a change of
password keeps the time of the sign-in, and `mix precommit` is green. Stop after: yes.

- `priv/repo/migrations/` (new file): the factors on `people_tokens` and on what sign-in keeps.
- `lib/ehos_web/person_auth.ex`, `lib/ehos/accounts.ex`, `lib/ehos/accounts/person_token.ex`,
  `lib/ehos_web/controllers/person_session_controller.ex`, `lib/ehos/sign_in.ex`,
  `lib/ehos/sign_in/token.ex` (modified). A session from before the upgrade counts as one factor.
- Tests first: `test/ehos_web/person_auth_test.exs`,
  `test/ehos_web/controllers/person_session_controller_test.exs` (modified).
- [ ] `mix precommit`
- [ ] a changelog fragment: people who use the console every day sign in again every two weeks

## Step 3: codes from an app: the key, the tables and the check

The part with no page: the secret of a phone, encrypted with a key of its own, the recovery codes,
and the check with its limits. The libraries are `nimble_totp`, `cloak_ecto` and `eqrcode`.

Done when: a code used twice is refused on a second node too, 100 wrong codes in a row refuse a
correct one, a recovery code works once, the chart makes the key once and keeps it through an
upgrade, and `mix precommit` is green. Stop after: yes.

- `mix.exs`, `config/runtime.exs` (modified).
- `priv/repo/migrations/` (new file): the factors, the recovery codes as hashes, the count of wrong
  codes, the last code accepted.
- `lib/ehos/accounts/second_factor.ex` (new), with its schemas beside it.
- `deploy/charts/ehos/templates/`, `deploy/charts/ehos/values.yaml`,
  `deploy/charts/ehos/image-environment.json` (modified): the key's Secret, or one that the company
  names, as the keys that sign credentials have.
- `docs/INSTALLING.md` (modified): what to back up, and what a restore without the key means.
- Tests first: `test/ehos/accounts/second_factor_test.exs` (new),
  `deploy/charts/ehos/tests/second_factor_key_test.yaml` (new).
- [ ] `mix precommit`, and CI's Cluster job, since the chart changes

## Step 4: every way in asks for the second factor

The page that asks for a code or a recovery code, between the first factor and the session, on every
path: a password, a sign-in link, a reset, an invitation, the page that asks a person to sign in
again, and the sign-in for an application, a terminal and an assistant. The pages that add a phone
and show the recovery codes are built and tested here, with no route to them yet, and `eqrcode`
comes with the first of them. The first factor also needs the mailbox, or the code of step 1. The
check of step 3 gives the answers; this step adds the mail when a person reaches the limit of wrong
codes, the audit record of a refused factor, and a new password that starts the count of wrong codes
again.

Done when: one test goes through each path that starts a session and fails when one does not ask; a
refused factor leaves an audit record with no code; `mix precommit` is green. Stop after: yes.

- `lib/ehos_web/person_auth.ex`, `lib/ehos_web/controllers/person_session_controller.ex`,
  `lib/ehos/accounts.ex`, `lib/ehos/sign_in.ex` (modified).
- `lib/ehos_web/live/person_live/second_factor.ex` (new): the question.
- `lib/ehos_web/live/person_live/settings/second_factors.ex` (new): adding, naming, removing one's
  own factor, new recovery codes.
- Tests first: `test/ehos_web/second_factor_paths_test.exs` (new).
- [ ] `mix precommit`

## Step 5: a lost phone, and the page that adds a factor opens

A person who manages people sees who has a second factor, removes the factors of another person, and
starts a count of wrong codes again. After a removal, the person sets a new password first. A command
on the server does it for the only administrator. The last pull request of this step opens the page
that adds a factor.

Done when: after a removal the old password alone opens nothing, with mail and without it; a people
manager is refused for an administrator of the platform; with mail off, the only administrator gets
back in with the command; no page, answer, log or audit record holds a secret; `mix precommit` is
green, and `ehosctl`'s pull request in ehos-tools is merged. Stop after: yes.

- `lib/ehos/accounts.ex`, `lib/ehos/release.ex`, `lib/ehos_web/live/people_live.ex`,
  `lib/ehos_web/controllers/people_controller.ex`, `lib/ehos_web/router.ex` (modified).
- `docs/people-api.md`, `docs/ehosctl.md`, `docs/refusals.md`, `docs/INSTALLING.md` (modified).
- ehos-tools: `ehosctl people` shows, removes and starts the count again.
- Tests first: `test/ehos/release_second_factor_test.exs` (new),
  `test/ehos_web/live/people_live_test.exs` and
  `test/ehos_web/controllers/people_controller_test.exs` (modified).
- [ ] `mix precommit`
- [ ] a changelog fragment, here and in ehos-tools

## Step 6: the release, and the run on ehos.empowered.house

EHOS and `ehosctl` are released (`ehos-dev:release`), and the installation at ehos.empowered.house is
upgraded. The user chose it instead of Kestrow on 23 December 2026. The user adds a phone,
signs in to the console, an application and `ehosctl`, uses a recovery code, and has the factors
removed. From here, the staff of a company can use codes from an app.

Done when: each line of "Expected" that needs no passkey and no requirement holds on ehos.empowered.house, with
the audit record on the step's issue. Stop after: yes.

## Step 7: passkeys

A person adds a passkey or a USB security key, with user verification required, as D-257 says. The
page warns against a passkey on an account of the operating system that several people share. The
library is `wax_`, with a small hook in the browser. It has a release of its own.

Done when: the tests of `wax_`'s part pass with a recorded authenticator; `ehosctl login` is accepted
after a passkey and refused after a mailed link; the user signs in to ehos.empowered.house with a
fingerprint on a MacBook. Stop after: yes.

- `mix.exs`, `lib/ehos/accounts/second_factor.ex`, `lib/ehos_web/live/person_live/login.ex`,
  `lib/ehos_web/live/person_live/second_factor.ex`,
  `lib/ehos_web/live/person_live/settings/second_factors.ex`, `assets/js/app.js` (modified).
- `priv/repo/migrations/` (new file): the public keys.
- `assets/js/passkey.js` (new).
- `docs/INSTALLING.md` (modified): a change of the console's address ends every passkey.
- Tests first: `test/ehos/accounts/passkey_test.exs` (new).
- [ ] `mix precommit`
- [ ] a changelog fragment

## Step 8: the requirement, with an Enterprise license

An administrator of the platform sets a date from which everyone needs a second factor. Until then,
EHOS reminds each person who has none, by mail and at each sign-in. The feature in the license is
`required_second_factor`. The step starts after phases 2, 3 and 4 of
[enterprise-features-off.md](enterprise-features-off.md).

Done when: D-257's *Confirmation* tests of the requirement and of a lapsed license pass, `mix
precommit` is green, and `ehosctl`'s pull request in ehos-tools is merged. Stop after: yes.

- `priv/licensing/features.json`, `lib/ehos/accounts.ex`, `lib/ehos_web/person_auth.ex`,
  `lib/ehos/sign_in.ex`, `lib/ehos_web/router.ex` (modified).
- `priv/repo/migrations/` (new file): the setting and its date.
- `lib/ehos/accounts/second_factor_requirement.ex` (new), and its page in the console (new).
- `docs/installation-api.md`, `docs/ehosctl.md` (modified); `ehosctl` in ehos-tools.
- Tests first: `test/ehos/accounts/second_factor_requirement_test.exs` (new).
- [ ] `mix precommit`
- [ ] a changelog fragment, here and in ehos-tools

## Step 9: the judge, and the architecture

The last release, the whole of "Expected" on ehos.empowered.house, the badge of
[A second factor at sign-in](../architecture/authority/second-factor.md) set to Built, and the
retro (`ehos-core:retro`).

The requirement applies to everyone on that installation, and people use it. Before the run:

- Check that the installation has an Enterprise license with the feature `required_second_factor`.
- Tell each person there the date, and give them time to add a factor.
- Agree with the user whether the requirement stays on after the run.

Done when: the judge shows what is expected, on the step's issue. Stop after: yes.

## Docs

Each step changes, in its own pull request, the pages its section names. The architecture page, the
threat model's row for the log-in and the badge move with the step that makes them true
(`ehos-dev:architecture`). The first step under way sets the badge to Building, with this plan.
