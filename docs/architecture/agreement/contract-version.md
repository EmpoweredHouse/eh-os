# A contract's versions and their approval

<!-- generated: concept contract-version -->

**Maturity:** [Open](../../ADR.md#g-17) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-06](../../ADR.md#d-06), [D-17](../../ADR.md#d-17), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)

**Known gaps:** [G-17](../../ADR.md#g-17)

<!-- /generated -->

**Gaps:** [G-17](../../ADR.md#g-17)

The target is that an approval attaches to a version of a contract: this role approved this version
and what was built from it, on this date, kept and audited where anyone can check it ([D-17](../../ADR.md#d-17),
[G-17](../../ADR.md#g-17)). Today an application knows every version of its contracts it has run, EHOS knows none of
them, and what a process owner approves in EHOS is a deployment.

## What a version is

A contract's **version** is a digest of what it declares, computed by eh-os-contract when the
application compiles. A change to what is declared gives a new version; a change only to its words,
a label or a scenario's description, does not, and is tracked apart. A process module has versions
of its own.

## Where versions are kept

In the application, not in EHOS:

- **every fact** the application records carries the version of the contract that recorded it;
- **at each start**, the application records the versions it runs, with what changed since the one
  before;
- **its conformance report** says which versions the facts it read came from
  ([declared against observed](../evidence/conformance.md)).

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

How a version is computed and recorded: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract). Why an approval has no
store yet: [G-17](../../ADR.md#g-17).

Part of [The agreement](../agreement.md).
