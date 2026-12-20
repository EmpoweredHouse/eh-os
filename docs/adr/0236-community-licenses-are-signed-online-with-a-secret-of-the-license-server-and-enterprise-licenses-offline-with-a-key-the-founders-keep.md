---
status: superseded by D-254
date: 2026-12-16
decision-makers: [Emil]
consulted: [D-212, D-213, D-57, D-99, D-103, D-104, D-105, D-110, D-115, D-128, D-136, D-156, D-164, D-203, "the red team of this record"]
---

# D-236 · Community licenses are signed online with a secret of the license server, and Enterprise licenses offline with a key the founders keep

*Amended by [D-248](0248-the-enterprise-key-and-both-standby-keys-are-kept-in-1password-the-enterprise-key-in-one-vault-and-the-standbys-in-another.md) (accepted, 17 December 2026):* the EE key and both standby keys are kept
in 1Password, the EE key in one vault and both standbys in another, not offline on separate media.
A founder signs with the offline signer on a founder's laptop, the key read from 1Password. What
each key signs, how a standby comes into use and how a leak is revoked stay as below.

*Amended by [D-249](0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md) (accepted, 18 December 2026, not built yet):* the server also keeps each
installation's latest image digest and commit with its last report, and the flags they raise.

*Superseded by
[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
(accepted, 20 December 2026, not built yet):* five new keys replace the four below, which are
revoked and deleted. EE licenses that report are signed online, by a new Enterprise key held as a
secret of the license server, under three rules; a new closed-network key, offline, signs licenses
with `report` `none`.

## In short

Every EHOS license is signed by EmpoweredHouse. An earlier decision kept the one signing key in
OpenBao, so the license server never saw it. That needed changes across EHOS for one application.
Under this decision there are two keys. The license server holds the first as an ordinary secret,
and signs with it the free licenses, which turn nothing on. The founders keep the second offline,
and sign each paid license with it by hand. A copy of the server's key then turns on no paid
feature anywhere. The cost is a founder's step for each paid license. A spare key for each stays
offline, and a security review decides later whether this is enough.

## Context and problem statement

Supersedes
[D-213](0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md),
accepted on 15 December 2026 and not built. Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md):
where the signing keys are kept, which key may sign which license, the keys a release carries, how
a standby key comes into use, which key may revoke which `kid`, when a bought EE license arrives,
how the risk of a leaked key is reduced, and what the license server keeps of a report. Takes back D-213's amendments of
[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
and
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md),
and its changes to the [threat model](../architecture/cross-cutting/threat-model.md).

`get-license.empowered.house` signs every EHOS license (D-212). It is an application made from
`ehos_app`, in the private repository `EmpoweredHouse/ehos_license`, which runs on
EmpoweredHouse's own installation of EHOS and answers on the internet. D-212 has one key sign every
license. Whoever holds it can sign an EE license for any installation, with any features and any
period, and with `report` `none`, so an installation that installs such a license never hears
that the key was revoked (D-212, Consequences).

D-213 kept that key in OpenBao's transit engine: the application asks OpenBao to sign, and never
holds the key. To do that, EHOS needs a field in `ehos.yaml`, a service account per application
that signs, a policy and a role that the upgrade step writes, new rights for the operator in
OpenBao, a network rule from an environment's pods to OpenBao, admission rules for tokens, and two
changed rows of the threat model. All of it serves one application, which EmpoweredHouse runs
itself. On 16 December 2026, while planning the work ([licensing plan](../plans/licensing.md),
decision 2), the user chose to keep the key as EHOS keeps any secret today and to accept the risk.
The red team of the first version of this record showed that EHOS bounds who can read such a
secret less than that version said, and found a narrower option: a key that a release accepts only
for CE licenses, which turn nothing on, and an offline key for EE licenses, which are few, since
the licensing plan sells none through a web page and staff issue them under an agreement. The user
chose it the same day.

## Decision drivers

- The license server is built with what EHOS already gives an application: nothing in EHOS changes
  for one application.
- No key that can turn on an Enterprise feature is held by a workload, an installation or a
  networked service.
- Who can read each key is written down, by role, and each role is held by as few people as EHOS
  and GitHub allow.
- A lost or leaked key is replaced without a release, as D-212 requires.
- No key of an environment other than production can sign a license that a release of eh-os
  trusts.
- The decision is revisited once a security review of EmpoweredHouse's installation is done.

## Considered options

1. One key in OpenBao's transit engine, which the application asks to sign (D-213)
2. The same, set up by a cluster administrator for this one application, with no field in
   `ehos.yaml`
3. One key that is a secret of the license server's production environment (D-99 as it is)
4. Two keys: a secret of the license server signs CE licenses, and an offline key the founders
   keep signs EE licenses
5. One key held by a signing service of its own, an application with no public entry that the
   license server calls
