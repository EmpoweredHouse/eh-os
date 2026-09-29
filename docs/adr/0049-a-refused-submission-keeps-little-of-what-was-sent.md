---
status: proposed
date: 2026-09-29
decision-makers: []
consulted: [the review of D-48's pull request]
---

# D-49 · A manifest submission is refused before its document is read when the caller may register nothing, and no string value an audit row keeps is longer than 512 bytes

Amends [D-39](0039-audit-record-of-platform-decisions.md), which is accepted and is not rewritten.
D-39's table and its database roles stay as they are. This record says how much of what a caller
sent a row keeps, and who can make a refused manifest's row.

## Context and problem statement

A refused submission is recorded as `manifest.submit` with the reason `invalid` and, in
`details.refusals`, the messages the document was refused with, at most 20 of them. Several
messages quote what the document held: an unknown field's name, a value listed twice, a principal
kind that is not an identifier, a capability a role names but the manifest does not declare. None
of those values has a length limit of its own, so one message can be as long as the document,
1 MiB ([D-38](0038-manifest-schema-and-digest.md)). A field whose name repeats a value, listed
twice, puts the value into three messages.

`Ehos.Applications.submit_manifest/2` parsed the document before it checked
`ehos.application.register`, because where the capability is needed depends on the document: at
the whole platform for an application that does not exist yet, and at the application for one
that does. So anyone signed in, with a credential for EHOS's API, could `POST
/api/applications/manifests` and have about 1 to 1.5 MiB of text of their choosing written to
`audit_events` per request, without holding anything. The table is append-only
(D-39), so nothing written there can be removed.

[D-46](0046-audit-records-own-account-links-and-api-refusals.md) accepted that anyone who can
reach the console can add rows, and mitigated it as D-39 did: nothing the caller typed is kept.
The manifest's refusals were not the only exception. `agent.create` keeps the name asked for,
refused or not, and anyone signed in may ask; `role_binding.bind` keeps the role and
`role_binding.unbind` the binding's id before either is checked. A LiveView event can carry
8 MB.

A row can also fail to be written, and then the decision is not recorded at all: PostgreSQL's
`jsonb` refuses a NUL character, so a refusal quoting `"a\u0000b"` raised in the insert. And a
message was passed through Ecto's placeholder substitution, which called `String.to_existing_atom`
on any `%{name}` in it, so an unknown field named `a%{anything}` crashed the parse inside the
transaction, before any row.

## Decision drivers

1. Every decision leaves a row, a refusal included (FM-21). Bounding the rows must not drop one.
2. A row holds little that the caller chose, and nobody can make it large.
3. Someone who may submit is still told every reason the document is refused, in full.
4. A reason in the record still says which field and why.

## Considered options

1. **Refuse a caller who may register nothing before the document is read, and cut each reason a
   row keeps to 512 bytes.**
2. **Cut each value a message quotes**, in the manifest's validation, to a fixed length.
3. **Keep only the fields a document was refused on**, as a refused changeset's row does, and no
   message.
4. **Refuse before parsing only**, with rows as they are.

## Decision outcome

Chosen: **option 1**.

- A caller who holds `ehos.application.register` neither at the whole platform nor at an
  application is refused `forbidden` before the document is decoded. A binding in one environment
  counts for nothing here: a submission is never authorized there. The row keeps the capability and nothing from the document. The API answers
  403, as it did for such a caller with a valid document; with a document that would not have
  parsed, it now answers 403 instead of 422.
- A caller who holds it somewhere is refused, as before, with every reason, and after parsing
  where it is needed. The console's message and the API's 422 body carry each reason in full.
- The row keeps at most 20 reasons, as before.
- Every string a row keeps in `details`, whatever the action, is valid UTF-8 without NUL and at
  most 512 bytes. Bytes that are not UTF-8, and NUL, become U+FFFD, so the row can always be
  written. A longer string keeps at most 254 bytes of its start and of its end around `…`, in
  whole code points, so a reason keeps the field it names and why; only those two ends are read,
  so a string of megabytes costs no more than a short one. This is done where every row is
  built, in `Ehos.Audit`.
- A placeholder in a message that names no option of the validation is left as it is.
- An agent's name is refused when its column could not hold it: bytes that are not UTF-8, NUL,
  or more than 255 code points, which 80 characters with marks can be. Other control characters
  are refused too, as a rule of EHOS's own. Its limit of 80 characters is unchanged.

### Consequences

- Good, because nobody without the capability can write to the record anything they chose: their
  row is as small as any `forbidden`.
- Good, because a row of a refused manifest is at most about 10 KiB, whoever sent it, and every
  string in any row is bounded, whichever action wrote it.
- Good, because the bound is in `Ehos.Audit`, where every row is built, so a message or a detail
  added later is bounded too.
- Good, because a reason keeps its start and its end, where the field and why are; only the
  middle of what it quotes is lost.
- Good, because no string in `details` can make a row fail to be written, and the manifest's and
  the agent's own inputs no longer crash their decision before it is recorded, so FM-21 holds for
  them.
- Bad, because other decisions can still crash before their row on an email address that nothing
  refuses before the database does. Not fixed here:
  - a sign-in with a password, and a request for a sign-in link, both open to anyone: an address
    with NUL makes the lookup raise, and no `session.sign_in` or `session.link_request` row is
    written;
  - an invitation, and a person's request to change their address: an address with NUL makes the
    lookup raise, and one of 160 characters that are more than 255 code points the insert of the
    token's `sent_to`, and no `person.invite` or `person.email_change_request` row is written.
- Bad, because the record no longer has what a long value was. Mitigated by the submitter having
  had every reason in full, and by the value being refused anyway.
- Bad, because a caller who holds the capability at some application can still write up to about
  10 KiB of their choosing per request. Mitigated by that caller being someone an administrator
  trusted with an application. Rate limiting is still not built, and is what would bound the number
  of rows, as D-46 says.
- Bad, for an API client without the capability: a document that would not have parsed is now
  refused with 403, not 422. Nothing it could have fixed in the document would have let it submit.
  Named in the CHANGELOG.
- Bad, because a row's `details` still has no limit on how many strings it holds. Mitigated by
  refusals being cut to 20, and by the other lists being validated names: an activation's diff.
- Neutral: map keys are not cut. They are the code's own, or role names from a validated
  manifest, which D-48 (proposed, in
  [EmpoweredHouse/eh-os#48](https://github.com/EmpoweredHouse/eh-os/pull/48)) bounds at 127
  characters. Until D-48 is in force a role name has no limit, and an activation's diff can carry
  a long one as a key.
- Neutral: the parse still runs inside the decision's transaction for a caller who holds the
  capability somewhere. Its cost is separate work.

### Confirmation

- `test/ehos_web/controllers/manifest_controller_test.exs`: a caller without the capability who
  sends a document with a 100,000-character unknown field is answered 403, and the row keeps
  neither refusals nor the field; a caller who holds it in one environment only is refused the
  same way.
- `test/ehos/audit_test.exs`: a manifest refused for a long unknown field and a long undeclared
  capability keeps each reason to at most 512 bytes of valid UTF-8, and the cut one still says
  why; cuts inside a two-byte letter drop it; a 100,000-character agent name and binding id are
  kept to 512 bytes, and an agent name with NUL is refused and recorded.
- `test/ehos/applications/manifest_test.exs`: an unknown field named like a placeholder is
  refused by that name.
- FM-21's tests, which check that each kind of refusal leaves a row, still pass.

## Pros and cons of the options

### Refuse early, and cut each reason in the record

- Good, because it closes the path open to anyone signed in, and bounds what is left.
- Bad, because it is two changes in two places.

### Cut each quoted value in the validation

- Good, because the submitter's messages are short too.
- Bad, because every message that quotes has to remember to, and one that forgets is unbounded
  again.
- Bad, because the submitter can no longer see the whole value they sent, which is theirs.

### Keep only the fields refused

- Good, because nothing the caller typed is kept, as for a refused changeset.
- Bad, because "roles[0].capabilities" alone does not say which capability was undeclared, which
  is what someone reading the record after a failed release needs.

### Refuse before parsing only

- Good, because it is one change.
- Bad, because anyone holding the capability at one application can still write 1 MiB per request
  into a table nobody can clean.

## More information

- `Ehos.Audit.attempted/1` bounds what a form sent in place of an id to 64 code points, for the
  same reason.
- Revisit when rate limiting exists, or when the record has to keep a refused document whole, which
  would then belong in a table of its own, not in an append-only row.
