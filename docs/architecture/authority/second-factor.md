# A second factor at sign-in

<!-- generated: concept second-factor -->

**Maturity:** [Building](../../plans/a-second-factor-at-sign-in.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)

<!-- /generated -->

A person who has a second factor proves who they are with two things, so that a stolen password or a
stolen mailbox alone does not sign anyone in as them. EHOS signs people in to every application, so
one second factor protects them all, and no application changes for it.

No second factor runs today: a password or a mailed link alone signs a person in. Two parts run. A
change of email address waits for a link from the old mailbox and a link from the new one
([`email_change_test.exs`](../../../test/ehos/accounts/email_change_test.exs)), so a stolen
password cannot move the mailbox first. A console session keeps which first factor the person gave,
and a code or a renewal for an application or a terminal carries the same. The session ends a fixed
time after its sign-in, whatever its reissues, and its open pages close then
([`person_auth_test.exs`](../../../test/ehos_web/person_auth_test.exs), "the end of a session").
EHOS can also keep the secret of a phone, encrypted with a key of its own, and check its codes:
a code is accepted once, on every node, wrong codes are limited, and a recovery code works once
([`second_factor_test.exs`](../../../test/ehos/accounts/second_factor_test.exs)). No sign-in asks
for a code yet, and no page lets a person add a phone
([the plan](../../plans/a-second-factor-at-sign-in.md)).

## What counts as one

A person chooses between a code from an app on their phone and a passkey, and may have both
([D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)).
A passkey stands for the password as well, and the browser offers it only at the console's own
address, so a false page cannot use it. A code from an app can be passed on by a false page.
Recovery codes stand in when a phone is lost.

EHOS must read the secret of a phone back to check a code, so it cannot keep only a hash of it. It
keeps the secret encrypted with a key of its own, which only the governance plane's server is
given. A copy of EHOS's database alone then gives nobody the codes, and a restore without the key
refuses them all. EHOS keeps only the hashes of recovery codes, which do not depend on that key.

## Where it is asked

EHOS asks after the first proof and before any session exists, whichever way the person came: a
password, a sign-in link, a reset link or an invitation. `ehosctl` and an AI assistant sign in on the
same page. A session keeps which factors were given, and what an application or a terminal renews
from it carries the same. The console's session ends a fixed time after the sign-in, so the question
comes back. A second factor that is refused is recorded.

## Who decides

- **The person** adds their own factor, and nobody else can, since whoever adds one could sign in as
  them. To add the first, they also open a link sent to their mailbox. A new email address is
  confirmed from the old mailbox too, so a stolen password cannot move the mailbox first. A person
  who lost the old mailbox gets a code from a person who manages people instead. Without mail, the
  same kind of code stands in for the mailbox when they add the first factor. Nobody gives such a
  code to themselves.
- **A person who manages people** can remove another person's factors, after a lost phone. The
  person then sets a new password too, so an old one that was stolen opens nothing. Only an
  administrator of the whole platform can do so for another such administrator.
- **An administrator of the platform** can require a second factor of everyone, from a date. This
  needs an Enterprise license to turn on, and stays in force when the license lapses. Everything else
  here is in every edition.

## What it does not protect against

- The installation administrator can still sign in from the server as any person not disabled, once
  a command there has removed that person's factors, and a compromised governance plane can still act as anyone
  ([the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).
- Whoever can write to the governance database can remove a person's factors, or add one, without
  the key. The key protects the secrets of phones in a copy of the database, not from a write to it.
- Until a person has a factor, whoever holds their mailbox can add one. Without mail, so can a person
  who manages people, for someone they invited who has not joined yet.
- Where several people share one account of a computer's operating system, a passkey kept there opens
  for each of them.
- It is asked at sign-in, not when a person walks away from a shared workstation
  ([#673](https://github.com/EmpoweredHouse/eh-os/issues/673)).
- An account that an application keeps for a person who came to it by themselves is not covered.