6. One key in a cloud provider's key management service

## Decision outcome

Chosen option: **"Two keys: a secret of the license server signs CE licenses, and an offline key
the founders keep signs EE licenses"**, because it needs nothing EHOS does not already do, and the
key a workload holds turns no Enterprise feature on, so a leak of it costs almost nothing.

- **The keys.** A release of eh-os carries four public keys, each under its `kid` and marked with
  the edition it may sign and its role: the CE key and the CE standby, marked `ce`, and the EE key
  and the EE standby, marked `ee`. All four are Ed25519, made by a founder outside any
  installation. The governance plane accepts:
  - an EE license only when a key marked `ee` signed it, so an EE license signed by the CE key is no
    license;
  - a CE license whose `report` is from 1 to 30 days only when a key marked `ce` signed it;
  - a CE license whose `report` is `none` only when a key marked `ee` signed it, since `none` stops
    the call that brings revocations. Such a license comes only with an EE license with `none`
    (D-212), which a founder signs offline anyway, so no key marked `ce` can stop an installation's
    call.
- **The CE key** is a secret of the license server's production environment. Its `ehos.yaml` names
  it in `needs.secrets` and does not pin its version. A person who holds `ehos.secret.manage` there
  ([D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md))
  sets its value. EHOS keeps it as D-99 keeps any secret: in OpenBao, and in a Kubernetes Secret in
  the environment's namespace once a deployment resolves it. The workload receives it as an
  environment variable at start. The server signs with it the CE license of a registration, and
  the CE license that comes with each EE license (D-212), except one with `report` `none`.
- **The EE key** never enters an installation, a repository, a CI job or a networked service. The
  founders keep it offline. A staff member prepares an EE license on `get-license.empowered.house`;
  a founder signs it offline and uploads the signed license; the server stores it only if its
  signature holds under the EE `kid`, and delivers it in the answers to reports, as D-212 says.
  Every EE license that D-212 describes, bought or agreed, and every change to one, such as a
  narrower license or one issued again for a period bought ahead, is signed the same way, so it
  reaches the installation once a founder has signed it.
- **Who may promote.** Production is reached only by a promotion
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
  On EmpoweredHouse's installation, only the founders hold, at any scope that reaches
  `ehos_license`'s production environment, a role that grants `ehos.release.approve`,
  `ehos.secret.manage` or `ehos.role_binding.manage`, such as `ehos.administrator`, which can be
  bound at the whole platform or at the application, or `ehos.process_owner`. A founder approves only a
  candidate built from `ehos_license`'s `main`. A pipeline's deployment identity reaches only
  ephemeral environments
  ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
- **Who may merge.** `ehos_license`'s `main` needs the review of a second person before a merge, by
  GitHub's branch protection, enforced for the repository's administrators too.
- **Other environments.** Staging is a second production environment of `ehos_license`
  ([D-57](0057-several-production-environments-and-resources-apart.md)), with throwaway keys of its
  own. Previews take a throwaway CE key as their template's default (D-103). No `kid` of either
  enters the keys file of a release of eh-os, so a license they sign is refused by every
  installation.
- **The standby keys** are made by a founder and kept offline, apart from the EE key. Before a
  standby key comes into use, the founders find and close the way the key it replaces was lost or
  leaked, and check again who holds the roles above.
  - The CE standby replaces the CE key as the secret's new value in production. Since the version
    is not pinned, the rotation rolls the workload to it at once (D-99), with no promotion. The
    server signs again online every CE license of the old `kid` that has not ended.
  - The EE standby replaces the EE key offline. A founder signs again every EE license of the old
    `kid` that has not ended, and uploads them.
  - The next release carries a new standby key of that edition, made and kept offline.
- **A leak.** EmpoweredHouse revokes the leaked `kid` as D-212 says: in the answers to reports,
  once the licenses of that `kid` are signed again, and in every later release. The statement that
  revokes a `kid` has a `typ` of its own, so it is never taken for a license. It names only a `kid`
  the release carries, and is signed by the key the release marks as the standby of that `kid`'s
  edition; the governance plane refuses any other statement, so no statement can revoke a key that
  a later release brings. A leaked standby key is revoked only by a release, since no offline key
  ranks above it.
- **What the server keeps of a report.** Besides an installation's latest list of features in use
  (D-212), the server keeps the SHA-256 of the body of each installation's last report, so a person
  can check that the body the console shows is the body the server received. It keeps nothing more
  of earlier reports.

D-212's license, its check, its revocation and its report stay as they are, except as this record
says.

### Consequences

- Good, because a copy of the CE key turns no Enterprise feature on in any installation: it can
  sign only CE licenses, which turn nothing on (D-212). The workload that answers on the internet
  holds no key that can widen anything.
