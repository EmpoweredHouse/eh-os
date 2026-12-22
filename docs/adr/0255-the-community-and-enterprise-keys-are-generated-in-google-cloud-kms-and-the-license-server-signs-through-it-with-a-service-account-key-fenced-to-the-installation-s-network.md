---
status: accepted
date: 2026-12-21
decision-makers: [Emil]
consulted: [D-135, D-212, D-213, D-248, D-254, "the red team of the plan The online keys in Google Cloud KMS"]
---

# D-255 · The Community and Enterprise keys are generated in Google Cloud KMS, and the license server signs through it with a service-account key fenced to the installation's network

## In short

The license server keeps its two signing keys as secrets. A person who copies a secret, for
example from a backup, can sign licenses on any computer, and nobody sees it. Under this
decision, Google's key service makes the two keys and never gives them out. The server asks the
service to sign each license, and Google records each signature. The server reaches the service
with a credential that Google is to accept only from the server's network, once a test shows
that this works. If someone steals the credential, a founder turns it off, with no new release of
EHOS. A person who controls the server can still sign through it. Installations that keep
reporting keep their licenses.

## Context and problem statement

Amends
[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md):
where the Community key and the Enterprise key are kept, how the license server signs with them,
and how one of them is replaced after a leak. D-254's roles, its three rules for a key marked
online, its keys file and its protocol stay as they are. So do the closed-network key and the
two recovery keys, which stay in 1Password (D-248, D-254).

