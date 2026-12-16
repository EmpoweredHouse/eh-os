# Editions and licenses

<!-- generated: concept editions-and-licenses -->

**Maturity:** [Building](../../plans/licensing.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-20](../../ADR.md#d-20), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)

<!-- /generated -->

EHOS is offered in two [editions](../glossary.md#the-words), Community and Enterprise, from one
build of one repository. A signed [license](../glossary.md#the-words) tells an installation which
Enterprise features are on, and registration tells EmpoweredHouse which installations run EHOS
([D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)). The code is to be published under the Elastic License 2.0, which
forbids removing the check that keeps a feature off ([D-211](../../adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)). The
[glossary](../glossary.md) defines the words of this page.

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
- **The report.** A registered installation reports to EmpoweredHouse as often as its license says,
  through the egress proxy, unless its license allows no report; the answer brings new licenses and
  revocations. An administrator of the platform can cut the report to its minimum and sees the body
  sent. An unregistered installation sends nothing.
- **The signing key.** EmpoweredHouse's license server signs with a key that its installation of
  EHOS keeps in OpenBao and never gives the application ([D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md),
  [what a workload is given at start](../application/given-at-start.md)).

## What runs today

The [licensing plan](../../plans/licensing.md) builds this in phases. The governance plane makes
the installation's key pair at its first start and keeps it in its database. An administrator of
the platform installs a license from a file, in the console or with `ehosctl`. Each node checks it
with no network call. Each node keeps the licenses in memory and computes from its clock the
license in force. The public keys and the revocations come in a file that each release carries.

Where it falls short of the target:

- **No registration and no report.** The governance plane calls no license server. An
  installation stays unregistered until an administrator installs a license by hand. A revocation
  reaches it only with a release. The check of a signed statement that revokes a key is built, but
  nothing brings one yet.
- **No Enterprise feature exists yet**, so nothing is withheld, and the release trusts no
  production key yet, so no license installs outside a test.
- **The code is not published yet** under the Elastic License 2.0.

## What it will not protect against

- **Whoever controls an installation** can change the code or the report. The license, not the
  code, forbids it, and the server flags what does not fit.
- **An Enterprise license holds until it ends.** An installation that blocks its report keeps what
  it bought, and a license that allows no report cannot be taken back before it ends from an
  installation that does not upgrade, so a refund does not end it.
- **A leaked signing key** can sign an Enterprise license for any period, with no report. An
  installation that installs one, or stops reporting, trusts it until it runs a release that carries
  the revocation.
- **The signing key is safe from the license server, not from its installation.** On
  EmpoweredHouse's installation, a compromised governance plane or operator, the installation
  administrator and whoever holds an OpenBao snapshot with its seal key can sign; a token it was
  given before still signs until it expires, a short time after the application is removed; and the
  standby key existed outside OpenBao until it was imported
  ([D-213](../../adr/0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)).
- **A copy of an installation's database** stays registered as the original. Revoking its license
  unregisters the copy and the original alike, and the original registers again.
