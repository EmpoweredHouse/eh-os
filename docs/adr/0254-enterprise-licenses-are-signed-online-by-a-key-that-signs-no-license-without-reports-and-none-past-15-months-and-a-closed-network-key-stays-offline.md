---
status: accepted
date: 2026-12-20
decision-makers: [Emil]
consulted: [D-212, D-236, D-248, D-249, D-251, "the red team of the plan Enterprise licenses signed online"]
---

# D-254 · Enterprise licenses are signed online by a key that signs no license without reports and none past 15 months, and a closed-network key stays offline

*Amended by [D-255](0255-the-community-and-enterprise-keys-are-generated-in-google-cloud-kms-and-the-license-server-signs-through-it-with-a-service-account-key-fenced-to-the-installation-s-network.md) (accepted, 21 December 2026, not built yet):* the Community key and the
Enterprise key are Cloud KMS keys generated there, which the license server reaches with a
service-account key in the secret `license_signer`, fenced to the installation's network; no copy
is kept in 1Password, and a recovery key comes in as a seed after a leak. A signature that fails
makes the whole answer a 503, and the release after a leak also carries a new KMS key in the
role; a later release, 32 days or more after the switch to KMS, revokes the used recovery key.

*Amended on 22 December 2026 ([#2782](https://github.com/EmpoweredHouse/eh-os/issues/2782)), following [D-251](0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md) as amended under [#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767):* an Enterprise
request has no contact. "Signing" says that the back office warns about an older release and
gives no sentence to send, and that an issuer who tells the company writes to the email of the
registration, when one is on record.

*Amended by [D-269](0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md) (accepted, 30 December 2026, not built yet):* an EE license is for
all Enterprise features by default. The license server signs such a license that reports again
at each answer with every name of its list of features then, so "A license signed again keeps its
claims" in "Signing" holds for every claim but its `features`. Widening the features of a
license in force is a change of its claims, not a revocation. The founders hear of a change of
the list once, not once for each license.

## In short

Today a founder signs every paid license by hand, with a key from a password vault. A company
that has paid waits for this step. Under this decision, the license server holds a second key for
paid licenses, and signs them when an issuer clicks a button. A copy of this key could turn on
paid features, so rules limit it. A license that it signs must report, holds for 15 months at
most, and reaches an installation only with the answer to its report. A license for a company
that allows no reports is still signed by hand, with a key that stays offline. The keys that
cancel a stolen key stay off the server until needed.

## Context and problem statement

Supersedes
[D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)
and the part of
[D-248](0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md)
that keeps the EE key in its own vault and signs every EE license with it. Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md):
the keys a release carries, which key may sign which license, the check, how a license reaches an
installation, its rule that a new signing key is used only once no supported release lacks it
(the five new keys are used at once, and 0.44.0 and 0.45.0 leave support), how a key is replaced after a leak, when an EE license bought ahead is issued, and
the mitigation of its consequence on a leaked key, "the key that signs EE licenses is kept offline
by the founders". Amends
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

The review of this record found three more things, which the user settled the same day:

- Every released EHOS checks only the edition of a key, not its role, and puts no bound on `exp`
  ([`license.ex`](../../lib/ehos/licensing/license.ex), `edition_signed/2` and `exp/2`). The
  releases 0.44.0 and 0.45.0 carry D-236's four keys, so they accept from the EE standby an EE
  license with `report` `none` for any period, and no statement revokes a standby key. The plan's
  decision 10 would have put that key into the license server after a leak. The only installation
  that runs those releases is the user's own test installation, with one user.
- A bound on `exp` does not stop a batch: a copy of the key can sign, on one day, licenses whose
  `iat`s follow each other in the future, and an installation takes each once its `iat` has
  passed. Given to an installation that blocks its call, the batch gives Enterprise features for
  as long as it covers.
- The license server's address is a setting of the chart, while `iss` is fixed in the code, so an
  administrator can point the call at a server of their own, with a valid certificate for their
  own domain.

## Decision drivers

- An ordinary EE license needs no founder's step: an issuer issues it, and the installation
  receives it in the next answer to a report.
- A copy of a key that the license server holds gives as little more than a patched build as the
  design allows, and the license server sees it when an installation uses it.
- A key that the license server holds never signs a license that tells the installation to make
  no call, since only the call brings a revocation.
- After a leak of the online key, EE issuing does not stop and no founder signs each license again.
- The protocol does not change when the online key later moves into a key management service.
- A release of EHOS that is supported keeps reading the answers to its reports.

## Considered options

1. Five new keys, the two online ones held as secrets of the license server, with three rules for
   a key marked online: it signs no license with `report` `none`, none whose `exp` is more than 15
   months after its `iat`, and its EE license is taken only from the answer of the license server
   that `iss` names; the closed-network key offline; EE licenses signed at each answer; the
   recovery keys marked online
2. The same, keeping D-236's keys under the new roles, the EE standby as the Enterprise recovery
   key (the plan's decision 10 as written)
3. The existing EE key moves online, as the server's secret, with no other change
4. A new online EE key with no rule on what it signs
5. A new online EE key with the bound alone, its licenses also taken as a file
6. A new online EE key in a cloud provider's key management service, with Ed25519
7. A new online EE key in OpenBao's transit engine in EHOS
8. D-236 as it is: every EE license signed offline by a founder
9. A new online EE key with the rules, EE licenses kept as the tokens signed at Issue, and the
   Enterprise recovery key offline
10. The new roles only in texts for people, the keys file keeping `edition` and `signing` or
    `standby`

## Decision outcome

Chosen option: **"Five new keys, the two online ones held as secrets of the license server, with
three rules for a key marked online"**, because it removes the founder's step from every ordinary
EE license with what EHOS already gives an application, and the rules limit what a copy of the
key gives to licenses that report, end within 15 months and reach an installation only from
EmpoweredHouse's license server.

### The five keys

A release of eh-os carries five public keys, each under its `kid`, each with one role and an
`online` mark. The role names are the same in the keys file of a release, in the license server's
copy of it, and in texts for people. A role fixes the edition whose licenses the key may sign.

| Role in the keys file | Name for people | Edition | `online` | Where it is kept | What it signs |
| --- | --- | --- | --- | --- | --- |
| `community` | Community key | `ce` | `true` | *Amended on 21 December 2026 ([#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616)):* a secret of the license server's production environment, and a copy in 1Password, the vault `ehos_license_online`, from which a founder sets the secret | CE licenses that report |
| `enterprise` | Enterprise key | `ee` | `true` | *Amended on 21 December 2026 ([#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616)):* a secret of the license server's production environment, and a copy in 1Password, the vault `ehos_license_online`, from which a founder sets the secret | EE licenses that report, for 15 months at most |
| `closed_network` | Closed-network key | `ee` | `false` | 1Password, a vault of its own (D-248's vault of the EE key) | Any EE license, and CE licenses with `report` `none`; in use, only closed-network licenses and the CE license with `none` that comes with each |
| `community_recovery` | Community recovery key | `ce` | `true` | 1Password, the vault of the recovery keys (D-248) | Nothing until the Community key leaks; then CE licenses, and the statement that revokes the Community key |
| `enterprise_recovery` | Enterprise recovery key | `ee` | `true` | 1Password, the vault of the recovery keys (D-248) | Nothing until the Enterprise key leaks; then EE licenses that report, and the statement that revokes the Enterprise key or the closed-network key |

- **The keys file.** Each key has `kty`, `crv`, `x`, `kid`, `role` and `online`, and no
  `edition`, since the role gives it. `online` is required. The governance plane does not start
  if a role is unknown, such as the old `signing` or `standby`, if `online` is missing or is not a
  boolean, or if the file lacks exactly one recovery key of each edition that is not revoked.
  `keys.json` ships inside each release and the license server keeps its own copy, so no earlier
  release reads a file in the new form, and none needs to.
- **All five keys are new.** A founder makes the five keys and gives only their public keys,
  which the next release carries. The release lists the four `kid`s of D-236's keys in
  `revoked_kids`, with no entry in `keys`, so it trusts none of them. Once the founders have that
  release, they delete the three of D-236's keys that are in 1Password, as D-248 deletes a
  replaced key, and the license server drops the CE key's secret. A key that no longer exists
  signs nothing, so the releases 0.44.0 and 0.45.0, which still trust those keys, are safe from
  them after the deletion.
- **The cutover.** The new keys are used at once, not once no supported release lacks them, as
  D-212 asks: 0.44.0 and 0.45.0 leave support, and a registration on them fails from then on. An
  installation that upgrades drops every license an old key signed, holds no license, and so
  sends no report: it registers again from its License page. The only such installation is the
  user's test installation.
- **A recovery key once used.** When a recovery key has replaced the key of its role, the next
  release carries it in that role, `community` or `enterprise`, with a new recovery key, and lists
  the leaked key as revoked. The licenses it signed stay valid.
- **What `online` means.** A key marked online is one that the license server may hold. The mark,
  not the role, decides the rules below, so a recovery key that goes into the server after a leak
  is held to them.

### The three rules

The governance plane refuses a license that a key marked online signed, if:

- its `report` is `none`, for an EE license and for a CE license;
- it has an `exp` more than 458 days after its `iat`; or
- it is an EE license, and it did not come in the answer to a report from the address that its
  `iss` names. An administrator who installs it as a file on the License page, or through EHOS's
  API, is refused. The governance plane checks this when it takes the license, and the store
  keeps where each license came from, so a node that loads the license again checks it too.

458 days is 15 months: the longest EE license that D-212 sells, 12 months of 366 days, and up to
92 days in which an issuer issues the next license before the current one ends. The bound counts
from `iat`, not from `nbf`, so a copy of the key cannot sign, in one license, a period that starts
far ahead. The governance plane already refuses an `iat` that is more than 60 seconds ahead of its
clock. A CE license has no `exp`, so the second rule does not apply to it, and the third applies
only to EE licenses: a CE license turns nothing on.

The third rule closes what the bound leaves open. A copy of the key can still sign, on one day, a
batch of licenses whose `iat`s follow each other in the future. Such a batch reaches an
installation only through the answer of EmpoweredHouse's license server: the address of the chart
is a setting, but an installation whose setting is not `iss` takes no EE license from an online
key at all. To take one from another server, an administrator must change the code or make the
governance plane trust a certificate for EmpoweredHouse's address, which is the deliberate
circumvention D-212 already accepts and the Elastic License 2.0 forbids.

The license server refuses to issue what the governance plane would refuse. Its back office
reminds the issuer to issue the next license before the current one ends. So an EE license bought
ahead (D-212) is issued at most 92 days before the current one ends, and a change made while the
installation holds a license bought ahead is issued again for that later period only within the
same 92 days; until then, the back office keeps the later period as a period to issue.

The rules apply to the key, not to the license: the closed-network key, marked offline, may sign
any license that D-212 allows, such as an EE license with `report` `none` for ten years, and such
a license is still installed as a file. That it signs only closed-network licenses is how the
founders use it, not a check.

### Signing

- **At each answer.** The license server keeps an EE license that reports as its claims, as it
  keeps a CE license, and signs it with the Enterprise key at each answer to a report. A license
  signed again keeps its claims, `jti` and `iat` included, so the license in force stays the same.
- **Issue.** An issuer accepts the request, marks the terms agreed, and clicks **Issue**. The
  server checks the rules and signs; the license is in the next answer. Each Issue, and each
  change to the claims of a license, sends an email to the founders; a failed email is flagged in
  the back office, an issuer cannot clear the flag, and the email does not stop the license.
- **Licenses signed before.** The license server issues again under the new keys every license
  that D-236's keys signed and that has not ended, with the time it issues them as `iat`. An
  installation takes them when it registers again after the upgrade.
- **Closed networks.** A license with `report` `none` is still prepared on the license server and
  signed offline by a founder with the closed-network key, on a founder's laptop, the key read
  from 1Password (D-248). The CE license with `none` that comes with it is signed by the
  closed-network key too, never by a recovery key.
- **An older release.** An installation whose release does not carry the Enterprise key refuses
  a license it signed. The server signs it anyway; the back office says that the installation
  takes the license only after it upgrades, and gives the sentence to write to the contact.
  *Amended on 22 December 2026 ([#2782](https://github.com/EmpoweredHouse/eh-os/issues/2782)), following [D-251](0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md) as amended under [#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767):* an Enterprise
  request has no contact, so the last clause above no longer holds. The back office gives no
  sentence to send: its approval page warns that
  the installation takes the license only after it upgrades. If the issuer tells the company, they
  write to the email of the registration, when one is on record.

### After a leak

- **The Enterprise key.** A founder puts the Enterprise recovery key into the server's secret.
  The server then signs every EE license that reports with it, at the next answer. A founder signs
  one statement offline, in which the Enterprise recovery key revokes the Enterprise key, and
  uploads it; the server sends it in every answer. The secret changes first and the statement
  comes second. While the secret changes, the server sends the statement in an answer only when no
  license in that answer is signed by the Enterprise key, so a server instance that still runs the
  old secret does not send the revocation with licenses the installation would then drop. The same
  holds for the Community key. Until a release brings a new Enterprise key and a new Enterprise
  recovery key, the server runs on the Enterprise recovery key, and a second leak is revoked only
  by that release.
- **The closed-network key.** The Enterprise recovery key can revoke it, but cannot replace it,
  since a key marked online signs no license with `report` `none`. Only a release replaces the
  closed-network key, and only a release revokes it for the installations that make no call.
- **A revoked key leaves out only its own licenses.** When the Enterprise key is revoked, the
  answers carry the CE licenses as before, and an EE license whose key is revoked and not yet
  replaced is left out, not the whole answer.
- **The Community key.** As in D-236: the Community recovery key becomes the secret, every CE
  license is signed again, and the statement revokes the Community key.
- **Who revokes what.** A statement that revokes a key is signed by the recovery key of the
  edition of that key: the Community recovery key revokes the Community key, and the Enterprise
  recovery key revokes the Enterprise key or the closed-network key. No statement revokes a
  recovery key: only a release does.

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
- Good, because no key that a released EHOS trusts with no limit is left: D-236's keys are
  deleted, and every new key that may be online is held to the rules.
- Good, because the protocol names roles, not places, so the Enterprise key can move into a key
  management service with no change to the protocol.
- Bad, because a copy of the Enterprise key turns on Enterprise features. What it gives beyond a
  patched build of EHOS:
  - licenses for any installation's identifier, signed so that an unchanged release accepts them,
    but only when EmpoweredHouse's license server sends them;
  - nothing longer than 15 months in one license, and nothing that tells the installation to make
    no call.

  So the holder of the key also needs the license server or its TLS name, or a patched build,
  which needs no key.
  How it is seen: the report names the `jti` of the license in force, and the server flags a `jti`
  it never issued. Who can copy the key: the readers of the CE key in D-236, since it is kept the
  same way. Chosen by the user on 20 December 2026 (the plan's decisions 1 and 9); revisit at the
  first EE sale outside EmpoweredHouse.
- Bad, because whoever controls the license server, through its code, its secret or its database,
  can put an EE license into the answer of every installation that reports, and the flags and the
  founders' email run on that same server, so they can hide it. Before this record, the server
  could only send tokens that a founder signed. No mitigation outside the server exists yet; a key
  management service keeps the key out of the server's memory, not out of its use. Revisit with
  the key management service.
- Bad, because a takeover of an issuer's account issues a real license. Mitigation: the email to
  the founders on each Issue and each change to a license.
- Bad, because an EE license from the Enterprise key cannot be installed by hand. An installation
  that cannot reach the license server gets none, and is offered a closed-network license, which a
  founder signs offline.
- Bad, because the vault of the recovery keys holds both of them, so whoever reads it can sign EE
  and CE licenses under the rules and revoke the Enterprise key, the closed-network key and the
  Community key at the installations that report. Such licenses still reach an installation only
  through the license server. Accepted by the user on 20 December 2026, who keeps one vault.
- Bad, because whoever reads the vault `ehos_license_online` can sign EE licenses that report, as
  with the vault of the recovery keys. *Amended on 21 December 2026
  ([#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616)):* the user keeps a copy of the
  Community key and the Enterprise key there, from which a founder sets the license server's
  secret.
- Bad, because after a leak of the Enterprise key, no offline key of that edition is left for
  licenses that report until a release: a second leak is revoked only by a release and an upgrade.
- Bad, because a leaked closed-network key is replaced only by a release, and the installations
  that make no call learn of it only when they upgrade. This is D-212's consequence, unchanged, for
  fewer licenses.
- Bad, because an agreement for several years with reports is now issued again each year, as a
  license of 15 months at most, and a license bought ahead is issued at most 92 days before the
  current one ends. The back office reminds the issuer. An installation that cannot reach the
  license server in those 92 days does not receive the next period in time, and its features lapse
  until it reaches it.
- Bad, because the user's test installation, the only one on 0.44.0 or 0.45.0, loses its
  licenses when it upgrades and registers again. Accepted with the user's decision of 20 December
  2026 to replace all the keys.
- Bad, because until D-236's keys are deleted, a release 0.44.0 or 0.45.0 trusts the EE standby,
  which can sign a license with `report` `none` and no bound. The only installation that runs
  them is the user's test installation. Accepted by the user on 20 December 2026.
- Bad, because the server sends deadlines that no new release shows, until a later record removes
  them, and an installation on an earlier release keeps showing them as dates on its License page
  until it upgrades.
- Neutral: a release that does not carry the Enterprise key refuses the licenses it signs. The
  back office warns before the issuer issues one.

### Confirmation

Tests to write with the code (plan phases 2 and 3):

- In eh-os, `test/ehos/licensing/keys_test.exs`: the five roles parse; `online` is required; the
  old role names are refused; exactly one recovery key of each edition that is not revoked; the
  release's keys file lists D-236's four `kid`s in `revoked_kids` and none of them in `keys`.
- In eh-os, `test/ehos/licensing/license_test.exs`: a key marked online cannot sign an EE or a CE
  license with `report` `none`, nor a license whose `exp` is more than 458 days after its `iat`;
  the closed-network key still signs `report` `none`.
- In eh-os, a test of the answer and of the License page: an EE license from a key marked online is
  taken from the answer to a report when the chart's address is `iss`, refused from an answer when
  it is not, and refused as a file; an EE license from the closed-network key is still taken as a
  file; a node that loads a stored online EE license again keeps it only if it came from an
  answer.
- In eh-os, `test/ehos/licensing/key_revocation_test.exs`: the Enterprise recovery key revokes the
  Enterprise key and the closed-network key; the Community recovery key revokes only the
  Community key.
- In eh-os, `test/ehos/licensing/enterprise_request_test.exs`: `terms_agreed` is read, and a state
  without `decide_by` or `license_by` is accepted.
- In eh-os, `test/ehos/licensing/protocol_examples_test.exs`: the examples carry the new roles,
  the test keys of the five roles, and `terms_agreed`.
- In `ehos_license`: the command that issues an EE license refuses without agreed terms, with
  `report` `none`, and past 458 days from `iat`; a revoked Enterprise key leaves the CE licenses
  in the answer; an answer carries no statement together with a license signed by the key it
  revokes; the server checks at start that the Enterprise key's seed is the key the keys file
  names.
- On EmpoweredHouse's 1Password, recorded on the plan's phase 6: D-236's three keys there are
  deleted and no item's history keeps them, and the license server no longer holds the CE key.

## Pros and cons of the options

### Five new keys with three rules (chosen)

- Good, because ordinary EE licenses need no founder, and a copy of the online key gives only
  licenses that report, end, and come from the license server.
- Good, because the closed-network customers keep a key that never enters the server.
- Good, because no key that an earlier release trusts with no limit can enter the server.
- Bad, because the server now holds a key that turns on paid features, and an EE license that it
  signs cannot be installed by hand.

### D-236's keys under the new roles (the plan's decision 10 as written)

- Good, because only one new key, the Enterprise key, is made.
- Bad, because the EE standby, which every earlier release trusts with no limit and no statement
  revokes, would enter the license server after a leak.

### The existing EE key moves online

- Good, because no release must carry a new key.
- Bad, because a leak would touch the closed-network customers too, whose licenses make no call
  and so never learn of a revocation.

### A new online key with no rule

- Good, because nothing changes in the check.
- Bad, because a copy of the key could sign licenses that never report and never end.

### The bound alone, licenses also taken as a file

- Good, because an administrator can install any license by hand, as today.
- Bad, because a batch of licenses signed on one day gives Enterprise features, for as long as it
  covers, to an installation that blocks its call.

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
record. The two reviews of this record before its pull request found the EE standby that earlier
releases trust, the batch of licenses, the address of the chart, the licenses bought ahead and a
compromised license server. The user then decided, the same day: five new keys and D-236's keys
deleted, in place of the plan's decision 10 on which keys; EE licenses from an online key taken
only from the license server's answer; one vault for both recovery keys; and a bound of 15 months
in place of the plan's 13. The plan's phase 2 builds this record in eh-os, phases 3 and 4 in
`ehos_license`, and phase 5 in `ehosctl`; phase 6 makes five keys, not one.

The [licensing protocol](../licensing-protocol.md) holds the wire format of the keys, the rules and
`terms_agreed`.

Revisit at the first EE sale outside EmpoweredHouse (a key management service for the Enterprise
key), at the security review of EmpoweredHouse's installation that D-236 names, or when no
supported release needs `decide_by` and `license_by`.

Accepted by the user on 20 December 2026.
