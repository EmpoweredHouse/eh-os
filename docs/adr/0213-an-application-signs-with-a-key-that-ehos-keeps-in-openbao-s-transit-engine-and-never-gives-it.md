---
status: proposed
date: 2026-11-29
decision-makers: [Emil]
consulted: [D-212, D-99, D-171, D-56, D-104, D-115, D-118, D-136, D-164]
---

# D-213 · An application signs with a key that EHOS keeps in OpenBao's transit engine and never gives it

Amends [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
on four points: OpenBao holds signing keys besides the values of secrets, which D-99's amendment by
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
had narrowed to values alone; a running workload that signs needs OpenBao, against D-99's driver
2; which pods reach OpenBao; and what the operator may do there. Changes two rows of the
[threat model](../architecture/cross-cutting/threat-model.md): "A workload to EHOS's database,
OpenBao…" and "A workload to the cluster's API, the node and the metadata service".

## Context and problem statement

`get-license.empowered.house` signs every EHOS license
([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).
It is an application on EmpoweredHouse's own installation of EHOS. Whoever holds its private key
can sign an EE license for any installation, with any limit. If the key leaks, every later release
of eh-os has to carry a new public key, and every license has to be signed again.

Today EHOS gives an application a secret only as a value, given to the workload at start: one a
person supplies, which the governance plane writes to OpenBao and the operator reads
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)),
or one the operator generates, such as the database password
([D-56](0056-what-a-workload-is-given-at-start.md)). A signing key given that way sits in the
workload's environment and memory, and is as safe as the application's least careful line of code
and every person who can read its pod. Only the governance plane's server and the operator reach
OpenBao, only the upgrade step's `ehos-admin` writes a policy or a role, and the operator only reads
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
An application's pod has no service account token and reaches only the peers EHOS names
([D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md);
`automountServiceAccountToken: false` in `Ehos.Operator.Workload`).

A key that signs, and is never read, is not particular to licenses: an application that signs a
document, a receipt or a token for another system needs the same.

## Decision drivers

- No workload holds the private key, not even the application that uses it, and no EHOS component
  holds it except through OpenBao's API.
- An application can sign, and publish the public key, with nothing more than a declaration.
- One application's key is unusable by any other application, by that application's migration and
  seed, and by the same application in another environment.
- The operator gains no right in OpenBao that would let it grant itself another.
- No new component: the installation already runs OpenBao.

## Considered options

1. A key in OpenBao's transit engine, that the application asks to sign
2. A key supplied as a secret value, given to the workload at start (D-99 as it is)
3. A key in a cloud provider's key management service
4. The governance plane signs for the application through EHOS's API

## Decision outcome

Chosen option: **"A key in OpenBao's transit engine, that the application asks to sign"**, because
it is the only option where no workload ever holds the private key, and it needs no component the
installation does not already run.

- **An application declares a signing key** in its `ehos.yaml`, by a name and a type (`ed25519`
  first). The exact field is written into [ehos-yaml.md](../ehos-yaml.md) with the code.
