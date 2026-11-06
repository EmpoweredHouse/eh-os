---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-35 · People join EHOS by invitation only; the generated public registration is removed

*Extended by [D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md) (accepted, 6 November 2026):* a mailed invitation is a link of its own that lives 7 days and sets a password when it is used; a link handed over instead of mailed stays a 15-minute sign-in link; a password is reset through a link of its own too.

## Context and problem statement

[D-24](0024-identity-issued-by-ehos.md) keeps the flows `mix phx.gen.auth` generates "as generated
unless a change is recorded". Phoenix 1.8.14 generates a public registration page,
`/people/register`, where anyone who can reach the console creates an account with an email
address.

EHOS is a governance plane, and [D-31](0031-roles-and-the-union-credential.md) already treats
people as something an administrator manages: `ehos.people.manage` is "invite, disable and
re-enable people". There are two ways to reconcile that with the generated page.

## Decision drivers

1. Nobody gets an account the platform did not decide to give.
2. The audit record and the list of people in the console contain only people who were invited.
3. Change as little generated code as possible ([D-24](0024-identity-issued-by-ehos.md)).

## Considered options

1. **Invitation only.** Remove the registration page and its route. A person is created by an
   administrator, or by a release command for the first one, and signs in with a magic link.
2. **Open registration, as generated.** Anyone may register. Without a role binding they can do
   nothing.
3. **Registration limited to configured email domains.**

## Decision outcome

Chosen option: **"Invitation only"**, because it is the only one where driver 1 holds without
further machinery, and it removes code rather than adding it.

- The registration LiveView, its route, its test and the links to it are removed.
  `Ehos.Accounts.register_person/1` stays: invitation uses it.
- A person is invited by email. They exist unconfirmed, with no password, and confirm themselves by
  signing in with the magic link, which is the generated flow after registration. Once they exist,
  the login page sends them a new link whenever they ask.
- The first person is invited by `bin/ehos eval 'Ehos.Release.invite("…")'` in the governance
  plane. It prints a sign-in link instead of mailing one, so installing EHOS needs no mail server.
- Inviting from the console needs `ehos.people.manage` (D-31). It arrives with the people screen
  in Stage 4.
- Everything else `phx.gen.auth` generated stays as generated: magic link, optional password,
  sessions, settings and confirmation.

### Consequences

- Good, because an account exists only because someone with authority made it, and the audit
  record can say who.
- Good, because it is a deletion. The rest of the generated code is untouched.
- Bad, because every person needs an administrator to invite them. That is the intent, and
  domain-based self-service (option 3) can be added later if it is wanted.
- Bad, because the printed link expires with the generated magic-link lifetime, 15 minutes. After
  that the person asks the login page for a new one, which needs mail. Without mail, the
  administrator runs the command again.

### Confirmation

- A test that `/people/register` is not routed.
- A test that `Ehos.Release.invite/1` creates an unconfirmed person and prints a link that signs
  them in exactly once. It is also exercised end to end on k3d in Stage 4's verification.

## Pros and cons of the options

### Invitation only

- Good, because it satisfies all three drivers.
- Bad, because onboarding needs an administrator.

### Open registration, as generated

- Good, because nothing changes.
- Bad, because anyone who can reach the console adds rows to the people table and the audit
  record, and receives mail from EHOS on request, which is an abuse vector for a mail server the
  company owns.

### Registration limited to configured email domains

- Good, because colleagues join without an administrator.
- Bad, because it is new validation code in the security-sensitive path, and a domain is a weak
  proxy for "works here": contractors, shared domains and former employees whose mailbox still
  exists all pass it.

## More information

- `mix help phx.gen.auth`, the section "Mixing magic link and password registration", on why
  generated registration is careful about unconfirmed accounts.
- Revisit when a company asks for self-service sign-up, or when an upstream identity provider
  arrives. That provider would then decide who may join.
