---
status: proposed
date: 2026-12-31
decision-makers: [Emil]
consulted: [D-91, D-125, D-212, D-222, D-249, D-251, "docs/licensing-protocol.md", "EmpoweredHouse/ehos-tools#1838"]
---

# D-270 · The console tells an administrator of a newer EHOS from the license server's answer to a report, and the installation reads no other source

## In short

An administrator opens the console each day. A new EHOS comes out with a fix that the company
needs, and the console does not say so. The installation stays on the old release, and nobody
knows. Under this decision, Home shows an administrator a banner that a newer EHOS exists. The
banner leads to the Installation page, which links what changed. The installation learns it from the license server, which it already reports
to, so it sends nothing new and connects to no new address. The console only tells: it does not
upgrade EHOS. An installation that sends no report does not see the message in the console.

## Context and problem statement

The console shows the version that runs, on the installation's Overview, and says nothing of a
newer one. `ehosctl versions` shows the newest release, which it reads from GitHub on the person's
computer. That `ehosctl` also says it once a day, unasked, is
[ehos-tools#1838](https://github.com/EmpoweredHouse/ehos-tools/issues/1838). The console cannot
take the same way, because it runs in the governance plane, which has few ways out:

- The governance plane reaches the internet only through a proxy that admits named hosts
  ([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)). `api.github.com` is not one of them, unless the installation has a GitHub App
  ([D-222](0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).
  [The governance plane's trust](../architecture/cross-cutting/governance-plane-trust.md) says
  what admitting it costs: a compromised governance plane could write to GitHub with a token of
  its own.
- The proxy admits the license server's host. A registered installation reports there, every 7
  days by default, and each report, also the minimal one, already says `version`
  ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-249](0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md)).
- An installation ignores a field of the answer that it does not know
  (`Ehos.Licensing.Client`), so the answer can gain one without a new protocol version.
  [D-251](0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md) added `enterprise_request` so.
- D-249 has the license server hold the list of EHOS's releases, to flag a version that was never
  released. That part is not built yet.

EHOS releases often now: 15 releases from 3 to 30 December 2026. The user expects far fewer once
EHOS settles. Until then, a message shown on every page would be there almost always.

## Decision drivers

- The governance plane reaches no host it does not reach today.
- The installation sends nothing more about the company than today.
- An installation that cannot learn of a release says nothing, and works as before.
- What the license server says can never change what an installation does.
- The message does not become noise that people learn to ignore.

## Considered options

1. The license server's answer to a report names the newest release.
2. The governance plane reads GitHub's releases through its proxy.
3. The governance plane reads a small public file of releases, on a host of EmpoweredHouse.
4. The browser of the person who opens the console reads GitHub.
5. The console says nothing, and only `ehosctl` tells.

## Decision outcome

Proposed option: **1, the license server's answer to a report names the newest release**, because
it is the only one that gives the console the message with no new way out of the governance plane
and no new data sent.

### The answer

- The answer to a report gains one optional field, `newest_release`:
  `{"version": "X.Y.Z", "published_at": <seconds>}`, or `null` when the license server does not
  know. It names the highest version among eh-os's published releases, with no draft and no
  pre-release. It is the same for every installation and edition.
- The license server answers from the list it holds, and never waits for GitHub. D-249 has it read
  the list again only when a report names a version it does not know, which is too late here: most
  reports name an old version. So a report also starts a read, after its answer, when the list is
  older than an hour. This amends D-249; its bounds on a read stay.
- The installation takes the field only when `version` is three numbers of at most 9 digits each,
  and `published_at` is a time in the protocol's bounds. Anything else, or a missing field, is
  ignored: the rest of the answer is kept, and so is the release known before. A valid field
  replaces the one kept, except when it answers a report sent before the one that set it.

### What a person sees

- **Who:** whoever holds `ehos.license.manage`, which only an administrator does. Others cannot act
  on it.
- **Where:** a banner on Home, which leads to the installation's Overview, and a line there beside
  the version that runs. Home already shows its notices about the license so. No other page has the
  banner, and EHOS sends no mail.
- **When:** only while the version kept is higher than the one that runs. After the upgrade both
  go, with no new report. The banner has no button that closes it.
- **What:** the banner names the newer version. The Overview adds when it came out, a link to its
  release notes, and `ehosctl upgrade`. EHOS builds the link from the version. The license server
  sends no text and no address.
- **Before the upgrade**, `ehosctl upgrade` decides if this installation can move, as today. The
  console does not say that it can.
- `GET /api/v1/license` gives the same reading, with when the answer brought it, so `ehosctl` can
  use it where GitHub does not answer. `ehosctl` keeps GitHub as its first source.

### What the installation does not do

It does not upgrade itself, download anything, or refuse or slow any work because it is behind.

### Consequences

- Good, because the console says it with no new host in the proxy, no new data in the report and
  no new setting.
- Good, because turning the report to its minimum keeps the message: the version is in both.
- Bad, because an installation that is not registered, that has no license server set, or whose
  license has `report` `none` never sees the message. Mitigation: `ehosctl` tells, from a computer that
  reaches GitHub; and the console already asks an unregistered installation to register.
- Bad, because the message comes late: up to 7 days after a release by default, and up to 30 with the
  longest `report`. Mitigation: **Check now** on the License page asks at once.
- Bad, because at more than 3 releases a week, as in December 2026, Home shows the banner almost
  always, and administrators can learn to ignore it. The user accepts this on 31 December 2026: the
  number of releases will fall. Only Home shows it, and only to an administrator.
- Bad, because the message does not say if a release fixes a security problem: `release.json` does not
  say so either. A later record can add it, and could then give such a release a louder message.
- Bad, because the message waits for the license server to hold the list of releases, which D-249
  decided and nobody has built.
- Bad, because a compromised license server could hide a release, or name one that does not exist.
  Accepted: the message only informs, its link leads to EHOS's own releases, and `ehosctl upgrade`
  reads the release itself.

### Confirmation

Tests to write with the code:

- eh-os, `test/ehos/licensing/report_test.exs`: an answer with `newest_release` is kept; one with
  no field, `null` or a field out of bounds keeps the release known before, and its licenses; an
  answer to an earlier report does not replace a later one.
- eh-os, the protocol's examples: an answer that names a newer release, read by the tests of eh-os
  and of the license server.
- eh-os, the tests of Home and of the Overview: an administrator sees the banner and the line when the version kept is higher
  than the one that runs, and not when it is the same, lower or unknown; a person without
  `ehos.license.manage` never sees them; and the banner links the Overview.
- eh-os, `deploy/charts/ehos/tests/egress_test.yaml`, "admits neither github.com nor api.github.com
  without a GitHub App", stays as it is.
- The license server: an answer names the highest published release and leaves out drafts and
  pre-releases; it comes at once, with the list held or `null`, while GitHub does not answer; many
  reports start at most one read an hour.

## Pros and cons of the options

### The license server's answer

- Good, because the connection, its bounds, its schedule and its failures are built and tested.
- Bad, because it ties news about releases to registration, and needs work in two repositories.

### GitHub's releases, read by the governance plane

- Good, because it works without registration, and needs no work on the license server.
- Bad, because the proxy would admit `api.github.com` in every installation, for a message.
- Bad, because GitHub allows 60 requests an hour from one address without a token, which an
  installation shares with everything behind that address.

### A public file on a host of EmpoweredHouse

- Good, because it works without registration, and the host serves only that file.
- Bad, because it is one more host to admit and to run, and one more call from the installation that
  an administrator must be told of and be able to turn off.

It is the best alternative if unregistered installations must see the line too.

### The person's browser

- Good, because the governance plane opens no connection.
- Bad, because the console's pages would call another company's host, which its content security
  policy would have to allow, and GitHub would learn who opens the console, and from where.

### Only `ehosctl`

- Good, because it costs nothing here, and reaches those who run the upgrade.
- Bad, because an administrator who works in the console learns nothing.

## More information

The part of `ehosctl` is [ehos-tools#1838](https://github.com/EmpoweredHouse/ehos-tools/issues/1838)
and does not wait for this record.

The user chose on 31 December 2026 the banner on Home, and the license server as the source also
though an unregistered installation then sees no message.

The record had no red team yet.
