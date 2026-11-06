---
status: accepted
date: 2026-11-06
decision-makers: [Emil]
consulted: []
---

# D-163 · An invitation and a password reset each mail a link of their own that sets a password, and a person who may not open the console is taken to their application

*Accepted by Emil on 6 November 2026.*

Extends [D-35](0035-people-join-by-invitation.md), whose invitation it changes, and
[D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md), whose rule for handing over a
link it applies to a reset. Amends [D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md):
where a log-in that returns nowhere lands. None of them is rewritten.

## Context and problem statement

[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)
lets a process bring people into EHOS: an accountant invites a client's representative
(`office.client`) from the application, and EHOS mails them an invitation. D-131 keeps the console
closed to them. They are meant to use one application, often only from a phone, and rarely.

Their first visit does not get them there (#1289):

- The invitation is a plain sign-in link (`/people/log-in/<token>`). It lives the generated 15
  minutes (`PersonToken.magic_link_validity_in_minutes/0`), so a client who opens the mail in the
  evening is refused.
- The page that link opens confirms the account and signs the person in. It says nothing of
  creating an account, and it asks for no password: one sentence points to the settings.
- Signed in, the person lands on D-131's bare page, "Your applications", which says they cannot
  open the EHOS console. The application that invited them is a link on it, among others.
- With no password, each later visit means asking for a link and going to the mailbox.

And a person who forgot their password has no way to set a new one outside the settings (#1299).
Nobody can help them either: D-35 sends nothing to someone who has joined, who asks the log-in page
for a link themselves, and that link only signs them in.

D-35 kept the generated flows "magic link, optional password", and D-131 decided where a log-in
that returns nowhere lands. Both now stand between a client and the application they were invited
into. Decided under #1289 and #1299.

## Decision drivers

1. **Nobody a company did not let into EHOS sees EHOS** (D-131's driver 1). For a person who may
   not open the console, EHOS is only the door to their application.
2. **A link in a mailbox gives no more than it must.** It is used once, ends the person's earlier
   links (#446), lives no longer than its purpose needs, and is never handed to whoever caused it
   to be sent (D-47).
3. **Nobody is locked out by someone else.** A reset can be asked for by anyone who knows an
   address, and by a people manager; neither may end a password the person still uses.
4. **A non-technical person on a phone gets through without instructions**, including when the
   mail app opens the link in a browser of its own, with no session from an earlier visit.
5. **Change the generated code only where a driver needs it** ([D-24](0024-identity-issued-by-ehos.md)).

## Considered options

For the links:

1. **A link of its own for each purpose, which sets a password when it is used.** An invitation
   link (7 days) and a reset link (1 hour) each open a page that takes a new password; one
   submission sets it and signs the person in. The plain sign-in link keeps its 15 minutes and
   only signs in.
2. **One sign-in link, living longer, and a page for the password after it.** Every link lives,
   say, a day; after signing in with one, a person without a password, or one who asked for a
   reset, is sent to a page that sets it.
3. **The reset `phx.gen.auth` generated before 1.8**: a reset token whose page sets a password and
   does not sign in, beside the invitation as it is.

For where a person who may not open the console lands:

1. **Their application, found by an order that does not need the session**, and D-131's bare page
   only when there is a choice or nothing to open.
2. **D-131's bare page, as now**, with the application that invited them named first.

## Decision outcome

Chosen options: **"A link of its own for each purpose"** and **"Their application"**. They are the
only ones where a client invited from an application ends in that application with a password, in
one visit, and never reads EHOS's words (drivers 1 and 4).

1. **Three kinds of link**, each a token of its own context, used once, ended by any later link of
   the person (#446), and refused once they are disabled:
   - a **sign-in link**, as now: 15 minutes, signs in;
   - an **invitation link**: 7 days, made by every invitation (the console's, the API's, the
     release command's, and a grant's, D-112);
   - a **reset link**: 1 hour, made when a person asks for one or a people manager resets their
     password.
2. **An invitation link opens the first visit.** The page names the application that invited the
   person, when a grant did, says they are creating an account, shows their address, and asks for a
   password twice. One submission confirms them, sets the password and signs them in, in one
   transaction; a password that is refused leaves the link unused. A person a grant invited cannot
   skip the password. A person invited into the installation may continue without one, by a choice
   the page shows beside the form, and keeps signing in by link as D-35 allows.
3. **A reset link opens the page that sets a new password**, the same page without the words of a
   first visit. One submission sets the password and signs the person in. Until then the old
   password still signs in; once set, it ends the person's other sessions, as changing it in the
   settings does.
4. **A reset is asked for in two ways:**
   - "Forgot your password?" on the log-in page mails a reset link to the address typed, and the page
     says the same whether or not it is someone's;
   - a person who holds `ehos.people.manage` resets a person's password from that person's page in
     the console, through the API, and with `ehosctl` (D-87). EHOS mails the link to the person and
     hands it to nobody, including without mail, where the reset is refused (D-47's reason: whoever
     holds the link acts as the person). The reset is recorded as a decision
     ([D-39](0039-audit-record-of-platform-decisions.md)).

   Both are limited per person, as a grant's invitations are (`Ehos.Grants`, three an hour).
5. **Where a person lands after signing in**, when they may not open the console (D-131), in this
   order:
   1. back to the sign-in an application started, when the session holds one, as now;
   2. to the application and environment the link was made for, when a grant made it: EHOS looks up
      its address (`Deployments.pages/1`) for an application the person holds a role in, and never
      reads an address from the link;
   3. to the one application environment they hold a role in that serves pages;
   4. to D-131's bare page, which lists the applications when they hold several, or says they
      cannot open one yet. It no longer names the console.

   A person who may open the console lands as now.

### Consequences

- Good, because a client invited from an application sets a password and opens that application in
  one visit, from the mail, on a phone, and every later visit is an address and a password.
- Good, because a forgotten password no longer needs the settings, an administrator's workaround or
  the console: the person asks, or a people manager asks for them, and the mail does the rest.
- Good, because each link lives as long as its purpose needs, and the one most often opened late,
  the invitation, no longer expires before it is read.
- Bad, because an invitation link stays usable for 7 days in a mailbox, where 15 minutes kept a
  leaked one short. Mitigation: it is used once, ends with any later link and when the person is
  disabled, is sent to the address only (`sent_to`), and an invitation again ends it.
- Bad, because "Forgot your password?" lets anyone make EHOS mail an address it knows. Mitigation:
  the page answers the same for any address, the mail goes only to that address, the old password
  keeps working, and the per-person limit bounds the mail.
- Bad, because a people manager can make EHOS mail a reset to a person who holds more than they do.
  Mitigation: the link goes only to the person, so the manager gains nothing (D-47), and the
  decision is recorded.
- Bad, because there are now three token contexts where the generated code had one, and the
  first-visit and reset pages are EHOS's own code, not generated (driver 5). Each is needed by a
  driver above; everything else of `phx.gen.auth` stays.
- Bad, because step 3 of the order guesses: someone who holds roles in two applications and opens a
  link with no application in it gets the list, not the one they meant.
- Neutral: an employee invited into the installation sees a page that offers a password at their
  first visit, and keeps the choice not to set one.

### Confirmation

To be written with the code, as tests:

- An invitation link from a grant opens a page naming the application, signs in only with a
  password that is accepted, confirms the person and sets the password in one submission, and takes
  them to that application's address; a refused password leaves the link usable.
- An invitation link is refused after 7 days, a reset link after an hour, a sign-in link after 15
  minutes, and each after its first use, after a later link, and once the person is disabled.
- After a reset link is mailed, the old password signs in until the new one is set, and not after;
  setting it ends the person's other sessions.
- "Forgot your password?" answers the same for an unknown address and for a known one, and mails
  only the known one.
- A reset by a people manager mails the person, returns no link through the console, the API or
  `ehosctl`, is refused without mail, and is recorded; one by someone without
  `ehos.people.manage` is refused and recorded.
- A person who may not open the console lands, in turn: in a waiting application sign-in; in the
  application the link names, when they hold a role there, and not otherwise; in their one
  application; on the bare page, which does not name the console. A person who may open it lands as
  now.

## Pros and cons of the options

### A link of its own for each purpose, which sets a password when it is used

- Good, because the password is set at the moment the person is sure to be there, and the reset
  never signs in without one.
- Good, because each lifetime fits its purpose.
- Bad, because it adds two token contexts and two pages to the generated code.

### One sign-in link, living longer, and a page for the password after it

- Good, because there is one kind of link.
- Bad, because every sign-in link lives longer, though only the invitation needs it (driver 2).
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
- Bad, because the link carries which application it was made for, which a person can change.
  Mitigation: only the person's own roles are looked up, so the worst a changed link does is send
  them to another application of their own.

### D-131's bare page, as now

- Good, because nothing changes.
- Bad, because every client meets a page of EHOS's that tells them a console exists and is not
  theirs, and has one more tap to make on every visit by link.

## More information

Decided under [#1289](https://github.com/EmpoweredHouse/eh-os/issues/1289) (the first visit) and
[#1299](https://github.com/EmpoweredHouse/eh-os/issues/1299) (the reset).

Revisit if an application ever signs its people in without EHOS's pages, or if a client needs to
choose between applications often enough that step 3 sends them to the wrong one.
