---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [the review of D-48's pull request, and pull request #51, which proposed this with a bound on audit strings that D-46 took instead]
---

# D-50 · A manifest submission is refused before its document is read when the caller may register no application

Amends [D-39](0039-audit-record-of-platform-decisions.md), which is accepted and is not rewritten,
in who can make a refused manifest's row.

## Context and problem statement

`Ehos.Applications.submit_manifest/2` parses the document before it checks
`ehos.application.register`, because where the capability is needed depends on the document: at
the whole platform for an application that does not exist yet, and at the application for one
that does. So anyone with a credential for EHOS's API can `POST /api/applications/manifests` a
document of up to 1 MiB ([D-38](0038-manifest-schema-and-digest.md)), have it validated, and have
its refusal recorded, without holding anything.

What that costs is already bounded. The document is parsed before the decision's transaction
opens, so it holds no connection, and in time linear in its size. A refused one's row keeps at
most 20 reasons of at most 256 code points each
([D-46](0046-audit-records-own-account-links-and-api-refusals.md)), about 20 KiB. Still, those
20 KiB are text the caller chose, in a table nobody can clean (D-39), and a document of a few
hundred thousand empty declarations still costs seconds of CPU to validate, for anyone.

A binding of `ehos.application.register` in one environment never authorizes a submission: a
version belongs to its application, not to an environment.

## Decision drivers

1. Every decision leaves a row, a refusal included (FM-21).
2. Someone who may submit nothing cannot put text of their choosing into the record, nor make EHOS
   validate a document for them.
3. Someone who may submit is still told every reason their document is refused.

## Considered options

1. **Refuse `forbidden`, before the document is read, a caller who holds the capability neither at
   the whole platform nor at any application**, and check where exactly it is needed after
   parsing, as now.
2. **Keep the order as it is**, relying on D-46's bound on what a row keeps and on linear
   validation.
3. **Read only the application's name first**, and authorize fully before validating the rest.

## Decision outcome

Chosen option: **"Refuse before the document is read"**, because it closes the path to anyone
who holds nothing, with one query and without reading the document at all.

- A caller who holds `ehos.application.register` neither at `:platform` nor at an
  `{:application, id}` scope is refused `forbidden` before `Manifest.parse/1` runs. A binding in
  one environment counts for nothing here. The row keeps the capability and nothing from the
  document. The API answers 403, as it did for such a caller with a valid document; for a
  document that would not have parsed, it now answers 403 instead of 422.
- A caller who holds it somewhere is treated as before: the document is parsed, every reason is
  returned in full, and where the capability is needed is checked inside the decision.

### Consequences

- Good, because nobody without the capability can write anything they chose to the record: their
  row is as small as any `forbidden`, and their document is never validated.
- Bad, for an API client without the capability: a document that would not have parsed is refused
  with 403, not 422. Nothing it could fix in the document would have let it submit. Named in the
  CHANGELOG.
- Bad, because a caller who holds the capability at some application can still have up to about
  20 KiB of their choosing kept per refused request. Mitigated by that caller being someone an
  administrator trusted with an application. Rate limiting, still not built, is what would bound
  the number of rows, as D-46 says.
- Neutral: such a refusal names no application, since the document naming one is not read, so
  it is recorded at the platform, and only whoever reads the record there sees it. Before, a valid
  document for an existing application was refused at that application, where its administrators
  could read the row.
- Neutral: the check reads the caller's bindings once more, outside the decision's transaction. The
  decision checks the capability again where it is needed, so a binding removed between the two
  only makes the later check refuse.

### Confirmation

`test/ehos_web/controllers/manifest_controller_test.exs`, tagged `D-50`: a caller without the
capability who sends a document with a 100,000-character unknown field is answered 403, and the row
keeps neither refusals nor the field; a caller who holds it in one environment only, sending a
document that is not JSON, is refused the same way.

## Pros and cons of the options

### Refuse before the document is read

- Good, because it needs nothing from the document, so it cannot be fooled by it.
- Bad, because the answer for such a caller no longer says what is wrong with the document.

### Keep the order as it is

- Good, because nothing changes for any client.
- Bad, because anyone with a credential keeps a way to append text of their choosing to an
  append-only table, and to spend EHOS's CPU on validation.

### Read only the application's name first

- Good, because the check would be exact: a caller could be refused for this application only.
- Bad, because the name is inside the JSON, so the whole document is decoded first anyway, and the
  refusal still depends on what the document says about itself.

## More information

- Revisit when rate limiting exists, or when submissions come from somewhere other than the API
  and the console.
