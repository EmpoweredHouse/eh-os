---
status: accepted
date: 2026-11-27
decision-makers: [Emil]
consulted: []
---

# D-206 · An invitation into the installation of a person an application brought in asks first, and a people manager may mail the application's link again

*Accepted by Emil on 27 November 2026.*

Amends [D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md):
an invitation into the installation of a person an application brought in waits for the inviter to
confirm it. Extends
[D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md)
with one more way to make an invitation link, and says what it ends. Neither is rewritten.

## Context and problem statement

[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)
lets an application bring a person in: an accountant grants a client's representative
`office.client`, and EHOS mails them an invitation link. D-163 keeps the application on that link:
the token's row holds the application environment, and the person lands there after they set a
password. D-131 keeps the console closed to them, since a grant never binds `ehos.member`.

On an installation in production (#1470) the mail went to spam. An administrator ran
`ehosctl people invite` with the client's address to send it again. That command is an invitation
into the installation, so, as D-131 and D-163 say, it:

- bound `ehos.member` at the whole platform, so the client could open the console;
- ended the application's invitation link (#446), and mailed one made for no application.

The client created an account and landed on the console's home, not in the application. Each step
followed a record. Nothing told the administrator: "send the invitation again" and "let them into
the installation" are one command. Only the application can send its link again, by granting the
role again.

## Decision drivers

1. **Nobody is let into the installation by mistake** (D-131's driver 1). A person an application
   brought in gets the console only when someone means it.
2. **The person who asks sees what the request does** before EHOS does it, in the console, the API
   and `ehosctl` alike ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
3. **A link that did not arrive can be sent again** without changing what the person holds or where
   the link lands.
4. **A link gives no more than it must** ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md),
   D-163): a link sent again goes to the person only, binds nothing and carries nothing the first
   one did not.

## Considered options

For an invitation into the installation of a person an application brought in:

1. **Warn and ask**: refuse until the inviter confirms, and say what the invitation does.
2. **Keep the application's landing**: the invitation binds `ehos.member` but keeps the token's
   application, so the new link lands where the old one did.
3. **Refuse it**: such a person is let into the installation only by binding `ehos.member` on the
   bindings page.
4. **Change nothing, and document it.**

For sending the application's link again:

1. **A resend for a people manager**: a new invitation link with the same application environment,
   mailed to the person.
2. **Only the application**, by granting again, as today.

## Decision outcome

Chosen options: **"Warn and ask"** and **"A resend for a people manager"**, decided by Emil on 27
November 2026 under #1470. Together they keep the two intents apart (drivers 1 and 2) and give the
administrator in #1470 the command they meant (driver 3).

1. **Who is warned for.** A person an application brought in, for this record, is a person who:
   - exists, has not joined and is not disabled (an invitation of someone who has joined is refused
     as before, D-35);
   - does not hold `ehos.console.use` (D-131);
   - holds a role in an application environment, or holds an invitation link made through an
     application (D-163).
2. **An invitation into the installation of such a person asks first.** The console's invitation,
   `POST /api/v1/people` and `ehosctl people invite` refuse it as `confirmation_required` unless the
   request confirms it (`"confirm": true` in the API). The refusal is a decision of
   `person.invite`, recorded as refused ([D-39](0039-audit-record-of-platform-decisions.md)). It is
   decided under D-47's lock, in the invitation's own decision, so nothing changes between the check
   and the invitation. Its message says what a confirmed invitation does: it binds `ehos.member`, so
   the person may open the console, and it ends the link the application sent, so the new link
   takes them to the console. It names the resend as the way to send the application's link again.
   - The console shows the message beside the form, with a button that confirms and one that
     resends.
   - `ehosctl people invite` prints the message and asks; `--yes` confirms without asking, and
     without a terminal to ask on, the command stops with the message.
   - The release command's invitation ([D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md)
     point 3) does not ask: a person at a server who names an address means it, as [D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)
     decides for the release command's removal of an environment.
3. **A confirmed invitation is an invitation into the installation, as today.** It binds
   `ehos.member`, ends the person's earlier links (#446), and its link names no application, so the
   person lands in the console. The installation's invitation never lands in an application.
