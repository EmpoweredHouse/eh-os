---
status: accepted
date: 2026-12-05
decision-makers: [Emil]
consulted: [D-20, D-211, D-213, D-31, D-33, D-64, D-93, D-125, D-132, D-203, "RFC 7519", "RFC 7638", "RFC 8628", "RFC 9864"]
---

# D-212 · An installation runs without a license, and turns on Enterprise features from a signed license checked offline, valid for the period bought

*Amended by [D-270](0270-the-console-tells-an-administrator-of-a-newer-ehos-from-the-license-server-s-answer-to-a-report-and-the-installation-reads-no-other-source.md) (accepted, 31 December 2026, not built yet):* the
answer to a report also names the newest release of EHOS, which the console shows to an
administrator. The report does not change.

*Amended by [D-269](0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md) (accepted, 30 December 2026, not built yet):* an EE license is for
all Enterprise features by default, and one with chosen features is the exception. The license
server signs the names of every entry of the list of features into a license for all features at
each answer, so a company gets a feature that EHOS adds with no new license. An installation
still reads each name in `features` as a string; the claims do not change. It keeps a license
signed again with every claim of the new token, and refuses one from an answer that names fewer
features. A
license that allows no report names the features of the day it was signed.

*Amended by [D-265](0265-who-administers-ehos-day-to-day-decides-what-is-a-service-a-community-feature-stays-as-released-and-a-contribution-is-licensed-to-empoweredhouse-alone.md) (27 December 2026):* a feature in a release of
CE stays in CE as it was released, a new capability of it may be in EE, and a feature may leave all
editions for a technical or security reason.

*Amended by [D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md) (accepted, 22 December 2026, not built yet):* it draws the line for
multi-factor authentication. A person's own second factor is in CE. The requirement that everyone
has one is the EE feature `required_second_factor`, and it stays in force after a lapse.

