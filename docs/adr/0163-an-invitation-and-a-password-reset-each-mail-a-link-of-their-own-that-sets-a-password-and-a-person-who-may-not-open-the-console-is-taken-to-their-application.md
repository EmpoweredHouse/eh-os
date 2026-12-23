---
status: accepted
date: 2026-11-06
decision-makers: [Emil]
consulted: [the pre-PR review of the record: a correctness review and a security review]
---

# D-163 · An invitation and a password reset each mail a link of their own that sets a password, and a person who may not open the console is taken to their application

*Amended by [D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md) (accepted, 22 December 2026, not built yet):* where a person has a
second factor, EHOS asks for it before it uses up a mailed link, and before a reset sets the new
password.

*Accepted by Emil on 6 November 2026, after the pre-PR review of the record changed it.*

*Extended by [D-207](0207-an-invitation-into-the-installation-of-a-person-an-application-brought-in-asks-first-and-a-people-manager-may-mail-the-application-s-link-again.md) (accepted, 27 November 2026):* a people manager's resend makes one more invitation link, for the application environment of the person's latest one made through an application, and ends no link.

Extends [D-35](0035-people-join-by-invitation.md), whose invitation it changes, and
[D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md), whose rules for ending and
handing over a link it applies to the new links. Amends
[D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md):
where a log-in that returns nowhere lands, and what its bare page says. None of them is rewritten.

## Context and problem statement

[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)
lets a process bring people into EHOS: an accountant brings a client's representative
(`office.client`) in through the application, and EHOS mails them an invitation. D-131 keeps the
console closed to them. They are meant to use one application, often only from a phone, and
rarely.

