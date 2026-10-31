# The agreement

What the business decided, written down as a contract inside the application, and what is made
from it: the code's shape and tests, what other people and systems read, and the application
manifest, which is all EHOS reads of it.

The business says how its process should run, in a workshop. A person writes that down as a
contract in the application's repository, in eh-os-contract's language. When the application
compiles, the contract becomes the shapes and tests the application's code must meet; when its
pipeline runs, it becomes the application manifest, which tells EHOS what may be granted. EHOS never
reads the contract itself.

![The process owner agrees a contract; inside the application each event is recorded in its log, and conformance compares the contract with it; the pipeline generates the application manifest, which is all EHOS reads, and EHOS records its own decisions in its audit record](img/agreement.svg)

## How it holds together

- **The contract is the artifact.** Everything else is made from it and never edited: the code's
  structure, its tests, its descriptions, the renderings people read, and the manifest's offers,
  beside the needs it carries from `ehos.yaml` ([D-17](../ADR.md#d-17)).
- **It lives with the application.** A contract is code in the application's repository, versioned
  with it, and enforced by the engine inside the application, not by EHOS
  ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- **EHOS sees only what may be granted.** From a contract EHOS takes capabilities and roles, through
  the manifest, and checks their names; who holds them is EHOS's to decide, and refusing a call is
  the application's ([what a contract declares](agreement/contract-declarations.md)).
- **What grants is kept apart from the rest.** A manifest's authority digest covers only what a
  review shows of its authority: its name, capabilities and roles, with their labels and principals. Submitting a
  version, or putting one in force, needs `ehos.application.register`; a deployment needs it beside
  deploying only when that digest changes ([D-52](../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md), [D-76](../adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md)).
- **A person is the gate.** The target is that the process owner approves what was agreed before it
  is built ([D-06](../ADR.md#d-06)); what runs today records only their approval of a promotion.

## What it does not protect against

- **A contract changed without the business.** Nothing records that the process owner agreed to a
  change; that is a convention the application template states
  ([where a contract comes from](agreement/contract-origin.md)).
- **A manifest that is not what the contract says.** EHOS checks its shape, not that a contract
  declares it, and not that it came from the image beside it
  ([the application manifest](agreement/application-manifest.md)).
- **A change of what is granted, in production, without an approval.** Putting a version in force
  without a deployment needs `ehos.application.register` alone, and no process owner approves it
  ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)
  leaves it so). [D-154](../adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md)
  removes it, and is not built yet.
- **A change of rules that grants nothing new** reaches production with an approval of the
  deployment that does not show it ([a contract's versions](agreement/contract-version.md)).

## Concepts

<!-- generated: area agreement -->

| Concept | Maturity |
| --- | --- |
| [Where a contract comes from](agreement/contract-origin.md) | Open |
| [What a contract declares](agreement/contract-declarations.md) | Built |
| [What is generated from a contract](agreement/generated-outputs.md) | Built |
| [The application manifest](agreement/application-manifest.md) | Built |
| [A contract's versions and their approval](agreement/contract-version.md) | Open |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- The contract's language, the generator and the skills: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract).
- The manifest's schema: [manifest.md](../manifest.md).
- What a workload asks for, which the manifest carries: [`ehos.yaml`](operation/ehos-yaml.md).
- How what is declared is enforced: [Authority](authority.md).
- Whether what runs still matches what was agreed: [Evidence](evidence.md).
