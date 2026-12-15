---
status: proposed
date: 2026-12-16
decision-makers: []
consulted: [D-212, D-213, D-99, D-103, D-104, D-105, D-110, D-115, D-128, D-136, D-164, D-203]
---

# D-236 · The license server signs with a key that is a secret of its production environment, and its standby key stays offline

## In short

Every EHOS license is signed by one key, which EmpoweredHouse's license server holds. An earlier
decision kept that key in OpenBao, so the server never saw it. That needed changes across EHOS for one
application. Under this decision, the key is an ordinary secret of the license server's production
environment, as any application's password is. Whoever can read that secret can sign a paid license
for any installation, until EmpoweredHouse revokes the key. So only the founders may put a version
into production, a second person reviews each change, and a spare key stays offline. A security
review, when one is done, decides whether this is enough.

## Context and problem statement

Supersedes
[D-213](0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md),
accepted on 15 December 2026 and not built. Amends
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
in three places that named D-213: where the signing key is kept, how the standby key comes into
use, and how the risk of a leaked key is reduced. Takes back D-213's amendments of
[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
and
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md),
and its two changes to the [threat model](../architecture/cross-cutting/threat-model.md).

`get-license.empowered.house` signs every EHOS license (D-212). It is an application made from
`ehos_app`, in the private repository `EmpoweredHouse/ehos_license`, which runs on
EmpoweredHouse's own installation of EHOS. Whoever holds its private key can sign an EE license
for any installation, with any features and any period, and with `report` `none`, so an
installation that installs such a license never hears that the key was revoked (D-212,
Consequences).

D-213 kept the key in OpenBao's transit engine: the application asks OpenBao to sign, and never
holds the key. To do that, EHOS needs a field in `ehos.yaml`, a service account per application
that signs, a policy and a role that the upgrade step writes, new rights for the operator in
OpenBao, a network rule from an environment's pods to OpenBao, admission rules for tokens, and two
changed rows of the threat model. All of it serves one application, which EmpoweredHouse runs
itself. On 16 December 2026, while planning the work ([licensing plan](../plans/licensing.md),
decision 2), the user chose to keep the key as EHOS keeps any secret today and to accept the risk,
with controls that EHOS and GitHub already have.

## Decision drivers

- The license server is built with what EHOS already gives an application: nothing in EHOS changes
  for one application.
- Who can read the signing key is written down, by role, and each of those roles is held by as few
  people as EHOS and GitHub allow.
- A lost or leaked key is replaced without a release, as D-212 requires.
- No key of an environment other than production can sign a license that a release of eh-os
  trusts.
- The decision is revisited once a security review of EmpoweredHouse's installation is done.

## Considered options

1. A key in OpenBao's transit engine, which the application asks to sign (D-213)
2. The same, set up by a cluster administrator for this one application, with no field in
   `ehos.yaml`
3. A key that is a secret of the license server's production environment (D-99 as it is)
4. A key in a cloud provider's key management service

## Decision outcome

Chosen option: **"A key that is a secret of the license server's production environment"**,
because it needs nothing EHOS does not already do, and its risk can be bounded by who may promote
to that environment and who may merge the code it runs, which EHOS and GitHub already control.

- **The key.** An Ed25519 private key, made by a founder outside any installation. The license
  server's `ehos.yaml` names it in `needs.secrets`. A person bound to administer the application's
  secrets ([D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md))
  sets its value in the production environment. EHOS keeps it as D-99 keeps any secret: in
  OpenBao, and in a Kubernetes Secret in the environment's namespace once a deployment resolves it.
  The workload receives it as an environment variable at start.
- **Who may promote.** Production is reached only by a promotion
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
  On EmpoweredHouse's installation, only the founders hold the role that approves a promotion of
  `ehos_license` to production. A pipeline's deployment identity reaches only ephemeral
  environments
  ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
- **Who may merge.** `ehos_license`'s `main` needs the review of a second person before a merge, by
  GitHub's branch protection, so no one person's code reaches the build that is promoted.
- **Other environments.** Staging and preview environments of `ehos_license` hold throwaway keys,
  made for them. Their `kid` never enters the keys file of a release of eh-os, so a license they
  sign is refused by every installation.
- **The standby key** is made by a founder and kept offline, outside any installation. Its public
  key is in every release, as D-212 says. When the signing key is lost or leaked, a person sets the
  standby key as the secret's new value in production, and the next deployment signs with it. A new
  standby key is made offline and goes into the next release.
- **A leak.** When the key leaked, EmpoweredHouse revokes its `kid` as D-212 says: in the answers to
  reports, after every license of that `kid` that has not ended is signed again with the standby
  key, and in every later release.

This record changes D-212 where D-212 named D-213, and in nothing else. D-212's license, its check,
its standby key, its revocation of a `kid` and its report stay as they are.

### Consequences

- Good, because EHOS gains no field, no service account, no OpenBao policy or role, no operator
  right and no network rule for one application, and the threat model keeps the rows it had before
  D-213.
- Good, because signing is local: the license server needs OpenBao only at deployment, as every
  workload does (D-99, driver 2), and signs while OpenBao is down.
