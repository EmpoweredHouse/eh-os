# Editions and licenses

<!-- generated: concept editions-and-licenses -->

**Maturity:** [Building](../../plans/licensing.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-20](../../ADR.md#d-20), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-247](../../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md), [D-248](../../adr/0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md), [D-249](../../adr/0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md), [D-251](../../adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md), [D-254](../../adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md), [D-255](../../adr/0255-the-community-and-enterprise-keys-are-generated-in-google-cloud-kms-and-the-license-server-signs-through-it-with-a-service-account-key-fenced-to-the-installation-s-network.md), [D-265](../../adr/0265-who-administers-ehos-day-to-day-decides-what-is-a-service-a-community-feature-stays-as-released-and-a-contribution-is-licensed-to-empoweredhouse-alone.md), [D-269](../../adr/0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md), [D-270](../../adr/0270-the-console-tells-an-administrator-of-a-newer-ehos-from-the-license-server-s-answer-to-a-report-and-the-installation-reads-no-other-source.md)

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
- **The line.** Community has no license limit on the number of applications or repositories. A
  feature in a release of Community stays there as it was released, unless EmpoweredHouse removes it
  from every edition for a technical or security reason. Enterprise adds what an organization needs
  over what one team needs: the reasoning across applications that [D-20](../../ADR.md#d-20) draws,
  and areas whose own records draw their line. When an Enterprise license lapses, a feature keeps
  what narrows and protects access and stops what widens it.
- **The licenses.** A Community license registers an installation, is bound to its identifier and
  never ends. An Enterprise license lies over it for the period bought and names its features.
  By default it names every Enterprise feature. The license server signs each new feature into it
  at the next answer to a report. A company gets a feature that EHOS adds when it runs the release
  that has it. A license with chosen features is the exception, and a license that allows
  no report names the features of the day it was signed
  ([D-269](../../adr/0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md)).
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
  revocations. It reports every 15 minutes for 2 days, then every hour, while an
  Enterprise request is open, and for the hour after an administrator opens the page to ask, so the
  request's state and its license show in the console with no click. An administrator of the platform can cut the report to its minimum and sees the body
  sent. An unregistered installation sends nothing.
- **News of a newer EHOS.** The answer to a report also names the newest release of EHOS that
  EmpoweredHouse did not withdraw, or says that the license server does not know it. The console tells an administrator, and gives the date of the news.
  The governance plane asks no other source, so it reaches no new host. The console also links the
  list of releases, in every installation. The news changes nothing that the
  installation does: a person upgrades it
  ([D-270](../../adr/0270-the-console-tells-an-administrator-of-a-newer-ehos-from-the-license-server-s-answer-to-a-report-and-the-installation-reads-no-other-source.md)).
- **The signing keys.** Five keys sign licenses ([D-254](../../adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)).
  Each key has a role, and a mark that says if the license server may hold it. The Community key
  and the Enterprise key are made in Google Cloud KMS, as software keys, and never leave it
  ([D-255](../../adr/0255-the-community-and-enterprise-keys-are-generated-in-google-cloud-kms-and-the-license-server-signs-through-it-with-a-service-account-key-fenced-to-the-installation-s-network.md)).
  The license server asks KMS for each signature with a service-account key. Google records each
  signature outside the server. A perimeter is to admit the key only from the installation's
  network, once a run on staging shows that it does. The license server signs Community and
  Enterprise licenses that report at each answer to a report. The founders keep the closed-network
  key and a recovery key for each edition in 1Password
  ([D-248](../../adr/0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md)). The closed-network key signs the licenses that
  allow no report. A recovery key goes into the license server, as a seed in its secret, only
  after the key it replaces leaks.
- **What a release refuses from a key the license server may hold.** A release refuses such a
  license if it allows no report. It refuses it if its `exp` is further after its `iat` than the
  bound D-254 sets. It takes such an Enterprise license only from the answer of the license server that its
  `iss` names, never as a file. The rules bind the release, not the key: a copy of the key can
  sign anything, and the signer chooses the `iat`.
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

- **Earlier releases still trust D-236's keys.** This release carries D-254's five keys and
  lists D-236's four keys as revoked (`priv/licensing/keys.json`, held by
  `test/ehos/licensing/keys_test.exs`). An installation that upgrades refuses every license that
  D-236's keys signed, and registers again from its License page.
  The releases before this one, today 0.44.0 and 0.45.0, still trust D-236's
  Enterprise key and its standby with no limit
  ([D-236](../../adr/0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)).
  They accept from either an Enterprise license with no report, for any period. This risk ends
  when the founders delete D-236's keys.
- **One installation has registered.** EmpoweredHouse's own installation, on EHOS 0.46.0, has a
  Community and an Enterprise license, both signed through KMS
  ([#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616),
  [ehos_license#81](https://github.com/EmpoweredHouse/ehos_license/pull/81)). The same run on a second
  installation is the last phase of the [licensing plan](../../plans/licensing.md)
  ([#2665](https://github.com/EmpoweredHouse/eh-os/issues/2665)). Until an
  installation registers, it learns of a revocation only with a release.
- **Not every version can ask for Enterprise.** A release of EHOS from before the license server's
  page cannot ask
  ([D-251](../../adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md)).
  `ehosctl` 0.74.0 still calls the route that EHOS had before the page. A later release prints the
  address of the page ([ehos-tools#1718](https://github.com/EmpoweredHouse/ehos-tools/issues/1718)).
- **One Enterprise feature exists**: the requirement of a second factor of everyone
  ([a second factor](../authority/second-factor.md)). A lapse leaves it in force for the people it
  covered then, and it covers nobody who joins later until a new license. The release trusts
  EmpoweredHouse's keys (`priv/licensing/keys.json`, held by `test/ehos/licensing/keys_test.exs`).
- **A license for every Enterprise feature is not issued yet.** The license server issues a
  license with the features an issuer types, and changes them only by a revocation and a new
  license ([ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138)).
  An installation keeps a license that the server signs again with more names, with every claim
  of its row taken from the new token. It refuses a token of a license it holds that an answer
  brings with fewer features, since that token is the answer to an earlier report.
- **The console does not tell of a newer EHOS yet.** The license server's answer names no release.
  The console only links the list of releases, so a person must open it to see a newer one
  ([#3070](https://github.com/EmpoweredHouse/eh-os/issues/3070)).
- **A feature says that it needs Enterprise** in the list of features, which names one
  ([D-247](../../adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)). The one way a feature asks, `Ehos.Licensing.require/2`, and
  the generated list of places are built. So are the state of a feature that is off, with its
  date, and the refusal `enterprise_required` in EHOS's API
  ([#2907](https://github.com/EmpoweredHouse/eh-os/issues/2907)). The installation stores when
  each Enterprise license it held ended, so a lapse keeps its date after the license is gone.
  The database traces each change of the stored licenses, their revocations and these ends, since
  the end decides whom a required second factor covers. EHOS records each write of them that no
  person makes as its own decision ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)).
  For `require/2`, memory that says a feature is on counts for an hour after the node last read
  the stored version of the licenses; after that, the node reads the version again before it
  answers. `Ehos.Licensing.enabled?/1`, which only shows whether a feature is on, has no such
  limit. The warnings before an Enterprise license ends are built
  ([#2924](https://github.com/EmpoweredHouse/eh-os/issues/2924)). A banner shows on every page
  of the console from 30 days before the end until 30 days after it. Mail goes to each person
  who may install a license, once for each threshold, under a database lock; a delivery that
  fails, or that a stopped node did not mark as sent, is tried again. EHOS's API
  adds the day to each answer to a person, and `ehosctl` says it once a day. The off state in the
  console is built too: a card of a feature that is off says why in the refusal's words, and
  stops its controls that add something but not those that remove
  ([#2923](https://github.com/EmpoweredHouse/eh-os/issues/2923)). No page uses it yet, since no
  feature exists. Both are parts of the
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
- **A leaked signing key**, in the target ([D-254](../../adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)):
  - A copy of the Enterprise key signs Enterprise licenses that report and end within that bound
    of their `iat`. A batch with later `iat`s covers longer. An installation takes them only from the
    license server's answer.
  - Whoever controls the license server or its TLS name can put such a license into every answer.
    The flags that would show it run on the same server.
  - A copy of the Community key can make installations report less often, or register an
    installation that EmpoweredHouse never saw.
  - The recovery key replaces a leaked key on the license server, and a statement revokes the
    leaked key at each installation that reports. An installation that stops reporting trusts a
    leaked key until it runs a release that carries the revocation. After a recovery key is in use,
    only a release revokes a second leak.
  - Both recovery keys share one vault. Whoever reads it can sign licenses under the rules, and
    revoke the Enterprise, closed-network and Community keys at each installation that reports.
  - Nobody can copy the Community key or the Enterprise key out of KMS. Whoever controls the
    license server can still have KMS sign with them. So can whoever reads its secrets and calls
    from the installation's network.
  - The readers of the license server's secrets are many more than the people who run it. They
    read the service-account key, and a recovery seed after a leak. Among them are
    ([D-236](../../adr/0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md), its consequences; [who can reach a value](../operation/secrets.md#who-can-reach-a-value)):
    - whoever's code reaches a promoted build;
    - whoever sets its secrets;
    - the cluster's controllers and administrators;
    - whoever holds a backup;
    - whoever breaks into the server.
  - Every workload on the installation calls from the same network, so the perimeter binds the
    key to the server, not to the license server alone: each workload's calls leave through the
    node ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
  - Google's audit log counts signatures. It does not show what was signed, and no alert fires on
    a stolen key used from the installation's network.
  - A recovery key that replaces a leaked key is a seed in the server's secret again. Its
    signatures leave no record outside the server until the server signs with a new key from KMS.
  - One founder controls Google Cloud, 1Password and EHOS. One taken account reaches the keys, the
    recovery keys and the server, and can silence the alerts.
  - A leaked closed-network key signs licenses that allow no report, for any period. Only a
    release replaces it, and an installation that makes no call learns of it only when it
    upgrades.
- **A copy of an installation's database** stays registered as the original. Revoking its license
  unregisters the copy and the original alike, and the original registers again.
