---
status: proposed
date: 2026-12-20
decision-makers: []
consulted: [D-212, D-236, D-248, D-249, D-251, "the red team of the plan Enterprise licenses signed online"]
---

# D-254 · Enterprise licenses are signed online by a key that signs no license without reports and none past 13 months, and a closed-network key stays offline

## In short

Today a founder signs every paid license by hand, with a key from a password vault. A company
that has paid waits for this step. Under this decision, the license server holds a
second key, for paid licenses, and signs them when an issuer clicks a button. The license
reaches the installation with its next report. A copy of this key could turn on paid features, so
two rules limit it. A license that it signs must report, and it holds for 13 months at most. A
license for a company that allows no reports is still signed by hand, with a key that stays
offline. The keys that cancel a stolen key stay off the server until needed.

## Context and problem statement

Supersedes
[D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)
and the part of
[D-248](0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md)
that keeps the EE key in its own vault and signs every EE license with it. Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md):
the keys a release carries, which key may sign which license, the check, how a key is replaced
after a leak, when an EE license bought ahead is issued, and the mitigation of its consequence on
a leaked key, "the key that signs EE licenses is kept offline by the founders". Amends
[D-251](0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md):
its promises of a decision in 2 days and of a license in 1 day become internal targets, and the
state of an Enterprise request gains `terms_agreed`.

D-236 has a founder sign every EE license offline, so that no key that turns on an Enterprise
feature is held by a networked service. D-248 then moved that key into 1Password, read on a
founder's laptop each time a founder signs. Each EE license, and each change to one, waits for a
founder with a laptop, after the issuer has accepted the request and the terms are agreed. The
license server prepares the claims, a founder downloads them, signs them and uploads the token,
and the server stores that token. Since D-251, an installation asks for Enterprise through a
page, and the License page shows the state of the request; the founder's step is the one manual
step left.

On 20 December 2026 the user decided that the license server signs EE licenses online too, with a
new key held as a server secret, while a key for closed networks stays offline for licenses with
`report` `none` (the plan
[Enterprise licenses signed online](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/plans/2026-12-20-enterprise-licenses-signed-online.md),
decisions 1, 2, 3, 7, 9 and 10). The red team of that plan found that D-212's check puts no
upper bound on an EE license's `exp`
([`license.ex`](../../lib/ehos/licensing/license.ex) checks only that `exp` is after `nbf`), so a
copy of an online key would give licenses with no end to installations that do not report; and
that the server returns EE licenses as the tokens a founder uploaded, so signing them all again
after a leak needs a founder's laptop on the day of the incident. Decisions 9 and 10 of the plan
come from these findings. It also found that released EHOS needs the deadlines of an Enterprise
request, which the user decided on 18 December 2026 no longer to promise.

## Decision drivers

- An ordinary EE license needs no founder's step: an issuer issues it, and the installation
  receives it in the next answer to a report.
- A copy of a key that the license server holds gives as little more than a patched build gives
  as the design allows, and the license server sees it when an installation that reports uses it.
- A key that the license server holds never signs a license that tells the installation to make
  no call, since only the call brings a revocation. An installation that blocks the call is not
  reached either way.
- After a leak of the online key, EE issuing does not stop and no founder signs each license again.
- The protocol does not change when the online key later moves into a key management service.
- A release of EHOS that is supported keeps reading the answers to its reports.

## Considered options

1. A new online EE key with its own `kid`, held as a secret of the license server's production
   environment, with two rules: a key marked online signs no license with `report` `none`, and no
   license whose `exp` is more than 13 months after its `iat`; the existing EE key stays offline
   as the closed-network key; EE licenses are signed at each answer, and the Enterprise recovery
   key is marked online
2. The existing EE key moves online, as the server's secret, with no other change
3. A new online EE key with no rule on what it signs
4. A new online EE key in a cloud provider's key management service, with Ed25519
5. A new online EE key in OpenBao's transit engine in EHOS
6. D-236 as it is: every EE license signed offline by a founder
7. A new online EE key with the two rules, EE licenses kept as the tokens signed at Issue, and the
   Enterprise recovery key offline
8. The new roles only in texts for people, the keys file keeping `edition` and `signing` or
   `standby`

## Decision outcome

