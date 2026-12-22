---
status: proposed
date: 2026-12-22
decision-makers: []
consulted: [D-24, D-35, D-47, D-64, D-89, D-113, D-163, D-203, D-208, D-212, D-214, D-242, D-247, "RFC 6238", "WebAuthn Level 2"]
---

# D-257 · A person adds a second factor of their own in every edition, and an Enterprise license lets an administrator require one

## In short

A person signs in to EHOS with a password or a mailed link. Whoever steals that password can open
every application that the person uses. A clinic, for example, needs more than a password for its
staff, and codes sent by SMS arrive late and cost money. Under this decision, each person can add a
second factor. It is a code from an app on their phone, or a passkey, such as a fingerprint on a
laptop. This is free in every edition. With an Enterprise license, an administrator can also require
a second factor from a date. The person always connects their own phone or passkey. An administrator
can only remove it, for example after a lost phone.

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
5. **A lost phone does not lock a person, or an installation, out for good.**
6. **A license that lapses never weakens a control that already holds** (D-212).

## Considered options

Which second factors:

1. **Codes from an app (TOTP) and passkeys, the person's choice**
2. Codes from an app alone
3. Passkeys alone
4. Codes by SMS or by mail

Where the line between the editions runs:

1. **A person's own second factor in CE; the requirement in EE**
2. All of it in CE
3. All of it in EE

## Decision outcome

Chosen: for the factors, **"Codes from an app and passkeys, the person's choice"**, because no single one
suits every computer in driver 3, and for the editions, **"A person's own second factor in CE; the
requirement in EE"**, because it keeps driver 4 and sells what an organization adds: one rule over
all its people. The user chose both on 22 December 2026.

### The factors

