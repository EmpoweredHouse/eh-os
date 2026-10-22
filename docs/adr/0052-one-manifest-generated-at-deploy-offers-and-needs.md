---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [eh-os-contract PLAN.md, its decision of 29 September 2026 on one generated descriptor (commit 8854df2); eh-os-contract commit 97047d5, "Generate the EHOS application manifest"]
---

# D-52 · At deploy, `eh-os-contract` extends `ehos.yaml` with what the contracts offer into one application manifest, and a deployment records it with the image's digest

*Amended by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) (accepted, 22 October 2026, not built yet):* `ehos.yaml/v5`'s `needs.egress` is marked `:authority`, the first `ehos.yaml` key that is not `:runtime`: the hosts an application may reach are part of its authority form and digest.

*Amended by [D-76](0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md)
(accepted, 6 October 2026):* the authority form leaves out a capability's `process` and the
top-level `contracts`, which stay in the manifest digest.

Amends [D-32](0032-application-manifest.md) and [D-38](0038-manifest-schema-and-digest.md), which
are accepted and are not rewritten. Builds on [D-51](0051-ehos-yaml-is-defined-by-ehos.md).

## Context and problem statement

Today an application describes itself to EHOS twice. The application manifest
([D-32](0032-application-manifest.md)) says what it **offers**: capabilities and roles derived from
its contracts. `ehos.yaml` ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)) says what it **needs**
and is written by hand. ARCHITECTURE §5.1's example `ehos.yaml` repeated what the contract already
knows (`publishes`, `needs.capabilities`), and the TaxVision manifest fixture in this repository has
drifted from the model it was written for (`eh-os-contract`'s PLAN.md, in its account of what E10 found). That is
the drift [D-15](../ADR.md#d-15) exists to prevent.

`eh-os-contract` recorded a proposal on 29 September 2026: the developer writes only what the
contract cannot know, the build generates one document, and EHOS reads that document. The schema of
that document is EHOS's to decide. Part of the generator already exists: `mix
eh_os_contract.manifest` (commit `97047d5`, E10, in review as
[EmpoweredHouse/eh-os-contract#43](https://github.com/EmpoweredHouse/eh-os-contract/pull/43)) writes
`ehos.manifest/v1`, with its capabilities and roles, from v2 contracts. It does not read
`ehos.yaml` yet. The user chose this direction for Stage 5, where a deployment first carries both
halves, and asked that the deployment record the image's digest and this document.

## Decision drivers

1. Every fact is written by hand exactly once: the process in the contract, the runtime in
   `ehos.yaml`. A generated file is never edited.
2. A developer recognises their file in what EHOS receives.
3. A change that gives people more authority stays visible and is activated on its own
   ([D-10](../ADR.md#d-10), [D-32](0032-application-manifest.md)). A change of port does not need a
   review.
4. Deriving who holds which capability happens in one place, the library, not also in EHOS (P-5:
   EHOS never inspects application code).
5. A deployment names exactly one artifact and one description of it, and both are recorded.
6. Stage 4's manifests and endpoint keep working.

## Considered options

1. **Two documents, as today.** The generated manifest, and `ehos.yaml` submitted beside it.
2. **One manifest that extends `ehos.yaml`, generated at deploy** by `eh-os-contract`.
3. **EHOS derives everything from the running application's `/model`.**
4. **One file the developer half-edits**, whose other half the build overwrites.
5. **`ehos.yaml` inside the image**, as a file or an OCI label, read by EHOS from the registry.

## Decision outcome

Chosen option: **"One manifest that extends `ehos.yaml`"**, because each fact is then written once,
derivation stays in the library, and EHOS validates one document without reading code.

**The manifest is `ehos.yaml` extended.** `mix eh_os_contract.manifest` grows to read `ehos.yaml`
beside the contracts and write `ehos.manifest/v2`. Every key of `ehos.yaml` but `schema` appears at
the same path with the same value. The generator adds keys and never changes one the developer
wrote. `schema` names the document's own format, so it is the one key replaced:

```json
{
  "schema": "ehos.manifest/v2",
  "ehos_yaml": "ehos.yaml/v1",
  "application": "ledger",
  "engine": {"name": "eh_os_contract", "version": "0.3.0"},
  "contracts": [{"name": "Entries", "version": "3a084adae5da", "digest": "sha256:…"}],
  "offers": {
    "capabilities": [{"name": "ledger.record_entry", "command": "record_entry", "…": "…"}],
    "roles": [{"name": "ledger.clerk", "capabilities": ["ledger.record_entry"]}]
  },
  "needs": {
    "database": {"engine": "postgres", "version": ">= 16", "migrate": ["/app/bin/migrate"]}
  },
  "serves": [{"name": "web", "port": 4000, "public": true}],
  "health": {"port": 4001, "ready": "/health/ready", "live": "/health/live"}
}
```

- `application`, `engine`, `contracts` and `offers` come from the contracts. When `ehos.yaml` names
  its `application`, because the project has several domains, the generator checks that it is one
  of them and describes that domain alone; the key then keeps its value, as every other key does. `needs`, `serves` and
  `health` are `ehos.yaml`'s, unchanged. `ehos.yaml`'s own `schema` line is replaced by the
  manifest's, and its value is kept as `ehos_yaml`, so EHOS reads those keys with the version of
  `ehos.yaml` they were written in ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)). Each manifest
  version lists the `ehos.yaml` versions it may carry, and the two evolve apart. When the contract has something to add to `needs`, such as what it `consumes`, it adds
  its own key there.
- D-38 holds for the whole document, made precise for v2:
  - it is strict JSON, canonicalised by RFC 8785, with a digest EHOS computes and never takes from
    the sender;
  - the lists it sorts are those D-38 sorts, now under `offers` (`contracts`, the capabilities
    and their `principals`, the roles and their capabilities), and `serves`, by name. `migrate` is a
    command and its arguments, so its order is kept;
  - v2 adds integers and booleans (`port`, `public`). D-38 leaned on v1 holding only objects,
    arrays and strings, so v2's schema allows only integers from 1024 to 65535, which every RFC 8785
    implementation writes the same way, and the canonical form is tested with them.
- `ehos.manifest/v1` stays valid. It has offers only and registers an application as it does today.
- **EHOS computes two digests.** The **manifest digest** covers the whole document. The
  **authority digest** covers everything the document says about authority: `application`,
  `contracts`, `offers`, and any key the contract adds under `needs` that names a capability or a
  subscription, such as `consumes` under D-41. The schema marks which keys those are, so a new one
  cannot be left out by accident. It is the digest of one document, the **authority form**, built
  the same way from v1 and v2: `application`, `contracts`, `capabilities` and `roles` at its top
  level (v1's lists as they are, v2's taken out of `offers`), and those keys of `needs`, all sorted
  as D-38 sorts them. `engine` is not in it. So a v1 and a v2 that offer the same have the same
  authority digest.
- An application version stays what D-38 stores: a document, kept forever under its own digest,
  which is never recomputed and which activations and the audit record cite. Each version also
  stores its authority digest, computed for Stage 4's versions by a migration that adds the column
  and changes no digest. Activating a version whose authority digest is the one in force changes no
  one's authority: it needs no review, and is what a new port or health path is. A role that grew
  changes the authority digest, and the console shows the difference before it is activated, as
  D-32 says.
- The additions that [D-40](0040-queries-in-the-contract-with-scope.md) and
  [D-41](0041-integration-events-publish-consumes-and-inbox.md) propose for `ehos.manifest/v2`
  (queries, scope, `publishes`, `consumes`) go into `offers` and `needs` if they are accepted.
- The manifest is generated in the application's CI, from the commit its image is built from, and
  published as a build artifact beside the image's digest.

**A deployment carries both, and is checked before it is confirmed.** A deployment request names an
application, an environment, the image by digest and the manifest. The console's deployment page
validates the manifest, shows what the authority adds or loses in that environment, and shows which
need is bound to what, before the person confirms ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)).
Stage 5 accepts the request from a person holding `ehos.application.deploy` there, in the console or
through the API with an `ehos` credential. CI submits it itself once it has a deployment identity,
which is not designed yet ([FM-17](../TESTING.md#authority)).

- A deployment whose authority digest is the version already in force needs
  `ehos.application.deploy` only.
- One that would put another version in force also needs what activation needs today,
  `ehos.application.register` there (D-32). Without it the deployment is refused and recorded. So
  `ehos.platform_operator`, which holds `deploy` but not `register`, can ship a new image but cannot
  widen what roles grant.

On confirmation EHOS records the image digest and the manifest digest on the deployment. In the
same decision it activates the authority version, when that is allowed, and binds each need, or
refuses the deployment and records why when the environment cannot bind one
([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), FM-28).

### Consequences

- Good, because `publishes`, capabilities and roles are written once, in the contract, and the
  manifest cannot drift from it, because nobody edits it.
- Good, because the developer's own keys are recognisable in what EHOS shows and records.
- Good, because a deployment names one image and one description of it, and the record holds both
  digests.
- Good, because D-32's rule survives inside the document: authority has its own digest, and
  changing it still needs the capability that activation needs.
- Bad, because a deployment depends on `eh-os-contract`'s generator, and on the E10 pull request
  landing first. Until the generator writes v2, a manifest written by hand against the schema is
  valid, as it was for v1. The Stage 5 plan names the generator as a dependency.
- Bad, because the manifest is not inside the image, so a person can submit one from a different
  commit than the image. Mitigated by CI publishing both from one commit, and by the running
  instance's reported specification digests ([D-16](../ADR.md#d-16)), which arrive with
  verification in Stage 8.
- Neutral: the word stays **application manifest**. Its v2 describes a deployable artifact, not only
  an application's authority.

### Confirmation

- Changing only `serves` or `health` produces a new manifest digest and the same authority digest,
  and activates nothing. A v1 and a v2 with the same offers have the same authority digest. Adding a capability to a role produces a new authority digest, and the
  difference is shown before activation (unit tests in `test/ehos/applications`).
- For every key of an `ehos.yaml` but `schema`, the manifest `eh-os-contract` generates holds the
  same value at the same path (a property test in `eh-os-contract`). The manifest it generates for the first
  client application equals the fixture this repository keeps for it.
- A deployment row holds the image digest and the manifest digest, and the workload runs that image
  ([TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 5).
- A need the environment cannot bind is refused before anything is written to the cluster, and the
  refusal is recorded (FM-28, FM-21).
- A person holding `ehos.application.deploy` but not `ehos.application.register` is refused a
  deployment whose authority digest is not the one in force, and the refusal is recorded.

## Pros and cons of the options

### Two documents, as today

- Good, because it needs nothing new from `eh-os-contract`.
- Bad, because what the contract knows is written again, and the TaxVision fixture shows how that
  ends.

### One manifest that extends `ehos.yaml`

- Good, because each fact is written once and derivation stays in the library.
- Bad, because EHOS depends on another repository's generator to produce what it validates.

### EHOS derives everything from `/model`

- Good, because the application sends nothing but its model.
- Bad, because the rules of who holds which capability (actors, `by:`, `scope`) would live in two
  repositories and drift at the first change of those rules.
- Bad, because EHOS would need a running instance before it could decide a deployment.

### One file the developer half-edits

- Good, because there is one file.
- Bad, because nobody can tell which half survives the next build.

### `ehos.yaml` inside the image

- Good, because the declaration cannot be separated from the artifact.
- Bad, because EHOS would need credentials for every registry it deploys from, and the governance
  plane touches no infrastructure ([D-26](0026-one-image-two-roles.md)).
- Bad, because it does not remove the second copy of what the contract knows.

## More information

- `eh-os-contract`, PLAN.md, the decision of 29 September 2026 that the developer writes the minimum and the build generates the application's descriptor. That proposal put `serves` under `offers`. Here it stays
  at the top level, where `ehos.yaml` has it, so the developer's keys keep their paths. The
  proposal's open questions (AsyncAPI `receive` operations, capabilities named by OpenAPI, a model
  digest on every generated document) stay with that repository.
- Revisit when a deployment identity lets CI submit directly, or when the running instance can
  report the manifest digest it was built with.