Chosen option: **"A new online EE key with its own `kid`, held as a secret of the license server,
with two rules, and the existing EE key offline as the closed-network key"**, because it removes
the founder's step from every ordinary EE license with what EHOS already gives an application,
and the two rules limit what a copy of the key gives to licenses that report and end within 13
months.

### The five keys

A release of eh-os carries five public keys, each under its `kid`, each with one role and an
`online` mark. The role names are the same in the keys file of a release, in the license server's
copy of it, and in texts for people. A role fixes the edition whose licenses the key may sign.

| Role in the keys file | Name for people | Edition | `online` | Where it is kept | What it signs |
| --- | --- | --- | --- | --- | --- |
| `community` | Community key | `ce` | `true` | A secret of the license server's production environment (D-236 as it was) | CE licenses that report |
| `enterprise` | Enterprise key | `ee` | `true` | A secret of the license server's production environment, new | EE licenses that report, for 13 months at most |
| `closed_network` | Closed-network key | `ee` | `false` | 1Password, the vault of the former EE key (D-248) | EE licenses with `report` `none`, and the CE license with `none` that comes with each |
| `community_recovery` | Community recovery key | `ce` | `true` | 1Password, the vault of the recovery keys (D-248) | Nothing until the Community key leaks; then CE licenses, and the statement that revokes the Community key |
| `enterprise_recovery` | Enterprise recovery key | `ee` | `true` | 1Password, the vault of the recovery keys (D-248) | Nothing until the Enterprise key leaks; then EE licenses that report, and the statement that revokes the Enterprise key or the closed-network key |

- **The keys file.** Each key has `kty`, `crv`, `x`, `kid`, `role` and `online`, and no
  `edition`, since the role gives it. `online` is required. The governance plane does not start
  if a role is unknown, such as the old `signing` or `standby`, if `online` is missing or is not a
  boolean, or if the file lacks exactly one recovery key of each edition that is not revoked.
  `keys.json` ships inside each release and the license server keeps its own copy, so no earlier
  release reads a file in the new form, and none needs to.
- **The existing keys.** The EE key of D-236 becomes the closed-network key, with the same `kid`:
  every EE license it signed stays valid. The CE key becomes the Community key and the CE standby
  the Community recovery key, with their `kid`s: an earlier release already limits both to CE
  licenses that report. The Enterprise key and the Enterprise recovery key are new: a founder makes
  them and gives only their public keys, which the next release carries.
- **The EE standby is not reused.** Every earlier release trusts the EE standby of D-236 with no
  limit: it checks only the edition of a key, not its role, and puts no bound on `exp`, so it
  accepts from that key an EE license with `report` `none` for any period. No statement revokes a
  standby key, and an earlier release never reads a new keys file. So the EE standby never enters
  the license server. It stays offline in its vault (D-248), as the key that revokes the
  closed-network key for earlier releases, and the release that brings the five roles lists its
  `kid` in `revoked_kids` only, with no entry in `keys`. An earlier release trusts neither new
  key, so a leak of either of them reaches only the releases that carry the two rules.
- **What `online` means.** A key marked online is one that the license server may hold. The mark,
  not the role, decides the two rules below, so a recovery key that goes into the server after a
  leak is held to them from the day the release carries it.

### The two rules

The governance plane refuses a license that a key marked online signed, if:

- its `report` is `none`, for an EE license and for a CE license; or
- it has an `exp` more than 397 days after its `iat`.

397 days is 13 months: the longest EE license that D-212 sells, 12 months of 366 days, and up to
31 days in which an issuer issues the next license before the current one ends. The bound counts
from `iat`, not from `nbf`. A bound from `nbf` would let a copy of the key sign, on one day, a
chain of licenses whose periods follow each other, each within the bound. The governance plane
already refuses an `iat` that is more than 60 seconds ahead of its clock. A CE license has no
`exp`, so only the first rule applies to it: a CE license turns nothing on.

The bound stops a single license that is given away: it ends. It does not stop a batch. A copy of
the key can sign, on one day, licenses whose `iat`s are 397 days apart in the future; the
governance plane takes each once its `iat` has passed, since it checks `iat` against its clock at
that moment. An installation that blocks its call and receives such a batch keeps Enterprise
features for as long as the batch covers, which can be decades, with no further help from the
holder of the key.

The license server refuses to issue what the governance plane would refuse. Its back office
reminds the issuer to issue the next license before the current one ends. So an EE license bought
ahead (D-212) is issued at most 31 days before the current one ends, and a change made while the
installation holds a license bought ahead is issued again for that later period only within the
same 31 days; until then, the back office keeps the later period as a period to issue.

