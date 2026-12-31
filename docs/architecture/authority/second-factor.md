# A second factor at sign-in

<!-- generated: concept second-factor -->

**Maturity:** [Building](../../plans/a-second-factor-at-sign-in.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)

<!-- /generated -->

A person who has a second factor proves who they are with two things, so that a stolen password or a
stolen mailbox alone does not sign anyone in as them. EHOS signs people in to every application, so
one second factor protects them all, and no application changes for it.

Every way in asks a person who has a second factor for it, before any session exists: a password,
a sign-in link, a reset link, an invitation link, the page that asks a signed-in person to sign in
again, and the sign-in of an application, a terminal and an AI assistant
([`second_factor_paths_test.exs`](../../../test/ehos_web/second_factor_paths_test.exs)). After a
password, the browser keeps only a mark of it for 10 minutes, which opens nothing. A link is used
only once its code is accepted. The start of a session refuses a sign-in without a second factor
for a person who has one, so a way in that does not ask starts nothing, and only the check of a
code makes a proof of one. It also refuses a sign-in whose phone, passkey or recovery code the
person removed after it answered, under the same lock as the removal
([`second_factor_sign_in_test.exs`](../../../test/ehos/accounts/second_factor_sign_in_test.exs)).
A person adds a phone or a passkey on the account's page Second factor, after a recent sign-in
([`second_factors_test.exs`](../../../test/ehos_web/live/person_live/second_factors_test.exs)).
A passkey stands for the code on every way in, and alone signs a person in from the log-in page,
for a terminal too; a mailed link with a passkey still does not sign in a terminal.
An administrator of the platform can require a second factor of everyone from a day, with an
Enterprise license. Until an administrator does, a password or a mailed link alone still signs in
a person who has not added one. From the day, a session without a second factor opens only the page
that adds one, and EHOS gives it no code for an application or a terminal and renews none
([`second_factor_requirement_test.exs`](../../../test/ehos/accounts/second_factor_requirement_test.exs),
[the console's side](../../../test/ehos_web/second_factor_requirement_test.exs)). The check sits
where a session is looked up and where a code or a renewal is given, not in each page. An open page
closes at the day, as at the end of its session. After the last Enterprise license that names the
requirement ends, it covers only the people whose accounts existed then, and a day not reached by
then does not start. The licensing context writes when the cover ends into the accounts context in
each write of licenses, since the accounts context cannot read the licenses. That end is known
ahead, so the answer follows the clock, not a job
([`second_factor_cover_test.exs`](../../../test/ehos/accounts/second_factor_cover_test.exs)).

Other parts run too. A change of email address waits for a link from the old mailbox and a link
from the new one ([`email_change_test.exs`](../../../test/ehos/accounts/email_change_test.exs)), so
a stolen password cannot move the mailbox first. A change of password in the settings asks for the
current password of a person who has one, so a session that a forwarded sign-in link opened does
not change it. A person who has none sets a first one without it. EHOS mails the person after each
new password, where it sends mail
([`password_change_test.exs`](../../../test/ehos/accounts/password_change_test.exs)). A console session keeps the factors the person
gave, and a code or a renewal for an application or a terminal carries the same. The session ends a
fixed time after its sign-in, whatever its reissues, and its open pages close then
([`person_auth_test.exs`](../../../test/ehos_web/person_auth_test.exs), "the end of a session").
EHOS keeps the secret of a phone encrypted with a key of its own. A code is accepted once, on every
node, wrong codes are limited, and a recovery code works once
([`second_factor_test.exs`](../../../test/ehos/accounts/second_factor_test.exs)). A passkey is
accepted only with user verification, at the console's address, as the answer to a challenge that
works once on any node, and with a signature count that grows, or that stays 0 for a passkey that
counts nothing; EHOS keeps its public key and no secret ([`passkey_test.exs`](../../../test/ehos/accounts/passkey_test.exs), on answers that a
browser's authenticator gave).

After a lost phone, a person who manages people removes the person's factors, and their sessions
end. Their old password alone then starts no session, with mail or without it, until they set a new
one ([`second_factor_recovery_test.exs`](../../../test/ehos_web/second_factor_recovery_test.exs)).
A command on the server does the same for any person, so the only administrator gets back in
without mail ([`release_second_factor_test.exs`](../../../test/ehos/release_second_factor_test.exs)).
Without mail, the console tells the person of a change to their factors at their next sign-in.

## What counts as one

A person chooses between a code from an app on their phone and a passkey, and may have both
([D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)).
A passkey stands for the password as well, and the browser offers it only at the console's own
address, so a false page cannot use it. A code from an app can be passed on by a false page.
Recovery codes stand in when a phone is lost. For the same reason, a change of the console's
address ends every passkey, and each person adds a new one at the new address.

EHOS must read the secret of a phone back to check a code, so it cannot keep only a hash of it. It
keeps the secret encrypted with a key of its own, which only the governance plane's server is
given. A copy of EHOS's database alone then gives nobody the codes, and a restore without the key
refuses them all. EHOS keeps only the hashes of recovery codes, which do not depend on that key.
While the key in use cannot read the phone added last, EHOS adds no phone under it, and the server
says as it starts how many phones its key does not read. This keeps the secrets of one database
under one key while the servers of an installation share one key. The chart makes no new key while
the governance plane runs with one. An upgrade stops when the secret that the chart made for the key
is gone ([`second_factor_key_test.yaml`](../../../deploy/charts/ehos/tests/second_factor_key_test.yaml)).
A render without the cluster, or an install after an uninstall, cannot see that a key was lost. The
chart does not check a secret that the installation supplies.

## Where it is asked

EHOS asks after the first proof and before any session exists, whichever way the person came: a
password, a sign-in link, a reset link or an invitation. `ehosctl` and an AI assistant sign in on the
same page. A session keeps which factors were given, and what an application or a terminal renews
from it carries the same. The console's session ends a fixed time after the sign-in, so the question
comes back. A second factor that is refused is recorded, with the person and never the code. At the
limit of wrong codes, EHOS mails the person. Someone else may know the password after more than 10
wrong codes since a correct code or a new password: then the person sets a new password with the
correct code.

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
- **An administrator of the platform** can require a second factor of everyone, from a date, once
  they have one of their own. This needs an Enterprise license to turn on or to bring the date
  earlier. When the license lapses, the requirement stays in force for the people it covered then,
  and covers nobody who joins later until a new license, which gives each person it adds at least
  7 days. Turning it off or moving the date later needs no license; after a lapse, a later date
  moves the date of the people it covers and releases none. While a date is set, nobody
  whom it covers removes their last factor. While the license is in force, the requirement applies
  to everyone or nobody. The database traces each change of the date kept at a lapse, of each
  renewal, of when the cover ends, and of the stored licenses that say when the license ends, as
  it traces each change of the date ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)). A renewal, and each write of
  licenses or of the cover's end that no person makes, is a decision of EHOS itself in the audit
  record. Everything else here is in every
  edition.

## What it does not protect against

- The installation administrator can still sign in from the server as any person not disabled, once
  a command there has removed that person's factors, and a compromised governance plane can still act as anyone
  ([the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).
- Whoever can write to the governance database can remove a person's factors, or add one, without
  the key. The key protects the secrets of phones in a copy of the database, not from a write to it.
- Until a person has a factor, whoever holds their mailbox can add one. Without mail, so can a person
  who manages people, since the code they give the person adds it. The link that EHOS mails for a
  first factor works only in the session that asked for it. Someone signed in as the person with a
  forwarded mail, who asks for the link and is forwarded it too, still adds a factor. EHOS then mails
  the person, and a person who manages people can remove the factor.
- Where several people share one account of a computer's operating system, a passkey kept there opens
  for each of them.
- It is asked at sign-in, not when a person walks away from a shared workstation
  ([#673](https://github.com/EmpoweredHouse/eh-os/issues/673)).
- An account that an application keeps for a person who came to it by themselves is not covered.
