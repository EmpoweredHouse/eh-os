---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-32 · An application tells EHOS what it offers in a manifest generated from its contracts, and each environment runs one version of it

*Extended by [D-40](0040-queries-in-the-contract-with-scope.md) and
[D-41](0041-integration-events-publish-consumes-and-inbox.md) (D-40 proposed, 25 September 2026; D-41 accepted, 27 November 2026):*
`ehos.manifest/v2` carries queries ([D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md));
D-40 would add scope dimensions. D-41 adds `offers.publishes` and `needs.subscribes`, in a later
version, not built yet. Roles are the
contract's actors, which replaces the separate `role` declaration proposed below.

## Context and problem statement

[D-31](0031-roles-and-the-union-credential.md) says what a person is given: roles, which are sets of
an application's capabilities, declared by that application. EHOS has to learn them from somewhere.
Nothing in the pipeline carries them today:

- `ehos.yaml` says what a workload *needs* from the platform and from other applications, not what
  it *offers* ([ARCHITECTURE.md §5.1](../architecture/operation/ehos-yaml.md));
- `ehos-contract` exports an AsyncAPI document per contract, with each command's name, label,
  process and principals and a digest of the document. It has no roles, no application namespace
  and no function that names a capability. The last one, `permits?/3`, is gone from the engine's
  code. Its CHANGELOG records the removal under the module's old name, `PNS.Command.permits?/3`,
  in the same release whose "Added" section still describes it (`eh-os-contract`,
  `packages/eh_os_contract/CHANGELOG.md`);
- EHOS may not read an application's code (P-5).

