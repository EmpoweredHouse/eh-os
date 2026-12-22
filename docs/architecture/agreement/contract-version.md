# A contract's versions and their approval

<!-- generated: concept contract-version -->

**Maturity:** [Open](../../ADR.md#g-17) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-06](../../ADR.md#d-06), [D-17](../../ADR.md#d-17), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)

**Known gaps:** [G-17](../../ADR.md#g-17)

<!-- /generated -->

The target is that an approval attaches to a version of a contract: this role approved this version
and what was built from it, on this date, kept and audited where anyone can check it ([D-17](../../ADR.md#d-17),
[G-17](../../ADR.md#g-17)). Today an application knows every version of its contracts it has run. EHOS keeps the versions
a deployment's graph documents name, and decides nothing from them. What a process owner approves in
EHOS is a deployment.

## What a version is

A contract's **version** is a digest of what it declares, computed by ehos_contract when the
application compiles. A change to what is declared gives a new version; a change only to its words,
a label or a scenario's description, does not, and is tracked apart. A process module has versions
of its own.

## Where versions are kept

In the application:

- **every event** the application records carries the version of the contract that recorded it;
- **at each start**, the application records the versions it runs, with what changed since the one
  before;
- **its conformance report** says which versions the events it read came from
  ([declared against observed](../evidence/conformance.md)).

In EHOS, each contract's [graph document](../glossary.md) names the contract's version, and EHOS
keeps the document with the deployment that carried it
([D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)).

The application manifest may carry the contracts it was made from and their versions, for people to
read; its generator does not write them yet, and EHOS decides nothing from them
([the application manifest](application-manifest.md)).

## What is approved today

A **promotion** to production, approved by the application's process owner
([promotion](../operation/promotion.md)). It names the image, the manifest and what the manifest
grants, not a contract version ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). So a change to the agreement that changes nothing EHOS
grants, a new rule or a new promise, reaches production with an approval that does not show it.

The records also differ on when a version would be approved: before anything is built, at the
workshop ([D-06](../../ADR.md#d-06)), or at promotion, after a trial ([G-17](../../ADR.md#g-17)). Neither is built.

## Where the detail is

How a version is computed and recorded: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). Why an approval has no
store yet: [G-17](../../ADR.md#g-17).

Part of [The agreement](../agreement.md).