The rules apply to the key, not to the license: the closed-network key, marked offline, may sign
any license that D-212 allows, such as an EE license with `report` `none` for ten years. That it
signs only closed-network licenses is how the founders use it, not a check.

### Signing

- **At each answer.** The license server keeps an EE license that reports as its claims, as it
  keeps a CE license, and signs it with the Enterprise key at each answer to a report. A license signed
  again keeps its claims, `jti` and `iat` included, so the license in force stays the same.
- **Issue.** An issuer accepts the request, marks the terms agreed, and clicks **Issue**. The
  server checks the two rules and signs; the license is in the next answer. Each Issue, and each
  change to the claims of a license, sends an email to the founders; a failed email is flagged in
  the back office, an issuer cannot clear the flag, and the email does not stop the license.
- **Licenses signed before.** An EE license that reports and was signed offline by the key that
  becomes the closed-network key keeps its stored token until it ends. Its next period is issued
  under the Enterprise key.
- **Closed networks.** A license with `report` `none` is still prepared on the license server and
  signed offline by a founder with the closed-network key, on a founder's laptop, the key read
  from 1Password (D-248). The CE license with `none` that comes with it is signed by the
  closed-network key too, never by a recovery key.
- **An older release.** An installation whose release does not carry the Enterprise key refuses
  a license it signed. The server signs it anyway; the back office says that the installation
  takes the license only after it upgrades, and gives the sentence to write to the contact.

### After a leak

- **The Enterprise key.** A founder puts the Enterprise recovery key into the server's secret.
  The server then signs every EE license that reports with it, at the next answer. A founder signs
  one statement offline, in which the Enterprise recovery key revokes the Enterprise key, and
  uploads it; the server sends it in every answer. The secret changes first and the statement
  comes second. While the secret changes, the server sends the statement in an answer only when no
  license in that answer is signed by the Enterprise key, so a server instance that still runs the
  old secret does not send the revocation with licenses the installation would then drop. The same
  holds for the Community key. Until a
  release brings a new Enterprise key and a new Enterprise recovery key, the server runs on the
  Enterprise recovery key, and a second leak is revoked only by that release.
- **The closed-network key.** The Enterprise recovery key can revoke it in the releases that carry
  the five roles, and the EE standby in earlier ones, but neither replaces it, since a key marked
  online signs no license with `report` `none`. Only a release replaces the closed-network key,
  and only a release revokes it for the installations that make no call. A revocation of it also
  drops, at the installations that report, the EE licenses signed before this record that still
  have a token it signed; the server issues their remaining period again under the Enterprise key,
  in licenses of 397 days at most.
- **A revoked key leaves out only its own licenses.** When the Enterprise key is revoked, the
  answers carry the CE licenses as before, and an EE license whose key is revoked and not yet
  replaced is left out, not the whole answer.
- **The Community key.** As in D-236: the Community recovery key becomes the secret, every CE
  license is signed again, and the statement revokes the Community key.
- **Who revokes what.** A statement that revokes a key is signed by the recovery key of the
  edition of that key: the Community recovery key revokes the Community key, and the Enterprise
  recovery key revokes the Enterprise key or the closed-network key. A revocation of the
  closed-network key takes two statements, one by the Enterprise recovery key for the releases
  that carry the five roles and one by the EE standby for earlier ones; a founder signs both, and
  each release refuses the statement it cannot read and keeps the rest of the answer. No statement
  revokes a recovery key: only a release does.

### The Enterprise request

- **Deadlines are internal.** EmpoweredHouse no longer promises a decision in 2 days or a license
  in 1 day (D-251). The back office computes both targets and flags a late request. New releases
  of EHOS, `ehosctl` and the license server's page do not show them.
- **`terms_agreed`.** The state of a request gains `terms_agreed`, `true` once the company and
  EmpoweredHouse agreed the terms, else `false`. It is a field, not a new state, because a released
  EHOS refuses a state it does not know. A new release reads it, and reads an answer without it as
  `true` when `license_by` is there.
- **The deadlines stay in the answer.** Released EHOS freezes a request whose `decide_by`, or
  whose `license_by` in `licensed`, is empty or missing, and `ehosctl` hides it. So the server
  keeps sending both, with the real internal targets, while a supported release reads them. A new
  release accepts a state without them. A later record removes them once no supported release
  needs them.

