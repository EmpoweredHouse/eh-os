---
status: accepted
date: 2026-10-06
decision-makers: [Emil]
consulted: [eh-os-contract's manifest generator (`eh_os_contract_auth`, `EhOsContract.Auth.Manifest`), which already leaves `contracts` out for this reason]
---

# D-76 · The authority form leaves out a capability's `process` and the manifest's `contracts`, which stay in the manifest digest

Amends [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md), which is accepted and is
not rewritten. D-52's two digests, and the rule that a change of authority needs
`ehos.application.register`, are unchanged. Only what the authority form holds changes.

## Context and problem statement

D-52 gives a manifest two digests. The **authority digest** covers "everything the document says
about authority", and a deployment that changes it needs `ehos.application.register` as well as
`ehos.application.deploy`. Its authority form holds `application`, `contracts`, `capabilities` and
`roles`. Each capability is taken whole (`Ehos.Applications.Manifest.authority_form/1`), so its
optional `process` is in the form too.

Neither field says anything about authority, and EHOS reads neither one
([#203](https://github.com/EmpoweredHouse/eh-os/issues/203) lists every reader, with file and line).
No role binding, credential, page or API response uses `process`. It came into the manifest from
eh-os-contract's AsyncAPI export ([D-32](0032-application-manifest.md)), and it only names the
business process the capability's contract belongs to. `contracts` names the contracts the manifest
was generated from, each with a `version` that is a hash of the whole contract, so it moves with
every edit: a scenario, an event's label
([#92](https://github.com/EmpoweredHouse/eh-os/issues/92)).

Both still move the authority digest. A manifest that changes only `process` is a deployment that
"puts another authority in force". It needs `register`, yet `Applications.diff/2` and
`described_diff/2` report no change, so the reviewer is asked to approve a difference they cannot
see. For `contracts`, the generator avoids this by not writing the list at all. For `process`, it
becomes concrete now that eh-os-contract allows contracts with no process
(EmpoweredHouse/eh-os-contract#183): their capabilities will leave the field out.

## Decision drivers

1. A change that gives people more authority stays visible and needs `register`; one that gives
   nobody anything does not ([D-10](../ADR.md#d-10), D-52's third driver).
2. Whatever the authority digest covers, a reviewer can see change in the review
   ([#177](https://github.com/EmpoweredHouse/eh-os/issues/177),
   [#185](https://github.com/EmpoweredHouse/eh-os/issues/185)).
3. Manifests valid today stay valid, and no manifest digest changes: a version's identity is kept
   forever ([D-38](0038-manifest-schema-and-digest.md)).
4. EHOS holds no field it does not need, unless removing it costs more than keeping it.

## Considered options

1. **The authority form leaves out `process` and `contracts`; both stay in the manifest digest.**
2. **Keep them in the authority form, and show their changes in the review.**
3. **Remove `process` from the schema.**
4. **Keep everything as it is**, and let eh-os-contract decide what to write.

## Decision outcome

Chosen option: **"The authority form leaves out `process` and `contracts`"**, because it is the only
option that keeps drivers 1 and 2 together: the authority digest then covers exactly what the review
can show, and a change that grants nothing needs no `register`.

- The authority form holds `application`, `capabilities` and `roles`, and the keys of `needs` marked
  as authority, as D-52 says. A capability in it holds everything the manifest gives it except
  `process`. `contracts` is not in it.
- The canonical form, and so the manifest digest, is unchanged. Both fields stay in it, so a
  deployment still records which contracts, versions and processes a manifest named. If Stage 8's
  check under [D-16](../ADR.md#d-16) uses `contracts[].digest`, it is still there.
- The schema is unchanged. `process` stays optional on each capability. It is informational: the
  business process of the capability's contract, when it has one. EHOS checks only that it is a
  string, and grants, groups and filters nothing by it. `contracts[].name` is the contract's id,
  as eh-os-contract names contracts since its stage ID4
  (EmpoweredHouse/eh-os-contract#178). `docs/manifest.md` says both.
- A migration recomputes `manifest_versions.authority_digest` from each stored canonical form, as
  the migration of 29 September did. It writes the rules out and changes no manifest digest. A
  deployment's `authority_digest` and an activation's audit details are records of what was
  decided, so they are kept as written.

### Consequences

- Good, because a deployment that changes only a process name or a contract's version needs only
  `ehos.application.deploy`, and one that needs `register` always has a difference to show.
- Good, because eh-os-contract can leave `process` out wherever a contract has none, and can write
  `contracts` again if a reader ever needs it, without making any deployment an authority change.
- Good, because no manifest is refused and no manifest digest changes.
- Bad, because a version's stored authority digest no longer matches the one cited by an older
  deployment row or activation record. Mitigated by the manifest digest, which every record also
  cites and which never changes: an old authority digest can be recomputed from the version's
  canonical form under the rules of its time, which the migrations write out.
- Bad, because a process owner who thinks of `process` as part of what they approved will not be
  asked to review a change to it. Mitigated by roles: which capabilities belong together is decided
  by the roles that hold them, and the review shows every change to a role.
- Neutral: the authority form is still built the same way from v1 and v2, so a v1 and a v2 that
  offer the same still share an authority digest.

### Confirmation

- A unit test in `test/ehos/applications` checks three things. A manifest that differs from another
  only in a capability's `process`, or only in `contracts`, has the same authority digest and a new
  manifest digest. A deployment of it, where the other is in force, needs `ehos.application.deploy`
  only.
- An invariant test: for each field of the authority form, a change to it alone that changes the
  authority digest is reported by `Applications.described_diff/2` or `diff/2`. It would have caught
  `process`, and it catches the next key added to `needs` as authority.
- The migration's test: a version stored with `process` and `contracts` gets the authority digest
  `authority_form/1` gives its canonical form, and its manifest digest and canonical form are
  unchanged.

## Pros and cons of the options

### The authority form leaves out `process` and `contracts`

- Good, because the authority digest means what D-52 says it means: what the document says about
  authority, and nothing else.
- Bad, because it needs a migration, and old records cite authority digests that are no longer
  stored.

### Keep them in the authority form, and show their changes in the review

- Good, because nothing is hidden and no stored digest changes.
- Bad, because every contract edit would still ask for `register`, since `contracts[].version`
  moves with a scenario or a label. That is the noise D-52's third driver exists to avoid.
- Bad, because it asks someone to approve a change that grants nobody anything.

### Remove `process` from the schema

- Good, because EHOS keeps no field it does not read.
- Bad, because the schema refuses unknown keys, so every manifest the generator writes today would
  be refused, ehos-ledger's and the conformance fixture's included. It would need a new version
  of the schema to be removed cleanly.
- Bad, because it does nothing about `contracts`, which is in the authority form for the same
  non-reason.

### Keep everything as it is

- Good, because there is nothing to build.
- Bad, because the first deployment where a capability loses its `process`, or where `contracts`
  is written again, asks for `register` and shows no difference.

## More information

Decided under [#92](https://github.com/EmpoweredHouse/eh-os/issues/92), widened by the research in
[#203](https://github.com/EmpoweredHouse/eh-os/issues/203).

Revisit when something in EHOS starts reading `process` or `contracts`, such as a page that groups
capabilities by process or Stage 8's verification of contract digests. A field that comes to say
something about authority goes back into the authority form, with the review showing it.