The same document has to serve Stage 4, where nothing is deployed yet, and Stage 5, where a
deployment submits it. It also has to make a permission expansion visible. When a new version adds
a capability to a role that people already hold, everyone holding it gains power, and
[D-10](../ADR.md#d-10) says that must not happen silently.

## Decision drivers

1. Nothing typed in by hand that could drift from the commands ([D-15](../ADR.md#d-15)).
2. EHOS never inspects application code (P-5).
3. A binding made today keeps its meaning until somebody changes what is in force.
4. The same document and the same endpoint in Stage 4 (by hand) and Stage 5 (by deployment).
5. Stage 4 must not wait for changes to `ehos-contract`.

## Considered options

1. **The AsyncAPI export as the manifest.** EHOS reads the documents `ehos-contract` already
   produces, and roles are added to them as an extension.
2. **Roles in `ehos.yaml`.** The developer lists roles in the runtime-intent file, and EHOS takes
   capabilities from the AsyncAPI export.
3. **An application manifest generated from the contracts.** It is a document of its own, with a
   versioned schema, holding capabilities and roles. `ehos-contract` generates it at build, and
   anything that satisfies the schema is accepted.

## Decision outcome

Chosen option: **"An application manifest generated from the contracts"**, because it is the only
option that keeps roles next to the commands they name, and it gives EHOS one small document whose
whole purpose is authority. It also does not wait for the generator to exist.

**What it holds.** JSON, with the schema version in the document:

```json
{
  "schema": "ehos.manifest/v1",
  "application": "sales",
  "engine": {"name": "eh_os_contract", "version": "0.2.1"},
  "contracts": [{"name": "Sales", "version": "a1b2…", "digest": "sha256:…"}],
  "capabilities": [
    {"name": "sales.win_opportunity", "command": "win_opportunity", "label": "Win an opportunity",
     "process": "opportunity", "principals": ["human"]}
  ],
  "roles": [
    {"name": "sales.account_manager", "label": "Account manager",
     "capabilities": ["sales.win_opportunity"]}
  ]
}
```

- A capability's name is `<application>.<command>`, and the application's name is its namespace
  ([D-15](../ADR.md#d-15), [C-2](../ADR.md#c-2)).
- A role names at least one capability, only capabilities in the same manifest, and a manifest
  has at least one role.
- The document's digest is the SHA-256 of its canonical form. EHOS computes it and never trusts one
  it is sent.

**Who produces it.** The following is proposed to `ehos-contract`, not assumed to exist:

- a `role` declaration next to `command` in the contract language. A role that names an undeclared
  command fails to compile;
- one function that names a capability;
- a Mix task, beside the AsyncAPI export, that writes the manifest at build.

Until those land, a manifest written by hand against the schema is equally valid. EHOS validates
the document, not who wrote it. Stage 4's own test application uses a hand-written one.

**How it reaches EHOS.** It is submitted to one API endpoint, and the console's upload uses the same
endpoint. The submitter needs `ehos.application.register` for that application
([D-31](0031-roles-and-the-union-credential.md)). The first submission for a new name creates the
application, and later ones add versions. A submission whose digest EHOS already holds is accepted
and changes nothing.

**Which version is in force.** A version is kept forever, but *in force* is per environment:

- In Stage 4 a person with `ehos.application.register` activates a version in an environment by
  hand. Before activating, the console shows the difference from the version in force there:
  capabilities and roles added and removed, and roles whose capabilities grew.
- In Stage 5 a deployment activates the version it carries.

Role bindings name a role, and the role means what the version in force in that environment says.
Activating a version is what changes what people can do, so it is the action that is audited and,
later, approved. Gating an expansion on approval is not built in Stage 4
([D-10](../ADR.md#d-10), [G-17](../ADR.md#g-17)). What Stage 4 builds is that the expansion is shown
and recorded. A binding to a role that the active version no longer has stays in the record and
grants nothing, and the console marks it.

**The word.** It is called the **application manifest**. The glossary had kept "manifest" away from
`ehos.yaml` because OCI uses the word in the same pipeline. "Application manifest" is qualified
enough to stay apart from both, and the glossary now says so.

### Consequences

- Good, because authority has a source a process owner can read: one list of capabilities and
  roles, with the contract versions it came from.
- Good, because a renamed command breaks a role at compile time once the generator exists, and at
  submission until then.
- Good, because "in force per environment" gives Stage 5 its model. A deployment is one more way to
  activate a version.
- Good, because Stage 4 needs nothing from `ehos-contract` to start.
- Bad, because until the generator exists a hand-written manifest can disagree with the commands the
  application really has, which is exactly the drift D-15 exists to prevent. Mitigated by using hand
  manifests only for the Stage 4 test application, and by the generator being part of Stage 4's plan.
- Bad, because it is a third document an application carries, after its contracts and `ehos.yaml`.
  Mitigated by it being generated, never edited.
- Bad, because P-5's list of what a submission may carry grows by one entry. It is derived from the
  contracts, so it tells EHOS nothing the contracts do not.
- Neutral: an OCI image manifest, `ehos.yaml` and the application manifest now all exist. The
  glossary separates them.

### Confirmation

- [P-5](../TESTING.md#a1-the-nine-properties), extended by this record: a submission is limited to
  the artifact, contracts, the application manifest, `ehos.yaml` and evidence.
- [P-6](../TESTING.md#a1-the-nine-properties) for one environment: a capability in no active
  version is in no credential. That a version active in one environment changes nothing in another
  is P-6 across environments, which belongs to Stage 8. A unit test of it is cheap, and is written
  in Stage 4 anyway.
- Tests written in Stage 4:
  - a manifest whose role names a capability it does not declare is rejected;
  - a capability outside the application's namespace is rejected ([C-2](../ADR.md#c-2));
  - submitting the same document twice creates one version;
  - activating a version that grows a role records the growth in the audit record.

## Pros and cons of the options

### The AsyncAPI export as the manifest

- Good, because it exists and already carries commands, principals and a digest.
- Bad, because it is one document per contract describing messages, and authority would be an
  extension bolted onto a messaging specification.
- Bad, because roles span contracts within an application, and AsyncAPI has no place above one
  contract.

### Roles in `ehos.yaml`

- Good, because it needs no change to the contract language.
- Bad, because `ehos.yaml` is the developer's runtime intent, while which commands belong together
  is the process owner's business knowledge.
- Bad, because nothing would check a role against the commands until EHOS saw it.

### An application manifest generated from the contracts

- Good, because it fits every driver, and hand-writing it is a stopgap, not a second design.
- Bad, because it is new in two repositories: a schema in EHOS and a generator in `ehos-contract`.

## More information

- Research: `ehos-knowledge/security/environment-scoped-permissions.md` (the manifest asks, EHOS
  decides; permission expansion from Delivery 1.4 to 1.5) and
  `ehos-knowledge/contracts/capability-registry.md`.
- `eh-os-contract`, `packages/eh_os_contract/lib/eh_os_contract/asyncapi.ex`: what the current
  export carries.
- Revisit when a second application shows roles that do not fit inside one application's manifest,
  for example a role spanning Sales and Delivery.