D-212's license, report and revocation, and D-248's vaults, stay as they are except as this record
says.

### Consequences

- Good, because an ordinary EE license needs no founder and no laptop: an issuer's click, and the
  next report.
- Good, because after a leak of the Enterprise key, EE issuing goes on, and no founder signs each
  license again: the server signs every license with the recovery key at the next answer.
- Good, because the closed-network customers are not touched by a leak of the Enterprise key: their
  licenses are signed by a key that never leaves 1Password and a founder's laptop.
- Good, because the protocol names roles, not places, so the Enterprise key can move into a key
  management service with no change to the protocol.
- Bad, because a copy of the Enterprise key turns on Enterprise features. What it gives beyond a
  patched build of EHOS:
  - an EE license that an unchanged release accepts, so the report carries the digest of a real
    release, and the license server raises no flag for a build that no release has (D-249);
  - licenses for any installation's identifier, which a person can give away, where a patch must
    be built and run by each pirate;
  - nothing longer than 13 months in one license: each license it signs ends 397 days after its
    `iat` at most, so a single license given away stops; a batch with later `iat`s, signed on
    one day, does not stop for an installation that blocks its call (see "The two rules");
  - nothing that stops the call: each license reports, so an installation that lets the call
    through learns of the revocation, and names in its report a license the server never issued.

  How it is seen: the report names the `jti` of the license in force, and the server flags a `jti`
  it never issued. An installation that blocks its call is not seen, and keeps the license until
  its `exp`, or, with a batch, for as long as the batch covers. Who can copy the key: the readers of the CE key in
  D-236, since it is kept the same
  way. Chosen by the user on 20 December 2026 (the plan's decisions 1 and 9); revisit at the first EE sale outside
  EmpoweredHouse.
- Bad, because a takeover of an issuer's account issues a real license. Mitigation: the email to
  the founders on each Issue and each change to a license.
- Bad, because whoever controls the license server, through its code, its secret or its database,
  can put an EE license into the answer of every installation that reports, and the flags and the
  founders' email run on that same server, so they can hide it. Before this record, the server
  could only send tokens that a founder signed. No mitigation outside the server exists yet; a key
  management service keeps the key out of the server's memory, not out of its use. Revisit with
  the key management service.
- Bad, because the Enterprise recovery key, marked online, can sign EE licenses that report as soon
  as a release carries it, and its vault holds the Community recovery key too (D-248). Whoever
  reads that vault can sign EE licenses under the two rules, sign CE licenses, and revoke the
  Enterprise key, the closed-network key and the Community key at the installations that report
  and run a release that carries them. That vault also holds the EE standby, so its reader can
  also sign, for every earlier release, an EE license with `report` `none` and no bound; and a
  founder opens that vault after a leak, to put the recovery key into the server. A vault of its
  own for the Enterprise recovery key would remove this; left to the user's acceptance.
- Bad, because the EE standby of D-236 stays a key that every earlier release trusts with no
  limit, until no installation runs such a release. It is kept offline and never enters the
  license server; its leak is D-248's consequence, unchanged.
- Bad, because after a leak of the Enterprise key, no offline key of that edition is left for
  licenses that report until a release: a second leak is revoked only by a release and an upgrade.
- Bad, because a leaked closed-network key is replaced only by a release, and the installations
  that make no call learn of it only when they upgrade. This is D-212's consequence, unchanged, for
  fewer licenses.
- Bad, because an agreement for several years with reports is now issued again each year, as a
  license of 13 months at most, and a license bought ahead is issued at most 31 days before the
  current one ends. The back office reminds the issuer. An installation that cannot reach the
  license server in those 31 days does not receive the next period in time, and its features lapse
  until it reaches it; under D-212 a license bought ahead was often held months before.
- Bad, because a batch of licenses with later `iat`s gives Enterprise features, for as long as the
  batch covers, to an installation that blocks its call. Closing it needs a rule this record does not make, such as
  an installation that takes a license from a key marked online only in the answer to a report,
  never as a file. Left to the user's acceptance of this record.
- Bad, because the server sends deadlines that no new release shows, until a later record removes
  them, and an installation on an earlier release keeps showing them as dates on its License page
  until it upgrades.
- Neutral: a release that does not carry the Enterprise key refuses the licenses it signs. The
  back office warns before the issuer issues one.

### Confirmation

Tests to write with the code (plan phases 2 and 3):

- In eh-os, `test/ehos/licensing/keys_test.exs`: the five roles parse; `online` is required; the
  old role names are refused; exactly one recovery key of each edition that is not revoked.
- In eh-os, `test/ehos/licensing/license_test.exs`: a key marked online cannot sign an EE or a CE
  license with `report` `none`, nor a license whose `exp` is more than 397 days after its `iat`;
  the closed-network key still signs `report` `none`.
- In eh-os, `test/ehos/licensing/key_revocation_test.exs`: the Enterprise recovery key revokes the
  Enterprise key and the closed-network key; the Community recovery key revokes only the
  Community key.
- In eh-os, `test/ehos/licensing/enterprise_request_test.exs`: `terms_agreed` is read, and a state
  without `decide_by` or `license_by` is accepted.
- In eh-os, `test/ehos/licensing/protocol_examples_test.exs`: the examples carry the new roles,
  the test keys of the five roles, and `terms_agreed`.
- In `ehos_license`: the command that issues an EE license refuses without agreed terms, with
  `report` `none`, and past 397 days from `iat`; a revoked Enterprise key leaves the CE licenses
  in the answer; an answer carries no statement together with a license signed by the key it
  revokes; the server checks at start that the Enterprise key's seed is the key the keys file
  names.
- In eh-os, `test/ehos/licensing/keys_test.exs` again: the release's keys file lists the EE
  standby's `kid` in `revoked_kids` and not in `keys`, and its Enterprise recovery key has another
  `kid`.

## Pros and cons of the options

### A new online key with two rules, the old key offline for closed networks (chosen)

- Good, because ordinary EE licenses need no founder, and a copy of the online key gives only
  licenses that report and end.
- Good, because the closed-network customers keep a key that never enters the server.
- Bad, because the server now holds a key that turns on paid features.

### The existing EE key moves online

- Good, because no release must carry a new key.
- Bad, because a leak would touch the closed-network customers too, whose licenses make no call
  and so never learn of a revocation.

### A new online key with no rule

- Good, because nothing changes in the check.
- Bad, because a copy of the key could sign licenses that never report and never end.

### A cloud key management service with Ed25519

- Good, because no workload holds the key, and the provider records each signature.
- Bad, because every signature needs a cloud credential and a network call, outside EHOS, before
  there is revenue that pays for it.

### OpenBao's transit engine in EHOS

- Good, because no workload holds the key.
- Bad, because it is D-213's weeks of platform work for one application, which D-236 turned down.

### Every EE license signed offline by a founder (D-236)

- Good, because no key that turns on a feature is on a networked service apart from 1Password.
- Bad, because every EE license, and every license signed again after a leak, waits for a founder
  with a laptop.

### EE licenses kept as tokens, the Enterprise recovery key offline

- Good, because no key that recovers from a leak is ever online.
- Bad, because after a leak a founder signs each customer's license again on the day of the
  incident, and EE issuing stops until a release.

### The new roles only in texts for people

- Good, because the keys file and its check do not change.
- Bad, because people and data would use two vocabularies, and the file would not say which key
  the server may hold.

## More information

Decided by the user on 20 December 2026 in the plan
[Enterprise licenses signed online](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/plans/2026-12-20-enterprise-licenses-signed-online.md)
of `ehos_license`, decisions 1, 2, 3, 7, 9 and 10. Its red team, two rounds on 20 December 2026,
is reported in the plan's "Red team" table; findings R1, R3, R4, R5, R6 and R10 shaped this
record. The review of this record before its pull request found that the EE standby of D-236,
which every earlier release trusts with no limit, cannot be the online Enterprise recovery key,
and that the bound does not stop a batch of licenses with later `iat`s; the record departs from
the plan's decision 10 on the first, and leaves the second to the user. The plan's phase 2 builds this record in eh-os, phases 3 and 4 in `ehos_license`, and
phase 5 in `ehosctl`.

The [licensing protocol](../licensing-protocol.md) holds the wire format of the keys, the rules and
`terms_agreed`.

Revisit at the first EE sale outside EmpoweredHouse (a key management service for the Enterprise
key), at the security review of EmpoweredHouse's installation that D-236 names, or when no
supported release needs `decide_by` and `license_by`.