- Good, because EHOS gains no field, no service account, no OpenBao policy or role, no operator
  right and no network rule for one application, and the threat model keeps the rows it had before
  D-213.
- Good, because CE signing is local: the license server needs OpenBao only at deployment, as every
  workload does (D-99, driver 2), and registers installations while OpenBao is down.
- Good, because the EE key and the standby keys exist only outside any installation, so losing
  EmpoweredHouse's installation, its OpenBao or its backups loses none of them. Losing the CE key is
  a lost key, which its standby replaces.
- Bad, because every EE license, and every change to one, waits for a founder with the offline key,
  and so does signing them all again after the EE key leaks. Accepted by the user on 16 December
  2026: EE licenses are few, since the licensing plan sells none through a web page and staff
  issue them under an agreement.
- Bad, because a leak of the EE key is permanent until its `kid` is revoked. Whoever copies it can
  sign an EE license for any period, with `report` `none`; an installation that installs it and
  makes no call, or does not upgrade, keeps trusting it. Its readers are the founders, the offline
  place where it is kept, and any copy of that place.
- Bad, because each standby key signs licenses of its edition as soon as a release carries it, so
  the EE standby is a second key that can sign an EE license for any period, and the place where
  it is kept is read by the same people as the EE key's. A leaked standby can be revoked only by a
  release: installations that do not upgrade keep trusting it. Mitigation: the standby keys are kept
  apart from the EE key and from each other, offline.
- Bad, because a leak of the CE key lets its holder sign a CE license for any installation's
  identifier, with a `report` from 1 to 30 days. Served by a compromised license server, such a
  license can make installations report less often, until the key's `kid` is revoked; it cannot
  stop their call, since `none` needs an EE key, and it turns nothing on. Registering an
  installation that EmpoweredHouse never saw is the rest of what it allows; the license, not the
  code, forbids such use
  ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)).
  The CE key's readers, who can read it or make the workload give it to them, are:
  - whoever may approve a promotion of `ehos_license` to production, since that version can print
    the key: the founders, by the roles above;
  - whoever's code reaches a candidate that is promoted. A candidate is any deployment active in one
    of the application's ephemeral environments (D-105), and EHOS registers the build of every pull
    request ([D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)),
    so EHOS does not tie a promoted version to a reviewed commit of `main`: only the founder who
    approves does;
  - whoever holds `ehos.secret.manage` there, who types the value, the governance plane, which
    passes it to OpenBao once, and the browser or `ehosctl` of the person who sets it (D-99);
  - whoever can read Secrets in the production environment's namespace: the operator, the
    controllers that read every Secret, such as cert-manager's and CloudNativePG's
    ([what a workload is given at start](../architecture/application/given-at-start.md)), and the
    cluster's administrators;
  - a compromised operator or governance plane, which can deploy a workload that is given the key
    ([D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md),
    [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md));
  - whoever has root on a node that runs the workload, or reads its memory or a crash dump;
  - whoever breaks into the license server through its public endpoints;
  - whoever holds a backup of the cluster's state, or OpenBao's snapshot with its seal key (D-99),
    and the founder's copy where the key was made, until it is destroyed.

  Accepted by the user on 16 December 2026, since a leak of this key widens nothing.
- Bad, because four eyes on promotions is off unless an installation turns it on
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)),
  so one founder alone can deploy a build of any branch, request its promotion, approve it, and so
  read the CE key. D-203's second person's approval does not apply to a promotion and is not built
  ([D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)).
  Accepted by the user on 16 December 2026, since only the CE key is in reach.
- Bad, because nothing detects a copy of a key: a license signed elsewhere, installed by hand on an
  installation that makes no call, is never seen. The server flags only what reports show it, such
  as a report naming a license it never issued.
- Bad, because once a standby key is in use, no offline key of that edition is left for the
  installations that run a release without the new standby. A second leak of that edition cannot be
  revoked for them: their only way out is to upgrade. Once the CE standby is the license server's
  key, it is also the key those releases accept for a CE `kid`'s revocation. Whoever then copies it
  can revoke the CE keys those releases carry, so those installations become unregistered until a
  later release brings a new CE key and they register again. This widens nothing.
- Bad, because a person who may set the application's secrets (D-103) can replace the CE key with
  one of their own. CE licenses signed with it are refused by every installation, since its `kid`
  is in no release, so this stops registration and widens nothing. It is in EHOS's audit log.
- Bad, because a cluster administrator of an installation can make it trust a key of their own, by
  changing the keys file its release reads, and then sign any license for it. D-212 already accepts
  this as deliberate circumvention, which the Elastic License 2.0 forbids, not the code. This record
  does not change it.
- Bad, because the SHA-256 of a report body is not data minimisation: it identifies that report
  exactly, it is linked to the installation and so to the person who registered it, and with the
  body that the installation keeps it gives the report back. The server treats the hash as personal
  data, as the report itself, under the GDPR notice D-212 asks for.
