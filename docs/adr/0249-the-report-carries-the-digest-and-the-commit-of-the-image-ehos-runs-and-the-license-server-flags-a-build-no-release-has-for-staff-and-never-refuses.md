---
status: accepted
date: 2026-12-18
decision-makers: [Emil]
consulted: [D-54, D-78, D-91, D-92, D-160, D-205, D-211, D-212, D-236, D-243, D-247]
---

# D-249 · The report carries the digest and the commit of the image EHOS runs, and the license server flags a build no release has for staff and never refuses

*Amended by [D-270](0270-the-console-tells-an-administrator-of-a-newer-ehos-from-the-license-server-s-answer-to-a-report-and-the-installation-reads-no-other-source.md) (accepted, 31 December 2026, not built yet):* the
license server reads the list of releases every hour, in place of a read when a report names a
version it does not know, and the answer to a report names the newest release. eh-os is public now,
so a token is not needed for access, and only raises GitHub's limit on requests.

## In short

EmpoweredHouse cannot tell if an installation runs a release of EHOS or a changed copy. The report
says which version runs. A copy with the license check removed says the same version as the
release it came from. Under this decision, each report, also the minimal one, also says which image
runs, by its digest, and which commit it was built from. The license server compares them with what
EmpoweredHouse released for that version. If they do not match, the server shows a flag to
EmpoweredHouse staff only. It never refuses the report and never changes what the installation
receives. An installation that sends no report is not seen.

## Context and problem statement

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
leaves deliberate circumvention of the license check to the license and the agreement
([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)),
and has `get-license.empowered.house` flag what does not fit: a feature in use that the license
does not name, one identifier reporting from two places, a version that was never released. The
server raises the first today, as `feature_not_licensed`, beside `license_unknown`; it reads no list
of releases yet, so it flags no version.
[D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
makes the edge of the license check exact, so that removing it is a visible change in the code. It
leaves out how EmpoweredHouse would notice that change. A build with the check removed reports the
version of the release it came from, so the version flag never fires for it.

The report holds `version` and nothing about the build (`Ehos.Licensing.Report`'s `claims/2`; the
field table in [licensing-protocol.md](../licensing-protocol.md), "Send a report"). What an
installation and EmpoweredHouse already hold:

- Every release names its image index by digest in `release.json`'s `image`, and the commit it was
  built from in `commit`; GitHub signs an attestation of the release and the digests of its files,
  and the release cannot change ([releases.md](../releases.md), "`release.json`" and "A published
  release cannot change";
  [D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
  The digest an installation pins is the index's
  ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)),
  and `ehosctl install` takes it from `release.json`.
- The chart runs EHOS's image by digest only (`image.digest`, which it refuses unless it is
  `sha256:` and 64 hex digits), and passes the operator its own image as `EHOS_IMAGE`
  ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), for the Job that runs a role
  binding's grants). The governance plane gets no such variable today.