- **A code from an app** is a TOTP ([RFC 6238](https://www.rfc-editor.org/rfc/rfc6238)): six digits,
  30 seconds, SHA-1, which common authenticator apps support. EHOS accepts the code of the current
  30 seconds and of the 30 before, and never the same code twice.
- **A passkey** is a WebAuthn credential bound to the console's address, made with user
  verification required: the device asks for a fingerprint, a face or a PIN. It is two factors in
  one gesture, so it signs a person in **without a password and without a code**. A USB security key
  that verifies its user is a passkey too.
- **Ten recovery codes**, each used once, are shown once when a person adds their first factor. EHOS
  keeps only their hashes. A recovery code stands in for a code from an app. Making new ones ends the
  old ones.
- A person can have several factors, and names each one. The data model holds a factor's kind, so a
  later kind is a new value and not a new model.
- **Libraries:** `nimble_totp` for the codes, `wax_` for WebAuthn, `eqrcode` for the QR code. EHOS
  writes none of the three itself.
- **A TOTP secret has to be read back** to check a code, so it cannot be hashed like a password. It
  is encrypted in EHOS's database with a key that is a Secret of the cluster, as the keys that sign
  credentials are ([D-33](0033-credential-format-and-keys.md)), so a copy of the database alone gives
  no codes. The key is its own, not the one that signs sessions, whose rotation would end every
  factor. A passkey leaves only a public key in EHOS.

### Where a sign-in asks

- **After the first factor and before any session exists**, on every path: a password, a sign-in
  link, a reset link, and the page that asks a signed-in person to sign in again. Until the second
  factor is given, the browser holds only a short-lived mark of who passed the first one, which opens
  nothing. A reset link ([D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md))
  asks for it **before** it sets the new password.
- **`ehosctl` and an AI assistant's client** sign in on the same page, so they need no change of
  their own. [D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)
  and [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)
  accept only a password typed on that page for that request. This record amends both: a password
  with its second factor counts, and so does a passkey used there. A mailed link still does not.
- **Every new sign-in asks.** There is no "remember this device". A session that is still valid is
  not asked again, so how often a person is asked follows from the limits that exist
  ([D-113](0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md),
  and the console's own 14 days).
- **Wrong codes are limited** for each person, as wrong passwords are, and the person gets mail when
  the limit is reached. The limit on codes does not stop a passkey.
- An agent, a workload and a pipeline never sign in this way, and nothing changes for them.

### Who adds, requires and removes

| Action | Who | Edition |
| --- | --- | --- |
| Add a factor, name it, make new recovery codes | the person alone | CE |
| Remove one's own factor | the person, but not the last one while they are required to have one | CE |
| See who has a second factor, never its secret | a holder of `ehos.people.read` | CE |
| Remove all factors of another person | a holder of `ehos.people.manage` | CE |
| Require a second factor, or require it of more people | an administrator of the platform | EE |
| Require it of fewer people, or of nobody | an administrator of the platform | CE |

- **A person's change to their own factors** needs a recent sign-in, with the second factor if they
  have one. It ends their other sessions, as a new password does.
- **An administrator never adds a factor for someone**: they would see the QR code, and could make
  that person's codes from then on.
- **After a removal by an administrator**, the person's sessions end, and they sign in with their
  first factor and add a new second one. Nobody removes their own factors this way.
- **The last administrator who lost everything** goes the way of
  [D-208](0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md):
  the installation administrator, on the server, removes the factors with a release command.
- **Each of these is an audit record, and mail to the person.** The mail names the change and never
  holds a secret. The record of a sign-in names the factors used.

### The requirement

- An installation is in one of three settings: **voluntary**, which is the default; **required of
  people with wide access**; **required of everyone**. Wide access is a role binding at the whole
  platform that gives more than opening the console, or one that reaches the data of a production
  environment ([D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)).
- It says "a second factor", never which kind.
- **It starts on a date** the administrator gives. Until then, the console asks each person it covers
  to add a factor, and shows the administrator who has none. This way a whole reception desk does not
  set up its phones on one Monday morning.
- **From that date**, a covered person with no factor is taken from the sign-in to the page that adds
  one, and gets no session, no code for an application and no renewal until they do. A sign-in made
  before that date without a second factor is refused at its next use in the console and at its next
  renewal for an application or a terminal.

### Community and Enterprise

- The feature in a license is `required_second_factor`, with the label "Required second factor". It
  is checked with `Ehos.Licensing.require/1` where an administrator turns the requirement on or
  widens it, and shows as
  [D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
  says while it is off.
- **Why a control that protects is in EE.** CE is not left unsafe: every person can have the same
  factors, at no cost, and an administrator sees who has none. What EE adds is that nobody can
  decline.
- **When the EE license lapses, the requirement stays in force**, also for a person who joins later
  and for a start date not reached yet, since it narrows access (D-212). An administrator can turn it
  off or narrow it. To turn it on again, or widen it, needs a license.
- The requirement may move to CE later; D-212 allows that direction and forbids the other. So a
  person's own second factor, once released in CE, can never become paid.

### The order of the work

First the codes from an app with recovery codes and the removal by an administrator; then the
requirement; then passkeys. The clinic can start after the second part. The plan that follows this
record gives the steps.

### Not decided here

- A sign-out after inactivity that depends on the role, and the next person at a shared workstation:
  points 1 to 3 of #673. A second factor does not solve them, because it is asked at a sign-in and
  not when a person walks away.
- A requirement set by one application, or for one role.
- Sign-in through a company's identity provider, which brings that provider's own MFA.

### Consequences

- Good, because a stolen password, or a stolen mailbox, no longer opens an account that has a second
  factor, in any application, with no change to the applications.
- Good, because a passkey is also faster than a password, and a false page cannot use it: the browser
  offers it only at the console's address.
- Good, because codes from an app cost nothing for each sign-in and need no network on the phone.
- Bad, because a code from an app can be phished: a false page can pass it on within its 30 seconds.
  A person who has a passkey and an app can still be tricked into the code. Mitigated for a person
  who has passkeys alone. A requirement for passkeys only would be a later decision.
- Bad, because a person with only a password, whose password is stolen, can be locked out by a thief
  who adds a factor first. Mitigated: the mail tells the person at once, and an administrator removes
  the factor. Today the same thief already has the whole account.
- Bad, because whoever holds `ehos.people.manage` can bring a person back to one factor. Mitigated:
  they do not gain that person's password or mailbox, and the removal is recorded and mailed.
- Bad, because a CE company can ask its people for a second factor but cannot make them. Accepted: it
  is what EE sells here, and critics of paid basic security may say so. The administrator's list of
  who has none is the answer CE has.
- Bad, because passkeys stop working when the console's address changes. Mitigated: recovery codes
  and codes from an app do not depend on the address, and the guide to a change of address must say
  so.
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
- A code used twice is refused; so is a code older than the 30 seconds before the current ones; the
  limit on wrong codes holds.
- `ehosctl`'s sign-in is refused after a mailed link and accepted after a passkey.
- No console page, API answer, log line or audit record holds a TOTP secret or a recovery code after
  they were first shown.
- With the requirement on, a covered person with no factor gets only the page that adds one, and a
  sign-in from before the date ends at its next renewal.
- With a lapsed license, the requirement still refuses; it can be turned off, and turning it on is
  refused as `enterprise_required`.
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

## More information

Decided in a conversation with the user on 21 and 22 December 2026; it answers point 4 of
[#673](https://github.com/EmpoweredHouse/eh-os/issues/673). It amends D-89 and D-214 in what counts
as a sign-in typed for a terminal or an assistant, and draws the line D-212 left open; those records
get their note when this one is accepted. The red team has not run on it yet, and must before it is
accepted. The evidence on what other products charge for is in
[the research on editions](../research/open-core-editions.md).

Revisit when a customer needs passkeys only, when an application needs a requirement of its own, or
when sign-in through a company's identity provider is built.
