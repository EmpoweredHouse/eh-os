---
status: accepted
date: 2026-10-24
decision-makers: [Emil]
consulted: [D-36, D-46, D-47, D-70, D-81, D-122, D-125, D-135]
---

# D-140 · An application sends mail through EHOS as itself, to the company's people or to any address, as far as an agreement for its environment allows

*Amended on 26 October 2026 ([#1023](https://github.com/EmpoweredHouse/eh-os/issues/1023)):* EHOS
sends the application's HTML as the application wrote it, and no longer cleans it with
`html_sanitize_ex`. The cleaning broke every designed message: it removed uppercase colours such as
`#F0EEE9`, every font name, `max-width`, `<style>` and Outlook's conditional comments, so the design
system's own layout (D-122) reached the inbox full-width, in the default font and colours. What it
protected, mail programs protect themselves: they apply their own rules to scripts, forms, frames,
CSS and the schemes of links, whatever EHOS does, and the one thing CSS can do alone, fetch a
resource through `url(…)`, an `<img>` from `https` already does. What is given up: EHOS no longer
removes forms, `javascript:` and `data:` links, or a `<meta>` refresh before they reach a mail
program that might honour them, and an application's scripts and forms go out from the same
address and relay as EHOS's sign-in links, which a receiving filter may score worse. The risk this
record names, an application's message that looks like one of EHOS's, was always in its words and
its `https` links, which the cleaning let through; its mitigations stay. Weighed and rejected:
widening the CSS check to what mail programs render, and keeping only the element rules (no
scripts, forms, frames or event attributes) while passing CSS through. Both keep a policy that
mostly repeats the mail program's, at the cost of a dependency and every application's layout. The
limits stay as they are: 512 KB of text and HTML together, the recipients, the attachments.
An application that wants the old guard asks for it per message,
`"verify_html": true`, and EHOS then refuses, never changes, HTML with a script, a form, a frame,
an event attribute, or an address whose scheme a message does not need (a UNC path included, which
Outlook for Windows may open over SMB); the user chose this opt-in over a check for everyone.
Development's mailbox, which shows a message on the console's origin, shows its HTML sandboxed.

## Context and problem statement

EHOS sends mail, but only its own: sign-in links, address changes and invitations, over the
company's SMTP relay with verified TLS ([D-36](0036-mail-over-verified-smtp.md)), written as
[D-122](0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)
says. Applications need mail as well. An office application tells a person that a document is
waiting for their approval, and tells a client outside the company that their case has moved. Today
nothing in EHOS offers this, and an application has no way to send mail that EHOS governs.

It could send mail on its own, but not the way EHOS does. `gen_smtp` cannot use a proxy
([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)),
and a workload reaches nothing outside the installation except through its own proxy, over TLS, to
hosts named in `ehos.yaml`
([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
So the company's relay is out of reach. What remains is a mail provider's HTTPS API named under
`needs.egress`, with the provider's key kept as the application's secret.

Mail is a way out by its nature: a relay sends to any address
([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
For the company there are two different decisions here. Writing to its own people goes nowhere new.
Writing to anyone at all is a way out for whatever the application holds. The decision is who may
take each of these, for which environment, and what EHOS checks when the mail is sent.

## Decision drivers

1. **Nobody gains authority through an application**
   ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). Sending mail as an
   application gives no one a way to act as EHOS, as a person, or as another application.
2. **Writing outside the company is a decision of its own.** It is made apart from writing to the
   company's people, by someone answerable, for one environment. Asking is not having
   ([P-6](../TESTING.md#a1-the-nine-properties)).
3. **A withdrawn agreement stops the next message** ([FM-20](../TESTING.md#authority)), as
   [D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)'s
   reading does.
4. **The application writes its own message.** That covers its subject, its words, its HTML and
   its attachments, not only text inside EHOS's layout.
5. **What was sent can be traced** to the application and the environment, without the audit
   record keeping what the message said or an address no person in EHOS was given
   ([D-46](0046-audit-records-own-account-links-and-api-refusals.md)).
6. **One relay, configured once.** The company's relay, its credentials and its TLS stay where
   [D-36](0036-mail-over-verified-smtp.md) put them. They are not copied into every application.

## Considered options

1. **EHOS sends for the workload, at one of two levels agreed per environment.** The levels are
   `internal`, to people in EHOS's directory, and `external`, to any address.
2. **The application sends through a mail provider's HTTPS API** that it names under
   `needs.egress`, holding the provider's key as its own secret.
3. **EHOS sends only its own layout**, with the application supplying a subject and plain text that
   EHOS sets in D-122's template, and only to the company's people.

## Decision outcome

Chosen option: **"EHOS sends for the workload, at one of two levels agreed per environment"**,
because it is the only option where the company decides once, per environment, whether an
application may write to its people or to anyone (drivers 1–3). EHOS checks every message against
that agreement, and the relay stays configured in one place (driver 6). The application still
writes its own message (driver 4), which option 3 does not allow.

1. **`ehos.yaml/v6` adds `needs.mail`**, a `level`, either `internal` or `external`, and an
   optional list of `reply_domains`, such as
   `needs.mail: {level: internal, reply_domains: [reply.office.example]}`. A new key means a new
   version ([docs/ehos-yaml.md](../ehos-yaml.md)), and v5 and earlier convert to v6 without it.
   `external` includes `internal`. `needs.mail` is runtime, in the manifest's `ehos_yaml` and so in
   its digest, and not in the authority form, as D-81's `needs.people` is.
   - `reply_domains` are the domains where the application receives the answers to its mail, such
     as an address that names one of its tasks. Each is a DNS name in lowercase, with no pattern,
     as D-135's hosts are.
   - They are part of what is asked. The request shows them, and the agreement covers exactly the
     domains it was given for. A deployment that names a domain the agreement does not cover sends
     at its level, but with no reply address in that domain, until someone agrees again. A domain
     dropped from the deployment in force is refused at once.
2. **Someone holding `ehos.mail.manage` at the platform agrees, for one environment, at a level no
   wider than the one asked for.** `ehos.mail.manage` is a new capability. It holds only at the
   platform, and `ehos.administrator` holds it, as it holds every capability. No other built-in
   role holds it.
   - The agreement can be narrower than the request. An application that asks for `external` can
     be agreed `internal`.
   - It is keyed by the application's and the environment's ids. It lasts across deployments until
     it is withdrawn.
   - Mail is sent only while the deployment in force still asks. It is sent at the lower of the
     level asked for and the level agreed.
   - Each agreement, change of level and withdrawal is a recorded decision, as D-70's and D-81's
     are.
   - A new environment, such as a preview, has no agreement until someone gives one. So it cannot
     write to the company's people by accident.
3. **The workload calls as itself**, with D-81's client-credentials credential for the audience
   `ehos`. A client is given the `client_credentials` grant when its deployment asks for people or
   for mail. `POST /api/mail` lets the workload in only while the agreement is in force. That is
   checked at each call, so a withdrawal refuses the next message. Every other refusal D-81 lists
   (another environment, a removed environment, a person's credential) holds here as well.
4. **Recipients.** A call names up to 50 recipients, and each gets a message of its own, so no
   recipient sees another's address.
   - At `internal`, a recipient is a person's id in EHOS's directory, `{"person": "<id>"}`. EHOS
     looks up the address itself, and the mail API never returns it. An application that also reads
     the people directory under D-81 sees the addresses there. A disabled person, or an id
     that names no one, is refused.
   - At `external`, a recipient may also be an address, `{"address": "client@example.org"}`.
   - If any recipient is outside the level, the whole call is refused before anything is sent. The
     refusal says which recipient and why.
5. **The message is the application's own.** It has a `subject`, a required `text`, an optional
   `html` and optional `attachments`.
   - Every message has a plain-text part, as D-122 requires of EHOS's own mail. When the
     application gives no HTML, the text is the only part.
   - EHOS cleans the HTML with `html_sanitize_ex` (1.5.6 on hex.pm). Scripts, forms, frames, event
     attributes and `javascript:` addresses are removed. Links, images, tables and inline styles,
     which mail clients render, are kept, and so are `cid:` references to inline attachments.
     *Amended on 26 October 2026: no longer; the HTML is sent as written (above).*
   - A subject longer than 255 characters, or text and HTML together over 512 KB, is refused.
6. **Attachments travel in the call.** Each attachment has a `filename`, a `content_type` and its
   content in base64. With `inline: true` and a `content_id`, it is shown inside the HTML instead,
   as an image referenced by `cid:`. Swoosh's `Swoosh.Attachment` carries both kinds, from data, to
   the SMTP adapter EHOS already uses.
   - The attachments of one message may hold 10 MB together once decoded. The limit is a chart value,
     since the company's relay sets its own, and Exchange's default is lower than Google's.
     The endpoint's parser leaves `POST /api/mail` to a parser of its own that reads a body large
     enough for it, while every other route keeps `Plug.Parsers`' default of 8 MB.
   - A file name is reduced to its last path segment. A file whose name ends in an executable or
     script extension (`.exe`, `.bat`, `.cmd`, `.com`, `.js`, `.jse`, `.vbs`, `.vbe`, `.wsf`,
     `.scr`, `.msi`, `.ps1`, `.jar`, `.lnk` and the like, a list kept in code after the one Google
     Workspace documents), or whose content type says it is one, is refused. So is an encrypted
     archive, which no one on the way can look into.
   - EHOS scans nothing for malware. The company's relay does that if it scans, as it already does
     for mail sent from people's own mailboxes.
   - The same attachments go to every recipient of the call, each in a message of its own.
7. **Who the message is from.**
   - The address is always [D-36](0036-mail-over-verified-smtp.md)'s `MAIL_FROM`, which the
     company's relay is configured to send. The display name is the application's name.
   - The application may give a `reply_to`. At `internal` it is a person's id, or an address in
     one of the agreed `reply_domains`. At `external` it may be any address. A reply domain opens
     no new way out: whoever answers writes the reply, to an address the agreement already shows.
   - The application may give `in_reply_to` and `references`, so that a mail program threads one
     task's messages together and a reply carries the thread back. Each is a list of message ids
     in RFC 5322's syntax, at most 20 of them, and carries nothing but ids the application or EHOS
     made.
   - Each message carries `X-EHOS-Application` and `X-EHOS-Environment` headers, so the relay's
     log, which the company keeps, names who sent it.
8. **EHOS hands the message to the relay within the call and keeps no queue.** The answer says, per
   recipient, whether the relay accepted the message, and gives two ways to tie later facts to it.
   - `message_id` is the `Message-ID` EHOS gave the message, under `MAIL_FROM`'s domain. It is
     returned from the first version of the API, so that tracking bounces later breaks no
     application.
   - `relay_response` is the relay's final answer, as the relay wrote it. `Swoosh.Adapters.SMTP`
     returns it as text, and Exchange, Google and Postfix write their queue ids differently, so EHOS
     passes it on and parses nothing out of it.
   - A message the relay accepted can still bounce. The bounce goes to `MAIL_FROM`, which EHOS does
     not read, so the answer never says "delivered".
   - A relay that refuses a message, or cannot be reached, is reported with D-36's reason, and the
     application decides whether to try again.
   - An installation without SMTP answers `503` with `mail_disabled`, as D-36's login page does, so
     an application can say so rather than claim a message was sent.
9. **Limits and record.**
   - `POST /api/mail` is rate-limited per workload. It uses Hammer, as D-80's people API does,
     with a limit per minute and per day. Both are chart values with defaults.
   - Each call is recorded in the audit record, sent or refused, with the application, the
     environment, the level and the number of recipients. Internal recipients are recorded by their
     ids. External ones are recorded only by their domains. Attachments are recorded by their
     number, content types and total size.
   - The record never keeps the subject, the body, an attachment's name or content, or an external
     address (D-46).
10. **Where a person sees it.**
    - The console's Installation page lists the requests and agreements beside the mail settings
      ([#658](https://github.com/EmpoweredHouse/eh-os/issues/658)), with agree, change and withdraw
      for `ehos.mail.manage`.
    - The application's environment tab shows the request and its state.
    - `ehosctl` gets the same actions, with their rows in [docs/ehosctl.md](../ehosctl.md).
    - The client lives beside D-81's, in `eh_os_contract_auth` in
      [eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract). `ehos_app` uses it, so an
      application does not write OAuth or call the API by hand.

### Consequences

- Good, because the company decides in one place, per environment and per level, which
  applications may write to its people and which to anyone. It can narrow or withdraw that decision
  at once.
- Good, because an application at `internal` can reach no one outside the company whatever its code
  does, and learns no address through mail.
- Good, because the relay's credentials and TLS stay in EHOS's configuration. A company running
  Exchange or Google Workspace configures them once.
- Bad, because an application at `external` can send out whatever it holds, to anyone, under the
  company's sending address. Mitigation: the level is agreed by someone holding `ehos.mail.manage`,
  per environment, and can be withdrawn at once. Each message is in the audit record and in the
  relay's log under the application's name, and the rate limit bounds how much can leave before
  someone notices.
- Bad, because attachments make that way out wider, and a file sent under the company's address
  may carry malware an application was given. Mitigation: executables, scripts and encrypted
  archives are refused, the size is bounded, and the company's relay scans what it scans for its
  people's own mail. EHOS does not scan, so a company that wants it adds it at the relay.
- Bad, because a call with attachments is up to about 14 MB of JSON, held in EHOS's memory while it
  is sent. Mitigation: the size and the rate are bounded per workload, and only this route reads
  such a body.
- Bad, because the application's HTML goes out under the same address as EHOS's sign-in links, so
  an application could send a message that looks like one of EHOS's. Mitigation: the display name is
  the application's, and the headers name the application. If that is not enough, the next step is
  a footer EHOS adds to every application's message, or a sending address of the application's
  own.
- Bad, because sending mail now depends on EHOS being up, a further deliberate exception to
  [P-7](../TESTING.md#a1-the-nine-properties) beside D-81's. Mitigation: the call fails in words, and
  the application's commands and pages keep working. An application that cannot accept this uses
  option 2, which stays open to it.
- Bad, because there is no queue. A slow relay holds the call, and a failed message is the
  application's to retry. Mitigation: the call has a timeout, and the answer says per recipient what
  happened. A queue would be a new dependency, and EHOS does not need one until applications send in
  volume.
- Bad, because an application cannot learn from EHOS that a message bounced or was delivered, only
  that the relay accepted it. Mitigation: the answer carries the `Message-ID` and the relay's
  response, so an application can keep a delivery log now and tie later facts to it. Reading what
  comes back to `MAIL_FROM` is a later decision, with incoming mail.
- Neutral: an application with `needs.mail` and no agreement runs, and its mail is refused with the
  reason, as D-81's reading is.
- Neutral: D-140 is about sending only. Mail coming in is the application's own, as "More
  information" says.

### Confirmation

- A workload's call before agreement, after withdrawal, from another environment, or with a
  person's credential is refused, and each refusal is recorded (P-6,
  [FM-21](../TESTING.md#authority)).
- After a withdrawal, the next call with a credential already issued is refused (FM-20).
- At `internal`, an address, a disabled person and an unknown id are each refused, and nothing is
  sent to the other recipients of that call.
- An application that asks for `external` and is agreed `internal` cannot send to an address. One
  that is agreed `external` but whose deployment in force asks only for `internal` cannot either.
- Each recipient gets a message of its own, with no other recipient's address in it.
- ~~HTML with a script, a form, an event attribute or a `javascript:` link arrives without them.~~
  Since the amendment, an application's HTML arrives as written, or, with `verify_html`, is refused
  for what could run, submit or reach outside the web. A message without HTML arrives
  as text alone.
- An attachment is delivered with its name and content type, an inline one is shown where the HTML
  references it, and each recipient's message carries the same attachments.
- An executable, a script, an encrypted archive, a name with a path and attachments over the limit
  are each refused, and nothing is sent.
- The audit record of a sent call holds no subject, no body, no attachment's name and no external
  address.
- An installation without SMTP answers `mail_disabled`, and the rate limit refuses the call past it.
- At `internal`, a `reply_to` in an agreed reply domain is sent, and one in any other domain is
  refused. A reply domain the deployment adds is not used until it is agreed.
- The answer gives each recipient's `message_id` and `relay_response`, and the message carries that
  `Message-ID` and the `In-Reply-To` and `References` the application gave.
- An environment removed and created again under the same name does not inherit the agreement.

## Pros and cons of the options

### EHOS sends for the workload, at two levels agreed per environment

- Good, because both decisions are explicit, per environment, and can be withdrawn at once.
- Good, because the relay and its credentials stay in one place, and EHOS checks every recipient.
- Bad, because EHOS is on the path of every message and every attachment, and takes on HTML
  cleaning, attachment checks, limits and a new capability.

### The application sends through a provider's HTTPS API

- Good, because it works today, with D-135, and without EHOS being up.
- Bad, because EHOS sees neither the recipients nor the messages. Whoever deploys decides alone
  whether the application writes outside the company, which breaks driver 2.
- Bad, because every application holds a provider's key of its own, and a company whose mail is its
  own relay has to buy a provider for its applications.

### EHOS sends only its own layout

- Good, because nothing an application writes can look like anything but a notification from
  EHOS, and there is no HTML to clean.
- Bad, because an application cannot write the message it needs, for a client in particular. That
  breaks driver 4, which the user set on 23 October 2026.

## More information

No issue yet. Decided in conversation with the user on 23 October 2026, who asked for the
application's own content, with attachments, and for writing inside and outside the company to be
granted apart.
Reply domains, the message ids in the answer and the paragraph on mail coming in came from a use
case on [#967](https://github.com/EmpoweredHouse/eh-os/pull/967): a comment on a task that mails
the other side, whose answer lands back in the task.

Builds on D-81, whose workload principal, credential and agreement this record reuses for mail, and
on D-36, whose relay it shares. These change with it once it is accepted:

- [docs/ehos-yaml.md](../ehos-yaml.md) gets `ehos.yaml/v6`.
- The capability catalogue gets `ehos.mail.manage`.
- [docs/ehosctl.md](../ehosctl.md) gets the agreement's routes.
- The authority page under `docs/architecture/` gets the new grant.
- [P-7](../TESTING.md#a1-the-nine-properties)'s exceptions name mail.

**Mail coming in.** EHOS receives no mail, and D-140 does not change that. Until it does, an
application that reads the answers to its mail does it this way:

- It points the MX record of one of its `reply_domains` at a mail provider's inbound routing.
- It pulls the stored messages from the provider's HTTPS API, through its own egress proxy, with
  the provider's host named under `needs.egress`
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md))
  and the provider's key kept as its secret. Some providers keep inbound messages for a few days for
  exactly this.

A webhook from the provider is not the way. It would be a public route that carries no credential
EHOS issued, while every command an application serves arrives with one. Whoever agrees a reply
domain should know that the replies are read there.

Revisit when an application needs attachments larger than a relay takes, a sending address of its
own, or volume that calls for a queue. Revisit as well when messages that look like EHOS's own
become a real problem. Revisit too when an application needs to know that a message bounced or was
delivered, or when EHOS should receive mail itself. That is one later record, which reads what comes
back to `MAIL_FROM` and replaces the inbound pull above.