- **One static policy, written by the upgrade step** as `ehos-admin` (D-99), grants a token signing
  and reading the public key only under a path made from the token's own Kubernetes identity
  (`transit/sign/{{identity…service_account_namespace}}-{{identity…service_account_name}}-*`, in
  OpenBao's templated policy syntax), and one Kubernetes auth role, also written by the upgrade
  step, binds that policy to the service accounts the operator makes for signing. The operator
  never writes a policy or a role.
- **The operator makes the key** in OpenBao's [transit engine](https://openbao.org/docs/secrets/transit/),
  one for each application and environment, under the path the policy derives. Its own policy
  gains `create` on `transit/keys/+` with `exportable` and `allow_plaintext_backup` denied, and is
  refused `transit/keys/*/config`, `transit/export/*` and `transit/backup/*`, so it cannot make a key
  exportable or read one.
- **A service account of its own** is made by the operator for each application and environment
  that declares a signing key, and admission holds that only that application's workload pods use
  it. Only those pods get a projected token, with the audience `<release>-openbao` and a short life,
  as the operator's own token is (D-99), so the token OpenBao sees is not one the cluster's API
  accepts. Migration and seed Jobs ([D-118](0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md)),
  and every other application's pods, get none.
- **A network rule** lets only those pods, by a label admission holds, reach OpenBao's port.
  OpenBao's own rule admits them.
- **The workload is given at start** OpenBao's address, its CA and the key's path, and nothing that
  is the key. It logs in once per token's life and signs over that session.
- **Rotating a key** is a new version in OpenBao. Signatures made with an older version stay
  verifiable, and the public key of each version can be read.
- **A key outlives its application.** Removing an application, or an environment, takes away its
  service account and its network rule, but not its transit key: the key's `deletion_allowed` stays
  false, and deleting it is a step of its own that a person confirms. OpenBao's snapshots are the
  only backup of such a key.
- **OpenBao's audit device** records each signature request, which identity made it and when, with
  the request's data hashed.

For `get-license.empowered.house`, the public key of each version, read from OpenBao, is what a
release of eh-os carries under a `kid`
([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).

### Consequences

- Good, because a bug in an application, a leaked environment or a person who reads a pod can make
  OpenBao sign while the bug lasts, but cannot take the key away.
- Good, because each signature is in OpenBao's audit, so a misuse can be found and its window
  known, except against a compromised governance plane, which can push the audit out of the log
  store ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- Good, because any application on EHOS gains a key that signs and is never read, not only
  `get-license.empowered.house`.
- Bad, because a compromised governance plane or operator can still sign as any application: the
  governance plane by deploying an image of its choice as that application
  ([D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md),
  D-115), the operator by giving a pod the signing service account. So can whoever holds OpenBao's
  snapshot with its seal key, or administers the cluster, which can read both (D-99). This is what
  D-104 already concedes for a secret's value; the key is safe from the application, not from the
  installation's own components.
- Bad, because an application's pods reach OpenBao for the first time, which exposes its
  unauthenticated endpoints and its login to them. Mitigation: only pods that declare a signing
  key, by a label admission holds; a login needs that application's own service account.
- Bad, because signing becomes a network call to OpenBao, so a running workload that signs needs
  OpenBao, which D-99's driver 2 kept every workload from needing; and OpenBao has one replica:
  while it is down, no application can sign. Accepted for a license, which is signed once a week per
  installation and whose 30 days absorb an outage; an application that signs on a user's request
  has to say what it does meanwhile.
- Bad, because losing OpenBao's volume with no snapshot loses the key for good. Mitigation: D-212
  has every release carry a standby key kept outside the installation.
- Bad, because it adds a field to `ehos.yaml`, a policy and a role to the upgrade step, service
  accounts and a network rule to the operator, and changes two rows of the threat model; it is an
  EHOS feature, built before `get-license.empowered.house` signs its first license.

### Confirmation

Tests to write with the code (none exists yet):

- A workload that declares a signing key can sign and read its public key; a pod of another
  application in the same environment, the application's migration Job, and the application in
  another environment are refused by OpenBao.
- The operator's token is refused `sys/policies/acl/*`, `auth/kubernetes/role/*`,
  `transit/keys/*/config`, `transit/export/*` and `transit/backup/*`, and creating a key with
  `exportable` set.
- Nothing the operator gives a workload at start contains private key material, and the token a
  signing pod holds is refused by the cluster's API.
- Removing the application leaves its transit key in place, and the key's `deletion_allowed` is
  false.

## Pros and cons of the options

### A key in OpenBao's transit engine

- Good, because no workload holds the key.
- Good, because rotation, versions and audit are OpenBao's own.
- Bad, because an application's pods reach OpenBao.
- Bad, because signing depends on one OpenBao replica.

### A key supplied as a secret value (D-99 as it is)

- Good, because EHOS already does it, and signing is local and fast.
- Bad, because the key is in the workload's environment and memory, where any leak of the
  application leaks it for good.

### A key in a cloud provider's key management service

- Good, because the provider's service is replicated and audited.
- Bad, because it ties the application, and EHOS's way of giving it a key, to one provider, which
  goes against an installation that runs the same on a laptop, a bare server and a cloud
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md),
  driver 7).

### The governance plane signs through EHOS's API

- Good, because applications never reach OpenBao.
- Bad, because the governance plane would hold, or use, every application's key, which goes
  against a governance plane that writes secrets and never reads them (D-99).
- Bad, because every application's signing would then depend on the governance plane being up,
  which a workload otherwise does not need after it starts (D-56).

## More information

No issue. Decided in the same discussion as
[D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md),
on 2026-11-29.

When accepted, the threat model's two rows and the D-99 roles table change in the same pull
request, as [D-164](0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)
asks.

Revisit if OpenBao runs with more than one replica, or if an application needs to sign so often
that a call per signature costs too much.
