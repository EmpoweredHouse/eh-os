---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: []
---

# D-48 · Every name in an application manifest is at most 63 characters after its namespace, as the application's own is

Amends [D-38](0038-manifest-schema-and-digest.md), which is accepted and is not rewritten. D-38's
canonical form, its digest and its strict schema stay as they are. This record adds one rule to
what `ehos.manifest/v1` accepts.

## Context and problem statement

D-38 bounds an application's name at 63 characters, a DNS label, and the whole document at 1 MiB.
Nothing else in the document has a length limit. A role's name is checked only for its form,
`<application>.[a-z][a-z0-9_]*`, and a capability's name only for repeating its command under the
namespace.

EHOS stores a role's name in `role_bindings.role`, which is `varchar(255)`. A manifest declaring
a role whose name is longer than 255 characters is accepted, stored and activated, and then
binding that role raises PostgreSQL's `22001 string_data_right_truncation` instead of refusing:
the bindings page crashes, and the attempt leaves no row in the audit record
([D-39](0039-audit-record-of-platform-decisions.md)), because the transaction it would have been
written in is the one that failed. The document is refused nowhere, although it can never be used.

Capability names are not stored in a column of their own, but they travel further: every
credential carries the capabilities it grants ([D-33](0033-credential-format-and-keys.md)), in an
HTTP header, and the console lists them. A name of hundreds of kilobytes is accepted today.

`ehos-contract` has no limit to match. Its manifest task is its stage E10 and does not exist yet;
a command is an Elixir atom there, which the runtime caps at 255 characters.

## Decision drivers

1. A document EHOS accepts can be used: whatever a manifest may declare, EHOS can store and bind.
2. A refusal names the field and says why, at submission, as every other refusal of D-38 does.
3. The limit is a rule of the published schema a generator can check without EHOS's code, not a
   fact about one column.
4. The digest of every document v1 accepted before stays what it was.

## Considered options

1. **At most 63 characters after the namespace**, for a command, a role's name and a principal
   kind: the same limit as the application's name. The longest role or capability is 127
   characters.
2. **At most 255 characters for the whole name**, the column's length.
3. **Unbounded names stored as `text`**, with the columns widened.
4. **A new schema version, `ehos.manifest/v2`**, with the limit, leaving v1 as it is.

## Decision outcome

Chosen: **at most 63 characters after the namespace**, because it is one rule for every name in the
document, the application's included, and it leaves the stored names far inside the column.

- A capability's `command` is at most 63 characters, so its name, the namespace and the command,
  is at most 127.
- A role's name is at most 63 characters after `<application>.`.
- Each principal kind in a capability's `principals` is at most 63 characters.
- A longer one is refused at submission with the field named, as `capabilities[0].command: should
  be at most 63 character(s)` or `roles[0].name: must be at most 63 characters after taxvision.`,
  and the refusal is recorded like any other.

The schema stays `ehos.manifest/v1`. A document that meets the limit has the same canonical form
and digest as before; one that does not was never usable, so no document that worked stops
working.

### Consequences

- Good, because a role that EHOS accepts can be bound: the longest, 127 characters, fits
  `role_bindings.role` with room to spare, and the refusal happens where the document is read,
  with a message, instead of as a crash three steps later.
- Good, because the limit is the same number as the application's and is written in
  [docs/manifest.md](../manifest.md), so a generator in any language checks it without knowing how
  EHOS stores anything.
- Good, because every name in a version submitted since this change, and so in the credentials
  and console lists that come from it, is at most 127 characters. A version stored before it is
  not validated again: a capability of it can still be longer, a binding made before this change
  to a role over the limit stays, and only a new binding of such a role is refused.
- Bad, because how many capabilities a role grants is still bounded only by the document's 1 MiB,
  so a credential for a role granting hundreds of them can outgrow the header limits of the servers
  and proxies in front of an application. Bounding that is a separate decision.
- Bad, because v1 now refuses documents it accepted before. Mitigated by none of them being usable:
  a role over 255 characters could not be bound, and a shorter one over the limit has no reason to
  exist. EHOS has no installation outside development and tests yet. A version stored before this
  change is not validated again, but binding a role of it longer than the limit is refused as an
  unknown role, and recorded, instead of crashing.
- Bad, because a contract command between 64 and 255 characters, which Elixir allows, cannot be
  published. `ehos-contract`'s manifest task (E10) has to refuse it too, or its contract language
  has to bound a command's name, so the refusal comes at the build and not at submission.
- Neutral: labels, a capability's `process`, and the `engine` and `contracts` fields remain bounded
  only by the document's 1 MiB. EHOS stores them only in the canonical form, which is `text`.

### Confirmation

- Tests in `test/ehos/applications/manifest_test.exs` that a command, a role's name after its
  namespace and a principal kind of 64 characters are each refused with the field named, and that
  a document with every one of them at 63 characters is accepted.
- A test in `test/ehos/role_bindings_test.exs` that the longest role a manifest may declare, in an
  application with the longest name, is submitted, activated and bound.
- A test in the same file that roles of 64 and 300 characters after the namespace, from a version
  stored without passing through the limit and then activated, are refused and recorded when they
  are bound.

## Pros and cons of the options

### At most 63 characters after the namespace

- Good, because it is one limit for every name, the application's among them.
- Good, because 63 is also the longest DNS label and PostgreSQL identifier, so a name that meets
  it can become either without another rule.
- Bad, because it refuses names that the column could hold.

### At most 255 characters for the whole name

- Good, because it allows everything the column can hold.
- Bad, because it ties the published schema to one column's type, and the part after the dot may
  then be 191 or 254 characters depending on the application's name.

### Unbounded names stored as `text`

- Good, because nothing is refused.
- Bad, because a role or capability name could be up to 1 MiB, in every credential, audit row and
  console page that shows it.
- Bad, because it needs a migration of the bindings table for names nobody needs.

### `ehos.manifest/v2`

- Good, because v1 would keep accepting exactly what it did.
- Bad, because what v1 accepts beyond the limit cannot be used, so keeping it is keeping a crash,
  and a second schema version would have to be supported for no document that needs the first.

## More information

- The crash: `Ehos.RoleBindings.bind/4` with a role of `taxvision.` and 300 letters, from a version
  that had been accepted and activated.
- `ehos-contract`, `packages/eh_os_contract/docs/authorization.md`: the manifest task is stage E10.
- Revisit when a generator needs longer names. Raising the limit changes no digest, so it can be
  done within v1, as this record's own change is.