- Neutral: OpenBao's signing keys stay possible. A later application that needs a key it never
  holds, or the security review, can bring back D-213's design in a record of its own.

### Confirmation

Tests and checks to write with the code (none exists yet):

- In eh-os, `test/ehos/licensing/keys_test.exs` (licensing plan, phase 2): each `kid` in the
  release's keys file is the RFC 7638 thumbprint of its key and is marked with its edition and its
  role; besides revoked keys, the file holds at least one signing key and exactly one standby key of
  each edition; no `kid` disappears from the file between releases.
- In eh-os, `test/ehos/licensing_test.exs` (phase 2): an EE license signed by a key marked `ce`, a
  CE license with a `report` from 1 to 30 signed by a key marked `ee`, and a license with `report`
  `none` signed by a key marked `ce`, are no license, and a CE license with `report` `none` signed
  by the EE standby holds; a statement that revokes a `kid`, signed by any key but the one marked as
  the standby of that `kid`'s edition, with a license's `typ`, or naming a `kid` the release does
  not carry, is refused.
- In `ehos_license` (phase 4): the server signs only CE licenses; it stores an uploaded EE license
  only if its signature holds under the EE `kid`; it reads the CE key only from the environment
  variable its `ehos.yaml` names, which does not pin the secret's version; it refuses to start
  without it, never logs it, and writes no crash dump that holds its environment. Its tests run
  with throwaway keys.
- On EmpoweredHouse's installation, recorded on the licensing plan's phase 4 issue and again at
  each security review: who holds, at any scope that reaches `ehos_license`'s production
  environment, a role that grants the capabilities above, that `main` requires a second person's review
  enforced for administrators, and that the EE key and the standby keys are kept offline.
- In the run on Kestrow (phase 6): a CE license that production signs and an EE license signed
  offline verify under the release's keys, and a license that staging signs is refused.

## Pros and cons of the options

### One key in OpenBao's transit engine (D-213)

- Good, because no workload holds the key, so a bug in the application or a person who reads its
  pod cannot copy it.
- Good, because OpenBao's audit records each signature.
- Bad, because it adds a field to `ehos.yaml`, a service account, a policy and a role, operator
  rights in OpenBao, a network rule to OpenBao and admission rules, for one application.
- Bad, because signing depends on OpenBao's single replica, and an application's pods reach OpenBao
  for the first time.
- Bad, because a compromised governance plane or operator, the cluster's administrators and
  OpenBao's snapshot can still sign as the application, so the key that turns on paid features
  stays in reach of everyone who administers EmpoweredHouse's installation.

### The same, set up by a cluster administrator for this one application

- Good, because the key stays out of the workload, with no field in `ehos.yaml`.
- Bad, because most of D-213's work stays: the policy, the role, the token, the network rule and
  the admission rules, now kept by hand outside what EHOS manages and checks.
- Bad, because an installation would run something EHOS does not describe, which an upgrade can
  break without a word.

### One key that is a secret of the production environment (D-99 as it is)

- Good, because EHOS already does it, every license is signed locally and at once, and no founder
  is needed to issue one.
- Bad, because the readers listed above for the CE key could then sign an EE license for any
  period, and a leak would be permanent until the `kid` is revoked.

### Two keys, one per edition (chosen)

- Good, because the key a workload holds turns nothing on, and the key that does stays offline.
- Good, because it needs nothing new in EHOS and only one rule more in a check not yet built.
- Bad, because each EE license, each change to one and each signing again after a leak waits for a
  founder's offline step.

### A signing service of its own, with no public entry

- Good, because the internet-facing server would hold no key, and the signer's code would change
  rarely.
- Bad, because the signer is still a workload on the same installation, so whoever can read a
  secret or approve a promotion there can still copy the key that signs EE licenses.
- Bad, because it adds a second application, its repository, its pipeline and an agreement between
  the two.

### One key in a cloud provider's key management service

- Good, because the provider's service is replicated and audited, and no workload holds the key.
- Bad, because the license server, and the way it signs, would depend on one provider and on
  credentials for it, outside EHOS.

## More information

Decided under [#2587](https://github.com/EmpoweredHouse/eh-os/issues/2587), from decision 2 of the
[licensing plan](../plans/licensing.md), and accepted by the user on 16 December 2026.
The red team of this record, one round on 16 December
2026, is reported on #2587; it brought the second key, the full list of the CE key's readers, the
roles that "only the founders" means, and the standby keys' limits.

Revisit after the security review of EmpoweredHouse's installation, before EE is sold through a
web page as D-212 allows, if the number of EE licenses grows so that a founder's offline step
costs too much, or when another application needs a key
that it never holds.