Their first visit does not get them there (#1289):

- The invitation is a plain sign-in link (`/people/log-in/<token>`). It lives the generated 15
  minutes (`PersonToken.magic_link_validity_in_minutes/0`), so a client who opens the mail in the
  evening is refused.
- The page that link opens confirms the account and signs the person in. It says nothing of
  creating an account, and it asks for no password: one sentence points to the settings.
- Signed in, the person lands on D-131's bare page, "Your applications", which says they cannot
  open the EHOS console. The application that brought them in is a link on it, among others.
- With no password, each later visit means asking for a link and going to the mailbox.

A person who forgot their password can only ask the log-in page for a sign-in link, then find the
password among their settings (#1299). A people manager cannot help: the console refuses to invite
someone who has joined (`Accounts.invite_person/4`, `:joined`), and the log-in page mails a link to
anyone who asks, but only one that signs in.

D-35 kept the generated flows "magic link, optional password", and D-131 decided where a log-in
that returns nowhere lands. Both now stand between a client and the application they were brought
into. Decided under #1289 and #1299.

## Decision drivers

1. **Nobody a company did not let into EHOS sees EHOS** (D-131's driver 1). For a person who may
   not open the console, EHOS is only the door to their application.
2. **A link gives no more than it must.** It is used once, lives no longer than its purpose needs,
   and nobody gains through it what they could not have bound (D-47).
3. **Nobody is locked out by someone else.** Anyone who knows an address can ask the log-in page
   for mail to it; that must neither end a password nor take away a link the person was sent.
4. **A non-technical person on a phone gets through without instructions**, including when the
   mail app opens the link in a browser of its own, with no session from an earlier visit.
5. **Change the generated code only where a driver needs it** ([D-24](0024-identity-issued-by-ehos.md)).

## Considered options

For the links:

1. **A link of its own for each purpose, which sets a password when it is used.** An invitation
   link and a reset link each open a page that takes a new password; one submission sets it and
   signs the person in. The plain sign-in link only signs in.
2. **One sign-in link, living longer, and a page for the password after it.** Every link lives,
   say, a day; after signing in with one, a person without a password, or one who asked for a
   reset, is sent to a page that sets it.
3. **The reset `phx.gen.auth` generated before 1.8**: a reset token whose page sets a password and
   does not sign in, beside the invitation as it is.

For where a person who may not open the console lands:

1. **Their application, found by an order that does not need the session**, and D-131's bare page
   only when there is a choice or nothing to open.
2. **D-131's bare page, as now**, with the application that brought them in named first.

## Decision outcome

Chosen options: **"A link of its own for each purpose"** and **"Their application"**. They are the
only ones where a client brought in through an application ends in that application with a
password, in one visit, and never reads EHOS's words (drivers 1 and 4).

1. **Three kinds of link**, each a token of its own context, used once, refused once the person is
   disabled or their address has changed since it was sent (`sent_to`):

   | Link | Lives | Made by |
   | --- | --- | --- |
   | Sign-in | 15 minutes | the log-in page, on request; an invitation whose link is handed over instead of mailed (below) |
   | Invitation | 7 days | an invitation that mails its link (the console's, and one through an application, D-112); the log-in page and a people manager's reset, for a person who has not joined (points 3 and 4) |
   | Reset | 1 hour | the log-in page, on request; a people manager |

   What ends a link:
   - **An invitation** ends the person's earlier sign-in and invitation links, however its own link
     is delivered or whether it makes one (`hand_link: false`), as every invitation does today
     (#446): inviting again is how a link someone else may have seen is taken away.
   - **A link the log-in page makes**, of any kind, ends no other link, as today: anyone may ask it
     for one, and would otherwise take away the one the person was sent (driver 3). Nor does a
     people manager's reset.
   - **A role bound to a person who has not joined** ends their sign-in links, as D-47 does today:
     such a link may have been handed to someone else. It leaves a mailed invitation link, which
     only the person holds, so the role reaches nobody else through it, and a grant repeated
     through an application does not take away the link it mailed before.
   - **Setting a password** ends every link and session of the person.
2. **A link handed over is a sign-in link, as today.** Where EHOS gives a link to someone other
   than the person, an inviter without mail (D-47) or the release command, it is a 15-minute
   sign-in link, never an invitation or reset link, so nobody keeps a link that sets another
   person's password for days. An invitation through the API without a link (`hand_link: false`,
   [D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md))
   makes none.
3. **An invitation link opens the first visit.** The page names the application that brought the
   person in, when one did, says they are creating an account, shows their address, and asks for a
   password twice. Opening it uses nothing: one submission confirms them, sets the password and
   signs them in, in one transaction, and a password that is refused leaves the link unused.
   - A person brought in through an application cannot skip the password. While they have not
     joined, the log-in page answers a request for a sign-in link or a reset by mailing them an
     invitation link, so no link signs them in without one.
   - A person invited into the installation may continue without a password: a second submission
     of the same form, never a link a mail scanner could follow, which signs them in as a sign-in
     link does.
4. **A reset link opens the page that sets a new password**, the same page without the words of a
   first visit, and with the same one submission. Until then the old password still signs in.
   For a person who has not joined, the log-in page and a people manager's reset mail an invitation
   link instead. That link is not an invitation: it binds nothing (no `ehos.member`, D-131), ends
   no link, and names no application, so the person lands by steps 3 and 4 of point 6.
5. **A reset is asked for in two ways:**
   - "Forgot your password?" on the log-in page mails a reset link to the address typed. The page
     answers the same whether or not the address is someone's, and does everything that depends on
     it, looking the person up, making the token, recording the request and mailing, after it
     answers, so neither its words nor its time say which.
   - A person who holds `ehos.people.manage` resets a person's password from that person's page in
     the console, through the API, and with `ehosctl` (D-87). EHOS mails the link to the person and
     hands it to nobody; without mail the reset is refused. It is recorded as a decision
     ([D-39](0039-audit-record-of-platform-decisions.md)). It mails nothing to a disabled person.
     It is safe only while nobody but the person can change their address
     (`Accounts.request_email_change/3` acts on the person's own scope, and the console and API
     change only a name): a change that lets a manager set a person's address revisits this
     record.

   Each kind of request has its own limit per address, so one cannot use up another: a sign-in
   link asked for on the log-in page, a reset asked for there, and a people manager's reset. No
   limit is decided by the client's address, which a proxy in front of EHOS can hide
   (`EhosWeb.TLSTransport`). A request for an address nobody holds is recorded up to a limit for
   the whole installation and, past it, refused unrecorded, as
   [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)
   does for refused credentials. The limits are counted on each node of the governance plane, as
   `Ehos.RateLimit` counts every limit.
6. **Where a person lands after signing in**, when they may not open the console (D-131), in this
   order:
   1. back to the sign-in an application started, when the session holds one, as now;
   2. to the application environment an invitation link was made for, when it was made through an
      application: the token's row holds that application and environment, the link carries
      neither, and EHOS goes there only while the person holds a role in that environment, at the
      address `Deployments.pages/1` gives it. The submission reads them before setting the
      password ends the person's links;
   3. to the one application environment they hold a role in that serves pages;
   4. to D-131's bare page, which lists the applications when they hold several, or says they
      cannot open one yet. It no longer names the console.

   A person who may open the console lands as now. A console address such a person opens still
   answers the bare page, which no longer names the console. The submission answers with a new
   page of EHOS's that sends the browser on to the address EHOS found, of the same kind as the
   sign-in's continue page (`EhosWeb.SignInController.continue/2`, which goes only to EHOS's own
   origin), since the console's `form-action 'self'` refuses a form whose answer redirects to
   another origin; the policy is not loosened.

### Consequences

- Good, because a client brought in through an application sets a password and opens that
  application in one visit, from the mail, on a phone, and every later visit is an address and a
  password.
- Good, because a forgotten password needs neither the settings nor the console: the person asks,
  or a people manager asks for them, and the mail does the rest.
- Good, because each link lives as long as its purpose needs, and the one most often opened late,
  the invitation, no longer expires before it is read.
- Bad, because a mailed invitation link stays usable for 7 days in a mailbox, where 15 minutes kept
  a leaked one short; a forwarded mail, a shared mailbox or a link scanner holds it that long.
  Mitigation: opening it uses nothing and signs nobody in; it is used once, ends with a later
  invitation and when the person is disabled, and goes only to the person, so a role bound before
  they join reaches nobody else through it. A person invited into the installation who continues
  without a password has had, until then, a 7-day sign-in link.
- Bad, because "Forgot your password?" lets anyone make EHOS mail an address it knows. Mitigation:
  the page answers the same for any address, the mail goes only to that address, the old password
  keeps working, it ends no link the person was sent, and the limit bounds the mail, to as many
  times its number as the governance plane has nodes.
- Bad, because whoever knows an address can use up its limit on the log-in page, and hold off the
  person's own sign-in links or resets until the limit's window passes. Mitigation: it takes away
  no link already sent and no password, and a people manager's reset has a limit of its own; a
  person brought in through an application has no people manager to ask, and waits.
- Bad, because a people manager can make EHOS mail a reset to a person who holds more than they do.
  Mitigation: the link goes only to the person, so the manager gains nothing (D-47), and the
  decision is recorded.
- Bad, because there are now three token contexts where the generated code had one, and the
  first-visit and reset pages are EHOS's own code, not generated (driver 5). Each is needed by a
  driver above; everything else of `phx.gen.auth` stays, including its refusal to sign in by link
  an unconfirmed person who has a password, which the one submission never leaves behind.
- Bad, because step 3 of the order guesses: someone who holds roles in two application
  environments and signs in with no application in their link gets the list, not the one they
  meant.
- Bad, because D-131's bare page no longer says why a person who opens a console address does not
  get the console. It shows them what they can open instead.
- Neutral: an employee invited into the installation sees a page that offers a password at their
  first visit, and keeps the choice not to set one.

### Confirmation

To be written with the code, as tests:

- An invitation link made through an application opens a page naming the application; opening it
  uses nothing; one submission with an accepted password confirms the person, sets the password and
  takes them, through EHOS's continue page, to that application environment's address; a refused
  password leaves the link usable.
- An invitation link is refused after 7 days, a reset link after an hour, a sign-in link after 15
  minutes; each after its first use, once the person is disabled, and once their address changes.
  A later invitation, with or without mail and with or without a link, ends the person's earlier
  sign-in and invitation links, and a password set ends every link; a link the log-in page or a
  people manager's reset makes ends none; a role bound before the person joins ends their sign-in
  links and not a mailed invitation link.
- Without mail, an inviter is handed a 15-minute sign-in link, and the release command prints one,
  never an invitation or reset link.
- A person brought in through an application who has not joined is mailed an invitation link when
  they ask the log-in page for a sign-in link or a reset; that link binds nothing, ends no
  link they were sent before, and names no application.
- Continuing without a password is a submission of the first-visit form; a request that only opens
  the page, or follows its links, signs nobody in.
- After a reset link is mailed, the old password signs in until the new one is set, and not after;
  setting it ends the person's other sessions.
- "Forgot your password?" answers the same, in the same time, for an unknown address, a known one
  and one past its limit, and mails only the known one within its limit; a sign-in link and a
  people manager's reset still work while the log-in page's reset limit for the person is used up;
  requests for addresses nobody holds are recorded up to the installation's limit and refused
  unrecorded past it.
- A reset by a people manager mails the person, returns no link through the console, the API or
  `ehosctl`, is refused without mail and for a disabled person, and is recorded; one by someone
  without `ehos.people.manage` is refused and recorded.
- A person who may not open the console lands, in turn: in a waiting application sign-in; in the
  application environment their invitation's token names, while they hold a role in it, and not
  otherwise; in their one application environment; on the bare page, which does not name the
  console. A person who may open it lands as now.

## Pros and cons of the options

### A link of its own for each purpose, which sets a password when it is used

- Good, because the password is set at the moment the person is sure to be there, and a reset
  never signs in without one.
- Good, because each lifetime fits its purpose.
- Bad, because it adds two token contexts and two pages to the generated code.

### One sign-in link, living longer, and a page for the password after it

- Good, because there is one kind of link.
- Bad, because every sign-in link lives longer, though only the invitation needs it, and a link
  handed over by an inviter without mail would too (driver 2).
- Bad, because the person is signed in before the password is set: a reset whose page is closed
  leaves a session and no new password, and a first visit can be left without one.

### The reset `phx.gen.auth` generated before 1.8

- Good, because it is a known shape.
- Bad, because Phoenix 1.8 no longer generates it, so it is as much our code as option 1.
- Bad, because it signs nobody in, so a client resets and then still has to log in, and it does
  nothing for the invitation.

### Their application, found by an order that does not need the session

- Good, because the client never reads a page of EHOS's after their password (driver 1).
- Good, because steps 2 and 3 work in a mail app's own browser (driver 4).
- Bad, because the token's row holds an application and environment, a field the generated tokens
  do not have.

### D-131's bare page, as now

- Good, because nothing changes.
- Bad, because every client meets a page of EHOS's that tells them a console exists and is not
  theirs, and has one more tap to make on every visit by link.

## More information

Decided under [#1289](https://github.com/EmpoweredHouse/eh-os/issues/1289) (the first visit) and
[#1299](https://github.com/EmpoweredHouse/eh-os/issues/1299) (the reset).

Revisit if an application ever signs its people in without EHOS's pages, if a client needs to
choose between applications often enough that step 3 sends them to the wrong one, or if anyone
but the person may change a person's address.