D-254 keeps the two online keys as 32-byte seeds in secrets of the license server, with a copy of
each in the 1Password vault `ehos_license_online` (amended on 21 December 2026,
[#2616](https://github.com/EmpoweredHouse/eh-os/issues/2616)). A seed can be read from the
server's memory, its secret store, a backup or the vault, and used anywhere, and no record of
what it signed exists outside the server. D-254 names this as a consequence: "a key management
service keeps the key out of the server's memory, not out of its use. Revisit with the key
management service." It also rejected a cloud key management service then, because every
signature needs a cloud credential and a network call outside EHOS. The two online keys of D-254
were made on a laptop on 21 December 2026, and no release of eh-os carries them yet (the latest
release is 0.45.0).

On 21 December 2026 the user decided to move the two online keys into Google Cloud KMS, in the
plan
[The online keys in Google Cloud KMS](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/plans/2026-12-21-online-keys-in-cloud-kms.md)
of `ehos_license`, decisions 1 to 7. Its red team, two rounds the same day, changed the plan
where its "Settled with the red team" section says; this record carries those changes.

## Decision drivers

- No copy of the Community key or the Enterprise key exists outside the key service: not on the
  server, in a backup, in 1Password or on a laptop. After a leak, the used recovery key is the
  exception until the server signs with a new KMS key.
- Each signature with the Community key or the Enterprise key leaves a record that the server
  cannot change or delete.
- A stolen credential is turned off by a founder in minutes, with no release of EHOS.
- Installations see no change: the protocol, the form of the keys file, and the bytes of a token
  for the same claims and `kid` stay as they are.
- No new platform work in EHOS for one application, and no new dependency where a small client
  does.
- A lost cloud project or organisation does not take the recovery keys with it.

## Considered options

Seven questions, each with the options really considered:

1. **Which key service.** Google Cloud KMS with a signer behaviour and a small adapter for each
   cloud; AWS KMS; both clouds now; OpenBao's transit engine in EHOS (D-213); Azure Key Vault; an
   open-source signer for many key services.
2. **How the server authenticates to the key service.** A service-account key in a secret, fenced
   by a VPC Service Controls perimeter to the installation's network; the server's own service
   account through the cloud's metadata service; workload identity federation as a platform
   feature of EHOS; federation through EHOS's own issuer; federation inside the
   application alone; the service-account key with no perimeter; the library Goth.
3. **Where the keys come from.** New keys generated inside Cloud KMS; the laptop keys imported;
   the laptop keys released first and rotated later.
4. **The recovery keys.** In 1Password as now, brought in as a seed after a leak; imported into
   KMS at each incident; recovery keys made in KMS.
5. **Sign at each answer, or keep the signed tokens.** A KMS call at each answer, with a 503 on
   failure; signed tokens kept in the database; a cache in memory; a 200 without the edition that
   failed.
6. **The cloud project of the keys.** A project for the keys alone; the installation's project; a
   project for production and one for staging.
7. **How the cloud resources are made.** A runbook of `gcloud` commands that a founder runs; an
   OpenTofu module.

## Decision outcome

Chosen: **Google Cloud KMS, reached with a service-account key fenced to the installation's
network, new keys generated there, the recovery keys left in 1Password, a signature at each
answer, a project of its own, made by a runbook**, because it keeps every copy of the Community and
Enterprise keys inside a service that never exports them, records each signature outside the server, needs no
change to EHOS or to the protocol, and costs under $1 a month at 1,000 installations.

### The keys

- **In Cloud KMS.** The Community key and the Enterprise key are Cloud KMS key versions of the
  algorithm `EC_SIGN_ED25519`, protection level `SOFTWARE`, generated inside KMS and never
  exported or imported. Cloud KMS has no HSM for Ed25519.
- **They replace the laptop keys.** New keys made in KMS replace, in eh-os's and
  `ehos_license`'s keys files, the Community and Enterprise keys made on a laptop on 21 December
  2026, before any release carries those, with no entry in `revoked_kids`, no rotation and no
  30-day window. The laptop keys stay on `main` until then. The reason is that a key generated in
  KMS never existed anywhere else, not the laptop as such: the offline keys stay in 1Password by
  design.
- **No seed in production.** The secrets `ce_signing_key` and `ee_signing_key` are deleted from
  production, staging and the default environment template with every version, once no deployment
  that may be in force names them, and the 1Password vault `ehos_license_online` no longer exists.
  This replaces D-254's amendment of 21 December 2026, which kept a copy of both keys there.
- **A project of their own.** A GCP project for the keys alone, `ehos-empowered-house-keys`, in
  EmpoweredHouse's organisation and administered by the founders only, holds the key ring `license` (`community`, `enterprise`) and the key ring `license-staging`
  (test keys for staging). Staging's keys are KMS keys too; the preview keys stay seeds in the
  default environment template's secret alone, with no copy in 1Password, and a lost one is
  replaced by a new key and a pull request.

### The signer secret

`ehos.yaml` of the license server names one secret, `license_signer`, in place of
`ce_signing_key` and `ee_signing_key`. It is a JSON document with the service account's key and,
for each edition, either `{"kms": "<key version>", "kid": "<kid>"}` or `{"seed": "<seed>"}`.

- A seed in production or staging also needs `"emergency": true` for its edition, or the server
  does not start. The server logs each edition's mode and `kid` at start, never a key, and an
  alert fires on the mark.
- The server makes no call to KMS before the probe below. It checks the configured `kid` locally: in the keys
  file, online, of its edition, not revoked. In KMS mode the `kid` is written in the secret, not
  derived from the key as it is today, so that check does not show that the key version is the
  `kid`'s key.
- **A probe signature before readiness.** Each instance, once at each start and not at each
  readiness check, signs a fixed text through the signer for each edition, and verifies it with
  the configured `kid`'s public key, before it reports ready.
  Until both verify, the instance takes no traffic, so a swapped, staging or wrong key version
  stops the rollout, not production's answers. This replaces D-254's check at start that the
  Enterprise key's seed is the key the keys file names. A KMS outage during a rollout holds the new
  instances, not the running ones.
- One secret holds all modes because EHOS refuses a deployment while a secret it names has no
  value, so one `ehos.yaml` cannot name a seed for previews and none for production.

### How the server reaches Cloud KMS

- **A service-account key.** Production and staging each have a GCP service account, whose key is
  in `license_signer`. Each holds `roles/cloudkms.signer` on its own environment's key ring only.
  The key expires after 2160 hours, with an alert 14 days before; whether
  `iam.serviceAccountKeyExpiryHours` applies to the organisation's other keys too is settled by the
  plan's phase 4. The runbook first reads the effective organisation policy
  `iam.managed.disableServiceAccountKeyCreation` on the keys' project, which
  an organisation made on or after 3 May 2024 enforces, and adds an exception for that project.
- **A perimeter.** A VPC Service Controls perimeter around the keys' project admits the two
  accounts only from the installation's network, and the founders by identity from anywhere, with
  an alert on each founder's call. It runs in dry run on staging first. Google's documentation
  does not say that an access level by address matches a call from a Compute Engine instance, so
  the plan's phase 5 shows it twice: no denial for the staging account from the installation, and a
  denial, in the audit log, for a sign call with the staging account's key from outside its
  network. If the address does not match, the perimeter is not enforced, and this record comes
  back to the user before the plan's phase 6.
- **A self-signed JWT.** The server signs a JWT with the account's key and sends it as the bearer
  token, with no token exchange and no new dependency. `needs.egress` names
  `cloudkms.googleapis.com` alone. If Cloud KMS refuses a self-signed JWT, the adapter exchanges it
  at `oauth2.googleapis.com`, which `needs.egress` then names too; the plan's phase 5 settles it.
- **No change to EHOS.**

### Signing

- **A signer behaviour with two adapters.** Cloud KMS: a thin `Req` client of the REST
  `asymmetricSign`, with raw `data` and `dataCrc32c`, the CRCs checked. A seed: previews, tests and
  an incident. Another cloud needs its own adapter, a small one: AWS KMS later is about 30 lines
  with `ex_aws_kms` (`ED25519_SHA_512`, `RAW`).
- **Each signature verified.** The server verifies each KMS signature with the configured `kid`'s
  public key from the keys file. A mismatch counts as a failed signature, with an alert.
- **At each answer, with no cache**, so the audit log holds an entry for each license delivered:
  about 60,000 signatures a month for 1,000 installations. It also holds the signatures whose
  answer failed or never arrived, and two probe signatures at each start of an instance, so its
  count is an upper bound on deliveries.
- **Outside the database transaction**, in parallel, 1.5 seconds for each call and 3 for an
  answer, so that the answer comes inside the 5 seconds an installation waits for data
  ([`request.ex`](../../lib/ehos/egress_proxy/request.ex), `receive_timeout`). "License
  delivered" is logged after the signature.
- **A failure is a 503.** When a license the server must sign fails to sign, the answer to a
  report is a 503. A 200 without the edition would make EHOS wait a full report period, up to 30
  days ([`report.ex`](../../lib/ehos/licensing/report.ex), the next report after a 200). The
  installation records the call as failed and tries again after 5 minutes, then twice as long
  after each further failure, up to a day. A registration keeps its device code, which lasts 15
  minutes; after that the administrator starts again.
- **This amends D-254 for a failed signature.** D-254 leaves out only a revoked key's own
  licenses, not the whole answer. A signature that fails is not a revoked key: the whole answer
  waits for the installation's next try, the other edition's licenses, the revoked licenses and
  the statements that revoke a key included.

### The audit log

- Data Access logs, read and write, are on for Cloud KMS.
- A project sink sends them to a bucket in the keys' project, locked with 365 days of retention.
  The lock keeps each entry even from the project's owner. Turning the logs off is itself in the
  Admin Activity log, which Google keeps 400 days and nobody can change. A bucket in a second
  project, which the same founders control, would add nothing (the user's choice of 21 December
  2026).
- A lien protects the keys' project. A key version is destroyed only after 30 days or more
  (`cloudkms.minimumDestroyScheduledDuration`).
- Alerts on Google's audit log fire on a signature by another identity, a founder's call, a
  version disabled or destroyed, an IAM change, a change to the perimeter or the sink, and a
  perimeter denial.
- Alerts on the license server's log fire on a run of failed signatures and on a seed with the
  emergency mark. A server that is taken can silence these two.
- A scheduled check of each service-account key's `validBeforeTime` warns 14 days before it
  expires; Google gives no such alert of its own that the plan found.
- What an `AsymmetricSign` entry holds is settled by the plan's phase 5.

### After a leak

- **The service-account key alone is taken.** A founder disables the service account in GCP, not
  only its key: disabling a key does not stop a token already issued with it, and disabling the
  account does ([Google: disable a key](https://cloud.google.com/iam/docs/keys-disable-enable)).
  No release is necessary. The founder reads the audit log against "license delivered" and the
  reports' `jti` flags. In doubt, D-254's procedure runs, with the recovery seed. The order:
  1. disable the service account and its key;
  2. use a new account, with its own signer role and its own entry in the perimeter, which is the
     faster path; or make a new key for the same account, and enable it again only after the
     longest life of a token it issued: 1 hour, which the runbook's "Check" confirms by reading
     that `iam.allowServiceAccountCredentialLifetimeExtension` does not name the account;
  3. set `license_signer` in one piece: KMS for the edition not in doubt, and the recovery seed
     with the emergency mark for the edition in doubt;
  4. roll the deployment out;
  5. upload D-254's statement that revokes the leaked key.
- **The server is taken.** Whoever holds it reads any new credential or seed written to it, so a
  founder first disables the service account, then removes the attacker: the license server is
  rebuilt, or moved to a clean environment, before a new key or a seed is written. Both editions
  are in doubt: after the rebuild, steps 2 to 5 above run with the recovery seed for both
  editions, and a statement revokes each of the two keys.
- **The recovery keys stay in 1Password** (`ehos_license_standby`), outside GCP. After a leak, the
  recovery key of the edition goes into `license_signer` as a seed for that edition alone, with
  the emergency mark, until a release brings a new KMS key. Importing it into KMS is an optional
  step of the runbook, once the plan's phase 5 shows that KMS imports an Ed25519 key.
- **A recovery key once used.** As D-254 says, the next release carries the used recovery key in
  the role `community` or `enterprise`, with a new recovery key, and the licenses it signed stay
  valid. That release also carries a new KMS key of the edition in the same role. The server
  keeps signing with the recovery seed until no supported release lacks the new key, D-212's rule
  for a new signing key; then it signs with the KMS key, and the seed is deleted from 1Password
  and from `license_signer` (renamed, as below), the 1Password item's history included, as D-254
  asks for D-236's keys. Copies can outlive that deletion: the old secret's history until EHOS
  deletes it, and a backup of the secret store. So a release revokes the used recovery key, but
  not at once, since that would cancel every license it signed
  ([`license.ex`](../../lib/ehos/licensing/license.ex), `trusted_key`), and an installation whose
  only license is refused sends no report and cannot receive another. The server cannot see what
  an installation still holds, so the rule is time: the release that revokes it comes no earlier
  than 32 days after the server signs with the KMS key, the longest report period of 30 days and
  the longest delay between retries of a failed report, so that
  every installation that still reports has received a license signed by it. An installation that
  has not reported for longer loses its license of that edition when it upgrades, and registers
  again (the user's choice of 21 December 2026).
- **The secret's history.** A seed set once stays in the history of `license_signer`, so the
  incident's close-out renames the secret and deletes the old one. The rename is a change to
  `ehos.yaml`, a value in production, staging and the template, and a deployment. EHOS deletes
  the old secret only once no deployment that may be in force names it, a pinned one included
  ([`secrets.ex`](../../lib/ehos/secrets.ex), `delete`). Until then the seed stays in its history.

### The cloud resources

A runbook of `gcloud` commands in `ehos_license`'s `docs/deployment.md`, which a founder runs,
makes them. Its "Check" section, read-only commands, reads each back: Data Access logs, the sink
and its lock, the perimeter enforced, who holds the signer role, and the thumbprint of each public
key against the keys file. Alerts on IAM changes catch drift in who may sign.

D-254's roles, rules, keys file, protocol and procedure after a leak stay as they are except as
this record says.

### Consequences

- Good, because no copy of the Community key or the Enterprise key exists outside Cloud KMS: not
  on the server, in its secrets or backups, in 1Password, or on a laptop.
- Good, because each signature with these keys is in Cloud Audit Logs, in a bucket that the
  server cannot change and whose retention lock keeps each entry for 365 days. That the entry
  names the key version, the caller and the time is shown by the plan's phase 5.
- Good, because a stolen service-account key expires, and a founder disables it in minutes, with
  no release of EHOS. Once the plan's phase 5 shows that the perimeter matches the server's calls,
  the key also works only from the installation's network.
- Good, because installations that keep reporting keep their licenses, and EHOS needs no new platform feature.
- Bad, because whoever controls the license server, through its code, its secret or its database,
  or reads its secrets (the readers D-236 lists: whoever's code reaches a promoted build, whoever
  sets its secrets, the cluster's controllers and administrators, whoever holds a backup), still
  uses the key: KMS keeps the key out of the server's memory, not out of its use. This is
  D-254's consequence, unchanged; what changes is that each use is now recorded outside the
  server.
- Bad, because the perimeter binds the key to the server, not to the application. All pods leave
  through the node ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  so any workload on the installation calls from the same network. Google's documentation does not
  say that an access level by address matches a call from a Compute Engine instance; the plan's
  phase 5 tries it on staging in dry run before it is enforced.
- Bad, because a stolen service-account key used from the installation's network trips no alert
  on Google's side: same identity, admitted source. Only a comparison of the audit log with
  "license delivered" and the reports' `jti` flags shows it, and the record runs it after a leak,
  not on a schedule; a taken server also controls "license delivered".
- Bad, because one founder controls GCP, 1Password and EHOS, so one taken account can reach the
  keys, the recovery keys and the server together, and can also remove the alerts, grant itself
  the signer role or widen the perimeter; the locked bucket keeps what already arrived, but nobody
  is told. Such an account can also remove the lien and delete the keys' project, with its log
  bucket, which Google keeps restorable for 30 days; a bucket in a second project would survive
  that, and the user chose one project all the same. Mitigation now: hardware keys for that founder's
  accounts. Revisit: a second administrator.
- Bad, because a rotation is a new KMS key version, so a new `kid` that a release of eh-os must
  carry before the server signs with it. KMS's automatic rotation does not apply.
- Bad, because the audit log counts signatures, it does not show what was signed: it cannot prove
  which licenses were forged while the server or its credential was taken. Mitigation: compare it
  with "license delivered" and the reports' `jti` flags, and in doubt follow D-254's full
  procedure.
- Bad, because after a leak the recovery key comes in as a seed, so for that edition the server
  holds a key in its secret again, and its signatures leave no record outside the server, until a
  release brings a new KMS key and the server signs with it, which waits until no supported
  release lacks that key. Until then, whoever reads the recovery vault, or a backup of the secret,
  holds a trusted key of that edition. The used recovery key stays trusted until the release that
  revokes it, at least 32 days after the switch to KMS; a copy of its seed in a backup or in the
  old secret's history signs licenses that installations accept until then. Accepted, because the recovery keys stay outside GCP and survive a
  lost project.
- Bad, because Cloud KMS has no HSM for Ed25519: the keys are `SOFTWARE`, protected by Google's
  service, not by hardware.
- Bad, because a KMS outage stops every answer that holds a license to sign: a report gets a 503,
  the other edition and the revocations wait with it, and the installation tries again after 5
  minutes, then up to a day apart. After an outage of hours, an installation can wait up to a day
  for its licenses, and its License page shows the failed call. A registration code expires after
  15 minutes. An installation keeps the licenses it holds.
- Bad, because a new address of the server, or a new installation, stops every signature until a
  founder changes the perimeter for the new network.
- Bad, because disabling the service account after a leak stops every signature of both editions
  of that environment, since one account signs for both. Until a new account is set up, or the
  old one is enabled again an hour later, every answer that holds a license to sign is a 503.
- Bad, because a change to `license_signer`, a renewal of the account's key or a recovery seed
  among them, means setting the whole secret again: the modes and the account's key are in one
  secret, and EHOS never reads a secret back.
- Bad, because the emergency mark is required in the environments named production and staging
  only: the server knows its environment by its name, so an environment with another name runs a
  seed with no mark and no alert. Accepted by the user on 21 December 2026, over a guard on the
  `kid` of the seed.
- Bad, because the service-account key expires every 90 days, and a missed renewal is an outage.
  Mitigation: the alert 14 days before.
- Bad, because an installation that has not reported in the 32 days before the release that
  revokes a used recovery key comes out loses its license of that edition when it upgrades, and
  registers again. Accepted by the user on 21 December 2026.
- Bad, because a release of eh-os made before the plan's phase 6 carries the laptop keys, after
  which their replacement is the planned rotation, with its 30 days. Accepted by the user on
  21 December 2026, because the window is short, and removing the laptop keys first would leave
  any release made meanwhile with no Community key, so no installation could register.
- Neutral: production must never roll back to a build whose keys file lacks the KMS keys, since
  that build does not start.
- Neutral: Cloud KMS costs under $1 a month at 1,000 installations; AWS KMS would cost about $5.
  The Cloud Logging figures are checked by the plan's phase 4.

### Confirmation

In `ehos_license`, tests with KMS mocked (the plan's phases 2 and 3):

- `test/ehos_license/licensing/keys_test.exs`: `license_signer` reads with a mode for each
  edition; a `kid` not online, of another edition or revoked stops the start; a seed in production
  or staging without the emergency mark stops the start; the mode and `kid` are logged, the key
  never.
- A test of readiness: a signer whose signature does not verify with the configured `kid`'s key
  keeps the instance from becoming ready.
- `test/ehos_license_web/licensing_api_test.exs`: a signer that fails or times out gives a 503 to
  a report, and a registration keeps its code; "license delivered" is not logged for a license that
  did not sign; an answer is complete within 3 seconds; a statement that revokes a configured
  `kid` stays out of the answer whatever the signer returns.
- `test/ehos_license/licensing/signer/cloud_kms_test.exs`: a good signature verifies with the
  public key in the keys file; a wrong CRC, a signature by another key, 401, 403, 429, 5xx and a
  timeout are failures; the JWT is renewed before it expires; the account's key is in no log line
  or error.

On staging (the plan's phase 5) and then production (phase 6), a run on real KMS: a test
installation registers and gets a Community license; an issuer issues an Enterprise license,
which reaches the installation in the answer to its next report; EHOS verifies both. On staging,
a sign call with the staging account's key from outside the installation's network is denied,
and the denial is in the audit log.

Checks a founder runs and pastes on the plan's phase 6 pull request:

- `gcloud kms keys versions describe` shows `EC_SIGN_ED25519`, `SOFTWARE`, a `generateTime` and
  no `importJob`, and the key rings list no import job;
- the RFC 7638 thumbprint of each public key equals its `kid` in both keys files;
- `gcloud logging read` on the locked bucket shows an `AsymmetricSign` entry for each license
  delivered during the run;
- the license server's start log shows KMS mode for both editions in production;
- `ehosctl secrets list --env production` lists neither `ce_signing_key` nor `ee_signing_key`,
  and the record of each `ehosctl secrets delete` is on the pull request;
- `op vault list` does not list `ehos_license_online`;
- the runbook's "Check" section passes.

## Pros and cons of the options

### 1. Which key service

#### Google Cloud KMS, a signer behaviour with an adapter for each cloud (chosen)

- Good, because EmpoweredHouse's installation runs on GCP, and a small `Req` client is enough.
- Good, because another cloud is a small adapter, not a change of design.
- Bad, because Ed25519 in Cloud KMS is `SOFTWARE` only, with no HSM.

#### AWS KMS

- Good, because it holds Ed25519 in an HSM since 7 November 2025, and logs by default.
- Bad, because it is a second cloud, and federation there needs a public OIDC issuer.

#### Both clouds now

- Bad, because it is twice the work for one need.

#### OpenBao's transit engine in EHOS

- Good, because no cloud account is needed.
- Bad, because the key is on the same server, its log is not in a cloud, and it is D-213's weeks
  of platform work.

#### Azure Key Vault

- Bad, because it has no Ed25519.

#### An open-source signer for many key services

- Bad, because none signs Ed25519 with Cloud KMS: sigstore, smallstep's `kms` and Google's PKCS #11
  library take P-256 and P-384 only, Vault's managed keys are Enterprise-only, and
  `google_api_cloud_kms` is archived.

### 2. How the server authenticates

#### A service-account key, fenced by a perimeter (chosen)

- Good, because it needs no change to EHOS and no new dependency.
- Good, because a stolen key works only from the installation's network, and expires.
- Bad, because it is a long-lived secret, and the perimeter binds it to the server, not to the
  application.

#### The server's own service account through the cloud's metadata service

- Good, because no key exists to steal.
- Bad, because EHOS keeps every workload away from the metadata service: its NetworkPolicy excludes
  link-local addresses, `169.254.169.254` among them
  ([`_helpers.tpl`](../../deploy/charts/ehos/templates/_helpers.tpl), `ehos.publicAddresses`, for
  the governance plane; [`egress_proxy.ex`](../../lib/ehos/operator/egress_proxy.ex), `@private`,
  for an application's egress proxy;
  [D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
  Opening it is platform work, and gives every workload on the server the node's identity.

#### Workload identity federation as a platform feature of EHOS

- Good, because no long-lived secret exists.
- Bad, because a service account for each application, a projected token, the cluster's JWKS in
  GCP and a public issuer for AWS and Azure are 1 to 2 weeks of platform work for one
  application; the user rejected machinery used rarely.

#### Federation through EHOS's own issuer

- Bad, because its credentials are Ed25519, which GCP (RS256, ES256) and AWS (RS\*, ES\*) refuse.

#### Federation inside the application alone

- Bad, because whatever signs its identity token is a secret again.

#### The service-account key with no perimeter

- Bad, because a stolen key works from anywhere.

#### Goth

- Bad, because its pool cannot use the egress proxy, and it always exchanges the JWT for a token.

### 3. Where the keys come from

#### New keys generated in KMS (chosen)

- Good, because the key never existed anywhere else, and the replacement needs no rotation, since
  no release carries the laptop keys.
- Bad, because a release before the plan's phase 6 would carry the laptop keys (accepted above).

#### The laptop keys imported

- Bad, because they existed outside KMS.

#### Released first, rotated later

- Bad, because it takes two releases and 30 days or more, and the copies are kept for a month.

### 4. The recovery keys

#### In 1Password, brought in as a seed after a leak (chosen)

- Good, because a lost project or organisation does not take the recovery with it.
- Bad, because after a leak the server holds a seed for that edition until a release.

#### Imported into KMS at each incident

- Bad, because it is a long procedure under pressure, and not yet shown to work for Ed25519.

#### Recovery keys made in KMS

- Bad, because a lost organisation would take both the keys and their recovery.

### 5. Sign at each answer, or keep the signed tokens

#### A KMS call at each answer, a 503 on failure (chosen)

- Good, because the audit log holds one entry for each delivery.
- Bad, because a KMS outage delays licenses until it ends.

#### Signed tokens kept in the database

- Bad, because it needs a table and its invalidation, and the audit log shows only the first
  signature.

#### A cache in memory

- Bad, because it gains little and is empty after a restart.

#### A 200 without the edition that failed

- Bad, because EHOS then waits a full report period, up to 30 days, before it asks again.

### 6. The cloud project of the keys

#### A project for the keys alone (chosen)

- Good, because the perimeter and the roles touch nothing else.

#### The installation's project

- Bad, because a perimeter there would block the APIs `ehosctl server` uses from a laptop, and
  roles on that project would reach the keys.

#### A project for production and one for staging

- Bad, because it needs two perimeters for little gain.

### 7. How the cloud resources are made

#### A runbook of `gcloud` commands (chosen)

- Good, because it is a setup made once, read back by its "Check" section.
- Bad, because drift is caught by alerts, not by a plan that a tool compares.

#### An OpenTofu module

- Bad, because it needs a state bucket and a pinned provider for a setup made once.

## More information

No issue: decided by the user on 21 December 2026 in the plan
[The online keys in Google Cloud KMS](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/plans/2026-12-21-online-keys-in-cloud-kms.md)
of `ehos_license`, decisions 1 to 7, and its section "Settled with the red team". Its red team,
two rounds the same day with a check of the claims about Google Cloud, is reported in the plan's
"Red team" section; findings R1 to R10, A, B, B1 to B5, N1, N3, N4, N5 and C shaped this record. A red team of this
record alone, one round on 21 December 2026, conceded every finding; on the user's go it changed
the record, set the answer's budget under the installation's wait, added the probe signature and
the perimeter's denial test, and the user accepted the risk of the seed guard by environment
name. Its report is on this record's pull request. Still
unverified, and settled by the plan's phase 5 on staging: whether the perimeter's network source
matches the server's calls, whether Cloud KMS takes a self-signed JWT, what an `AsymmetricSign`
audit entry holds, and whether KMS imports an Ed25519 key.

The plan's phases 2 to 4 build this record in `ehos_license`, phase 5 sets up GCP and runs it on
staging, and phase 6 makes the production keys, carries them in a release of eh-os, and deletes
the seeds and the vault.

Revisit: workload identity federation when a second application needs a cloud identity; a second
administrator of GCP, 1Password and EHOS; an HSM (AWS KMS has one for Ed25519) at the first EE
sale outside EmpoweredHouse that asks for it.

Accepted by the user on 21 December 2026.
