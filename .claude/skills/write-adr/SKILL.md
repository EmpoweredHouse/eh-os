---
name: write-adr
description: Write, supersede or change the status of an EHOS architecture decision record in docs/adr/. Use before merging code that depends on a decision that would cost more than a day to reverse or where a reasonable engineer could have chosen differently — a library that becomes part of the public surface or the security model, a data model other components rely on, a protocol or wire format, a deviation from ARCHITECTURE.md, a deliberate trade-off against a requirement — and whenever the user asks to record, document or revisit a decision. Not for decisions D-01–D-23, which live in docs/ADR.md and are edited there; not for recording known gaps, bets or sizing, which also stay in docs/ADR.md.
---

# Writing an EHOS decision record

The reader is a technical person who was not in the room and is deciding whether to trust the
system. Write for them: what forced the decision, what was really on the table, what we gave up.

## Before writing

1. **Check it is not already decided.** Search `docs/ADR.md` (D-01–D-23, gaps `G-xx`) and
   `docs/adr/` for the topic. If an existing decision covers it, cite it instead; if the new one
   changes it, this is a supersession (below).
2. **Read what constrains it.** The relevant sections of `docs/ARCHITECTURE.md`, the requirements
   in `docs/REQUIREMENTS.md`, and the tests in `docs/TESTING.md` that would confirm it. A decision
   that contradicts the architecture says so explicitly and explains why the architecture should
   change, and the same pull request updates `ARCHITECTURE.md`.
3. **Verify facts you are about to state.** Library versions and capabilities on hex.pm or in the
   source, behaviour of our own code in the code. Prior experiments are cited by path
   (`pns_prototype/docs/adr/...`), not paraphrased from memory.

## Writing it

1. **Number.** The next free number after the highest in `docs/adr/` and `docs/ADR.md`. File name
   `docs/adr/NNNN-short-title.md`, zero-padded; `0027-…` is `D-27`. Numbers are never reused.
2. **Start from [template.md](template.md)** (MADR 4.0, trimmed). Fill the front matter: `status`,
   today's `date`, `decision-makers`.
3. **Title** states the decision as a sentence, not the topic: "EHOS signs people in and issues the
   credentials applications verify locally", not "Identity".
4. **Considered options** are the ones really considered. Two options where one is a straw man is a
   justification, not a record.
5. **Consequences** include the bad ones, each with its mitigation if there is one. A record with
   only benefits was written to win an argument.
6. **Confirmation** names the test, check or measurement that would fail if the decision stopped
   holding, preferably by its ID in `docs/TESTING.md` (`FM-xx`, `P-x`). If none exists yet, say what
   must be written.
7. **Link** with relative paths: `../ADR.md#d-07`, `../ARCHITECTURE.md#64-when-something-breaks`,
   `../TESTING.md#authority`.

## Status

- `proposed` when the user has not explicitly agreed. Never mark a decision `accepted` on your own
  judgement; ask. Code depending on a proposed decision waits.
- `accepted` once the user agreed; name them in `decision-makers`.
- `rejected`, `deprecated`, or `superseded by D-xx`.

## Superseding

An accepted record is never rewritten. Write a new record that explains what changed and why, then
edit the old one in exactly two places: its status becomes `superseded by D-xx`, and one line under
the title points to the new record.

## After writing

1. Add a row to the index in `docs/adr/README.md`.
2. Add a row to the decisions table in `docs/ADR.md` (after the last `D-xx` row), linking the file.
3. Run the relative-link check over `docs/` and fix anything broken.
4. Where code implements the decision and the reason is not obvious from the code, cite it in a
   comment: `# D-24: tokens are verified locally, never introspected`.
5. When the decision was made under an issue — a stage's step or a follow-up — the record's "More
   information" says so first ("Decided under #201"), and the issue's "Decision records" section and
   a comment on it name the record, with its status. Once the user accepts it, that is a comment on
   the issue too. The discussion stays on the issue; the record keeps the options and the outcome.
6. Everything in English.