*Amended by [D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md) (28 December 2026, the user's decision on [#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)):* after a lapse,
`required_second_factor` keeps the people it covered at the lapse and covers nobody who joins later,
and a date not reached by then does not start. The rule for a lapse below holds for each person: no
restriction that held for a person stops. A restriction that would grow to people who join later is
"something new", and waits for a license, as a new grant does. A feature's own record says whether
its restriction grows after a lapse.

*Amended by [D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md) (accepted, 16 December 2026, not built yet):* each license is signed
by the key of its edition, except a CE license whose `report` is `none`, which needs the EE key. A
CE license is signed by a key that is a secret of the license server's
production environment, and an EE license offline by a key the founders keep, not by one key in
OpenBao's transit engine, as the record D-236 supersedes said. The places below that changed with
it: the key that signs a license, the keys a release carries, how a standby key comes into use,
which key signs the revocation of a `kid`, the check, when a bought EE license arrives, what the
server keeps of a report, and how the risk of a leaked key is reduced.

*Amended by [D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md) (accepted, 17 December 2026, not built yet):* a lapse is a feature's,
not only the installation's. A feature lapses at the `exp` of the last EE license that named it,
or when the installation learns that license was revoked, also while another EE license is in
force. A gap before a license bought ahead is not a lapse. From 30 days before a feature turns
off, a banner in the console and mail to the administrators of the platform warn of it, and the
banner says the lapse for 30 days after it.

*Amended by [D-248](0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md) (accepted, 17 December 2026):* the key that signs EE licenses and the
standby keys are kept in 1Password, not offline; "signs offline" below means with the offline
signer, on a founder's laptop. A new standby is no longer "made and kept offline", and the
mitigation of a leaked key no longer rests on the EE key never entering a networked service.

*Amended by [D-251](0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md) (accepted, 18 December 2026, not built yet):* a person
registers on a page with no account, under a company name they declare, and proves their email
with a link; nothing vouches for `org`, and an issuer checks the legal name before an EE license.
An installation asks for Enterprise with a request it signs, and the answer to each report carries
the request's state. The places below that changed with it: the states of an installation, how an
EE license is got, what the installation signs, getting and changing a license, and what the
server keeps of a person.

*Amended by [D-249](0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md) (accepted, 18 December 2026; the report built in eh-os, the license server's flags not yet):* every report, the minimal one too,
carries the digest of the image the governance plane runs and the commit it was built from, so the
minimum an administrator can cut the report to has five fields; and the license server's flags gain
a digest or a commit that does not match the release of the reported version, for staff only.

*Amended by
[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
(accepted, 20 December 2026, not built yet):* a release carries five keys, each with a role and an
`online` mark. A key marked online signs no license with `report` `none` and no license whose `exp`
is more than 458 days after its `iat`, and an EE license that such a key signed is taken only from
the answer of the license server that `iss` names, never as a file. EE licenses that report are
signed online by the license server; the mitigation "the key that signs EE licenses is kept offline"
becomes these rules and a closed-network key kept offline. An EE license bought ahead is issued at
most 92 days before the current one ends.

*Amended on 21 December 2026 ([#2741](https://github.com/EmpoweredHouse/eh-os/issues/2741)):* of the flags this record
promises, only the first is built: a feature in use that the license does not name. The server
also flags a license it never issued to the installation. The flag for one identifier reporting
from two places ([ehos_license#83](https://github.com/EmpoweredHouse/ehos_license/issues/83)) and
the flag for a version or a build that was never released
([ehos_license#55](https://github.com/EmpoweredHouse/ehos_license/issues/55), D-249) are not built,
and both come before the first paid Enterprise feature. Two more acts of an administrator of the
installation are accepted risks of the same kind as a change to the code: setting the clock back,
and writing a revoked license back into the installation's database. The bullet of
Consequences on the installation's clock and its revocations says what bounds each, and what staff
will see.

*Amended on 22 December 2026 ([#2753](https://github.com/EmpoweredHouse/eh-os/issues/2753)):* no
governance node tells another of a change to the licenses. The node that writes a license or a
revocation reloads its own memory once the write commits. Every other node reads the version that
each write raises when it is asked, and reloads when the version changed. "Where the code is" says
how.

*Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* the registration link counts in any browser, not only in
the one that filled the page. Another browser shows the installation's identifier and the
company's name first, and asks the person to compare the identifier. D-251 says what this costs.

*Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* an Enterprise request names no contact. EmpoweredHouse
writes to the registration's email, and the license server keeps no contact. D-251 says why.

## In short

EHOS cannot tell a free installation from a paid one, and EmpoweredHouse does not know who runs it.
Under this decision, EHOS runs fully without a license and asks to be registered. Registration gives
a free license that never ends and works only on that installation. A company that pays gets a
second license for the months it bought. It turns on paid features, such as sign-in through the
company's identity provider. EHOS checks both without a network call, so an outage at EmpoweredHouse
never stops it. The installation sends a short report every 7 days by default, which an
administrator can reduce and see in full. The free edition has no limit on applications and never
loses a feature.

## Context and problem statement

Amends [D-20](../ADR.md#d-20) on two points. First, Community has no limit on the number of
applications, and what tells the editions apart is the list of features a license names. Second,
D-20's "many repositories" leaves Enterprise: an application keeps its contracts in its own
repository, so a limit on repositories would be a limit on applications. D-20's line through
cross-application consistency stays. Which areas Enterprise holds beyond D-20's list, each
feature's own record decides. That Enterprise is not a fork, and that Community is source-available
rather than open, is
[D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)'s
amendment.

[D-20](../ADR.md#d-20) set two editions. Community (CE) is open and complete for one application,
with the plumbing two applications need to cooperate and the registry of what exists. Enterprise
(EE) adds the reasoning across applications, SSO/SAML and many repositories. D-20 held that adding a
second application must not be made difficult, since it is the moment a team meets what Enterprise
sells.

eh-os is one build under the Elastic License 2.0
([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)),
so an installation has to know which edition it is and which features it may turn on. EmpoweredHouse
also wants to know which companies run EHOS, so that it can offer EE to the ones that grow.

The founders first weighed a limit of one application, or one main domain, for CE. The team turned
it down: a limit on the number of applications or domains rewards putting everything into one, which
is the design EHOS exists to prevent. The editions differ by what an organization needs and one team
does not: signing in through the company's own identity provider, managing access at scale,
monitoring many applications, and the reasoning across applications that D-20 names.

The founders set the terms. EHOS runs without a license and asks to be registered. A person gets a
license easily, at any time after installing, and moves from no license to CE and from CE to EE
without reinstalling. Each registered installation reports to EmpoweredHouse as often as its license
says, every 7 days by default; an administrator can cut the report to its minimum, and the console
shows what was sent. A license is checked without EmpoweredHouse's server, so that the server's load
and its outages never stop an installation. The protection is not meant to stop a determined person:
EHOS's code is public, and the license, not the code, forbids changing it (D-211).

Today EHOS has no notion of a license, of an installation's identity outside itself, or of a call
from the governance plane to EmpoweredHouse.

## Decision drivers

- An installation never stops, and nothing that runs on it stops, because EmpoweredHouse's server
  is slow, down or unreachable.
- A license that lapses never weakens a control that already holds, and never stops an application
  from running or deploying.
- The editions never reward a worse design: nothing in CE gets cheaper by putting more into one
  application or one domain.
- A company that runs CE never loses a feature or meets a new limit in a later release.
- CE is complete and safe for one team: it keeps the baseline authorization and observability that
  [the vision](../VISION.md#open-source-and-commercial-boundary) puts in the open part.
- Getting a license and moving to another edition is a few clicks in the console, or one command
  in `ehosctl`, and needs no reinstall and no file copied by hand, except in an installation with
  no internet access.
- The code prevents using an Enterprise feature by accident. Deliberate circumvention is a matter
  for the license and the agreement, not for the code (D-211).
- What an installation sends to EmpoweredHouse is documented, carries no data about the company's
  people, and says of its applications only how many there are. The console shows each body sent,
  and an administrator can cut it to its minimum.

## Considered options

1. A signed license checked offline, valid for the period bought, with a report as often as the
   license says
2. A license checked online against EmpoweredHouse's server at start and before each use of an
   Enterprise feature
3. A signed license checked offline, valid for a year, with no report
4. An opaque token that the installation sends to EmpoweredHouse's server to learn what it allows

## Decision outcome

Chosen option: **"A signed license checked offline, valid for the period bought, with a report as
often as the license says"**, because it is the only option where EmpoweredHouse's server is never
on the path of anything an installation does, and still learns, as often as each license says, which
installations run and on which edition.

### Features, not a count

A license names the Enterprise features an installation may use. It sets no limit on applications,
domains, environments, repositories, people or utility services: CE runs any number of each.

A limit on the number of applications, or of main domains, was weighed and rejected. It would make
the second application, the moment D-20 warned about, the moment a team pays, and it would push
teams to merge systems into one application to stay within it, which costs their isolation (one
database, one set of permissions, one deployment). A limit on every domain would push the same way
inside one application. For the same reason, the price list never prices EE by the number of
applications or domains.

Each Enterprise feature gets its own record when it is built. That record names the feature in the
license's `features`, says where the line between CE and EE runs in its area, and says how it
lapses. The founders' direction for those lines, which those records decide and the price list
shows, is:

| Area | CE | EE |
| --- | --- | --- |
| Sign-in | EHOS's own accounts, with multi-factor authentication when it is built, and sign-in to applications through EHOS ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)) | sign-in through the company's identity provider (SSO with SAML or OIDC), people and groups provisioned from it (SCIM) |
| Access | the roles each contract declares, bound to people and workloads ([D-31](0031-roles-and-the-union-credential.md)), and the audit of every grant | groups from the identity provider bound to roles, access reviews, grants that expire or need an approval beyond what [D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md) requires, or lets an installation require, for a production environment's data |
| Monitoring | each application's health, logs and the metrics the console shows, alerts on them, and the retention of the log store and the external destination for logs and traces that [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md) lets every installation set | one view over all applications |
| Many applications | any number, each from its own repositories, the plumbing two applications need to cooperate (D-20), and the refusal of a promotion that would break another application's subscription ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)) | consistency across applications, impact analysis of a change |

An EE agreement also includes support from EmpoweredHouse. Support is not a name in a license's
`features`, and CE has the community's help.

The record of sign-in through the company's identity provider decides first whether sign-in with
OIDC through one identity provider moves to CE, while SAML, SCIM, groups bound to roles and a
required sign-in through the provider stay in EE. Many self-hosted products give basic OIDC sign-in
free, and few give SAML or SCIM ([research](../research/open-core-editions.md)).

The line keeps a control that protects one team in CE, and puts in EE what an organization adds
around it. EHOS is self-hosted: a company keeps its data on its own servers, so nothing that
only costs the company its own storage, such as how long logs are kept, is a feature to pay
for. A control that only an Enterprise feature can turn on would leave CE unsafe and make
its users pay for safety; a record that draws the line there says why.

Where a feature's record cannot tell on which side a feature belongs, and the feature does not
protect one team, the feature starts in EE. A later record can move it to CE, and the promise
below forbids the opposite move.

### What the editions promise

EmpoweredHouse makes two promises for an installation of CE that a company runs itself, which
`docs/licensing.md` publishes
([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)):

- CE has no limit on a count: of applications, domains, environments, repositories, people or
  utility services.
- A feature that is in CE never moves to EE. A feature may move from EE to CE; the record of the
  feature says so.

The promises do not bind a service that EmpoweredHouse hosts, if one is built: such a service may
limit use. A record that would break either promise is a new decision that supersedes this one,
and says why.

### The states of an installation

| State | How it is reached | What it allows | Report |
| --- | --- | --- | --- |
| Unregistered | a new installation, or one whose CE license EmpoweredHouse revoked | everything CE has; the console and `ehosctl` ask to register | none |
| CE | registration at `get-license.empowered.house` | everything CE has | as the CE license says |
| EE | an Enterprise request from the installation, or an agreement with EmpoweredHouse (D-251) | everything CE has, and the features the EE license names | as the EE license says |
| EE lapsed | the `exp` of the last EE license passed | everything CE has; each feature keeps what narrows and protects, and stops what widens, as the paragraph below says | as the CE license says |

Registration takes nothing away: CE and unregistered allow the same, and registration only removes
the request to register. EE has no trial license for an installation a company runs: anyone can try
EHOS's CE in full. Whether EmpoweredHouse's sandbox shows EE is D-211's open question. A CE
license has no end, so an installation registers once and stays registered; it keeps its call, as
its license says, so that it gets a license bought ahead on its own, until the chart's setting for
an installation with no internet access turns the call off.

When an EE license lapses, an Enterprise feature keeps doing everything that narrows access or
protects the installation, and stops only what widens access or adds something new:

- Access a feature granted before the lapse holds until it ends or is removed: a group already
  bound to a role keeps its binding.
- What narrows keeps running: a refusal it made, a person or group it deprovisions, a grant that
  expires, a review that removes access, an approval or another restriction it requires. A
  restriction an Enterprise feature configured is still enforced, and CE's simpler path does not
  replace it.
- What protects stays allowed: every change that secures or removes the feature's own configuration,
  such as rotating an identity provider's certificate or removing the provider. Turning off a
  restriction, such as a required approval, stays allowed too, as an audit action: it is the only
  way CE's simpler path returns.
- What widens or adds waits for a license: a new grant or binding through the feature, a new
  identity provider or group mapping, a new analysis across applications. Where a restriction the
  feature configured requires an approval, approving a pending grant widens access and waits too, so
  no grant is made in that area until a license returns or the restriction is turned off.

No application stops running or deploying, and the console says that the EE license has lapsed. Each
feature's own record applies this rule to it, for example whether a person the company's identity
provider never signed in before may sign in after a lapse.

*Amended on 28 December 2026 ([#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)):* a
restriction keeps holding for whom it held at the lapse; whether it also reaches people who come
after the lapse is the feature's own record's call. D-257's required second factor does not reach
them.

### The license

- A license is a JWT ([RFC 7519](https://www.rfc-editor.org/rfc/rfc7519)) signed with Ed25519
  (`alg: "Ed25519"`, [RFC 9864](https://www.rfc-editor.org/rfc/rfc9864)), as EHOS's own credentials
  are ([D-33](0033-credential-format-and-keys.md)), with the key of its edition: a CE license with
  a key that is a secret of `get-license.empowered.house`'s production environment, and an EE
  license offline with a key the founders keep
  ([D-236](0236-community-licenses-are-signed-online-with-a-secret-of-the-license-server-and-enterprise-licenses-offline-with-a-key-the-founders-keep.md)).
- Its header's `typ` is `ehos-license+jwt`. Its claims: `iss`, `sub` (the installation's
  identifier), `org` (the company's name), `edition` (`ce` or `ee`), `features` (a list of names,
  empty in a CE license, and in an EE license until a record names the first feature), `report` (the
  days between two reports, from 1 to 30, or `none`), `jti` (the license's identifier), `iat`, and
  `nbf` and `exp` (from when and until when it holds; a CE license has no `exp`, and an EE license
  without one is refused). A license whose `edition` is `ce` and whose
  `features` is not empty is refused. An installation ignores a name in `features` that its release
  does not know, so a license can name a feature before every installation runs the release that has
  it. It compares each name, as a string, with its release's list once the signature holds. A
  feature's name is never reused or renamed, so a license never turns on in a later release
  something other than what it was signed for.
- Registration gives a CE license with no `exp` and with `report` 7. Its `sub` binds it to the
  installation: it holds for as long as the installation runs, and a copy turns nothing on in
  another installation, whose identifier differs. Every EE license, bought or agreed, also gives a
  CE license to an installation that has none, so an installation that leaves EE keeps CE with no
  step.
- An EE license follows an Enterprise request that the installation signs, or an agreement, once
  an issuer has checked the company's legal name (D-251). It holds for 1, 3, 6 or 12 months, with
  `report` 7, and its `org` is the legal name checked. A founder signs the EE license offline
  (D-236), so it reaches the installation once signed. The EE license holds over the CE license
  until its `exp`.
- A person of EmpoweredHouse can issue any license on `get-license.empowered.house`: they choose
  its edition, its features, its `nbf` and `exp` from a date picker, and its `report` from 1 to 30
  days or `none`, and write the reason, such as an agreement or a non-profit's terms, which the
  server keeps with the license. Only EmpoweredHouse issues `none`. A license with `report` `none`
  makes no call. An EE license with `none` may hold ten years or more, for a company that allows no
  call to EmpoweredHouse. Such a license always comes with a new CE license with `none`, whatever
  CE license the installation holds; its later `iat` makes it the CE license that holds, so the
  installation makes no call after the EE license ends.
- An installation keeps its CE license, and every EE license it receives until that license's
  `exp` passes. The license in force is, of the EE licenses whose `nbf` has passed and whose `exp`
  has not, the one with the latest `iat`, and of two with the same `iat`, the one whose `jti` sorts
  last; with no such EE license, the CE license is in force. Of two CE licenses, the one with the
  latest `iat` holds, so EmpoweredHouse can issue a new one to change its `report`. The order in
  which the installation received licenses never counts.
- The installation drops an EE license once one with a later `iat` covers its whole period, and
  drops an EE license whose `exp` passed only after a day's margin, so a clock that jumps ahead by
  up to a day does not delete licenses the installation cannot get back offline.
- An EE license bought before the current one ends starts when the current one ends, so the
  installation holds it before then, and the change needs no call at that moment; a change that
  starts at once, such as a move to EE or a new feature, has the latest `iat` and takes over.
- When EmpoweredHouse replaces a license with a narrower one, or ends it early, such as after a
  refund, `get-license.empowered.house` revokes the old license by its `jti` in the same step. A
  change issued while the installation holds a license bought ahead is issued again for that later
  period, so the later license does not drop the change.
- Each release of eh-os carries the public keys that may sign a license, each under its `kid`, the
  JWK thumbprint of that public key (RFC 7638, SHA-256, base64url): two keys never share a `kid`,
  and a key's `kid` never changes, while a new key has its own. Each key is marked with the edition
  it may sign and its role, signing or standby. The keys are, for each edition: the key that signs
  licenses of that edition, which
  every supported release carries, and a standby key that EmpoweredHouse keeps outside any
  installation. A new signing key is used only once no supported release lacks it.
- A lost or leaked signing key is replaced by the standby key of its edition without a release
  (D-236): the CE standby becomes the new value of the CE key's secret in production, and a
  founder signs offline with the EE standby. Each is used once its public key is shown to match the
  standby `kid`, and the next release carries a new standby key of that edition, made and kept
  offline. When the key was leaked, the next report also brings a statement, with a `typ` of its
  own and signed with the key the release marks as the standby of that edition, that the old `kid`
  is revoked; a statement that names a `kid` the release does not carry is refused; the installation keeps it and refuses
  that `kid` from then on. Before it revokes the `kid`, EmpoweredHouse signs again, with the standby
  key, every license of that `kid` that has not ended, and the answer that brings the revocation
  brings them, so a registered installation stays registered.
- EmpoweredHouse can revoke a license by its `jti`. The answer to a report carries the revoked
  licenses of that installation, and each release of eh-os carries every revoked `kid`, and every
  revoked `jti` of an EE license that has not ended; an installation refuses a key or a license
  either lists. A revoked CE license travels only in the answers to that installation, since it
  turns nothing off, and so releases do not grow with it. The installation deletes a revoked license
  and keeps its `jti` until a day after that license's `exp`, or for good for a CE license, so a
  later answer that omits it does not bring the license back. The answer comes over the verified
  connection of the report, and a license it revokes can only turn something off. A license with
  `report` `none` is taken back only when the installation upgrades.
- The governance plane checks a license with no network call: the header's `typ` is
  `ehos-license+jwt`, its `alg` is `Ed25519` and its `kid` is one the release carries and marks for
  the license's `edition`, except that a CE license whose `report` is `none` must be signed by a key
  marked `ee` (D-236);
  the header carries no key of its own (`jwk`, `jku`, `x5u`), and a license whose header does is
  refused; a license whose `edition` is `ce` names no features; the signature holds; `iss` is
  `get-license.empowered.house`; `sub` is its own identifier; `iat` is not ahead of its clock by
  more than a small skew; an EE license has an `exp`, later than `nbf` and ahead of its clock; a CE
  license has none; `report` is from 1 to 30 or `none`; neither its `kid` nor its `jti` is
  revoked.

### The installation's identity

At its first start the governance plane makes an Ed25519 key pair for the installation and keeps
it in its database. The identifier of the installation is the thumbprint of the public key
([RFC 7638](https://www.rfc-editor.org/rfc/rfc7638), SHA-256, base64url). The private key signs
what the installation sends `get-license.empowered.house`: its report, its request for a license,
and its Enterprise request (D-251). Each carries `iat`, `aud` and a `jti`, and the server refuses one that is old or seen
before. Whoever holds a copy of the private key, or of the governance database, can report and
get the licenses of that one installation from elsewhere; the server flags one identifier reporting
from two places. *Amended on 21 December 2026 ([#2741](https://github.com/EmpoweredHouse/eh-os/issues/2741)):* not built yet ([ehos_license#83](https://github.com/EmpoweredHouse/ehos_license/issues/83)).

### Getting and changing a license

- **Online**, with the OAuth 2.0 device authorization grant
  ([RFC 8628](https://www.rfc-editor.org/rfc/rfc8628)), as `gh auth login` works: the console's
  License page, or `ehosctl license register`, shows a short code and the address
  `get-license.empowered.house/register`. The page there needs no account (D-251). The person
  enters the code, types the company's name and an email, accepts the terms, and compares the
  installation's identifier the page shows with the console's. The license server sends a link to
  that email, which holds for 15 minutes and once, and counts only in the browser that filled the
  page, and never after the code expires. The click approves the registration with no step by
  EmpoweredHouse's staff. *Amended on 22 December 2026 ([#2764](https://github.com/EmpoweredHouse/eh-os/issues/2764)):* another browser approves only
  after the page shows the installation's identifier and the company's name and asks the person to
  compare the identifier, and the person can refuse the registration there (D-251). The governance
  plane polls, then receives and keeps the CE license. Nobody copies a file.
- **The company's name is declared.** The CE license's `org` is the name the person typed, and no
  account vouches for it: a CE license turns nothing on. The license server's staff see it marked
  "declared, not verified". Before an issuer accepts an Enterprise request, they check the
  company's legal name, and ask the registration's email to read the installation's identifier
  from its console.
  Nothing links two registrations, so a company may register several installations.
- **Asking for Enterprise**: the console's License page, or `ehosctl license request-enterprise`,
  sends a request signed with the installation's key, with the company's legal name, its country
  and a contact email, which is the registration's email when the request names none. Every
  answer to a report carries the request's state, which the License page and `ehosctl license
  show` show. EmpoweredHouse promises a decision within 2 days of the request, and the EE license
  within 1 day of the agreed terms. An installation has at most one open request.
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* the request names no contact; EmpoweredHouse writes to
  the registration's email (D-251).
- **Moving to EE, or back**, changes nothing in the installation: EmpoweredHouse issues or changes
  the license at `get-license.empowered.house`, and the next report, or "Check now" in the
  console (`ehosctl license refresh`), brings it.
- **Offline**, for an installation with no internet access: the console gives a request signed with
  the installation's key, the person uploads it at `get-license.empowered.house` and downloads the
  license, then uploads that in the console or with `ehosctl license install <file>`.
- Only a person bound to `ehos.administrator` for the whole platform may register, refresh or
  install a license, or turn the report off or on, and each is an audit action. Only the same person
  may read the License page and `ehosctl license show`, since the report lists which Enterprise
  features a company uses. Every action of the License page has its route in EHOS's API and its
  command in `ehosctl` (`show`, `register`, `refresh`, `install`, `report`, `request-enterprise`), with its row in
  [ehosctl.md](../ehosctl.md), in the same change that adds it.

### The report

- Every `report` days of the license in force, at a time chosen at random when the installation
  registers, a registered installation sends `get-license.empowered.house` its signed report, and
  receives every license the server holds for it that has not ended, and the revocations. A failed
  report is retried with a capped, growing delay, with jitter; whatever the report does, a CE
  license holds and an EE license holds until its `exp`.
- The report holds: the installation's identifier, the license's identifier, the version of EHOS,
  the number of applications, of utility services and of environments, and which of the features
  the current license names are in use, as names from the release's list and nothing else. It
  holds no name of an application, no data of an application and
  nothing about the company's people.
- The license's `report` sets how often the installation reports. With `none`, it makes no call,
  and the License page says that the license allows none. An administrator of the installation can
  cut what is sent, never send more often.
- The report is on by default. A person bound to `ehos.administrator` for the whole platform can
  turn it off, and on again, on the console's License page or with `ehosctl license report off`
  (`on`), and each change is an audit action. *Amended on 20 December 2026
  ([#2705](https://github.com/EmpoweredHouse/eh-os/issues/2705)):* only `ehosctl license report
  off` (`on`), through the API, changes it; the License page shows whether the report is on and
  names the 2 commands. With the report off, the call carries only its
  minimum: the installation's identifier, the license's identifier and the version of EHOS. It
  still brings licenses and revocations, so turning the report off takes nothing away.
- The License page says that the installation reports to `get-license.empowered.house`, whether
  the full report or only its minimum is sent, when the last call was made and how it ended,
  and shows the body of the last call exactly as it was sent. `ehosctl license show` shows the same.
- `get-license.empowered.house` links each report to the registration of the installation, which
  holds the email of the person who registered and the company's name they declared, and sees the
  address it came from, so it processes personal data under the GDPR. It keeps that data per
  registration, not per person or company (D-251). The server publishes what it keeps,
  why and for how long on the registration page, before anyone registers. It keeps only an
  installation's latest list of features in use, since that list says which controls a company
  has, and the SHA-256 of the body of its last report (D-236). *Amended on 27 December 2026
  ([#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622)):* of the last report the server also
  keeps when it came, the license and the version it named, its counts and the flags staff see. An Enterprise request's contact is
  kept with the registration, and no report carries it. *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):*
  an Enterprise request keeps no contact (D-251).
- Only an issuer of EmpoweredHouse erases a registration, on a request from the email on record or
  confirmed from it; the page warns when the installation holds an EE license. Erasure revokes the
  installation's licenses and deletes what the server keeps
  of that registration; the installation can register again. A person named as an Enterprise
  request's contact may have that address erased, which revokes no license (D-251).
  *Amended on 22 December 2026 ([#2767](https://github.com/EmpoweredHouse/eh-os/issues/2767)):* no request names a contact, so this erasure no longer
  exists (D-251).
- An unregistered installation sends nothing, since nobody has accepted the terms that registration
  shows.
- The call goes through the governance plane's egress proxy: `get-license.empowered.house` joins
  the hosts it admits by default ([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)),
  under a bounded timeout and a bounded response size. The address must be an `https` URL, which
  the chart checks at install; the governance plane verifies the server's certificate and name
  against the public CAs, and follows no redirect. A report's `aud` is the address it is sent to,
  and `get-license.empowered.house` refuses one whose `aud` is not its own, so a report sent
  elsewhere cannot be replayed to it. The address is a setting of the chart, and an installation
  with no internet access turns the call off and installs its licenses offline.

### What the code does not try

EHOS does not obfuscate the license check, pin the license server's certificate, or detect that its
code was changed. A person who controls the server can change the code or the report; ELv2 forbids
it (D-211), and the report cannot turn a feature on, since the license, not the report, names the
features and only EmpoweredHouse can sign one. `get-license.empowered.house` flags what does not
fit: a report that names a feature in use that its license does not name, one identifier reporting
from two places, a version that was never released. *Amended on 21 December 2026
([#2741](https://github.com/EmpoweredHouse/eh-os/issues/2741)):* only the first is built; see the amendment at the top. EmpoweredHouse answers a flag
with a conversation, and an EE agreement may give it the right to audit an installation.

### Where the code is

All of it is in one module, `Ehos.Licensing`, the function ELv2 protects: checking a license,
answering whether a feature is on, the installation's identity and the report. Every Enterprise
feature asks `Ehos.Licensing` before it widens access or adds something, and nothing else decides
it; what narrows access never asks. The license is verified once, when it is installed
and when the governance plane starts, and the features it turns on are kept in memory on every
node, so that a question is a lookup and a comparison of `exp` with the clock, with no database
read and no signature check. A node that installs a license, or receives a revocation,
tells every other node, which verifies the license again from the database; every node also does
so every hour, in case a message was lost. *Amended on 22 December 2026
([#2753](https://github.com/EmpoweredHouse/eh-os/issues/2753)):* governance nodes are not
clustered, and no node tells another. The node that installs a license, or keeps an answer of the
license server, reloads its memory once the write commits. If that reload takes longer than
2 seconds, the writer goes on and the license changes when the reload ends. If the reload fails,
the license changes when a later reload succeeds. Each write of licenses or
revocations raises a version. Every other node reads it when a feature or the license in force is
asked, at most once every 5 seconds, and reloads when it changed. A question that
finds memory saying on gets its answer from memory, and the read comes after it. A question that
finds memory saying off waits for the read, so a new license turns a feature on at the first
question with a read due, if that read succeeds. If it fails, the feature stays off until a later
read succeeds. The
hourly check stays, for a node that nobody asks. The caller of a question still reads no database;
the node's process reads one row ([#2743](https://github.com/EmpoweredHouse/eh-os/issues/2743)).
`get-license.empowered.house` is an application EmpoweredHouse runs on its own installation of
EHOS, made with `ehosctl init`, in a repository of its own.

### Consequences

- Good, because nothing in CE rewards putting more into one application or one domain, so the
  editions never push a team toward the design EHOS exists to prevent.
- Good, because an outage of `get-license.empowered.house` changes nothing: a CE license never
  ends, an EE license holds until its `exp` whatever the report does, and an EE license bought
  ahead is held before the current one ends.
- Good, because a company registers once: leaving EE, or never renewing it, leaves CE in force with
  no step and no file.
- Good, because moving between editions needs no action in the installation beyond a click.
- Good, because EmpoweredHouse learns which companies run EHOS, how many applications each has and
  which features they use, which is the list it offers EE to.
- Good, because the license reuses the signature EHOS already uses for its credentials, so no new
  cryptography enters the governance plane.
- Good, because D-20's Enterprise features keep their place: each one, when built, is a name in the
  license's `features`.
- Bad, because a company that needs none of the Enterprise features runs any number of applications
  on CE and pays nothing. Accepted by the founders: an organization large enough to pay needs its
  own identity provider, access at scale or monitoring across applications, as the research found
  for GitLab, Grafana, Mattermost and n8n, and a company that does not spreads EHOS.
- Bad, because until the first Enterprise feature is built, EE turns on nothing CE lacks.
  Accepted: the license, the report and the registration are in place before the first feature, so
  that the feature ships with nothing else to build.
- Bad, because where the line runs in each area is a judgement, and a line drawn too low leaves CE
  unsafe and is read as charging for safety. Mitigation: the line keeps in CE every control that
  protects one team, and each feature's record argues its line.
- Bad, because the governance plane now calls a host outside the installation as often as its
  license says, every 7 days by default. Mitigation: the call is documented, holds no data about the
  company's people, and of its applications only counts, goes through the egress proxy, can be
  turned off, and a failed call blocks nothing.
- Bad, because anyone who controls an installation can change the code or the report. Accepted
  (D-211): the license forbids it, and the server flags what does not fit.
- Bad, because the installation compares `exp` with its own clock, and keeps the revocations it
  received in its own database. *Amended on 21 December 2026 ([#2741](https://github.com/EmpoweredHouse/eh-os/issues/2741)):* an administrator who
  sets the clock back keeps an EE license that ended, and one who deletes the stored revocations
  and writes the license's row back keeps a revoked license. Accepted, as a change to the code is:
  the license forbids it. What bounds each depends on the license:
  - A license that reports: a clock more than 5 minutes behind makes the server refuse each report
    as stale, so the installation goes silent, and an ended license then holds with no end in time.
    A revocation comes back with each answer, so keeping a revoked license needs the reports
    blocked, or their answers changed by a proxy the installation trusts. A revoked EE license
    issued online still ends within 15 months; one from the closed-network key, only at its `exp`.
  - A license with `report` `none`: no report is due, so nothing goes silent, and no answer brings a
    revocation. A revoked one is bounded by its term, its agreement and a release that lists it, as
    the consequence on `report` `none` below says. With a clock set back, only by its agreement, and
    by a release that lists its `jti`.

  Mitigation, not built yet, before the first paid Enterprise feature: staff will see each
  installation that stopped reporting
  ([ehos_license#84](https://github.com/EmpoweredHouse/ehos_license/issues/84)), which a clock set
  back or blocked reports make, and a flag on a report that names a revoked or ended license
  ([ehos_license#85](https://github.com/EmpoweredHouse/ehos_license/issues/85)), which a proxy that
  removes revocations leaves. Neither sees a license with `report` `none`. A guard against a clock
  set back is not built: an administrator who can set the clock can also change the code.
- Bad, because the check puts no upper bound on how long an EE license lasts, so whoever holds a
  leaked signing key can sign an EE license for any period, with `report` `none`. An installation
  that installs it, or that stops reporting, never learns that the key was revoked, and trusts the
  license for as long as it runs that release. Accepted: a bound would refuse the long agreements
  EmpoweredHouse makes on purpose, and would end such a license only later. Mitigation: the key
  that signs EE licenses is kept offline by the founders and never enters an installation or a
  networked service, and the key the license server holds signs only CE licenses, which turn
  nothing on (D-236); the standby key replaces a leaked one without a release, every installation
  that reports receives the revocation, and every release carries it.
- Bad, because a CE license never ends, so a copy of an installation's database stays registered.
  Accepted: CE turns on no feature, so a copy gains only the absence of the request to register. The
  server flags one identifier reporting from two places (*amended on 21 December 2026, [#2741](https://github.com/EmpoweredHouse/eh-os/issues/2741):* not built yet, [ehos_license#83](https://github.com/EmpoweredHouse/ehos_license/issues/83)); revoking that CE license unregisters the
  copy and the original alike, and the original then registers again.
- Bad, because an EE license holds until its `exp`: an installation that blocks its report keeps
  what it bought, and a license with `report` `none` cannot be taken back before its `exp` from an
  installation that does not upgrade, so a refund, or a non-profit that stops being one, does not
  end it. Accepted: a license lasts at most what was bought or agreed, EmpoweredHouse issues
  `none` only when an agreement asks for it and keeps the reason with it, the agreement and ELv2
  (D-211), not the code, bind the company, and the next release the installation runs refuses a
  revoked license.
- Bad, because registration collects a person's email and a company's name, which the person
  declares (D-251), and every report is linked to them, including which Enterprise features, such as sign-in through an identity
  provider, a company uses. Mitigation: the GDPR notice above, and only the latest list and the
  hash of the last report kept (D-236).
- Neutral: the console gains a License page and a banner, the API its routes and `ehosctl` its
  `license` commands; each is built in the step that adds it. Once this record is accepted, D-20 in
  [ADR.md](../ADR.md) gets an *Amended by* paragraph, which also says that "many repositories" left
  Enterprise, its index row reads "amended by D-132, D-211 and D-212", the glossary's entry for an
  edition says that a license's features tell the editions apart, and the vision's open-source and
  commercial boundary names the line above.

### Confirmation

Tests to write with the code (none exists yet):

- An EE license with a valid signature, the installation's `sub` and a future `exp` turns on the
  features it names, and a CE license with no `exp` holds with no end; a changed claim, another
  `sub` or `iss`, a missing `typ`, a past `exp`, an EE license with no `exp`, a CE license with one,
  an `exp` before `nbf`, a `report` outside 1 to 30 that is not `none`, an `iat` ahead of the clock,
  an unknown or revoked `kid`, a revoked `jti`, an `alg` other than `Ed25519`, a key in the header,
  or `edition` `ce` with features is treated as no license.
- An EE license whose `nbf` is the current one's `exp` takes over at that moment with no call; an
  EE license with a later `iat` whose `nbf` has passed takes over at once; one whose `nbf` is ahead
  turns nothing on; an older, wider EE license installed after a narrower one turns nothing on; and
  the order in which licenses arrive does not change which one is in force.
- When the last EE license's `exp` passes, the CE license is in force, every Enterprise feature
  lapses as above, and the installation reports as the CE license says; after an EE license with
  `report` `none` ends, an installation that held a CE license with `report` 7 before it makes no
  call.
- An EE license, bought or agreed, gives a CE license to an installation that has none; replacing a
  license with a narrower one revokes the old `jti`; and a change issued while a license bought
  ahead is held is issued again for that later period.
- With no license, any number of applications registers and deploys, and every Enterprise feature
  answers that it is off; a name in `features` that the release does not know turns nothing on.
- With a lapsed EE license, every application keeps deploying; a deprovisioned person loses
  access, an expiring grant ends, a required approval is still required, and an identity
  provider's certificate can still be rotated or the provider removed; a group bound to a role
  before the lapse keeps its binding; a new grant through the feature is refused. Each feature's
  own record adds its case.
- CE's alerts, D-93's log retention and its external destination for logs and traces work the same
  with no license, with a lapsed one and with a valid one.
- After a `kid` is revoked, the next report leaves a CE installation registered, with its license
  signed again by the standby key; a release lists no revoked `jti` of a CE license.
- An EE license signed by a key marked `ce`, a CE license with a `report` from 1 to 30 signed by a
  key marked `ee`, and a license with `report` `none` signed by a key marked `ce` are treated as no
  license; a CE license with `report` `none` signed by a key marked `ee` holds; a statement that
  revokes a `kid` is refused unless the key the release marks as the standby of that `kid`'s
  edition signed it, with the statement's own `typ`, and the release carries that `kid` (D-236).
- After a license is installed, or a `kid` revoked, on one node of the governance plane, another
  node answers with the new set of features.
- Asking whether a feature is on reads no database and checks no signature.
- Registering an application, deploying it and serving it make no call to the license server: the
  test runs with the license server unreachable, as [P-7](../TESTING.md#a1-the-nine-properties) does with the governance
  plane stopped.
- An unregistered installation sends no report; an installation whose EE license lapsed keeps
  sending it, as its CE license says.
- The report's body has exactly the fields this record lists, and the call has a bounded timeout
  and response size.
- A new installation sends the full report. With the report off, the body has only the
  installation's identifier, the license's identifier and the version of EHOS, and the answer still
  brings licenses and revocations. Only an administrator for the whole platform can turn the report
  off or on, and each change is in the audit log.
- The License page and `ehosctl license show` show the body of the last call, byte for byte the one
  sent.
- A person without `ehos.administrator` for the whole platform cannot read the License page or run
  `ehosctl license show`.
- A revoked `jti` stays refused after a later answer that omits it, until a day after its license's
  `exp`; an EE license whose `exp` passed less than a day ago, by a clock that jumped ahead, is
  still held.
- A license with `report` 3 reports every 3 days; one with `none` makes no call; an
  EE license with `report` `none` and an `exp` ten years after `iat` is accepted.
- The chart refuses an address that is not `https`; the call fails on an untrusted certificate, a
  wrong name and a redirect; the server refuses a report whose `aud` is not its own.

## Pros and cons of the options

### A signed license checked offline, valid for the period bought, with a report as often as the license says

- Good, because the server is never on the path of what an installation does.
- Good, because a change of edition reaches the installation on its own at its next report.
- Good, because EmpoweredHouse gets a report without making it a condition of running.
- Good, because a company that allows no call can still have EE, with a license EmpoweredHouse
  issues for the term of its agreement.
- Bad, because an installation that stops reporting keeps its EE license until its `exp`.

### A license checked online at start and before each use of an Enterprise feature

- Good, because a change of license takes effect at once.
- Bad, because an outage of the server stops the features a company paid for, such as its people's
  sign-in, or stops installations from starting.
- Bad, because the server's load grows with every installation's every action.

### A signed license checked offline, valid for a year, with no report

- Good, because the installation never calls EmpoweredHouse.
- Bad, because EmpoweredHouse never learns who runs CE, which is the reason for registration.
- Bad, because a change of edition means sending and uploading a new file.

### An opaque token checked online

- Good, because the token is short and the server decides everything.
- Bad, because every check needs the server, with the costs of option 2.

## More information

No issue. Decided in a discussion with the founders on 2026-11-27 to 2026-11-29, which compared how
GitLab (cloud licensing with a daily sync, an offline license for an installation with no internet
access, a read-only instance on expiry), n8n (a license server, a renewal every 10 days, a
certificate for an installation with no internet access), Grafana (a JWT renewed every 24 hours,
most features kept on expiry) and Mattermost license a single build. On 2026-12-05 the team dropped
the limit of one application for CE, which the first version of this record set, and chose to tell
the editions apart by features only.

The research on how 30 open-core and source-available companies split their editions, read on
2026-12-05, is in [open-core-editions.md](../research/open-core-editions.md). On 2026-12-15 the
founders went through the changes it proposed. They added the promises of the editions, a CE
license that an installation gets once and that never ends, an EE license valid for the period
bought that holds over it, a report every 1 to 30 days that a license sets and an administrator can
reduce to the minimum, and the queue of EE licenses that keeps an installation on EE from one period
to the next.

Revisit when the first Enterprise feature is built, if installations with no internet access become
common, if CE installations at large companies show that the line runs too high, or if the companies
EmpoweredHouse talks to show that a feature in EE is one a small team needs to be safe.