- The image carries the commit it was built from, `EHOS_COMMIT`, which `Ehos.Version.commit/0`
  reads
  ([D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).
  CI sets it; `mix ehos.cluster deploy` sets it only from a checkout with no changes, and a plain
  `docker build` leaves it empty.
- `ehos_license` ignores a claim of a report it does not know (`EhosLicense.Licensing.Reports`,
  `shaped/1`), and keeps each installation's last report with the flags it raised.

[#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662) asks three questions: whether the full
report, or also the minimal one, carries the digest; what the license server does with a digest
no release of that version has; and what an installation with no internet access, or with a
license whose `report` is `none`, gives up. Its weight is low: this only helps EmpoweredHouse
notice a changed build, and the agreement, not the code, governs it.

## Decision drivers

- Nothing an installation does depends on the license server, and nothing the server learns can
  refuse a report, withhold a license or turn a feature off (D-212).
- A changed copy is lawful under ELv2 as long as it does not circumvent the license check, and
  [TRADEMARKS.md](../../TRADEMARKS.md) lets anyone publish the images of a changed copy under their
  own namespace. A flag must not treat such a build as a breach.
- The report carries nothing about the company's people or its applications beyond counts (D-212),
  and an administrator can cut it to its minimum.
- The values come from what the installation already has.
- Cheap to build and to keep: the plan gives it low weight.

## Considered options

1. The digest and the commit in every report, full and minimal; the server flags a mismatch for
   staff
2. The digest only, in every report
3. The commit only, in every report
4. The digest only in the full report
5. The digest read from the governance plane's own pod status (`imageID`) through the Kubernetes API
6. Neither: the report keeps only the version

## Decision outcome

Chosen option: **"The digest and the commit in every report, full and minimal; the server flags a
mismatch for staff"**, because the two fail in different ways and each covers the other's gap.

- The digest names the content: a changed build has another digest, whatever it says about itself.
  But a rebuild of a released commit, or a mirror that converts the image, also has another digest.
- The commit tells those apart: a rebuild or a mirror keeps the release's commit, while a build from
  a changed tree has none, and a build from a fork has the fork's. But hiding it takes one build
  argument and no change to the code.

### What the installation sends

- Every report, full and minimal, gains two claims:
  - `image`: the digest the governance plane runs, `sha256:` and 64 lowercase hex digits, or `null`.
    It names no registry or repository, since a company's own mirror can be in that name.
  - `commit`: the commit the image was built from, as `Ehos.Version.commit/0` answers, or `null`.
    `GET /api/v1` already shows it to anyone with a credential.
- The server keeps `image` only when it is `sha256:` and 64 lowercase hex digits, and `commit` only
  when it is 40 or 64 lowercase hex digits. Any other value counts as `null`, and the report is not
  refused for it.
- The minimal report becomes the installation's identifier, the license's identifier, the version
  of EHOS, the digest of its image and its commit. This amends D-212, "The report", and its promise
  that an administrator "can cut what is sent" now means: down to that minimum. The two fields say
  nothing about the company, only which build of EHOS runs, as the version does. With the digest in
  the minimal report, turning the report to its minimum does not hide a changed build. Stopping the
  call does, as for an installation with no internet access (below), but it is not free for a
  registered installation: licenses and revocations then come only from files, and the server sees
  the installation go silent.
- The governance plane reads the digest from `EHOS_IMAGE_DIGEST`, which the chart sets to the same
  `image.digest` it runs the pod with, in the settings the server and its migrations share. It is a
  variable of its own, not the operator's `EHOS_IMAGE`: that one is a whole reference, and CI's
  Image job gives the operator `ehos:ci`. `Ehos.Version.Settings` holds it beside `commit`, from
  `Ehos.Version.from_env!/1`, which reads it in every role, gives `nil` when it is unset or empty,
  and raises on a value that is not `sha256:` and 64 lowercase hex digits, so no process starts
  with one.
- A process started without the chart (`mix phx.server`, a test) has no digest, and sends `image`
  as `null`. Both claims are always in the body, so the body stays as the License page shows it.
- The License page and `ehosctl license show` keep showing the body sent byte for byte, so an
  administrator sees the digest and the commit as they see the version.

### What the license server does

- It knows, for each released version, the digest of its image index and its commit, from that
  release's `release.json`, read through GitHub's API. A version keeps them: releases are
  immutable, so a file once read does not change. It does not check GitHub's attestation of the
  file as well: that needs a Sigstore verifier the server does not have, and adds little to a file
  read from GitHub itself over a verified connection. It accepts no other digest for a version, such
  as one platform's manifest inside the index: D-78 has an installation pin the index.
- For each report, it compares the claims with the release of the reported `version`:

  | `image` | `commit` | Flag |
  | --- | --- | --- |
  | the release's digest | any | none |
  | another release's digest | any | "version and image disagree" |
  | unknown, or `null` | the release's commit | "a rebuilt or converted copy of a release" |
  | unknown, or `null` | another, or `null` | "a build EmpoweredHouse did not release" |

  A claim that is missing counts as `null` from the first version that sends both claims, and raises
  no flag from an earlier version, whose reports are read as before. A version that no release has
  raises D-212's flag "a version that was never released", whatever the claims, which the server
  builds with this record from the same list of releases.
- The comparison runs after the answer is sent, apart from the report's request, so a slow or
  failing comparison never delays or changes the answer. It writes its flags in one conditional
  update, only while the installation's last report is still the one it compared, matched by the
  SHA-256 of its body, which the server already keeps; so a slow comparison never marks a later
  report.
- When a report names a version of the form `X.Y.Z` that the list of releases it read does not
  hold, the server reads the list again, one read at a time and at most once an hour whatever the
  reports say: the hour is taken before the read starts. Until it has read the list after such a
  report, it raises no flag for that version, and compares the installation's last report again
  after the next read. A version not of the form `X.Y.Z` is never released, and needs no read.
- Each read of GitHub has a bound on its time and its size, follows a redirect only to GitHub's own
  host for release files, and holds the `image` and `commit` of a `release.json` to the same shape
  as a report's; a file out of shape is not used.
- A flag is for staff of EmpoweredHouse only. The server never refuses the report for it, never
  changes the answer (the licenses and revocations it brings), never revokes a license for it, and
  never tells the installation. EmpoweredHouse answers a flag with a conversation, as D-212 says,
  and starts from the view that a changed copy is lawful unless it touched the license check.
- Staff can mark an installation's digest as known, such as for EmpoweredHouse's own installations
  that run builds of `main`; the flag stays closed until that installation reports another digest.
- It keeps each installation's latest digest and commit with its last report, and nothing else of
  earlier reports. Each flag, with when it was first and last seen, and each digest staff marked as
  known are kept apart from the last report, so a new report does not erase them. This amends
  [D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md),
  "What the server keeps of a report", and the server's notice under the GDPR names both fields.
- `ehos_license` accepts both claims before any release of EHOS sends them; it already ignores a
  claim it does not know.

### What an installation that sends no report gives up

- An installation with no internet access, with the call turned off, or with a license whose
  `report` is `none` sends no report, so it sends no digest or commit and gives up nothing it sends
  today. EmpoweredHouse cannot see its image; an EE agreement may give EmpoweredHouse the right to
  audit it (D-212).
- An installation that blocks its report, or a build that also changes the report to send a
  released digest and commit, is not seen either. This record does not try to prevent it (D-212,
  "What the code does not try"; its list of flags gains the digest's and the commit's, above).

### Consequences

- Good, because a build with the license check removed, whose report code is left as it is, is
  seen at its next report, full or minimal.
- Good, because a rebuild of a release, or a mirror that converts the image, is told apart from a
  changed build by its commit, so staff can treat it as the cheaper conversation.
- Good, because both values come from what the installation already has: the digest the chart runs
  the pod with and the commit the image names, with no read of the Kubernetes API and no new
  permission.
- Good, because a flag never reaches the installation's path: an outage or an error in the
  comparison changes nothing for it.
- Bad, because an administrator who turned the report off to send the least now sends two more
  fields. Mitigation: they name only a build of EHOS, the release notes and the License page say
  so, and the body sent stays visible byte for byte.
- Bad, because a lawful changed copy, such as a company's own patch for a security fix before the
  release, is flagged, and EmpoweredHouse learns that the company runs its own build. Its own digest
  also tells that installation apart from others on the same version. Mitigation: the flag is for
  staff only, means "ask", the server keeps only the latest digest, and the record says a changed
  copy is lawful unless it touched the license check.
- Bad, because builds of `main` report the last released version
  ([D-205](0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md)), so EmpoweredHouse's own
  installations that run them, and a `mix phx.server` registered against the real server, raise
  flags. Mitigation: staff mark those digests as known.
- Bad, because an installation that pins one platform's manifest instead of the index, or a mirror
  that converts or recompresses the image, has a digest no release has. Mitigation: its commit
  still matches the release, so it is flagged as a rebuilt or converted copy, and an installation
  that `ehosctl install` made pins the index.
- Bad, because the digest is the value the chart runs the pod with, not what the container runtime
  reports, and only the governance plane's: a post-renderer, an edit of the Deployment or a mutating
  admission policy can run another image, or another image in another role, and still report the
  released digest. Accepted: it takes a deliberate change, which D-211 and D-212 leave to the
  license and the agreement.
- Bad, because the server trusts `release.json` as GitHub serves it, without the attestation.
  Accepted: the release cannot change once published, the read is over a verified connection to
  GitHub, and a forged or misread file could only hide or raise a flag for staff, never refuse a
  report or change an answer.
- Bad, because anyone who changes the code can send a released digest and commit, and anyone who
  builds can name a released commit with one build argument. Accepted, as above: the code makes
  deliberate circumvention visible to an honest build, not impossible.
- Bad, because the license server now reads eh-os's releases, a private repository today, so it
  needs a read token until eh-os is public. Mitigation: a fine-grained token with only Contents:
  read on eh-os, kept as a secret of its production environment; no read of GHCR is needed, since
  `release.json` holds the digest.
- Neutral: releases before the one that builds this record send neither claim; the server reads
  their reports as before.

### Confirmation

Tests to write with the code (phase 7 of
[enterprise-features-off.md](../plans/enterprise-features-off.md)):

- eh-os, `test/ehos/licensing/report_test.exs`: the full and the minimal report each carry `image`
  and `commit` from `Ehos.Version.SettingsMock`, and `null` when it gives none; the minimal report
  has exactly `iss`, `aud`, `iat`, `jti`, `license`, `version`, `image` and `commit`.
- eh-os, `Ehos.Version.from_env!/1`'s doctests: `EHOS_IMAGE_DIGEST` gives the digest, its absence
  gives `nil`, and a value that is not `sha256:` and 64 lowercase hex digits raises.
- eh-os, every report example of the protocol (07 to 17, and 20 to 23) carries both claims, signed again; the
  minimal set in `test/ehos/licensing/protocol_examples_test.exs` gains them; example 13 stays
  equal to 07.
- eh-os, the chart's tests: the governance plane's server and its migrations get `EHOS_IMAGE_DIGEST`
  equal to the digest of the image the pod runs, in the same render.
- `ehos_license`: a report with its release's digest raises no flag; another release's digest,
  an unknown digest or `null` raises the flag the table gives for its commit; an `image` or a
  `commit` out of shape counts as `null` and the report is not refused; a version no release has
  raises "a version that was never released"; a comparison that ends after a later report raises
  no flag on it; a missing claim from a
  version that sends both counts as `null`, and from an earlier version raises nothing; each such
  report gets `200` and the same answer as without the claims, also while GitHub does not answer;
  a digest marked as known raises no flag until another digest comes; a release published after the
  last read raises no flag, and many reports of a new version start one read of the releases.

## Pros and cons of the options

### The digest and the commit

- Good, because a changed build is seen whether or not its builder named a commit, and a rebuild or
  a mirror is told apart from it.
- Bad, because the minimal report grows by two fields.

### The digest only

- Good, because it names the content, not what the build says about itself.
- Bad, because every rebuild of a release and every converting mirror looks the same as a changed
  build.

### The commit only

- Good, because it is the cheapest: no variable in the chart, and no false flag for a rebuild or a
  mirror.
- Bad, because one build argument names a released commit with no change to the code, so the
  check is weaker than the digest's.

### The digest only in the full report

- Good, because the minimal report stays as D-212 wrote it.
- Bad, because turning the report to its minimum, an audit action any platform administrator may
  take and which keeps the licenses coming, would hide a changed build too.

### The digest from the pod's status (`imageID`)

- Good, because it is what the kubelet reports, so it would also see an image changed after the
  chart rendered it.
- Bad, because the governance plane would need to read its own pod through the Kubernetes API, a
  permission it does not need otherwise, and its own pod name.
- Bad, because the form of `imageID` depends on the container runtime and on how the image came
  to the node (pulled, or imported on an installation with no internet access), so the server would
  have to read more than one form.

### Neither

- Good, because nothing changes.
- Bad, because a build with the check removed stays invisible, which is what #2662 found.

## More information

Decided under [#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662), phase 6 of
[enterprise-features-off.md](../plans/enterprise-features-off.md). The red team's report, and how
each finding was settled, is in [#2672](https://github.com/EmpoweredHouse/eh-os/pull/2672). The user
accepted the record on 18 December 2026.

An image cannot carry its own digest, since the digest is computed over its content, so a value
baked in at build time was not an option.

Revisit if EmpoweredHouse starts to act on flags other than by a conversation, if images become
reproducible (then a rebuild of a release has the release's digest), or if eh-os's releases become
public, which drops the token.
