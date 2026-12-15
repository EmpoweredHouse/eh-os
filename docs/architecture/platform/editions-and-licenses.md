# Editions and licenses

<!-- generated: concept editions-and-licenses -->

**Maturity:** [Decided](../../ADR.md#d-20) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-20](../../ADR.md#d-20), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)

<!-- /generated -->

EHOS is offered in two [editions](../glossary.md#the-words), Community and Enterprise, from one
build of one repository. A signed [license](../glossary.md#the-words) tells an installation which
Enterprise features are on, and EmpoweredHouse which installations run EHOS
([D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)). The code is published under the Elastic License 2.0, which forbids
removing the check that keeps a feature off
([D-211](../../adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)). The [glossary](../glossary.md) defines the words of this page.

## The parts

- **One build.** Community and Enterprise are the same image. An Enterprise feature is code that
  answers that it is off until a license names it; there is no fork and no separate repository.
- **The line.** Community has no limit on the number of applications or repositories and never
  loses a feature it holds. Enterprise adds what an organization needs over what one team needs:
  the reasoning across applications that [D-20](../../ADR.md#d-20) draws, and areas whose own
  records draw their line. When an Enterprise license lapses, a feature keeps what narrows and
  protects access and stops what widens it.
- **The licenses.** A Community license registers an installation, is bound to its identifier and
  never ends. An Enterprise license lies over it for the period bought and names its features.
  Both are checked by the governance plane with no network call, against public keys each release
  carries, so an outage at EmpoweredHouse stops nothing.
- **The report.** An installation reports to EmpoweredHouse as often as its license says, through
  the egress proxy, and the answer brings new licenses and revocations. An administrator of the
  platform can cut the report to its minimum and sees the body sent.
- **The signing key.** EmpoweredHouse's license server signs with a key that its installation of
  EHOS keeps in OpenBao and never gives the application ([D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md),
  [what a workload is given at start](../application/given-at-start.md)).

## What runs today

Nothing of this is built. Every installation runs every feature, no license is checked and no
report is sent. No Enterprise feature exists yet, so nothing is withheld.

## What it will not protect against

- **Whoever controls an installation** can change the code or the report. The license, not the
  code, forbids it, and the server flags what does not fit.
- **A leaked signing key** can sign an Enterprise license for any period. An installation learns of
  the revoked key at its next report or its next release.
- **A copy of an installation's database** stays registered as the original.
