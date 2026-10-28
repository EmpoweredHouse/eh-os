---
status: accepted
date: 2026-10-27
decision-makers: [Emil]
consulted: [D-38, D-39, D-46, D-140, D-145]
---

# D-147 · A workload may name a mail call with an `Idempotency-Key`, and for a day EHOS answers a repeat of it with what the first call sent, sending nothing again

## Context and problem statement

`POST /api/v1/mail` sends each recipient's message within the call and keeps no queue
([D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
point 8). A call that times out on the way, is cut off, or is answered 5xx may have sent some of
its messages already. Since
[eh-os-contract#455](https://github.com/EmpoweredHouse/eh-os-contract/pull/455), the client's
`EhOsContract.Auth.Mail.deliver/1` says so: `{:error, :outcome_unknown}`, apart from
`{:error, :unavailable}`, where nothing was sent.

After `:outcome_unknown` an application has two choices today, and both are wrong for a message
that matters, such as a monthly request for documents: try again and perhaps mail someone twice,
or give up and perhaps mail no one. D-140 left the choice to the application, but gave it nothing to
make the choice with. The fix is the one HTTP APIs that take money or send messages use: the caller
names the call with a key, and the server answers a repeat of the key with what the first call did
([#1016](https://github.com/EmpoweredHouse/eh-os/issues/1016)).

The governance plane runs on several nodes that share no memory, behind a load balancer, so a
repeat may reach a node other than the first.

## Decision drivers

1. **A repeat sends nothing new.** While a key is remembered, no recipient gets a second message
   from it, whichever node takes the repeat and however many repeats arrive at once.
2. **The application learns what happened.** A repeat answers what the first call answered, or
   says why it cannot.
3. **A mistake in the application shows.** A key used again for another message is the
   application's defect, and is said so rather than hidden.
4. **Nothing new is kept for long.** What EHOS stores to answer a repeat is gone once the window to
   repeat in has passed, and the audit record keeps no more than D-140 and
   [D-46](0046-audit-records-own-account-links-and-api-refusals.md) allow.
5. **Nothing changes for a call without a key**, and for anything D-140 checks.

## Considered options

1. **A key per workload, kept for a day in EHOS's database with the first call's answer.**
2. **The key in each node's memory**, with Cachex or ETS.
3. **No key: the application threads its own retry** by sending each message with a
   `Message-ID` it chooses and asking EHOS whether one was sent.

## Decision outcome

Chosen option: **"A key per workload, kept for a day in EHOS's database with the first call's
answer"**, because it is the only option that holds across nodes (driver 1) without a new query API,
and it is the form the IETF's draft for the header and the payment APIs already use, so an
application's developer knows it.

1. **The header.** `POST /api/v1/mail` takes an optional `Idempotency-Key` header, as the IETF
   HTTPAPI working group's draft names it. Its value is 1 to 255 visible ASCII characters, taken as
   given. A random UUID is what a client should send. A key that is not one, or given twice, is
   refused `422 invalid`, before anything is sent. Without the header, the call is what D-140 says.
2. **Scope.** A key belongs to the calling workload, which is one application in one environment
   (D-81). The same key from another workload is another key.
3. **Where it is kept.** A table, `mail_idempotency_keys`, holds one row for each workload and key:
   the SHA-256 of the message as EHOS read it, in [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785)'s
   canonical form, as [D-38](0038-manifest-schema-and-digest.md) digests a manifest, each attachment
   by its own SHA-256, so the same JSON written in another order is the same message, and a key
   EHOS does not read is no part of it; when the call began; and, once it ended, what
   each recipient came to. A unique index on the workload and the key decides which of two calls
   at once owns the key, on any node.
4. **How long.** A key is remembered for 24 hours from its first call. Past that, it is a new key,
   and EHOS's pruner (`Ehos.SignIn.Pruner`, every 15 minutes) deletes the row.
5. **When a call takes its key.** D-140's checks come first, unchanged: the workload, mail at the
   installation, the agreement, the message and its recipients. A call they refuse sends nothing
   and takes no key, so the same key can be used again once the refusal no longer holds, such as
   after an agreement is given. A call that passes them takes the key, then is counted against the
   day; one refused there gives the key back. A repeat goes through the same checks before its key
   is looked at, so one that something since refuses, such as a withdrawn agreement, is answered
   that refusal, and sends nothing either way.
6. **What a repeat is answered.**
   - The first call ended: `200` with its answer, each recipient's `sent`, `message_id`, and
     `relay_response` or `reason`, as the first call gave them. Nothing is sent, nor counted
     against the day.
   - The first call is still sending, begun less than 5 minutes ago: `409
     idempotency_key_in_progress`. D-140 bounds a call to 2 minutes, so the application tries again
     shortly.
   - The first call began 5 minutes ago or more and never ended, as when its node stopped while it
     sent: `409 idempotency_key_abandoned`. EHOS does not know which of its messages went. The
     application decides, and a new key sends them all again.
   - The body differs from the first call's: `422 idempotency_key_reused`, whatever state the
     first is in. Nothing is sent.
7. **What is recorded.** The first call is recorded as D-140 says, once. A repeat answered with
   the first call's answer decides nothing new and is not recorded. A repeat refused by its key is
   `mail.send` refused, with its reason, up to
   [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)'s
   bound. The key's row is not the audit record: it keeps no subject, body or recipient, only the
   message's digest and the results without their recipients. A repeat takes the recipients from
   its own message, which the digest shows is the same. The relay's answer in each result is kept
   as the relay wrote it, and may name the recipient's address
   ([D-36](0036-mail-over-verified-smtp.md)).
8. **The client.** `EhOsContract.Auth.Mail.deliver/1` takes an `idempotency_key:` option, a string
   it checks before asking EHOS, and sends it as the header. Its documentation says to try again
   after `:outcome_unknown` with the same key, and after `:unavailable` with either.

### Consequences

- Good, because an application can try again after any failure on the way and mail no one twice,
  for a day, which covers a restart, a deployment and a night's outage.
- Good, because a key used again for another message is refused at once, so the defect shows in
  the application's tests rather than as mail that silently never went.
- Good, because a call without a key, and every check D-140 makes, are unchanged, and no route is
  added, so `ehosctl` and [docs/ehosctl.md](../ehosctl.md) do not change.
- Bad, because the relay's answer, which may name the recipient's address, is kept for a day in a
  table outside the audit record. Mitigation: only the workload that sent it can read it back,
  through the same answer it was already given, and the pruner deletes it a day later.
- Bad, because a call cut off while sending leaves EHOS unable to say which of its messages went:
  the application learns `idempotency_key_abandoned`, not a list. Mitigation: it is rare, since a
  node must stop within the 2 minutes of a call, and D-140's answer per recipient is still the
  normal path. Recording each message as it is sent would close it, at a write per message.
- Bad, because every call with a key costs two writes and one more row for a day. At D-140's 1000
  messages a day per workload, that is at most 1000 rows per workload.
- Neutral: a repeat after an agreement is withdrawn or narrowed, or a recipient disabled, is
  refused as a new call is, `not_agreed` or `beyond_agreement`, not answered with what the first
  sent, so an application that never got the first answer does not learn its `message_id`s then.
  It sends nothing either way, and what the first call sent is in the audit record, unless
  writing that record failed.

### Confirmation

Tests in `test/ehos/mail_test.exs` and `test/ehos_web/workload_mail_api_test.exs`, written
with the change:

- a call repeated with its key sends once, answers the same, and counts once against the day;
- the same key from another workload sends;
- a key past 24 hours sends again, and the pruner deletes it;
- a key used with another body is refused `422 idempotency_key_reused`;
- a repeat while the first sends is `409 idempotency_key_in_progress`, and one past 5 minutes is
  `409 idempotency_key_abandoned`;
- calls with one key at once send one message per recipient;
- a refused call takes no key, and one that raises before sending gives it back.

## Pros and cons of the options

### A key per workload, kept for a day in EHOS's database

- Good, because every node sees the same keys, and the unique index decides a race.
- Good, because it is the IETF draft's and the payment APIs' form.
- Bad, because it adds a table, its writes and its pruning.

### The key in each node's memory

- Good, because it needs no table and no write.
- Bad, because a repeat that reaches another node, which a load balancer does freely, sends again:
  it fails driver 1 exactly where a repeat is likely, after a cut connection.

### The application threads its own retry with a `Message-ID` it chooses

- Good, because EHOS keeps nothing new.
- Bad, because it needs a query API for what was sent, which EHOS does not keep (D-46 keeps no
  message), and the application must still make a check-then-send safe on its own side.

## More information

Decided under [#1016](https://github.com/EmpoweredHouse/eh-os/issues/1016), found while fixing
[eh-os-contract#451](https://github.com/EmpoweredHouse/eh-os-contract/issues/451). Amends
[D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
point 8: a call cut off on the way can now be tried again with its key.

The header follows the IETF HTTPAPI working group's draft "The Idempotency-Key HTTP Header Field",
which is not yet an RFC. Its `409` for a call in progress and `422` for a key used for another
request are taken as they are. The draft writes the value as a structured-field string in quotes,
and EHOS takes the value as given, so a client that quotes it sends a different key than one that
does not, which is the same key on each retry either way.

Revisit when an application needs a longer window than a day, when calls cut off while sending stop
being rare, or when D-140's revisit brings a queue, which would take the key with the message.
