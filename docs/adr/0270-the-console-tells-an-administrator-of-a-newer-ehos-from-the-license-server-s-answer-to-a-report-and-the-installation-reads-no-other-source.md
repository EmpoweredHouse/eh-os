---
status: accepted
date: 2026-12-31
decision-makers: [Emil]
consulted: [D-91, D-125, D-212, D-222, D-249, D-251, "docs/licensing-protocol.md", "EmpoweredHouse/ehos-tools#1838"]
---

# D-270 · The console tells an administrator of a newer EHOS from the license server's answer to a report, and the installation reads no other source

## In short

An administrator opens the console each day. A new EHOS comes out with a fix that the company needs,
and the console does not say so. The installation stays on the old release, and nobody knows. Under
this decision, Home shows an administrator a banner that a newer EHOS exists. The banner leads to
the Installation page, which links what changed. The installation learns it from the license server,
which it already reports to, so it sends nothing new and connects to no new address. The console
only tells: it does not upgrade EHOS. An installation that never reports gets a link to the list of
releases instead.

## Context and problem statement

The console shows the version that runs, on the installation's Overview, and says nothing of a
newer one. `ehosctl versions` shows the newest release, which it reads from GitHub on the person's
computer. That `ehosctl` also says it once a day, unasked, is
[ehos-tools#1838](https://github.com/EmpoweredHouse/ehos-tools/issues/1838). The console cannot
take the same way, because it runs in the governance plane, which has few ways out:

- The governance plane reaches a host outside over HTTPS only through a proxy that admits named hosts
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

EHOS releases often now: 15 published GitHub releases from 3 to 30 December 2026. The user expects
far fewer once EHOS settles. Until then, a message shown on every page would be there almost always.

## Decision drivers

- The governance plane reaches no host it does not reach today.
- The installation sends nothing more about the company than today.
- An installation that cannot learn of a release shows no banner, and works as before.
- What the license server says about a release can never change what an installation does.
- The message does not become noise that people learn to ignore.

## Considered options

1. The license server's answer to a report names the newest release.
2. The governance plane reads GitHub's releases through its proxy.
3. The governance plane reads a small public file of releases, on a host of EmpoweredHouse.
4. The browser of the person who opens the console reads GitHub.
5. The console says nothing, and only `ehosctl` tells.
6. The Overview only links the list of EHOS's releases.

## Decision outcome

Chosen option: **1, the license server's answer to a report names the newest release**, because
it is the only one that gives the console the message with no new way out of the governance plane
and no new data sent. The link of option 6 comes with it, since it serves every installation.

### The answer

- The answer to a report gains one field, `newest_release`:
  `{"version": "X.Y.Z", "published_at": <seconds>}`, or `null` when the license server does not
  know. The server always sends it, as each field of the answer. An installation reads a missing
  field as `null`. The value is the same for every installation and edition.
- It names the highest version among eh-os's published releases that is no draft, no pre-release
  and not withdrawn. Staff of EmpoweredHouse mark a release as withdrawn on the license server when
  nobody should move to it. EHOS has tens of releases, so one is always left to name: when the
  newest is withdrawn, the answer names the next lower version, not `null`.
- The license server reads the list of releases every hour, whatever the reports say, and stores it
  with the time of the read. So a restart neither loses the list nor reads it sooner. It answers from
  the list it holds, and never waits for GitHub. While reads fail, it keeps the list for a day, and
  then answers `null`, so an installation's date does not move on old news.
- This amends D-249, which reads the list when a report names a version it does not know: the
  hourly read takes the place of that one, and such a version waits for the next read. D-249's
  other bounds on a read stay.
- The installation takes the field only when `version` is three numbers with no leading zero, of at
  most 9 digits each, and `published_at` is an integer from 0 to 253402300799. It ignores anything
  else, and `null`: it keeps the rest of the answer, and the release known before.
- A valid field replaces the release kept, also when it is lower, which is how a withdrawal
  arrives. An answer to a report sent no later than the one that set the value changes nothing.
- The installation keeps, with the release, when it sent the report whose answer last held a valid
  field. That is the date of what it knows.

### What a person sees

- **The banner on Home** names the newer version and leads to the installation's Overview. It shows
  while the version kept is higher than the one that runs, compared as SemVer orders them, and goes
  after the upgrade with no new report. No other page has it, and EHOS sends no mail.
- **A person can close the banner for the version it names.** It shows again for another newer
  version. The form names the version that the person saw, and EHOS closes it only while that is
  still the version kept, so nobody closes a release that they did not see. Closing changes one
  person's Home and nothing else.
- **The line on the Overview** stays, beside the version that runs, and has three forms:

  | What EHOS knows | What the line says |
  | --- | --- |
  | A newer release | Its version, when it came out, a link to its release notes, the command `ehosctl upgrade --to X.Y.Z`, and the date of what EHOS knows |
  | No newer release | That EHOS knows of none, and the date of what it knows |
  | Nothing yet | That EHOS does not know of newer releases |

- **Who sees both:** whoever holds `ehos.license.manage`, which only an administrator does. Others
  cannot act on them. The notices about the license on Home show to everyone, so this is the first
  banner there for administrators alone.
- **A link to the list of EHOS's releases** is on the Overview for everyone who opens it, in every
  installation, also one that is not registered.
- EHOS builds each link and the command from the version. The license server sends no text and no
  address.
- **Before the upgrade**, `ehosctl upgrade` decides if this installation can move, as today. The
  console does not say that it can.
- `GET /api/v1/license` gives the same reading, and `ehosctl license show` prints it: a person sees
  in a terminal what this installation was told, and when. Closing the banner has no route in the
  API, as the close of D-247's warning has none.

### What the installation does not do

It does not upgrade itself, download anything, or refuse or slow any work because it is behind.

### Consequences

- Good, because the console says it with no new host in the proxy, no new data in the report and
  no new setting.
- Good, because turning the report to its minimum keeps the message: the version is in both.
- Good, because EmpoweredHouse can stop the message for a release that turns out to be wrong. A
  published release cannot change, and migrations do not run backwards.
- Good, because the date tells "nothing newer" apart from "nobody told EHOS for months".
- Bad, because an installation that never got an answer to a report does not see the message: it is
  not registered, has no license server set, or has only had a license whose `report` is `none`. One
  that stopped reporting keeps what it last heard. Mitigation: the link on the Overview, and
  `ehosctl` on a computer that reaches GitHub. The console already asks an unregistered
  installation to register.
- Bad, because the message comes late: up to one report interval and about an hour after a release,
  while the reports and the reads of GitHub succeed. The interval is 7 days by default and 30 at
  most. Mitigation: **Check now** on the License page asks at once, and gets a list at most about an
  hour old.
- Bad, because a withdrawal reaches an installation only at its next report, and one that stopped
  reporting keeps the message. While the license server's list is older than a day, a withdrawal also
  waits for the next read that succeeds. Mitigation: the date on the Overview. An installation that already
  runs the withdrawn release is not told to go back.
- Bad, because the mark stops only the console's message. `ehosctl upgrade` with no version still
  takes the newest release from GitHub, a withdrawn one too. Mitigation: the console's command names
  the version; how `ehosctl` learns of a withdrawal is
  [ehos-tools#1983](https://github.com/EmpoweredHouse/ehos-tools/issues/1983)'s to decide.
- Bad, because at more than 3 releases a week, as in December 2026, an administrator closes the
  banner several times a week, and can learn to ignore it. The user accepts this on 31 December
  2026: the number of releases will fall.
- Bad, because the message does not say if a release fixes a security problem: `release.json` does not
  say so either. A later record can add it, and could then give such a release a louder message.
- Bad, because the message waits for the license server to hold the list of releases, which D-249
  decided and nobody has built.
- Bad, because the license server must reach GitHub's hosts, which it does not need for licenses. It
  needs no token for access, but without one GitHub allows 60 requests an hour from an address that
  other workloads share. Mitigation: a token with no permissions raises that limit, and a list that
  gets too old becomes `null`.
- Bad, because it costs a migration in the governance database: the release kept with its date, and
  the version that each person closed. Home is no LiveView, so the close is a form with a route.
- Bad, because a compromised license server could hide a release, or name one that does not exist.
  Accepted: the message only informs, its link leads to EHOS's own releases, and `ehosctl upgrade`
  reads the release itself. The server can also name a real release that was withdrawn, which
  `ehosctl upgrade` installs until
  [ehos-tools#1983](https://github.com/EmpoweredHouse/ehos-tools/issues/1983) settles it.

### Confirmation

Tests to write with the code:

- eh-os, `test/ehos/licensing/report_test.exs`: an answer with `newest_release` is kept, also when
  its version is lower than the one kept; a missing field, `null`, and a field out of bounds, such
  as `01.2.3` or a time past the bound, keep the release and the date known before, and the answer's licenses; so does a
  failed report; an answer to a report sent no later than the one that set the value changes
  nothing.
- eh-os, the protocol's examples: every answer to a report carries the field, one names a newer
  release and one a lower one after a withdrawal. The tests of eh-os and of the license server read
  them. The protocol page gains the field, its bounds, and why an
  unsigned answer can carry it.
- eh-os, the tests of Home: an administrator sees the banner when the version kept is higher, with
  0.100.0 above 0.99.0, and not when it is the same, lower or unknown; it links the Overview; closed,
  it stays away for that version and that person, and shows for the next one; a close that names
  another version than the one kept closes nothing; a person without `ehos.license.manage` never
  sees it and cannot close it.
- eh-os, the tests of the Overview: each of the three forms of the line, with its date; no line for
  a person without `ehos.license.manage`; the link to the releases for everyone, also with no
  license server set.
- eh-os, the test of `GET /api/v1/license`: the reading, and `null` when nothing is known.
- eh-os, `deploy/charts/ehos/tests/egress_test.yaml`, "admits neither github.com nor api.github.com
  without a GitHub App", and the test that admits the license server's host stay as they are.
- The license server: an answer names the highest published release that is not withdrawn, and
  leaves out drafts and pre-releases; with no report in between, a release published after one read
  is in the first answer after the next read; an answer comes at once, with the list held or `null`,
  while GitHub does not answer; after a day of failed reads it says
  `null`; it reads at most once an hour, also after a restart.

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

### Only a link to the releases

- Good, because it costs almost nothing, needs no license server, and serves every installation.
- Bad, because it does not say that a newer release exists: an administrator must think to look.

## More information

The part of `ehosctl` is [ehos-tools#1838](https://github.com/EmpoweredHouse/ehos-tools/issues/1838)
and does not wait for this record.

The user chose on 31 December 2026 the banner on Home, that a person can close it for one version,
and the license server as the source, though an unregistered installation then sees no message.

The user accepted the record on 31 December 2026. It is built under
[#3070](https://github.com/EmpoweredHouse/eh-os/issues/3070). `ehosctl license show`, and what
`ehosctl upgrade` does with a withdrawn release, are
[ehos-tools#1983](https://github.com/EmpoweredHouse/ehos-tools/issues/1983).

### Red team

Two read-only subagents argued the record on 31 December 2026, in one round. Neither read the
license server's code, so its part here is unverified: compare it with that code before the work
starts.

| Finding | Severity | Outcome |
| --- | --- | --- |
| A list read only after a report makes the message up to two intervals late, and **Check now** can bring the old answer | high | changed: a read every hour |
| The release notes are in a private repository | high | dropped: eh-os is public, and the page of 0.51.0 opens with no sign-in. D-249's sentence on it is out of date. |
| `01.2.3` passes the bounds, and `Version.compare/2` raises on it, which breaks Home | medium | changed: no leading zero, compared as SemVer |
| Nobody can close the banner | medium | changed: closed for a person and a version |
| A plain link to the releases was not considered | medium | changed: option 6, built with option 1 |
| A wrong release cannot be withdrawn | medium | changed: staff mark it, and a lower version replaces the one kept |
| Silence reads as "up to date" | medium | changed: the date on the Overview |
| The field was "optional", equal send times were not settled, two sentences claimed too much, and the migration was not named | low | changed |
| No `ehosctl` command was named for the API's reading | low | changed: `ehosctl license show` |
| The count of releases differs from the changelog | low | dropped: GitHub has 15 published releases since 3 December |
