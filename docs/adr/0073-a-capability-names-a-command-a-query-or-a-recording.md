---
status: accepted
date: 2026-10-05
decision-makers: [Emil]
consulted: [eh-os#174, eh-os-contract#133, appunite-equipment field test]
---

# D-73 · A capability in `ehos.manifest/v2` names a command, a query or a recording, and a role may hold any of them

Extends [D-31](0031-roles-and-the-union-credential.md) and [D-32](0032-application-manifest.md):
a capability is derived from a declared command, query or recording, never typed in. Takes the
unscoped part of [D-40](0040-queries-in-the-contract-with-scope.md) (proposed), queries as
capabilities beside commands, and leaves its scope dimensions to that record.

## Context and problem statement

`eh_os_contract` authorises three kinds of call by capability: a command (`dispatch`), a query
(`query`) and a recording of an event a person observes rather than decides (`record`,
`recorded_by:`). `EhOsContract.Model.capabilities/1` lists all three with their roles. The manifest,
the only way roles reach EHOS (D-32, D-52), carries commands alone: a capability requires `command`,
and its name must be `<application>.<command>`. The generator therefore leaves queries and
recordings out, the roles EHOS binds hold commands only, and the `cap` claim of every credential
EHOS issues lacks them.

The first application built with `ehosctl init` and deployed by digest (AppUnite's equipment app, 5
October 2026) showed the cost: a person bound to its only role signed in and was refused the first
page, `missing_capability` on its `inventory_list` query, and could not record a computer's return or
loss at all ([eh-os#174](https://github.com/EmpoweredHouse/eh-os/issues/174)). Any application whose
people read through its contracts is unusable on EHOS until roles can hold queries and recordings.

## Decision drivers

- A role grants everything a person needs to do their part of the process, reads included (D-31).
- A capability stays derived from a declaration, so a person binding a role reads what the contract
  declares (D-15, D-31).
- Every manifest submitted so far keeps its manifest and authority digests: re-submitting it must
  not create a new version.
- Nothing downstream of the manifest changes: the credential carries names (D-33), the verifier
  checks names (D-34).

## Considered options

1. A capability carries exactly one of `command`, `query` and `record`, each repeating the part of
   its name after the dot.
2. A capability carries `kind` (`command`, `query`, `record`) and `declaration`.
3. Separate lists, `offers.queries` and `offers.records`, beside `offers.capabilities`.

## Decision outcome

Chosen option: **1**, because it continues the shape D-38 gave `command` (a field that repeats the
name after the dot, checked against it), it is additive, and a manifest of commands is unchanged
byte for byte in its canonical form.

- In `ehos.manifest/v2`, a capability has exactly one of `command`, `query`, `record`; each is a
  lowercase identifier of at most 63 characters (D-48), and `name` is `<application>.<that value>`.
- `ehos.manifest/v1` is unchanged: `command` stays required, and `query` and `record` are unknown
  fields.
- The canonical form writes only the one a capability has, so existing digests stand.
- Roles name capabilities as before; a role may hold capabilities of all three kinds.
- No scope: a query capability carries none, and a binding none for it. D-40 decides scope.

### Consequences

- Good, because a deployed application's people can read and record through its contracts with the
  roles its manifest offers.
- Good, because the change is confined to validation and the canonical form: storage, bindings,
  credentials, the verifier and the deploy preview read capability names only.
- Bad, because the deploy preview and the application page compare capabilities by name, so a
  capability that changes kind under the same name shows as unchanged there, though the authority
  digest changes and the deployment asks for `ehos.application.register`. Two capabilities of one name
  are refused (`validate_unique_names`), so a manifest cannot offer a query and a recording of one
  name either; eh_os_contract refuses a query named like a command (N1), and is extended to refuse one
  named like an event, so that its generator never writes such a pair.
- Neutral: the generator in eh-os-contract emits queries and recordings once this is deployed
  ([eh-os-contract#133](https://github.com/EmpoweredHouse/eh-os-contract/issues/133)); until then
  manifests are unchanged.

### Confirmation

`test/ehos/applications/manifest_v2_test.exs`: a query and a recording are accepted, named and held
by a role, and written into the canonical and authority forms; a capability with none of the three,
or two of them, is refused, and so is a name that does not repeat its declaration; a v1 capability
with `query` is refused as an unknown field. The pinned digests of the v1 and v2 fixtures, unchanged,
confirm that existing manifests keep theirs.

## Pros and cons of the options

### 1. Exactly one of `command`, `query`, `record`

- Good, because it is additive and keeps every existing digest.
- Good, because it reads like the field it extends, and the name check is the one D-38 settled.
- Bad, because "exactly one of three" is a rule a JSON Schema states less plainly than an enum.

### 2. `kind` and `declaration`

- Good, because one field names the kind, open to a fourth.
- Bad, because `command` becomes either an alias of `declaration` or a breaking rename, and a `kind`
  defaulted to `command` and always written changes the digest of every manifest.

### 3. Separate lists

- Good, because each list keeps a single shape.
- Bad, because roles, uniqueness, the diff and the preview would each learn three lists, for no
  difference in what a credential carries.

## More information

Revisit when D-40 is decided: a scoped query capability adds its scope field to the capability shape
chosen here, not a new one.
