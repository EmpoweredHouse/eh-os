---
status: accepted
date: 2026-09-25
decision-makers: [Emil]
---

# D-38 · An application manifest is strict JSON whose digest is the SHA-256 of its RFC 8785 form, with its lists of declarations sorted

*Amended by [D-48](0048-manifest-names-are-at-most-63-characters.md) (accepted, 29 September
2026):* a command, a role's name after `<application>.` and a principal kind are at most 63
characters; the canonical form and the digest are unchanged.

## Context and problem statement

[D-32](0032-application-manifest.md) decided that an application tells EHOS what it offers in an
application manifest, that versions are keyed by "the SHA-256 of its canonical form", and that EHOS
computes the digest and never trusts one it is sent. It did not say what the canonical form is, nor
how strict the schema is. Step 3 of Stage 4 stores the first versions, so both have to be fixed now:

- the digest is what makes a second submission of the same document create nothing (D-32's
  idempotence test). Two documents that mean the same thing must hash alike, and two that mean
  different things must not;
- a version's digest will be cited by activations, by the audit record (step 5) and by deployments
  (Stage 5). Changing the canonical form later changes every digest, so every stored version would
  look new;
- the generator in `ehos-contract` (step 7) should be able to compute the same digest without
  EHOS's code, so a build can print what EHOS will call its version;
- whatever the schema lets through unchecked is part of the digest, and a field EHOS ignores could
  still make two otherwise equal documents different versions.

`ehos-contract` has faced the same problem for its contract versions. Its `EhOsContract.Digest`
sorts collections of declarations and keeps the order of values inside a declaration, because a
contract is a set of declarations and moving one in the file must not move the version.

## Decision drivers

1. The same authority, submitted twice in any order or formatting, is one version.
2. Different authority is never one version.
3. Anyone can compute the digest from the published rules and a standard library, in any language.
4. The digest never changes for a stored document: not with a library upgrade, not with the runtime.
5. Nothing reaches the database that EHOS has not validated.

## Considered options

For the canonical form:

1. **RFC 8785 (JSON Canonicalization Scheme) over the document as sent.**
2. **RFC 8785 over the validated document, with its lists of declarations sorted by name.**
3. **`ehos-contract`'s own canonical form** (`EhOsContract.Digest.canonical/1`) over the decoded
   document.
4. **The SHA-256 of the bytes as sent.**

For the schema:

1. **Strict:** every field is known, an unknown field is refused.
2. **Open:** unknown fields are kept and hashed, for extensions.
3. **Lenient:** unknown fields are dropped before hashing.

## Decision outcome

Chosen: **RFC 8785 over the validated document, with its lists of declarations sorted by name**, and
a **strict** schema.

The schema, `ehos.manifest/v1`, is published in [docs/manifest.md](../manifest.md). In short:

- The top-level fields are `schema`, `application`, `capabilities` and `roles`, which are required,
  and `engine` and `contracts`, which are optional because a hand-written manifest has no honest
  value for them. Any other field, at any level, is refused.
- `application` is a DNS label that starts with a letter, as an environment's name is a DNS label.
  It is the namespace of every capability and role, part of a credential's audience, and the name
  of the application's cluster object. `ehos` is refused, because it is the platform's own namespace
  ([D-31](0031-roles-and-the-union-credential.md)).
- A capability is `<application>.<command>`, where the command is a lowercase identifier with
  underscores, and its `command` field repeats the part after the dot. It has a `label` and at
  least one principal kind. A role is `<application>.<name>`, has a `label`, and names at least one
  capability of the same manifest. There is at least one role. Nothing is listed twice.
- A manifest is at most 1 MiB.

The digest:

1. The document is decoded and validated.
2. The lists that are sets of declarations are sorted: `capabilities` and `roles` by `name`,
   `contracts` by `name`, and the strings in a role's `capabilities` and a capability's
   `principals`. No other list exists in v1.
3. The result is serialised with RFC 8785, using the `jcs` package.
4. The digest is `sha256:` followed by the lowercase hex SHA-256 of those bytes.

EHOS stores the canonical form, not the bytes it was sent, so what is stored is what the digest
covers.

### Consequences

- Good, because resubmitting the same authority in another order, or reformatted, changes nothing,
  as D-32 requires.
- Good, because the rules are a published RFC and one sorting step. A generator in any language can
  print the digest EHOS will compute.
- Good, because the sorting follows `ehos-contract`'s own rule: collections of declarations are
  sorted, and values inside a declaration are not. Both repositories mean the same thing by "the
  same".
- Good, because a strict schema means the digest covers only fields EHOS understands and
  validated.
- Bad, because the canonical form is fixed for `ehos.manifest/v1`. A later change to it is a new
  schema version, not an edit. Mitigated by the schema version being inside the document, so v2
  can have other rules while v1 documents keep their digests.
- Bad, because a strict schema refuses a document from a newer generator that added a field. The
  generator and EHOS have to agree on the schema version. Mitigated by the refusal naming the field.
- Bad, because `jcs` is a small package with one maintainer. Mitigated by v1 documents containing
  only objects, arrays and strings, where RFC 8785 is sorted keys and JSON's minimal escaping. A
  test pins the canonical bytes of a known document, so a change in the package fails CI instead of
  moving digests.
- Neutral: labels are part of the digest. Relabelling a command makes a new version, which is
  right: the label is what a person reads before binding the role.

### Confirmation

- A test that the same manifest with its lists and keys reordered, and reformatted, has one digest
  and makes one version (D-32's idempotence test).
- A test that pins the canonical bytes and the digest of the fixture manifest.
- Tests that an unknown field, a capability outside the application's namespace, a role naming an
  undeclared capability, a duplicate, the name `ehos`, and a document over 1 MiB are refused, each
  with the field named.
- The example in [docs/manifest.md](../manifest.md) is validated by a test, so the published schema
  and the code cannot disagree about it.

## Pros and cons of the options

### RFC 8785 over the document as sent

- Good, because it is the standard with no additions.
- Bad, because reordering the capabilities, which means nothing, makes a new version.

### RFC 8785 over the validated document, lists of declarations sorted

- Good, because only meaning changes the digest.
- Bad, because it is the standard plus one step that has to be written down and implemented by
  anyone who computes the digest.

### `ehos-contract`'s canonical form

- Good, because it already exists and has the right rule for sorting.
- Bad, because it is not JSON and not a standard, so only Elixir code with that package can compute
  it, and EHOS would depend on `ehos-contract`'s internals for its own identifiers.

### The SHA-256 of the bytes as sent

- Good, because it is trivial.
- Bad, because whitespace makes a new version.

### An open schema

- Good, because generators could add fields without EHOS changing.
- Bad, because EHOS would hash and store what it has not validated, and two documents differing
  only in an extension would be two versions with the same authority.

### A lenient schema

- Good, because newer generators keep working.
- Bad, because the submitter cannot tell that EHOS ignored something they meant.

## More information

- `eh-os-contract`, `packages/eh_os_contract/lib/eh_os_contract/digest.ex`: the same distinction,
  for contract versions.
- [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785); `jcs` 0.2.0 on hex.pm (Apache-2.0, depends
  on Jason).
- Revisit when a manifest needs a field v1 does not have: that is `ehos.manifest/v2`, with its own
  rules.
