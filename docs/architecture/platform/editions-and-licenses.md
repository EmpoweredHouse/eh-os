# Editions and licenses

<!-- generated: concept editions-and-licenses -->

**Maturity:** [Building](../../plans/licensing.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-20](../../ADR.md#d-20), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-236](../../adr/0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md), [D-247](../../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md), [D-248](../../adr/0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md), [D-249](../../adr/0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md), [D-251](../../adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md)

<!-- /generated -->

EHOS is offered in two [editions](../glossary.md#the-words), Community and Enterprise, from one
build of one repository. A signed [license](../glossary.md#the-words) tells an installation which
Enterprise features are on, and registration tells EmpoweredHouse which installations run EHOS
([D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)). The code is published under the Elastic License 2.0, which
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
- **Registration and Enterprise requests.** An administrator registers from the console or
  `ehosctl`, and finishes on a page of the license server that needs no account: the company name
  they type becomes the Community license's `org`, unchecked, and a link to their email approves
  it. To ask for Enterprise, an administrator opens a page of the license server with a short token
  the installation signs, so the page knows which installation asks; the person gives the invoice's
  data there, and the answer to each report carries the request's state. An issuer checks the company's legal name before any Enterprise
  license ([D-251](../../adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md)).
- **The report.** A registered installation reports to EmpoweredHouse as often as its license says,
  through the egress proxy, unless its license allows no report; the answer brings new licenses and
  revocations. An administrator of the platform can cut the report to its minimum and sees the body
  sent. An unregistered installation sends nothing.
- **The signing keys.** Each license is signed by a key of its edition, except a Community
  license that allows no report, which the founders sign with the Enterprise key. EmpoweredHouse's
  license server signs the other Community licenses with a key that is a
  [secret](../operation/secrets.md) of its production environment, and the founders sign
  Enterprise licenses with a key that never enters an installation
  ([D-236](../../adr/0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)).
  The founders keep that key and both standby keys in 1Password, the Enterprise key in one vault
  and the standbys in another, and sign on a founder's laptop
  ([D-248](../../adr/0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md)).
  Planned, under [D-254](../../adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-13-months-and-a-closed-network-key-stays-offline.md) (proposed): the license
  server signs Enterprise licenses that report too, with an online Enterprise key, and a release
  refuses a license from a key marked online that allows no report or ends more than 13 months
  after it was signed; the founders' key stays offline for closed networks only.
- **A feature that is off.** One list of Enterprise features, which the release and the license
  server share, names each one. A feature asks the license only through `Ehos.Licensing`, and the
  governance plane answers from each node's memory. A feature that is off stays on its page with
  its reason. EHOS's API and `ehosctl` refuse an action that widens access, with one reason. Before
  a feature that is on stops allowing new access, a banner in the console and mail to the
  administrators of the platform warn of it ([D-247](../../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)). The edge of the license check is exact: one
  module, one input (a signed license), and a list of every place that asks.

## What runs today

The [licensing plan](../../plans/licensing.md) builds this in phases. The governance plane makes
the installation's key pair at its first start and keeps it in its database. An administrator of
the platform installs a license from a file, in the console or with `ehosctl`. Each node checks it
with no network call. Each node keeps the licenses in memory and computes from its clock the
license in force. The public keys and the revocations come in a file that each release carries.

The chart names EmpoweredHouse's license server, `get-license.empowered.house`, by default; an
empty address turns every call to it off. While the chart names it, an administrator registers the
installation from the console or with `ehosctl`, by the device authorization grant, and the
installation reports as its license says ([#2607](https://github.com/EmpoweredHouse/eh-os/issues/2607)). Each node may make a
call when one is due, under a database lock of the licensing's own, so one node makes it. Each call
goes through the egress proxy, bounded in time and size. The answer's revocations and licenses are
checked as a file's are, and written with the version raised, so every node learns of them.

Where it falls short of the target:

- **No installation has registered yet.** The license server answers and the chart names it by
  default. The run that registers a real installation and gives it a Community and an Enterprise
  license is the last phase of the [licensing plan](../../plans/licensing.md). Until an
  installation registers, it learns of a revocation only with a release.
- **No installation asks for Enterprise yet.** The governance plane signs the token of the
  license server's page for the License page and EHOS's API, and keeps the state that each answer
  to a report brings, tested against the protocol's examples. The license server's page that takes
  the request is merged and not yet deployed, and `ehosctl` still calls the route EHOS had before
  ([ehos-tools#1718](https://github.com/EmpoweredHouse/ehos-tools/issues/1718)). A release of EHOS
  from before the page cannot ask
  ([D-251](../../adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md)).
- **No Enterprise feature exists yet**, so nothing is withheld. The release trusts
  EmpoweredHouse's keys (`priv/licensing/keys.json`, held by `test/ehos/licensing/keys_test.exs`).
- **Nothing yet says that a feature needs Enterprise.** The list of features, the one way a
  feature asks and the generated list of places are built, and the list is empty
  ([D-247](../../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)). The refusal, the off state in the console and the warnings before an
  Enterprise license ends are decided, not built, in the
  [plan for Enterprise features that are off](../../plans/enterprise-features-off.md).

## What it will not protect against

- **Whoever controls an installation** can change the code or the report. The license, not the
  code, forbids it, and the server flags what does not fit. A build with the license check removed
  reports the version it came from. So every report, the minimal one too, also names the digest
  of the image the chart runs the governance plane with and the commit it was built from
  ([D-249](../../adr/0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md), `test/ehos/licensing/report_test.exs`,
  `deploy/charts/ehos/tests/governance_test.yaml`). The license server is to flag, for its staff
  only and never by a refusal, a build EmpoweredHouse did not release; it keeps and compares
  neither value yet ([ehos_license#55](https://github.com/EmpoweredHouse/ehos_license/issues/55)),
  so nothing flags such a build today. A build that also changes its report, or a cluster that
  runs another image than the chart names, is not seen.
- **An Enterprise license holds until it ends.** An installation that blocks its report keeps what
  it bought, and a license that allows no report cannot be taken back before it ends from an
  installation that does not upgrade, so a refund does not end it.
- **A leaked signing key** can sign an Enterprise license for any period, with no report. An
  installation that installs one, or stops reporting, trusts it until it runs a release that carries
  the revocation. This holds for the founders' Enterprise key and its standby, and a leaked standby
  is revoked only by a release. Either edition's standby can also sign the revocation of
  any key of its edition that a release marking it as standby carries, accepted by every
  installation that runs such a release, so a leaked standby served by the license server can
  revoke those keys whether or not it is in use. The key the license server holds can sign only Community
  licenses that report, so a leak of it can make installations report less often, or register an
  installation EmpoweredHouse never saw; once the Community standby is that key, its readers can
  revoke the Community keys of older releases too. D-236 lists who can read the license server's
  key, a much wider set than the people who run the license server: among them whoever's code
  reaches a promoted build, whoever sets the application's secrets, the cluster's controllers and
  administrators, whoever holds a backup, and whoever breaks into the license server.
  Under [D-254](../../adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-13-months-and-a-closed-network-key-stays-offline.md) (proposed), a leak of the online
  Enterprise key would turn on Enterprise features for those readers, in licenses that report and
  end within 13 months each; an installation that blocks its report keeps such a license until it
  ends, and keeps Enterprise with no end if it is given a batch of licenses that start one after
  another. Whoever controls the license server could also put such a license into every answer.
- **A copy of an installation's database** stays registered as the original. Revoking its license
  unregisters the copy and the original alike, and the original registers again.
