---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: [D-07, D-35, D-64, D-80, D-82, D-112, D-140, D-160, D-212, "the licensing plan, decision 4", "ehos_license's plan, decision 3", "the red team of this record"]
---

# D-242 · A person the company lets in is a person in EHOS, and a person who comes to one application by themselves is an account of that application

## In short

Some applications serve people from outside the company. A customer registers alone, often with no
one in the company who knows them. Today the rules say that an application has no sign-in of its
own, so the developer of each such application must find an answer again. This decision gives one
rule. A person whom the company lets in is a person in EHOS, with roles. A person who comes to one
application by themselves, and acts only on what is theirs, gets an account in that application.
The application signs them in with a link sent by email. EHOS keeps no such account. A person who
never signs in is only data of the application.

## Context and problem statement

[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) made EHOS the place where
people sign in to applications, and left one question open under "Not decided here": whether a
patient or a client's customer is a principal in EHOS at all, or an actor the application holds
inside its own authority. It asked for a record in
[issue 100](https://github.com/EmpoweredHouse/eh-os/issues/100), and said that until then "an
application's own end users stay the application's". The same gap is
[G-3](../ADR.md#g-3) seen from the side of end users, and [D-07](../ADR.md#d-07)'s "delegated end
user".

On 8 October 2026 a comment on issue 100 answered part of it from the three pilots, and
[D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)
says it in bold: whoever signs in to any application is a person in EHOS, with the roles their
work needs, and someone who never signs in is the application's data
([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)
keeps outside people away from the platform's infrastructure). Self-registration, the sign-in
pages, scale and the controller of an outside person's data stayed open. The pilots' outside
people are known to the company: contractors and clients that someone invites
([D-35](0035-people-join-by-invitation.md)) or brings in through an application
([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).

The license server, `get-license.empowered.house`
([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)),
is the first application whose outside people are not known to the company. Any administrator of
any EHOS installation signs up there, enters a code and receives a license. Nobody at
EmpoweredHouse invites them. The [licensing plan](../plans/licensing.md), decision 4, gave them
accounts of the application, and `ehos_license`'s own plan, decision 3, worked out how after a red
team. Meanwhile the template every application is made from writes into each application that it
"has no login of its own", and that what a person sends never goes to the engine as a `:system`
actor. Without a record, the next application with outside people meets three answers that
disagree: the template's, D-80's and the license server's.

## Decision drivers

- A person who acts for the company, or on its processes as its staff do, is held to it by EHOS:
  one directory, role bindings, one sign-in, one audit record, disabled in one place.
- The company's directory holds the people the company lets in. A reader of the directory (D-80)
  does not page through strangers, and EHOS keeps no sign-up route
  ([D-35](0035-people-join-by-invitation.md)).
- An application that serves strangers can still be built from the template, without a change to
  EHOS for one application.
- The rule is one a developer, or a coding agent, can apply from the facts of their case, and it
  names when to stop and ask.

## Considered options

1. Everyone who signs in is a person in EHOS: outside people are invited, or brought in by an
   application, and get roles
2. An application keeps accounts of its own for people who come to it by themselves, and every
   other person who signs in is a person in EHOS
3. EHOS gets a second directory for end users, with self-registration and sign-in pages per
   application
4. No accounts for outside people: each action carries a one-time code or link and nothing more

## Decision outcome

Chosen option: **"An application keeps accounts of its own for people who come to it by
themselves, and every other person who signs in is a person in EHOS"**, because it keeps EHOS's
directory and authority for the people the company lets in, and needs nothing EHOS does not
already give an application.

This narrows D-80's sentence "whoever signs in to any application is a person in EHOS" to the
people the company lets in. An account is not a principal of EHOS: the principal that acts is the
application's own `:system` actor, which the application authenticates the account for. So D-07's
rule that every principal reaches an operation through the same authorization decision, and the
property that a principal is authenticated and never asserted, hold for EHOS's principals as
before; inside the application, the context function that checks the account's session is where
the account's authority is decided.

### Which case a person is

Ask three questions in order. The first answer that fits decides.

1. **Does the person never sign in?** A patient whose visits the staff record, a customer whose
   order a clerk types. They are **data of the application**: fields of its contracts, marked as
   personal data where they are.
2. **Does someone in the company let the person in?** Someone invites them
   ([D-35](0035-people-join-by-invitation.md)), or brings them in through an application
   (D-112). An employee, a contractor, a client the company decides to give access. They are a
   **person in EHOS**, signed in through EHOS
   ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)), with roles.
3. **Does the person come to one application by themselves?** Then they hold an **account of that
   application** when all five conditions hold:
   - nobody in the company lets them in: they sign up, and the company may not know they exist
     before they do;
   - they act only on their own records, or their own company's, and need no role that a person of
     the company could hold;
   - they reach one application, and no other application acts for them;
   - the operator of the application can be the controller of their personal data for its
     purpose, and publishes what it keeps before they sign up;
   - the sign-in mail stays well under EHOS's daily mail limit for one workload, which all of the
     application's mail shares.

If none of the three fits, such as a stranger who needs a role of the company, or so many sign-ins
that the mail limit does not hold, the case is not decided here. Its developer stops and asks for a
record (issue 100).

How the person arrived decides, not how well the company knows them later. A contract or a payment
does not move an account into EHOS: a paying customer who signed up stays an account. An account
becomes a person in EHOS only when someone in the company invites that person. The invitation
makes a new identity; the application then keeps the account or deletes it.

### How an application keeps accounts of its own

- **Sign-in.** Phoenix's `phx.gen.auth` with its magic link, in the application's own database.
  It keeps the generator's link, which works once and for 15 minutes, and is changed in six places:
  - its session cookie is its own, named with the `__Host-` prefix so that no other host of the
    installation can set it, and the application's EHOS session and the account's session stay
    apart in one browser: signing out of one does not end the other;
  - a session lasts no longer than the installation's bounds on a sign-in, which EHOS gives every
    workload ([D-113](0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)):
    it ends at the absolute bound, and after the idle bound with no use, which the generator does
    not have;
  - one form takes an address and gives the same answer whether an account exists or not: it mails
    a sign-in link to an account, and a link to sign up to an address with none;
  - the link's token is never in a path or a parameter the application logs;
  - the account's email is redacted from the application's logs;
  - the mailer sends through EHOS's mail API, not an SMTP server of its own.

  A customer's page has its own layout, with no control that signs in through EHOS. The
  application keeps no passwords. A magic link, not GitHub, Google or a passkey: an outside
  provider needs an egress host and a client per application and leaves out people with no
  account there, and a passkey still needs a first link to enroll. An application may add one later
  without changing this rule.
- **Mail.** The link goes through EHOS's mail at the `external` level, which needs `needs.mail` in
  `ehos.yaml` and an agreement for each environment that sends it
  ([D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)).
  EHOS's audit records an outside recipient by the domain of the address only. The application
  limits sign-in requests by address and by client address, and caps all sign-in mail for a day
  well under EHOS's daily mail limit for the workload, so that a flood from many addresses stops
  the sign-in mail and leaves the rest of the application's mail. The client address is the one
  the ingress controller appended to `X-Forwarded-For`, never the leftmost entry a client can
  write, and never `remote_ip`, which behind the ingress controller is the same for everyone. That
  address is the client's only where the ingress controller sees the client. Behind a proxy or a
  load balancer in front that hides the client, it is one address for everyone: there the
  application does not count by client, and the limit by address and the daily cap are what hold.
- **Commands.** An account issues no command with a credential of EHOS, since it has none. A context
  function of the application checks the account's session, builds the command from the fields the
  person sent, then sets the fields that say who acts (the account, its company) from the session,
  over any value the parameters carry. It dispatches the command as a `:system` actor that the
  domain declares for that kind of account. Only the `by:` of the commands and queries an account
  issues names that actor, never a job's or the staff's. The engine takes the struct as the context
  built it. The contract declares those fields
  [`supplied_by: :host`](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/forms.md),
  so that no call through the engine's API can take them from a caller; the application then
  configures a supplier for them, since a node with such fields does not start without one.
  Idempotency keys start with the account's identifier, so two accounts that share the actor never
  share a key. Before it dispatches, the context function also checks that each record the command
  names belongs to the account or its company, since the `:system` actor asks no one. Every page
  and form of an account goes through the browser pipeline's protection against forged requests
  (Phoenix's CSRF token), as the console's do.
- **Reads.** A query an account reads goes through a context function too, which passes the
  account's identifier, or its company's, as the parameter that narrows it. The `:system` actor is
  not narrowed by a scope, so nothing else stops one account from reading another's rows.
- **Personal data.** The account's email and its sign-in tokens are a table of the application,
  outside the contracts, and never enter an event. Events name the account by a random identifier,
  marked as the subject of its personal data
  ([personal data](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/personal-data.md)).
  Data of a company that must outlive one account, such as its name on a license, is a subject of
  its own. Deleting an account is a context function, which its owner or a role of the company
  calls. It dispatches the contract's command that records the deletion, then calls the engine's
  erasure for the account's identifier, then deletes the row, so that a failed erasure can be
  tried again while the row still says what to erase. It repeats each step until it is done: the
  command's idempotency key and the erasure's own answer for a subject already erased make a
  repeat harmless. The identifier comes from the session or from the command it checked, never
  from the request. The erasure asks no authorization of its own, so the context function decides
  who may erase, and passes the erasure the actor of whoever deletes: the accounts' actor for an
  account's owner, the staff member's own for a staff member.
- **No path into EHOS's directory.** No role of an application with accounts has `may_grant`, and a
  test of its domain holds that. A grant to a new email makes a person in EHOS (D-112), so a staff
  member could otherwise turn a customer's address into a person by mistake.
- **Development, tests and previews.** Development and tests send the sign-in mail through
  Swoosh's local adapter behind the mailer's behaviour, mocked in tests
  ([D-160](0160-eh-os-s-code-is-behaviour-driven-as-ehos-tools-is-a-collaborator-or-a-setting-a-test-replaces-is-a-behaviour-mocked-with-hammox.md)).
  The seed makes accounts directly, with no mail. A preview signs no account in unless someone
  agrees `external` mail for it.
- **Staff in the same application** keep signing in through EHOS, with their roles. An account is
  never a person in EHOS, and EHOS makes no person from an address it mailed.

### Consequences

- Good, because EHOS's directory, roles and audit stay the company's: strangers never appear in the
  people list, and no sign-up route opens in EHOS.
- Good, because EHOS and the template's sign-in through EHOS stay as they are: the application adds
  Phoenix's own generator and the mail EHOS already sends.
- Good, because a developer can tell from three questions and five conditions which case they have,
  and a coding agent can ask them in that order.
- Bad, because EHOS does not know who an account is. EHOS's audit names the application, and for
  each sign-in mail the recipient's domain. A domain of one person identifies that person, and
  deleting the account does not reach that row of EHOS's audit, nor the answer of the mail relay
  that EHOS keeps for a day with the message's idempotency key, nor the relay's own logs. What an
  account did is only in the application's own log. Mitigation: each account's command is an event
  of the application's contract, with the account's identifier set by the context.
- Bad, because the checks EHOS puts on a sign-in do not cover accounts: its bounded sign-in, being
  disabled in one place, and multi-factor authentication when EHOS has it. Each application with
  accounts carries a second sign-in path and its risks: tokens of magic links, a limit on attempts,
  mail that can be abused. Mitigation: the six changes above, a rate limit on the sign-in and on
  any code a person enters, and the security review of the application covers it.
- Bad, because the `:system` actor asks no authorization: it issues every command whose `by:` names
  it, a rule on the actor (`actor_is:`) does not hold it, and no scope narrows what it reads. The
  context function that checks the session decides what an account may do and see, so a mistake
  there lets one account act as another or read another's rows. Mitigation: the context sets the
  identity fields over the parameters, and the application's tests show that a form naming another
  account stores the signed-in account's, and that an account's page never lists another account's
  rows.
- Bad, because EHOS's mail limit for one workload is fixed, at 1000 messages a day counted on each
  node, and the sign-in mail shares it with the rest of the application's mail. An application
  whose sign-ins near the limit needs a change to EHOS, and so a record of its own. Mitigation: the
  application's own daily cap on sign-in mail, under that limit, so that a flood stops new sign-ins
  for the day but not the staff's mail.
- Bad, because an account cannot sign in where no `external` mail agreement holds, such as a new
  preview. A person who reviews a preview tries the customer's pages only once someone agrees mail
  there.
- Bad, because people outside the company gain a way in that they open themselves: a sign-up on
  the internet, and a session in the application. Mitigation: the six changes above. The threat
  model holds the boundary from the internet to an application's accounts, with what one
  application's pages can do to another's cookies in the browser.
- Bad, because an account can reach no second application. Two applications that serve the same
  strangers each keep accounts, or move them into EHOS by a record of their own (G-3).
- Neutral: two rules of the template change. "An application has no login of its own" becomes "no
  login of its own for the people the company lets in", and "what a person sends never goes to the
  engine as a `:system` actor" gains its exception: an account's request, through a context function
  that checks its session, dispatches as the `:system` actor of accounts. ehos-tools changes both,
  and its planning guidance asks the three questions.

### Confirmation

- In ehos-tools: a test of the template holds that the generated architecture section and the
  web layer's rules state the two rules with their exception and link this record, and that the
  planning guidance asks the three questions and the five conditions before a plan gives an
  application accounts.
- In `ehos_license`, the first application with accounts:
  - a test signs in a customer and a staff member in one browser, and shows the two sessions apart;
  - a test sends a command form that names another account or company, and shows the stored event
    names the signed-in account's;
  - a test shows a customer's page never lists another account's rows;
  - a test sends a command that names another account's record, and shows it is refused;
  - a test sends an account's form without its CSRF token, and shows it is refused;
  - a test of its domain shows no role has `may_grant`, and that the accounts' actor is named only
    on what an account issues;
  - a test shows the sign-in form gives the same answer for an address with an account and one
    without;
  - a test shows a forged `X-Forwarded-For` does not move a request out of its client's limit;
  - a test shows the session cookie is named with the `__Host-` prefix, and a session ends at the
    installation's absolute and idle bounds;
  - a test shows a used or 15-minute-old link signs no one in;
  - a test shows the daily cap stops sign-in mail and leaves the application's other mail;
  - a test deletes an account and shows its row and its subject are gone, and that another
    account's identifier in the request erases nothing;
  - a customer's page has no control that signs in through EHOS.
- In eh-os, what this record relies on stays: no route makes a person without an invitation or a
  grant ([D-35](0035-people-join-by-invitation.md), D-112), and the audit of an application's mail
  at `external` keeps a recipient's domain, not the address (D-140). These tests exist already, so
  they guard what an application relies on, not that an application follows this record.

## Pros and cons of the options

### Everyone who signs in is a person in EHOS

- Good, because one directory, one sign-in and one audit hold everyone, and EHOS's checks cover
  each sign-in.
- Bad, because someone must invite each person, so a stranger cannot sign up alone: the license
  server would need a person of EmpoweredHouse to invite every administrator who wants a free
  license.
- Bad, because the company's directory fills with people it does not know, and every reader of it
  sees them.

### An application keeps accounts of its own for people who come by themselves (chosen)

- Good, because it needs nothing new in EHOS, and the company's directory stays the company's.
- Bad, because each such application carries its own sign-in path, its authority over accounts
  rests on its context functions, and EHOS's audit does not name the account.

### A second directory in EHOS for end users

- Good, because EHOS would hold every sign-in, with its checks, and could later let one account
  reach several applications.
- Bad, because EHOS gains self-registration, sign-in pages styled per application, a scale of
  thousands per application, and the controller question for each outside person, for one
  application today.
- Bad, because it reopens [D-35](0035-people-join-by-invitation.md), which removed public
  registration on purpose.

### No accounts: a one-time code or link per action

- Good, because there is no sign-in to keep at all.
- Bad, because the application cannot know who acts from one action to the next: the license server
  must take a company's name from the person's account, and the person accepts the terms first
  ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).
- Neutral: an application whose outside people do one thing once, such as answer a survey, may still
  use it; such people are then data (question 1).

## More information

Decided under [issue 100](https://github.com/EmpoweredHouse/eh-os/issues/100), from the
[licensing plan](../plans/licensing.md#decisions)'s decision 4, which phase 4
([#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616)) builds, and the plan of
`ehos_license`, decision 3. Answers D-64's first item under "Not decided here" for people who come
by themselves, and narrows D-80. Issue 100 stays open for the rest of G-3: a stranger who needs a
role, one account across applications, and the branding of EHOS's sign-in pages.

The red team of this record, one round on 16 December 2026, is reported on issue 100. Its 13
findings each changed the record: the rule now decides by who lets a person in, the identity
fields are set by the context because the engine takes a `:system` struct as built, and the mail
limit, reads, `may_grant`, previews and erasure are written down.

Revisit when an account must reach a second application, when an application's sign-in mail nears
EHOS's daily mail limit, when EHOS gains multi-factor authentication, or when a second application
with accounts shows that the pattern needs a library of its own.
