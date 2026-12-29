---
status: accepted
date: 2026-12-22
decision-makers: [Emil]
consulted: [D-24, D-35, D-47, D-64, D-89, D-113, D-163, D-203, D-208, D-212, D-214, D-242, D-247, "RFC 6238", "WebAuthn Level 2"]
---

# D-257 · A person adds a second factor of their own in every edition, and an Enterprise license lets an administrator require one

*Accepted by Emil on 22 December 2026, after the red team changed it. Not built yet.*

*Amended on 27 December 2026 ([#2942](https://github.com/EmpoweredHouse/eh-os/issues/2942)):* "Not
built yet" and "Nothing is built yet" no longer hold. A person's own second factors, the codes that
stand in for a mailbox, the removals and the command on the server are built and released in EHOS
0.48.0 and 0.49.0. The requirement is built with
[#2952](https://github.com/EmpoweredHouse/eh-os/issues/2952). The plan
[a-second-factor-at-sign-in.md](../plans/a-second-factor-at-sign-in.md) says what is left.

*Amended on 28 December 2026 (the user's decision of 27 December 2026 on
[#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)):* after the last Enterprise license
that names `required_second_factor` ends, the requirement no longer stays complete. It covers only
the people whose accounts existed at that end, a day not reached by then does not start, and a
renewal covers everyone again with 7 days for the people it adds. "Community and Enterprise" and
"Confirmation" say it in full.

## In short

A person signs in to EHOS with a password or a mailed link. Whoever steals that password can open
every application that the person uses. A clinic, for example, needs more than a password for its
staff, and codes sent by SMS arrive late and cost money. Under this decision, each person can add a
second factor. It is a code from an app on their phone, or a passkey, such as a fingerprint on a
laptop. This is free in every edition. With an Enterprise license, an administrator can also require
one of everyone from a date. The person always connects their own phone or passkey. A people
manager can only remove it, for example after a lost phone.

## Context and problem statement

EHOS is where people sign in to every application of an installation
([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)), so one stolen password
reaches everything its person may do. [D-24](0024-identity-issued-by-ehos.md) left multi-factor
authentication (MFA) to a record of its own, D-64 called its sign-in "a stronger argument" for it,
and point 4 of [#673](https://github.com/EmpoweredHouse/eh-os/issues/673) asks for a second factor
for applications whose data needs more than a password. A clinic whose staff would sign in through
EHOS now needs one. It used codes by SMS before, which came slowly and were paid for one by one.

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
already gives a direction: the Community edition (CE) has "EHOS's own accounts, with multi-factor
authentication when it is built". It leaves the exact line to the feature's record, and asks a
record that puts a protecting control in the Enterprise edition (EE) to say why.

This record settles which second factors EHOS accepts, where a sign-in asks for one, who adds,
requires and removes one, and what is in CE and in EE. It is about people in EHOS. An account that
an application keeps for someone who comes to it by themselves
([D-242](0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md))
is not covered.

## Decision drivers

1. **No way in goes around it.** A person who has a second factor is asked for it on every path
   that starts a session, a mailed link included: a mailbox alone is one factor.
2. **Only the person holds their factor.** Nobody else, an administrator included, sees what would
   let them sign in as that person.
3. **Staff on mixed computers can use it**: a laptop with a fingerprint reader, a company's Windows
   computer, a workstation several people share, and a person with no smartphone for work.
4. **Any person can protect their own account**, whatever their company pays (D-212: a control only
   EE can turn on "would leave CE unsafe").
5. **A lost phone, or someone else's wrong codes, does not lock a person, or an installation, out for good.**
6. **A license that lapses never weakens a control that already holds** (D-212).

## Considered options

Which second factors:

1. **Codes from an app (TOTP) and passkeys, the person's choice**
2. Codes from an app alone
3. Passkeys alone
4. Codes by SMS or by mail

Whom an administrator can require one of:

1. **Everyone, or nobody**
2. The people who hold roles the administrator names
3. The people with wide access: a role at the whole platform, or access to production data

What adds the first factor:

1. **A sign-in, and a link sent to the person's mailbox**
2. A sign-in alone

Where the line between the editions runs:

1. **A person's own second factor in CE; the requirement in EE**
2. All of it in CE
3. All of it in EE

## Decision outcome

Chosen: for the factors, **"Codes from an app and passkeys, the person's choice"**, because no single one
suits every computer in driver 3, and for the editions, **"A person's own second factor in CE; the
requirement in EE"**, because it keeps driver 4 and sells what an organization adds: one rule over
all its people. For the requirement, **"Everyone, or nobody"**, because it is one switch that a
person cannot fall out of by a change of roles. For the first factor, **"A sign-in, and a link sent
to the person's mailbox"**, because a password alone must not add what protects against a stolen
password. The user chose all four on 22 December 2026.

### The factors

- **A code from an app** is a TOTP ([RFC 6238](https://www.rfc-editor.org/rfc/rfc6238)): six digits,
  30 seconds, SHA-1, which common authenticator apps support. EHOS accepts the code of the current
  30 seconds and of the 30 before, and never the same code twice.
- **A passkey** is a WebAuthn credential bound to the console's address, made with user
  verification required: the device asks for a fingerprint, a face or a PIN. It is two factors in
  one gesture, so it signs a person in **without a password and without a code**. A USB security key
  that verifies its user is a passkey too.
- **Ten recovery codes**, each used once, are shown once when a person adds their first factor,
  whichever kind it is. EHOS keeps only their hashes. A recovery code stands in for the second
  factor after a password or a link. Making new ones ends the old ones.
- A person can have several factors, and names each one. The data model holds a factor's kind, so a
  later kind is a new value and not a new model.
- **Libraries**, rather than code of our own: `nimble_totp` for the codes, `wax_` to verify
  passkeys, `eqrcode` for the QR code and `cloak_ecto` to encrypt a secret in its column. The
  browser's side of a passkey is a small hook over the browser's own WebAuthn functions. "Libraries
  compared" below says what else was looked at.
- **A TOTP secret has to be read back** to check a code, so it cannot be hashed like a password. It
  is encrypted in EHOS's database with a key that is a Secret of the cluster, as the keys that sign
  credentials are ([D-33](0033-credential-format-and-keys.md)), so a copy of the database alone gives
  no codes. The key is its own, not the one that signs sessions, whose rotation would end every
  factor. A passkey leaves only a public key in EHOS.

### Where a sign-in asks

- **After the first factor and before any session exists**, on every path: a password, a sign-in
  link, a reset link, an invitation link, and the page that asks a signed-in person to sign in again.
  Until the second factor is given, the browser holds only a short-lived mark of who passed the first
  one, which opens nothing. Only then does EHOS use a mailed link up, set the new password of a reset
  ([D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md)),
  and record the sign-in as allowed.
- **A session records its factors**: the kind of the first, the kind of the second or none, and when
  the second was given. A code for an application and its refresh tokens carry the same, so a renewal
  can be decided from it. A new sign-in and the reissue of a session are two functions: the first
  takes a proof that only the check of the factors makes, and the second takes a live session and
  copies its person and factors. A path with no live session cannot call itself a reissue.
  A change of password ends the session it is made in and starts one. It is a reissue: it reads the
  factors and the time of the sign-in before it ends the old session, and keeps both, so it does not
  count as a new sign-in.
- **`ehosctl` and an AI assistant's client** sign in on the same page, so they need no change of
  their own. [D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)
  and [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)
  accept only a password typed on that page for that request. This record amends both: a password
  with its second factor counts, and so does a passkey used there. A mailed link still does not.
- **Every new sign-in asks.** There is no "remember this device". A session that is still valid is
  not asked again. For applications,
  [D-113](0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)
  limits that. The console's 14 days do not today: a session older than 7 days is reissued for 14
  more, without end. This record ends a console session **14 days after its sign-in**, for everyone,
  or at the installation's absolute limit for applications where that is longer, so an installation
  that allows 30 days there keeps them. Pages of the console left open close at that end too.
- **Wrong codes are limited** for each person and each kind of first factor to 10 in 15 minutes, as
  passwords are, and the person gets mail when the limit is reached. So a thief who has the password
  and tries codes does not use up the owner's attempts after a reset link, and the owner can still
  set a new password. Recovery codes have the same limits in a count of their own, also one for each
  kind of first factor, and a passkey is not limited. The counts are kept on each node, as those of
  passwords are. A limit that starts again every 15 minutes would still let a patient thief guess
  six digits within a year or two. So 100 wrong codes in a row after one kind of first factor,
  counted in the database, stop codes from an app after that kind. A correct code, a new password, a
  sign-in with a recovery code or a passkey, or a removal starts the count again, and a holder of
  `ehos.people.manage` can do so without a removal. After a password and a correct code, EHOS has
  the person set a new password when more than 10 wrong codes came since their last sign-in. The
  last code accepted and the recovery codes used are kept in the database, so no node accepts one
  twice.
- **A second factor that is refused is recorded**, with the person and never the code, within a bound,
  as a refused password is. A wrong code after a correct password is the clearest sign of a stolen
  password.
- An agent, a workload and a pipeline never sign in this way, and nothing changes for them.

### Who adds, requires and removes

| Action | Who | Edition | Where |
| --- | --- | --- | --- |
| Add a factor, name it, make new recovery codes | the person alone | CE | console: it needs a browser, or shows a secret |
| Remove one's own factor | the person, but not the last one once a date for the requirement is set | CE | console: it needs a recent sign-in |
| See who has a second factor, never its secret | a holder of `ehos.people.read` | CE | console, API, `ehosctl` |
| Remove all factors of another person | a holder of `ehos.people.manage` | CE | console, API, `ehosctl` |
| Start another person's count of wrong codes again | a holder of `ehos.people.manage` | CE | console, API, `ehosctl` |
| Require a second factor of everyone, or bring its date forward | an administrator of the platform | EE | console, API, `ehosctl` |
| Turn the requirement off, or put its date back | an administrator of the platform | CE | console, API, `ehosctl` |

- **The first factor needs the mailbox too.** A person who signed in with a password also opens a
  link that EHOS mails them. The set-up goes on in the browser that opens the link. Opening it
  approves nothing in another browser, and changes nothing until the person submits the page. A
  person who signed in with a link that EHOS **mailed** has shown the mailbox already. Where the
  installation sends no mail, a holder of `ehos.people.manage` gives the person a code that works once
  and expires, and a link that someone handed over does not replace it. The same holds after a removal.
  *Amended on 25 December 2026 ([#2922](https://github.com/EmpoweredHouse/eh-os/issues/2922), the
  user's decision on [#2913](https://github.com/EmpoweredHouse/eh-os/issues/2913)):* a sign-in does
  not show the mailbox for a first factor, with a password or with a link that EHOS mailed. Only two
  things show it, each once: a link that EHOS mails to the person for this purpose, or a code as
  above. That code is a people manager's where EHOS sends no mail, or the one that the command on the
  server prints. So a sign-in link that someone forwarded cannot add a factor and lock its owner out.
  The link for a first factor is bound to the person, not to the browser that asked for it. A person
  who forwards that link too lets its holder add a factor. The cost is one more mail, for the first
  factor only. `test/ehos/accounts/own_second_factors_test.exs`, "with a session signed in with a
  link alone, is refused", holds the refusal.
  *Amended on 27 December 2026 (the user's decision on
  [#2943](https://github.com/EmpoweredHouse/eh-os/issues/2943)):* the link for a first factor works
  only in the browser session that asked for it, not in any browser signed in as the person. Another
  session refuses it, does not use it up, and tells the person to open it in the browser that asked
  or to ask for a new link there. The session is its sign-in: a renewal of the session, and a sign-in
  again by the person over their own session that opens the console, keep the link working. A new
  session does not, nor a sign-in again from a session that the requirement leaves only the page
  that adds a factor: the person asks for a new link there. So a link that the person asks for, and
  that someone else holds, adds no factor in that other person's browser. A link mailed before an
  installation takes this change works nowhere, and the person asks for a new one. A code from a
  people manager or from the command on the server stays as above. What stays open: someone signed in
  as the person with a forwarded mail, who asks for the link in their own browser and is forwarded
  that mail too, adds a factor. Refusing the link to a session signed in with a mailed link does not
  close it, since the holder of the mail can set a password and sign in with it; the user decided on
  28 December 2026 against that cost. What limits it: the mail says to open the link only in the
  browser that asked, and not to open it if the person did not ask; EHOS mails the person when a
  factor is added; a people manager can remove the factors.
  `test/ehos/accounts/own_second_factors_test.exs`, "with the link asked for in another session of
  the person, is refused and leaves the link to that session", holds the refusal.
- **A change of email address is confirmed from both mailboxes**, the old one and the new one. Today
  the new one is enough, so a thief with the password could first make the mailbox theirs. A person
  who has lost the old mailbox uses a code from a people manager instead.
- **A person's change to their own factors** needs a recent sign-in, with the second factor if they
  have one. It ends their other sessions, as a new password does.
- **An administrator never adds a factor for someone**: they would see the QR code, and could make
  that person's codes from then on.
- **After a removal by someone else**, the person's sessions end, and their password alone opens
  nothing, since a thief who has it may have caused the removal. They set a new password first, with
  a reset link, or, where there is no mail, with the old password and the code from a people
  manager. Then they add a new second factor. Nobody removes their own factors this way. The factors
  of a person who administers the whole platform are removed only by another such administrator, and
  the same holds for each code that replaces a mailbox, and for starting the count of wrong codes
  again.
- **The only administrator** has nobody to give them that code where there is no mail, or to remove
  their factors. They need a new release command, run on the server by the installation
  administrator. The command works for any person, as today's command that prints an invitation
  does. It removes any factors, ends the sessions and prints a sign-in link that also lets them add
  a first factor.
  *Amended on 27 December 2026 ([#2942](https://github.com/EmpoweredHouse/eh-os/issues/2942)):* the
  command prints two things: a link that resets the password, and, apart from it, a code that
  stands in for the mailbox, as the amendment of 25 December 2026 asks. The link alone does not let
  the person add a first factor (`Ehos.Release.reset_second_factor/1`).
  [D-208](0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md)
  says how a company reaches the server when no installation administrator is left either.
- **Each of these is an audit record, and mail to the person.** The mail names the change and never
  holds a secret. Where there is no mail, the console says it at the person's next sign-in. The
  record of a sign-in names the factors used.

### The requirement

- An installation is in one of two settings: **voluntary**, which is the default, or **required of
  everyone**, which is every person in EHOS: staff, and also a client whom the company invited
  ([D-242](0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)).
- It says "a second factor", never which kind.
- **It starts on a date** the administrator gives. Until then, EHOS asks each person
  who has no factor to add one, by mail and at each sign-in, also one that goes on to an application,
  and the person can choose to do it later. The administrator sees who has none, and cannot set a date
  before they have a factor themselves. This way a whole reception desk does not
  set up its phones on one Monday morning.
- **From that date**, a person with no factor is taken from the sign-in to the page that adds one,
  and gets no session, no code for an application and no renewal until they do. A sign-in made
  before that date without a second factor is refused in the console, whose open pages close, and at
  its next renewal for an application or a terminal.

### Community and Enterprise

- The feature in a license is `required_second_factor`, with the label "Required second factor". It
  is checked with `Ehos.Licensing.require/1` where an administrator turns the requirement on or
  brings its date forward, and shows as
  [D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
  says while it is off.
- **Why a control that protects is in EE.** CE is not left unsafe: every person can have the same
  factors, at no cost, and an administrator sees who has none. What EE adds is that nobody can
  decline.
- **When the EE license lapses, the requirement stays in force**, also for a person who joins later
  and for a start date not reached yet, since it narrows access (D-212). An administrator can turn it
  off. To turn it on again needs a license.
  *Amended on 28 December 2026 (the user's decision of 27 December 2026 on
  [#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)):* a complete requirement after a
  lapse gave a company no reason to renew: it could buy one license, turn the requirement on, and
  keep it. The requirement now ends partly. A lapse is D-247's: the `exp` of the last EE license
  that names the feature, or the moment the installation stores its revocation. A gap before a
  license bought ahead is no lapse (D-212).
  - If the date had come by the lapse, the requirement stays in force for each person whose
    account existed then (made before that second). They still cannot remove their last factor. No
    person loses a protection they had, so D-212's rule holds.
  - A person who joins after the lapse is not covered: they sign in without a second factor, are
    neither mailed nor reminded, and can add one of their own, and remove it. The console and
    `ehosctl` say how many people the requirement does not cover, and why.
  - A date not reached by the lapse does not start: the requirement covers nobody.
  - A renewal, a write of licenses that brings the end of the cover back into the future, covers
    everyone again. Each person it adds, whose account existed at the renewal and whom the
    requirement did not cover at the lapse, needs a factor from 7 days after the day of the
    renewal, or from the date if later, with the mail and the reminder a new date gives.
  - Turning the requirement off, or putting the date back, needs no license, as before. A date
    put back after the lapse moves the date of the people the requirement covers, and covers
    nobody else, nor fewer people: whom it covers follows the date as it stood at the lapse (the
    user's decision of 29 December 2026). Otherwise putting the date back after a lapse would
    release everyone, as a date not reached by the lapse covers nobody.

  The end is known ahead from the stored licenses, so the answer follows the clock alone, never
  when a page opens or a job runs. What this gives up: an account made after a lapse can be less
  protected than the others, and a company where few people join loses little if it does not
  renew. Rejected: the requirement complete (no reason to renew), and the requirement off at the
  lapse (a late invoice would weaken sign-in for the whole company, against D-212). How it is
  built is on #2961.
- The requirement may move to CE later; D-212 allows that direction and forbids the other. So a
  person's own second factor, once released in CE, can never become paid.

### The order of the work

1. The codes from an app, the recovery codes, and the removal by an administrator. From here a
   clinic's staff can add a second factor of their own.
2. Passkeys, USB security keys included.
3. The requirement. It comes last so that a person with no smartphone has a factor to use on the day
   it starts. It also needs the parts of D-247 that are not built yet, `Ehos.Licensing.require/1`
   among them.

The plan that follows this record gives the steps.

### Not decided here

- A sign-out after inactivity that depends on the role, and the next person at a shared workstation:
  points 1 to 3 of #673. A second factor does not solve them, because it is asked at a sign-in and
  not when a person walks away.
- A requirement set by one application, or for one role, which is what point 4 of #673 asks in full.
- Sign-in through a company's identity provider, which brings that provider's own MFA.

### Consequences

- Good, because a stolen password, or a stolen mailbox, no longer opens an account that has a second
  factor, in any application, with no change to the applications.
- Good, because a passkey is also faster than a password, and a false page cannot use it: the browser
  offers it only at the console's address.
- Good, because codes from an app cost nothing for each sign-in and need no network on the phone.
- Bad, because a code from an app can be phished: a false page can pass it on while EHOS accepts it,
  up to a minute. A recovery code can be too, so a person with a passkey can still be tricked into
  one. The browser never asks for either where a passkey is used. A requirement for passkeys only
  would be a later decision.
- Bad, because the mailbox stays the root of an account that has no second factor yet: whoever holds
  it can set a new password and add a factor of their own. Mitigated once a factor exists, since a
  reset then asks for it.
- Bad, because a passkey on a computer where several people share one account of the operating system
  opens for each of them who knows its PIN, with no password of EHOS, and EHOS cannot tell. The user
  accepted this risk on 22 December 2026. Mitigated: the page that adds a passkey says not to add one
  on a shared account, and names a personal USB security key instead.
- Bad, because a requirement of everyone also covers clients the company invited, who may open one
  application a few times a month from a phone. A company that wants it of its staff alone cannot say
  so. The user accepted this on 22 December 2026; a requirement by role is the way out.
- Bad, because people who use the console every day sign in again every two weeks.
- Bad, because on an installation without mail, a people manager who hands over an invitation link can
  open it themselves, and with a code of their own add a factor for a person who has not joined yet.
  They can sign in as that person with the same link today. Mitigated: each step is recorded.
- Bad, because a person who changes their email address needs the old mailbox, or a people manager.
- Bad, because whoever holds `ehos.people.manage` can bring a person back to one factor. Mitigated:
  they do not gain that person's password or mailbox, they cannot do it to an administrator of the
  platform, and the removal is recorded and told to the person.
- Bad, because a CE company can ask its people for a second factor but cannot make them. Accepted: it
  is what EE sells here, and critics of paid basic security may say so. The administrator's list of
  who has none is the answer CE has.
- Bad, because passkeys stop working when the console's address changes. Mitigated: recovery codes
  and codes from an app do not depend on the address, and the guide to a change of address must say
  so.
- Bad, because a person whose factors were removed sets a new password too, also after an ordinary lost
  phone.
- Bad, because recovery and lost phones become support work of the company's administrators.
- Bad, because the key that encrypts TOTP secrets is one more secret to back up. Without it, a
  restored database refuses every code from an app, and people need recovery codes or a removal.
- Neutral: whoever holds the cluster can still act as any person
  ([Authority](../architecture/authority.md)). A second factor does not change that.

### Confirmation

Nothing is built yet. The steps must write these tests, tagged `D-257`:

- A test for each path that starts a session, which fails if a person with a second factor gets a
  session, an application's code or a new password without it. A new path must fail it until it asks:
  the check sits where a session token is made, not in each form.
- A session reissued on day 8 is refused on day 15, and a reissue keeps the factors of its session.
- A code used twice is refused, on another node too; so is a code older than the 30 seconds before
  the current ones; the limit on wrong codes holds, and wrong codes after a password leave a reset
  link usable.
- A password alone does not add a first factor: not with mail, not without it, and not after a change
  of address, which the new mailbox alone does not confirm. Opening the link in one browser adds
  nothing in another.
- A change of password keeps the factors and the time of the sign-in.
- After 100 wrong codes in a row, a correct code is refused too, until the count starts again, and a
  people manager can start it with the factors kept.
- After a removal, the old password alone opens nothing, with mail and without it.
- An open page of the console closes when its session ends, by its age or by the requirement's date.
- A refused second factor leaves an audit record without the code.
- A recovery code works once, and new ones end the old ones.
- A removal ends the person's sessions and terminals, and is refused to a people manager when the
  person administers the platform.
- With mail off, the only administrator has lost phone and recovery codes: the release command lets
  them in, and they add a new factor.
- `ehosctl`'s sign-in is refused after a mailed link and accepted after a passkey.
- No console page, API answer, log line or audit record holds a TOTP secret or a recovery code after
  they were first shown.
- With the requirement on, a person with no factor gets only the page that adds one, and a
  sign-in from before the date ends at its next renewal.
- With a lapsed license, the requirement still refuses, also a person who joined after the lapse, and
  a date not reached yet still starts it; it can be turned off, and turning it on is
  refused as `enterprise_required`.
  *Amended on 28 December 2026 ([#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)):*
  with a lapsed license, the requirement refuses each person whose account existed at the lapse and
  nobody who joined after it, an account made in the second of the lapse included; a date not
  reached by then does not start; a revocation, a gap before a license bought ahead, the revocation
  of that license before it starts, a renewal and a second lapse each give the answer above, before
  any job runs; a date put back after the lapse moves the date of the people it covers and releases
  none; it can be turned off, and turning it on is refused as `enterprise_required`.
  `test/ehos/accounts/second_factor_cover_test.exs` holds it.
- Each removal and each change of the requirement leaves an audit record
  ([FM-21](../TESTING.md#authority) for the refusals).

## Pros and cons of the options

### Codes from an app and passkeys, the person's choice

- Good, because each computer in driver 3 has a factor that works on it.
- Bad, because it is two mechanisms to build, test and explain.

### Codes from an app alone

- Good, because it is the smallest thing that meets the clinic's need, and works on any computer.
- Bad, because it can be phished, and it needs a phone or a password manager that makes codes.

### Passkeys alone

- Good, because it is the strongest and the fastest.
- Bad, because a workstation where several people share one account of the operating system suits it
  badly, and some companies' Windows computers do not allow Windows Hello.

### Codes by SMS or by mail

- Good, because a person needs no app and no setup.
- Bad, because an SMS costs money each time, arrives late, needs a gateway outside the installation,
  and is lost to whoever takes over the phone number. This is what the clinic wants to leave.
- Bad, because a code by mail adds nothing to a sign-in link: both prove the same mailbox.

### A person's own second factor in CE; the requirement in EE

- Good, because it keeps D-212's direction for CE and gives EE a feature an organization understands.
- Bad, because most of the work is in CE, and only the smaller part is paid for.

### All of it in CE

- Good, because it is the clearest promise, and no one can call basic security a paid extra.
- Bad, because EE gets nothing from it. The founders can still choose it later.

### All of it in EE

- Good, because it is one check of the license and one message.
- Bad, because a person in CE could not protect their own account, which D-212 warns
  of, and it goes against D-212's table.

### Everyone, or nobody

- Good, because it is one switch, and nobody drops out of it when a role changes.
- Bad, because it covers invited clients too.

### The people who hold roles the administrator names

- Good, because staff can be covered and clients left out.
- Bad, because it is more to build and to explain, and a role that nobody named is a gap.

### The people with wide access

- Bad, because access to production data is a binding that ends on its own, within 7 days unless the
  installation allows longer
  ([D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)),
  so a person would be covered one day and not the next.

### A sign-in, and a link sent to the person's mailbox

- Good, because a thief who has only the password cannot add a factor and shut the owner out.
- Bad, because it is one more step, and an installation without mail needs a people manager for it.

### A sign-in alone

- Good, because it is the shortest way to a second factor.
- Bad, because whoever steals a password first owns the account for good, until an administrator acts.

## Libraries compared

Read on hex.pm and GitHub on 22 December 2026.

| Library | For | Verdict |
| --- | --- | --- |
| `nimble_totp` 1.0.0 | codes | Used. From Dashbit, no dependencies, 736,000 recent downloads. It refuses a used code (`since`) |
| `wax_` 0.7.2 | passkeys | Used. 516,000 recent downloads. Its README says that it passes the 170 tests of the official suite, and that no independent specialist has reviewed it |
| `eqrcode` 0.3.0 | the QR code | Used. It draws an SVG on the server, so no secret goes to another service |
| `cloak_ecto` 1.3.0 | encrypting the secret | Used. 1.08 million recent downloads. An Ecto type over `cloak` |
| `webauthn_components` 0.11.3 | passkeys in LiveView | Not now: it needs LiveView 1.2, and EHOS has 1.1 |
| `sigra` 1.20.0, `ithibati` 0.11.0 | complete sign-in with factors | Not used: both began in 2026 and have few users, and `sigra` brings sessions of its own |
| `ash_authentication`, `pow` | complete sign-in | Not used: the first needs Ash, and each would replace the sign-in EHOS has (D-24) |

## More information

Decided in a conversation with the user on 21 and 22 December 2026. It answers point 4 of
[#673](https://github.com/EmpoweredHouse/eh-os/issues/673) in part: a second factor exists, but one
application cannot require it. It amends D-89 and D-214 in what counts
as a sign-in typed for a terminal or an assistant, and draws the line D-212 left open; each of those
records, and D-163, has a note that names this one. The red team ran on it on 22 December
2026, one round, and changed the first factor, the session, the limits, the requirement and the order
of the work. [The research on editions](../research/open-core-editions.md)
shows how sign-in through a company's provider is priced elsewhere. It did not look at second factors.

Revisit when a customer needs passkeys only, when a company needs the requirement for some roles or one
application, or when sign-in through a company's identity provider is built.
