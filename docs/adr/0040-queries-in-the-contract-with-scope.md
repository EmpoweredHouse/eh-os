---
status: proposed
date: 2026-09-25
decision-makers: []
consulted: [ehos-contract v2, §16 D10]
---

# D-40 · A query is declared in the contract and grants a capability, and a role binding can narrow it to the values of one scope field

*Its unscoped part, queries as capabilities beside commands, is decided by
[D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md) (accepted, 5 October 2026).*

Supersedes [D-01](../ADR.md#d-01). Narrows the third permission surface of [D-15](../ADR.md#d-15)
and partly closes [G-9](../ADR.md#g-9). It extends, and does not replace:

- [D-31](0031-roles-and-the-union-credential.md): a role binding gains scope values;
- [D-32](0032-application-manifest.md): the manifest gains queries and scope dimensions, and roles
  come from the contract's actors;
- [D-33](0033-credential-format-and-keys.md): the credential gains one claim;
- [D-34](0034-verifier-in-ehos-contract.md): `authorize` covers queries and checks scope.

## Context and problem statement

[D-01](../ADR.md#d-01) kept queries out of the contract. A read changes nothing and carries no rule
for a process owner, and a contract language that covers reads drifts toward an API description
language. [D-15](../ADR.md#d-15) followed from that and left query authorization to the
application: row-level, tenant-level and field-level. [G-9](../ADR.md#g-9) records the cost. The
platform offers that surface no mechanism, no convention and no test, and it is where data leaks.
[TESTING.md](../TESTING.md#what-we-deliberately-do-not-test-yet) calls it the largest untested
surface in the plan.

`ehos-contract` reversed this on 25 September 2026 (v2 §16, decision D10). A `query` is declared
next to the commands. Its capability is derived as a command's is, and one `scope` field narrows it
to rows:

```elixir
# domain
actor :reception, :human, "Recepcja", scope: [:clinic_id]

# contract
query :open_visits_for_clinic, "Otwarte wizyty w przychodni",
  reads: :open_visits, by: [:reception], returns: :many do
  param :clinic_id, :id
  scope :clinic_id
end
```

The field must be a field of the read model and a parameter of the query, with the same type, and
every actor in `by:` must declare it as a scope dimension. The engine runs the same path for
commands and queries. It refuses a scope value outside the grant before the implementation runs,
and checks every returned row again. A refusal is recorded. An accepted query is telemetry, not a
row. v2 §18 also states that its actors are roles, not identities: an actor is what `by:` names, so
an actor is what [D-31](0031-roles-and-the-union-credential.md) calls a role.

The library's side is decided. EHOS's side is not, and three of its accepted records assume that
nothing but capability names travels:

- a role binding is principal × role × scope, where scope is application × environment;
- the manifest lists capabilities as commands;
- the credential's `cap` is a flat list, and the verifier checks membership.

Something in EHOS has to hold "reception, for clinic 7", and something has to carry it to an
application that verifies alone ([§6.4](../architecture/ARCHITECTURE-legacy.md#64-when-something-breaks)).

## Decision drivers

1. The application decides alone, with the governance plane down (P-7, FM-19). A scope value is
   no exception.
2. Nothing typed in by hand drifts from the declarations ([D-15](../ADR.md#d-15), P-2). The scope
   dimension comes from the contract, not the console.
3. Fail closed. A scoped capability with no values grants nothing.
4. A binding stays one line an administrator can read: who, which role, where, and for which values.
5. What is built in Stage 4 keeps its meaning. Applications without scoped queries need nothing new.

## Considered options

1. **Keep D-01.** Queries stay outside the contract, and EHOS ignores D10. An application built on
   v2 would carry query capabilities that EHOS cannot grant.
2. **Scope values on the role binding, and per capability in the credential.** A binding of a role
   with scope dimensions carries values for each one. The credential lists, next to `cap`, the
   allowed values of every scoped capability, computed from the union of bindings when the
   credential is issued.
3. **Scope values on the binding, per dimension in the credential.** As option 2, but the credential
   carries one list of values per dimension, for example `clinic_id: [7, 9]`, shared by every
   capability.
4. **Scope values held by the application.** EHOS grants the capability, and the application
   stores which clinics each principal may see.

## Decision outcome

Chosen option: **"Scope values on the role binding, and per capability in the credential"**. It is
the only option that lets an application decide alone and stays correct under the union.

Option 3 is smaller, but it is wrong once a person holds two roles. Suppose grace is bound
`rehmed.reception` for clinic 7 and `rehmed.manager` for clinic 9. With one list per dimension,
reception's queries would open for clinic 9 too. Option 4 gives back what G-9 names: a second
source of authority that EHOS cannot show or audit.

**D-01 is superseded.** The contract covers commands, facts and queries. D-01's reasons are
answered as follows:

- A read still creates no fact and carries no rule for a process owner.
- Who may read which rows is an agreement, though, and the process owner can approve it.
- The drift toward an API description language is bounded by what `query` may say: a name, a label,
  the read model it reads, who may issue it, whether it returns one row or many, its parameters and
  one scope field. Shapes of responses still come from the read model, not from a hand-written
  schema.

**The interface is generated from the model.** The query part of OpenAPI stops being an observation
of what a running server exposes. It is generated from the model, as commands are. D-01's
"structural only" check for queries is replaced by the same check as for commands, declaration
against callers and capabilities. The composition check still reports a route that no contract
declares, as D-01 did. A read route outside the contract is not refused, since an application may
serve reads the agreement does not cover. It is shown as undeclared.

**What EHOS stores.**

- The application manifest, schema `ehos.manifest/v2`, lists queries as capabilities beside
  commands. Each query capability carries its scope field, if it has one, and each role carries the
  scope dimensions of its actor. Roles are the contract's actors, and a role's capabilities are the
  commands and queries whose `by:` names it. D-32's proposal of a separate `role` declaration is
  replaced by that derivation, and D-32's decision is unchanged: the manifest is generated from the
  contracts. `ehos.manifest/v2` follows [D-38](0038-manifest-schema-and-digest.md)'s rules. It is
  strict JSON, its digest is taken over its RFC 8785 form, and its lists are sorted. It is written
  in [docs/manifest.md](../manifest.md) when it is built, from `ehos-contract`'s
  `Model.to_data/1` (its stage E10). v1 documents keep their digests.
- A role binding is principal × role × application × environment × **scope values**, one set of
  values per dimension the role declares. A binding of a role with dimensions must name at least
  one value for each. A role without dimensions takes none. The values are part of the binding.
  Changing them is unbinding and binding again, and both are audited
  ([D-39](0039-audit-record-of-platform-decisions.md)).
- There is **no "every value"**. Who may read every clinic is itself an agreement, so it is
  declared in the contract as a query without `scope`, by an actor that has no dimension. It is not
  a wildcard an administrator types. This choice costs the most, and it is listed under
  consequences.
- EHOS cannot check a value against the application's data (P-5). It stores what it is given,
  validated against the field's declared type only.

**What the credential carries.** One claim is added to [D-33](0033-credential-format-and-keys.md):

```json
{
  "cap": ["rehmed.close_settlement", "rehmed.open_visits_for_clinic"],
  "scp": {"rehmed.open_visits_for_clinic": {"clinic_id": ["7"]}}
}
```

- `scp` maps each scoped capability in `cap` to its allowed values, per dimension, as sorted
  strings. It is the union over every binding that grants that capability.
- A scoped capability in `cap` with no entry in `scp` is refused. The verifier fails closed, and
  EHOS never issues such a credential.
- An unscoped capability has no entry. A credential with no scoped capability has no `scp` claim,
  so every credential issued before this record stays valid.

**What the verifier does.** `EhOsContract.Auth.authorize/3` of [D-34](0034-verifier-in-ehos-contract.md)
takes a query as it takes a command. For a scoped query it also requires the scope parameter to be
among the credential's values for that capability, and it hands those values to the engine's row
check. Its refusal row records the capability, the value asked for and the reason. The generated
denial test covers both refusals: no capability, and a value outside the grant.
*Note, 27 September 2026, from [D-43](0043-verifier-as-built-authorizes-in-the-engine.md):* there
is no `authorize/3`. The engine asks the `Authorizer` that `eh_os_contract_auth` implements, and
the denial test is the package's helper, keyed by capability. The helper proves the first refusal;
a value outside the grant is `:outside_scope` in the engine's `check/2`, and whether the helper
drives it too is for this record to decide.

**Commands.** v2 has not decided whether commands get `scope` (its §19). Nothing here depends on the
answer. A scoped command would be one more entry in `scp`, carried and checked the same way.

**When it is built.** Nothing in Stage 4 changes. Bindings gain values, and credentials gain `scp`,
in the first stage that submits a manifest with a scoped query. That stage waits on `ehos-contract`'s
E6 (the query path) and E10 (the exported model).

### Consequences

- Good, because the surface [G-9](../ADR.md#g-9) calls the one where data leaks gets a mechanism, a
  convention and a generated denial test for its most common case: rows narrowed by one field.
- Good, because the row check in the engine does not trust the implementation's `where`. A query
  that returns another clinic's row is stopped after the implementation runs.
- Good, because a binding reads as a sentence: grace, reception, Rehmed production, clinic 7.
- Good, because OpenAPI for queries comes from the model, so the one generated client of
  [D-12](../ADR.md#d-12) covers reads without a running server.
- Bad, because one field compared for equality is the whole mechanism. Tenant rules over several
  fields, field-level rules and "only the visits I took" stay in the application, so G-9 stays open
  for them.
- Bad, because the credential grows with values as well as capabilities: a person bound for fifty
  clinics, with twenty scoped queries, carries a thousand values. The threshold of
  [D-33](0033-credential-format-and-keys.md) applies. If one application's credential passes a few
  kilobytes, per-dimension sharing for capabilities that come from the same bindings is the first
  optimisation to consider.
- Bad, because with no wildcard, "reads every clinic" needs its own unscoped query and an actor
  without the dimension. The contract grows by one query and one actor for every such role.
  Mitigated by the fact that this is exactly the kind of sentence a process owner should see and
  approve. Revisit when one application shows more than a few such pairs.
- Bad, because EHOS stores values it cannot check. A mistyped clinic identifier grants a clinic
  nobody meant, or nothing at all. The console shows the values, and the audit row records them.
  A list of valid values published by the application is a later addition, not designed here.
- Bad, because a change to a binding's values is a revocation for the old values, and it is bounded
  by the credential's ten-minute lifetime ([FM-20](../TESTING.md#authority)), as any other.
- Bad, because the change reaches into accepted text: D-01, D-15, D-16's premise, G-9, D-31, D-32,
  D-33, D-34, ARCHITECTURE §1.2 and §4.4, and TESTING's list of what is not tested. It is made in
  the same pull request as this record, which is not merged until the record is accepted. If the
  record is rejected, those edits are reverted with it.
- Neutral: D-16's first sentence says that generating a query interface requires a running server.
  From this record on it does not. D-16's two stages stand for their other reasons: contract tests
  with real writes, and a running instance whose served specification digests are compared with the
  ones recorded at build.

### Confirmation

- A generated denial test per scoped query, in `ehos-contract` (its E6): a value outside the grant
  is refused before the implementation runs, and an implementation returning another value's row
  is stopped. The control is that a granted value passes.
- [P-4](../TESTING.md#a1-the-nine-properties) extends to queries. Every entry point reaches the same
  decision for a query and a scope value as for a command.
- [FM-16](../TESTING.md#authority) extends to issuance with scope. A credential whose `cap` has a
  scoped capability always has an entry for it in `scp`. A test for the credential issuer asserts
  it.
- [FM-21](../TESTING.md#authority) extends to query refusals. The row names the value that was
  asked for.
- EHOS tests, written with the stage that builds this record:
  - a binding of a role with dimensions but without values is refused;
  - a value that does not cast to the field's type is refused;
  - two bindings of different roles, for different values, never widen each other's capabilities
    in `scp`. This test is the grace example above.

## Pros and cons of the options

### Keep D-01

- Good, because nothing changes in four accepted records.
- Bad, because an application built on v2 declares query capabilities that no binding could grant,
  so its queries could be called by nobody or checked by nothing.
- Bad, because G-9 stays fully open, although the library now offers a mechanism for its common
  case.

### Values on the binding, per capability in the credential

- Good, because it is correct under the union of roles.
- Good, because the application decides alone, from the credential.
- Bad, because it is the largest encoding.

### Values on the binding, per dimension in the credential

- Good, because it is compact.
- Bad, because it widens a capability to values granted for a different role. That is an escalation
  through binding, the thing [D-31](0031-roles-and-the-union-credential.md) refuses.

### Values held by the application

- Good, because EHOS changes nothing.
- Bad, because who may see which rows lives in each application's tables, invisible to the console
  and to the audit record. That is a second source of authority.
- Bad, because the denial test would test the application's own table, not a grant.

## More information

- `EmpoweredHouse/eh-os-contract`, `main` at `c61ce5b`: `docs/adr/contract-v2.md` §16 (D10, its
  compile checks and the authorization path) and §19 (scope on commands, open). Its `PLAN.md`
  stages E4–E6 and E10.
- The TaxVision material has the command case: an actor acts only on their own company
  (`actor_company == company_id`, `eh-os-contract` `PLAN.md`, 22 September, step C).
- Revisit when a credential passes a few kilobytes, when a rule needs a second field, or when
  "every value" pairs start to crowd contracts.