4. **The resend.** A person who holds `ehos.people.manage` mails an invited person's application
   link again: from the person's row on the people page, from the warning of point 2, through
   `POST /api/v1/people/:id/invitation-resend`, and with `ehosctl people resend-invitation`. It is a
   decision of its own, `person.invitation_resend`, recorded allowed or refused.
   - It makes a new invitation link with the application environment of the person's latest
     invitation link made through an application, and mails it, naming the application, as a grant
     does. The link lives and lands as D-163 says.
   - It binds nothing and ends no link, as a people manager's reset ends none (D-163 point 1). The
     link the application sent still works, so a person who finds it later in their spam folder is
     not refused.
   - It goes to the person only. Without mail it is refused (`mail_required`), as a reset is.
   - It is refused for a person who has joined (`joined`), who is disabled (`person_disabled`), or
     who holds no invitation link made through an application (`no_application_invitation`), whose
     message says to invite them, or to ask the application to grant the role again.
   - At most three an hour for one person (`too_many_links`), a limit of its own, apart from the
     resets'.

### Consequences

- Good, because the invitation in #1470 now stops and says what it does, and the command the
  administrator meant, the resend, exists in each place an invitation does.
- Good, because the installation's invitation stays one thing: it lets a person in and lands in
  the console. No link mixes the installation's binding with an application's landing.
- Good, because a resend changes no binding, so it needs no check of D-47 beyond the capability,
  and it never ends the link the application sent.
- Bad, because a script that invites through the API now gets a refusal it did not get before, for
  people an application brought in. Mitigation: the refusal is `confirmation_required`, which a
  caller already meets when it removes an environment, and one field confirms it.
- Bad, because a resend leaves two live invitation links for up to 7 days, where a grant again
  leaves one. Mitigation: both went to the same address only, each is used once, a later invitation
  ends both, and the limit holds them to a few.
- Bad, because a person whose application link has gone, ended by a console invitation or never
  made, cannot be sent one by a people manager. Mitigation: the refusal says so; the application
  can grant again, and its grant makes a new link (D-163).
- Neutral: a person who holds `ehos.console.use` and an application's role is not warned for. A new
  invitation still ends the application's link, and the person lands in the console, which D-163
  already decides for someone who may open it.

### Confirmation

To be written with the code, as tests:

- An invitation from the console, through the API and with `ehosctl` of a person an application
  brought in is refused as `confirmation_required`, recorded, and leaves their bindings and links
  as they were.
- The same invitation confirmed binds `ehos.member`, ends the application's link, and mails a link
  whose token names no application.
- An invitation of a person invited only into the installation, or of a new address, asks nothing.
- A resend mails a new invitation link whose token names the same application environment, binds
  nothing, ends no link, and is recorded; the person who uses the link lands in the application.
- A resend is refused without mail, for a person who has joined or is disabled, for one with no
  invitation link made through an application, and past its limit, and each refusal is recorded.
- `docs/ehosctl.md` has the route's row, and its test holds it to the router.

## Pros and cons of the options

### Warn and ask

- Good, because nothing changes unless the inviter confirms, and the message says what will.
- Good, because a confirmed invitation is the invitation D-131 and D-163 describe; no record's
  rule changes.
- Bad, because every caller of the API that invites such a person must confirm.

### Keep the application's landing

- Good, because the administrator in #1470 would have got what they meant without a question.
- Bad, because the invitation still binds `ehos.member` without a word, which is what let the
  client into the console (driver 1).
- Bad, because a link would carry both the installation's binding and an application's landing, a
  kind of link D-163 has none of, and where such a person should land would depend on which link
  they open.

### Refuse it

- Good, because a person brought in by an application can never be let in by an invitation.
- Bad, because an administrator who means to let them in must bind a role by hand, which a people
  manager who may not bind roles cannot do.
- Bad, because it still leaves no way to send the application's link again.

### Change nothing, and document it

- Good, because nothing changes.
- Bad, because #1470 happens again: the command does not say what it does, and documentation is
  not where a person reads it at that moment.

### A resend for a people manager

- Good, because a people manager, who already resets passwords, can answer "the mail did not
  arrive" without asking the application.
- Bad, because it is one more action, route and command to keep.

### Only the application

- Good, because nothing new is built.
- Bad, because the person who hears that the mail did not arrive is often not the one who granted,
  and the application may offer no way to grant again.

## More information

Decided under #1470, step 7 of [Bugs before features](../plans/bugs-before-features.md). The
discussion is on the issue.

The rows of D-131 and D-163 in [the index](README.md) say "amended by D-206" and "extended by
D-206".

Revisit if an application's link should ever land somewhere else than the application that made
it, or if people managers come to change a person's address, which D-163 says revisits a reset and
would revisit the resend for the same reason.
