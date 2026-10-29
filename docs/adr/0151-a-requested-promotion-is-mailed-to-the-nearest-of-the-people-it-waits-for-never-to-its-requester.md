---
status: accepted
date: 2026-10-29
decision-makers: [Emil]
consulted: [D-36, D-105, D-119, D-122, D-128, D-132]
---

# D-151 · A requested promotion is mailed to the nearest of the people it waits for, never to its requester

## Context and problem statement

A promotion waits for someone who holds `ehos.release.approve` in its production environment, the
application's process owner or an administrator ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
Nothing tells them it waits. The console lists it in the menu entry for what waits for the
signed-in person, and the application's own page shows it, but a process owner who does not work
in applications has no reason to open the console every day. On a trial installation on 29 October
2026 ([#1089](https://github.com/EmpoweredHouse/eh-os/issues/1089)), the person running it asked
what that menu entry was for: it had never held anything when they looked.

EHOS already sends mail when it can ([D-36](0036-mail-over-verified-smtp.md)), in one layout
([D-122](0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)),
but only for signing in. The user decided that a request tells the people it waits for, and asked
which of them, when, and how it fails.

## Decision drivers

1. The person who can decide learns that a decision waits, without having to look.
2. Whoever is mailed can act: the promotion is in their list and its review lets them approve it.
3. Nobody is mailed about every promotion of every application because they hold a role at the
   whole platform.
4. A request never fails, nor waits, because mail could not be sent.

## Considered options

1. **Mail everyone for whom the promotion waits.**
2. **Mail the nearest of them**: those who hold the right for the application itself; the holders
   at the whole platform only when nobody nearer may approve.
3. **Mail nobody; show a count beside the menu entry.**

## Decision outcome

Chosen option: **2, the nearest of them**, because it reaches the process owner every time and an
administrator only when the promotion would otherwise wait for nobody nearer.

- **When.** A request that makes a new promotion sends it, a newer request that withdraws an older
  one included. Asking again for the same candidate, which returns the request already waiting,
  sends nothing. Approving, refusing and withdrawing send nothing.
- **To whom.** Each person for whom the promotion waits, by the rule the console's list and
  `GET /api/v1/promotions` use (`Ehos.Promotions.waiting/1`): `ehos.release.approve` there,
  `ehos.application.register` too when it changes the authority in force
  ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)),
  the right to approve for every application it breaks on purpose
  ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)),
  and with four eyes not its deployer
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  Never its requester, even without four eyes: they have just asked. Never a disabled person, an
  agent, or someone who has never signed in, whose address only an invitation went to.
- **Only the nearest.** Among those people, the ones who hold `ehos.release.approve` on the
  application or on its environment are mailed, and nobody else. Only when none of them does are
  those who hold it at the whole platform mailed instead. The requester counts among them: without
  four eyes, a requester who holds it on the application may approve it, so administrators are not
  mailed about it. Someone who has never signed in does not: a process owner who has not yet
  followed their invitation leaves the administrators to be mailed.
- **How.** After the request commits, off the caller's process, which works out whom to mail too:
  a request never waits for it. A message that cannot be sent, or a failure to work out whom, is
  logged by the promotion's id, and changes nothing. An installation without
  SMTP sends nothing (D-36).
- **What.** The application, the production environment, who asked, and the review's address in
  the console as the message's one link. Nothing of the image or the manifest: the review shows
  them to whoever may read them.

### Consequences

- Good, because a process owner learns of a promotion when it is asked for, and the link leads to
  where they decide it.
- Good, because an installation of one person, whose only approver is the requester, sends nothing.
- Bad, because an administrator who wants to follow every promotion is not mailed while a process
  owner is. They still see each in the menu entry and on the application's page.
- Bad, because a promotion that waits for a process owner who is away is mailed to nobody else.
  Binding a second process owner, or none, is the installation's choice.
- Bad, because a person who asks again and again, alternating two candidates, mails the approvers
  each time, and the installation's relay, whose quota sign-in links share, with them. Bounding
  that is [#1098](https://github.com/EmpoweredHouse/eh-os/issues/1098).
- Bad, because there is no way to stop these messages but giving up the role. Approving is the
  role's duty; a setting can come when someone asks for one.
- Neutral: the console's list and the mail follow one rule, so a person mailed always finds the
  promotion in their list, unless it was decided in between.

### Confirmation

`test/ehos/promotions/waiting_mail_test.exs`: a request mails the process owner it waits for and
not its requester; an administrator is not mailed while a process owner may approve, and is when
none may; a requester who may approve it on the application keeps the administrators unmailed,
unless four eyes keeps them from approving; someone who has never signed in is not mailed, and an
administrator is in their place; asking
again for the same candidate sends nothing; a requester alone in the installation mails nobody.

## Pros and cons of the options

### Mail everyone for whom the promotion waits

- Good, because it is the console's list as it is, with no second rule.
- Bad, because every administrator, and every process owner bound at the whole platform, is mailed
  for every promotion of every application: in an installation of several applications, mail they
  learn to ignore.

### Mail the nearest of them

- Good, because the person the application named to decide is told, and the platform's holders are
  told when nobody else would be.
- Bad, because it is a second rule on top of the list's, so it needs a test of its own.

### Mail nobody; show a count beside the menu entry

- Good, because it sends nothing and needs no SMTP.
- Bad, because it tells only someone who has opened the console, which is what a process owner
  does not do.
- Bad, because a count read when a page mounts is stale until the next one; a live one needs every
  page to follow every promotion.

## More information

Decided under [#1097](https://github.com/EmpoweredHouse/eh-os/issues/1097), talked through with
the user on 29 October 2026 with [#1095](https://github.com/EmpoweredHouse/eh-os/issues/1095),
which names the menu entry by what it holds.

Revisit when an approver asks to follow every promotion, or to be mailed less; or when a promotion
is asked for by a pipeline ([#1096](https://github.com/EmpoweredHouse/eh-os/issues/1096)), whose
requester is not at the console.
