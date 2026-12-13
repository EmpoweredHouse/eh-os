# The mail API

An application's server sends mail through EHOS as itself
([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)),
over the installation's relay, as far as its mail agreement there allows. Its `ehos.yaml/v6` asks for
it in `needs.mail`, and someone who holds `ehos.mail.manage` agrees, per environment, on the
Installation page or through [the agreements API](agreements-api.md).

## The credential

The workload takes a credential with OAuth's client credentials grant, proving itself with the key
EHOS gave it, exactly as for reading the people ([people-api.md](people-api.md#an-application-reading-the-people)).
A person's credential is refused here, whatever its roles.

## Sending

```http
POST /api/v1/mail
Authorization: Bearer <the workload's credential>
Content-Type: application/json

{
  "to": [{"person": "6f1c…"}, {"address": "client@example.org"}],
  "subject": "A document waits for your approval",
  "text": "Open it at https://office.example.org/d/42.",
  "html": "<p>Open it <a href=\"https://office.example.org/d/42\">here</a>.</p>",
  "reply_to": {"address": "t-42@reply.office.example.org"},
  "in_reply_to": ["<t-42-1@reply.office.example.org>"],
  "references": ["<t-42-1@reply.office.example.org>"],
  "attachments": [
    {"filename": "approval.pdf", "content_type": "application/pdf", "content": "JVBERi0xLjcK…"},
    {"filename": "logo.png", "content_type": "image/png", "content": "iVBORw0KGgo…",
     "inline": true, "content_id": "logo"}
  ]
}
```

| Key | What it is |
| --- | --- |
| `to` | 1 to 50 recipients, each `{"person": id}`, a person in EHOS's directory not disabled, whose address EHOS looks up and never returns, or `{"address": …}`, only under an `external` agreement. Each gets a message of its own |
| `subject` | 1 to 255 characters on one line |
| `text` | The message as plain text; required |
| `html` | Optional. Sent as given: EHOS does not clean it, and what a mail program shows of it is the mail program's to decide (D-140, amended by #1023). HTML that is only blanks is none. `text` and `html` together are at most 512 KB |
| `verify_html` | Optional, `false` when not given. With `true`, EHOS reads `html` as a browser does (an HTML5 parser), the text of its comments too, since Outlook renders what its conditional comments hold, and refuses it when it has a script, a form, a frame, an object, an embed, an applet, a `<base>`, a `<meta http-equiv>` that refreshes or sets a cookie, an attribute whose name starts with `on`, or an address whose scheme is not `http`, `https`, `mailto`, `tel` or `cid`, a UNC path (`\\host\share`) included: in an attribute that holds one (`href`, `src`, `srcset`, `action`, `background`, `poster`, `ping`, `xlink:href` and the like, and an SVG animation's values) or in a stylesheet, inline or in `<style>`, its escapes decoded. Each is a reason of the `invalid` refusal, at most 20, given once the message is otherwise valid; the HTML is never changed, only sent as written or refused |
| `reply_to` | Optional: a person, an address in a reply domain the agreement covers, or under `external` any address |
| `in_reply_to`, `references` | Optional: at most 20 message ids each, `<id@domain>`, so a mail program threads the messages |
| `attachments` | Optional: at most 20 files, 10 MB together once decoded, each with its `filename`, cut to its last path segment and holding no quote or semicolon, its `content_type` and its `content` in base64. One with `"inline": true` and a `content_id` is an image the HTML shows as `<img src="cid:<content_id>">`. Every recipient's message carries the same files |

An attachment is refused when it is:

- an executable or a script, by its extension (the list Google Workspace refuses: `.exe`, `.bat`,
  `.js`, `.vbs`, `.msi`, `.ps1`, `.jar`, `.lnk` and the like, final dots and spaces ignored), its
  content type, or its first bytes (a Windows, Linux or macOS program, or a `#!` script);
- a message (`message/…`), whose parts EHOS does not check;
- a ZIP archive with an encrypted entry or an entry named as a program, or a 7z or RAR archive,
  which EHOS cannot look into.

An inline file needs `html` that shows it. EHOS scans nothing for malware: the company's relay
does, if it scans. With a workload's credential, the route reads a JSON body larger than the usual
limit of 8 MB. The limit is what these files take in base64. Each node of the governance plane
reads one large message at a time: a body past 8 MB, or one whose JSON needs much memory to
decode, such as long text escaped throughout. Another large message meanwhile is answered 429,
with `Retry-After`; send it again after that wait. A body past 8 MB must say its length in
`Content-Length`, and come within 60 seconds after its first 8 MB. A body past 8 MB under a
credential that does not verify, or none, is answered 401, not 413, so a workload whose credential
EHOS no longer takes, as after its keys rotate, takes a new one and sends again.

Every message comes from the installation's sending address (`MAIL_FROM`) under the application's
name, with a `Message-ID` under that address's domain and the headers `X-EHOS-Application` and
`X-EHOS-Environment`, which EHOS adds before the relay takes the message; whether the relay keeps
them in its own log is the relay's.

The answer is 200 `{"messages": [...]}`, one per recipient in the order given:

```json
{"to": {"person": "6f1c…"}, "sent": true, "message_id": "<…@office.example.org>", "relay_response": "2.0.0 OK …"}
```

- `relay_response` is the relay's last answer as it wrote it, which names its queue id in its own
  words; EHOS parses nothing out of it, and it is null where the relay said nothing.
- `sent: false` comes with `reason`: the relay did not take the message, did not answer within 30
  seconds, or the call's two minutes had passed before its turn. The others were still tried.
  Trying that one again is the application's choice. A call cut off on the way, by a proxy's
  timeout, may have sent some messages already, so a retry without
  [its key](#trying-a-call-again) can send them twice.
- `sent: true` means the relay took the message, not that it was delivered: a bounce goes to
  `MAIL_FROM`, which EHOS does not read. Keep `message_id` to tie what you learn later to it.

## Trying a call again

A call may be named by an `Idempotency-Key` header
([D-147](adr/0147-a-workload-names-a-mail-call-with-an-idempotency-key-and-ehos-remembers-it-for-a-day-answering-a-repeat-with-what-the-first-sent.md)),
so that a call cut off on the way, timed out, or answered 5xx can be sent again without mailing
anyone twice:

```http
POST /api/v1/mail
Authorization: Bearer <the workload's credential>
Content-Type: application/json
Idempotency-Key: 5f0c9a1e-2b7d-4c3e-9a8f-0d6e4b1c2a37
```

- The key is 1 to 255 visible ASCII characters, taken as given; a new random UUID for each message
  is what to send. It is the workload's own: another application's, or another environment's, same
  key is another key.
- A call takes its key once it passes every check above. A refused call takes none, so the same key
  can be sent again once the refusal no longer holds; a repeat goes through the checks again first.
- For 24 hours from the first call, a repeat with the same key and the same body sends nothing, is
  not counted against the day, and is answered the first call's `200`, each recipient's `sent`,
  `message_id`, and `relay_response` or `reason` as they were. The same JSON with its keys in
  another order is the same body, and a key EHOS does not read is no part of it.
- After 24 hours the key is a new one, and a call with it sends again.
- Without the header a call is never matched to another.

A repeat is refused, sending nothing, when:

- 422 `idempotency_key_reused`: the key named a call with another body in the last 24 hours;
- 409 `idempotency_key_in_progress`: the first call is still sending, begun less than 5 minutes
  ago. Try again shortly: a call ends within its two minutes;
- 409 `idempotency_key_abandoned`: the first call began 5 minutes ago or more and never ended, as
  when the node of the governance plane that took it stopped while it sent. EHOS does not know
  which of its messages went. A call with a new key sends them all again; whether to is the
  application's choice.

`EhosContract.Auth.Mail.deliver/1` takes the key as `idempotency_key:`
([ehos_contract](https://github.com/EmpoweredHouse/ehos_contract)).

## Refusals

A refusal sends nothing and is `{"error", "message", "reasons"}`, each reason naming the value it is
about, such as `to[1].address`:

- 403 `forbidden`: a person's credential;
- 403 `not_agreed`: no mail agreement is in force for the application in this environment, or its
  active deployment asks for no mail;
- 403 `beyond_agreement`: a recipient or the reply address the agreement does not allow, a person
  disabled, or an id that names no one;
- 422 `invalid`: the message is not one, an attachment included, every reason at once, or its
  `Idempotency-Key` is not one;
- 429 `too_many_calls` past 60 calls a minute, and `too_many_messages` when a call would pass 1000
  messages a day, counted per workload on each node of the governance plane, so calls made at once
  may pass it by what each of them sends;
- 429 `too_many_calls`, with `Retry-After`, for a large message while the node reads another one,
  as [sending](#sending) says;
- 503 `mail_disabled`: the installation sends no mail;
- 409 and 422 for a key, as [trying a call again](#trying-a-call-again) says.

## What is recorded

Every call sent, and every refused one up to the bound below, is `mail.send` in the audit record,
under the workload: the level, how many recipients, people by their ids, addresses by their domain
only, how many attachments, their types and their size together, and how many the relay took. Never
the subject, a body, a reply address, an address, or a file's name or content. A repeat answered
with what its key's first call sent decides nothing new and is not recorded again; one refused for
its key is.

A workload's refused calls are rows up to 60 a minute for each reason, on each node of the
governance plane. Past that, a call is refused all the same and left out of the record, so a
workload looping on a message it may not send cannot fill it. How many were left out is written to
EHOS's own logs once a minute: one line for each of the 100 most refused keys, a key being a
workload and a reason, and the rest summed
([D-145](adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), #1000).

## Mail coming in

EHOS receives no mail. How an application reads the answers sent to its reply domains is in D-140's
"More information".