- Good, because the standby key exists only outside any installation until it is needed, so losing
  EmpoweredHouse's installation, its OpenBao or its backups loses no key that a release trusts.
- Bad, because the key is in the workload's environment and memory, so a leak is permanent until
  the `kid` is revoked. Whoever copies the key can sign an EE license for any period, with `report`
  `none`. An installation that installs such a license and makes no call, or does not upgrade,
  keeps trusting it. Revocation reaches only installations that report or that run a later release.
  Accepted by the user on 16 December 2026, with the controls below.
- Bad, because these people can read the key, or make the workload give it to them:
  - whoever may promote a version of `ehos_license` to its production environment, since that
    version can print the key: the founders, by the role binding above;
  - whoever's merge to `ehos_license`'s `main` is built and promoted, since the code runs with the
    key: limited by the second person's review;
  - whoever can read Secrets in the production environment's namespace, through the cluster's API;
  - the cluster's administrators, and a compromised operator or governance plane, which can deploy
    a workload that is given the key
    ([D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md),
    [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md));
  - whoever has root on a node that runs the workload;
  - whoever holds a backup of the cluster's state or OpenBao's snapshot with its seal key (D-99).

  Mitigation: the founders alone promote to production, and the four eyes of
  [D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)
  can be turned on for the installation; a second person reviews each merge; non-production keys
  are throwaway; the standby key replaces a leaked one without a release. Cluster administrators,
  node root and backups stay an accepted risk until the security review.
- Bad, because a person who may set the application's secrets (D-103) can replace the key with one
  of their own. Licenses signed with it are refused by every installation, since its `kid` is in no
  release, so this stops issuing and does not widen anything. It is in EHOS's audit log.
- Bad, because a cluster administrator of an installation can make it trust a key of their own, by
  changing the keys file its release reads, and then sign any license for it. D-212 already accepts
  this as deliberate circumvention, which the Elastic License 2.0 forbids
  ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)),
  not the code. This record does not change it.
- Bad, because the license server keeps the SHA-256 of the body of each installation's last report,
  so a person can check that the body the console shows is the body the server received. This is
  not data minimisation: a report is small and its fields are few, so the body can be found again
  from its hash by trying the likely values. The server treats the hash as the report itself, under
  the GDPR notice D-212 asks for.
- Neutral: OpenBao's signing keys stay possible. A later application that needs a key it never
  holds, or the security review, can bring back D-213's design in a record of its own.

### Confirmation

Tests and checks to write with the code (none exists yet):

- In eh-os, `test/ehos/licensing/keys_test.exs` (licensing plan, phase 2): each `kid` in the
  release's keys file is the RFC 7638 thumbprint of its key, and no `kid` disappears from the file
  between releases.
- In `ehos_license`: the server reads its signing key only from the environment variable that its
  `ehos.yaml`'s `needs.secrets` names, refuses to start without it, and never logs it; its tests
  run with a throwaway key.
- On EmpoweredHouse's installation, recorded on the licensing plan's phase 4 issue: only the
  founders hold the role that approves a promotion of `ehos_license` to production, and `main`
  requires a second person's review.
- In the run on Kestrow (licensing plan, phase 6): a license that production signs verifies under
  the release's signing `kid`, and a license that staging signs is refused.

## Pros and cons of the options

### A key in OpenBao's transit engine (D-213)

- Good, because no workload holds the key, so a bug in the application or a person who reads its
  pod cannot copy it.
- Good, because OpenBao's audit records each signature.
- Bad, because it adds a field to `ehos.yaml`, a service account, a policy and a role, operator
  rights in OpenBao, a network rule to OpenBao and admission rules, for one application.
- Bad, because signing depends on OpenBao's single replica, and an application's pods reach OpenBao
  for the first time.
- Bad, because a compromised governance plane or operator, the cluster's administrators and
  OpenBao's snapshot can still sign as the application, so it protects against the application,
  not against those who can read a secret today.

### The same, set up by a cluster administrator for this one application

- Good, because the key stays out of the workload, with no field in `ehos.yaml`.
- Bad, because most of D-213's work stays: the policy, the role, the token, the network rule and
  the admission rules, now kept by hand outside what EHOS manages and checks.
- Bad, because an installation would run something EHOS does not describe, which an upgrade can
  break without a word.

### A key that is a secret of the production environment (D-99 as it is)

- Good, because EHOS already does it, and the application signs locally.
- Good, because who can read it is bounded by roles EHOS and GitHub already enforce.
- Bad, because whoever can read the secret, or run code with it, can copy the key for good.

### A key in a cloud provider's key management service

- Good, because the provider's service is replicated and audited, and no workload holds the key.
- Bad, because the license server, and the way it signs, would depend on one provider and on
  credentials for it, outside EHOS
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md),
  driver 7).

## More information

Decided under [#2587](https://github.com/EmpoweredHouse/eh-os/issues/2587), from decision 2 of the
[licensing plan](../plans/licensing.md), which the plan's red team checked on 16 December 2026.

Revisit after the security review of EmpoweredHouse's installation, or when another application
needs a key that it never holds.
