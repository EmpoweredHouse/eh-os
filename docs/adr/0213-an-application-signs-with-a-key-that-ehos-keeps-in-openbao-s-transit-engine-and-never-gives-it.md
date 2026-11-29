---
status: proposed
date: 2026-11-29
decision-makers: [Emil]
consulted: [D-212, D-99, D-56, D-136]
---

# D-213 · An application signs with a key that EHOS keeps in OpenBao's transit engine and never gives it

## Context and problem statement

`get-license.empowered.house` signs every EHOS license
([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).
It is an application on EmpoweredHouse's own installation of EHOS. Whoever holds its private key
can sign an EE license for any installation, with any limit. If the key leaks, every release of
eh-os has to carry a new public key, and every license has to be signed again.

Today the only way EHOS gives an application a secret is as a value: a person supplies it, the
governance plane writes it to OpenBao, and the operator gives it to the workload at start
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md),
[D-56](0056-what-a-workload-is-given-at-start.md)). A signing key given that way sits in the
workload's environment and memory, and is as safe as the application's least careful line of code
and every person who can read its pod. Only the governance plane's server and the operator reach
OpenBao ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)),
and an application's pods reach only the peers EHOS names ([D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)).

A key that signs, and is never read, is not particular to licenses: an application that signs a
document, a receipt or a token for another system needs the same.

## Decision drivers

- The private key never leaves the place that keeps it, not even into the application that uses it.
- An application can sign, and publish the public key, with nothing more than a declaration.
- One application's key is unusable by any other application, and by the same application in
  another environment.
- No new component: the installation already runs OpenBao.

## Considered options

1. A key in OpenBao's transit engine, that the application asks to sign
2. A key supplied as a secret value, given to the workload at start (D-99 as it is)
3. A key in a cloud provider's key management service
4. The governance plane signs for the application through EHOS's API

## Decision outcome

Chosen option: **"A key in OpenBao's transit engine, that the application asks to sign"**, because
it is the only option where no process outside OpenBao ever holds the private key, and it needs no
component the installation does not already run.

- **An application declares a signing key** in its `ehos.yaml`, by a name and a type (`ed25519`
  first). The exact field is written into [ehos-yaml.md](../ehos-yaml.md) with the code.
- **The operator makes the key** in OpenBao's
  [transit engine](https://openbao.org/docs/secrets/transit/), one key for each application and
  environment, marked not exportable. It writes a policy that lets only that application's
  workload, in that environment, sign with it and read its public key, and binds it with the
  Kubernetes auth method to the workload's service account, as D-99 binds the operator.
- **The workload is given at start** OpenBao's address, its CA and the key's path, and nothing
  that is the key. It signs by calling OpenBao with its service account's token.
- **A network rule** lets that workload reach OpenBao's port. OpenBao's own rule admits it.
- **Rotating a key** is a new version in OpenBao. Signatures made with an older version stay
  verifiable, and the public key of each version can be read. Removing an application removes its
  keys.
- **OpenBao's audit device** records each signature request, which application made it and when,
  without the data signed.

For `get-license.empowered.house`, the public key of each version, read from OpenBao, is what a
release of eh-os carries under a `kid`
([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).

### Consequences

- Good, because a bug in an application, a leaked environment or a person who reads a pod can make
  OpenBao sign while the bug lasts, but cannot take the key away.
- Good, because each signature is in OpenBao's audit, so a misuse can be found and its window
  known.
- Good, because any application on EHOS gains a key that signs and is never read, not only
  `get-license.empowered.house`.
- Bad, because an application's pods reach OpenBao for the first time, which widens what OpenBao
  admits beyond the governance plane and the operator. Mitigation: a policy per application and
  environment, limited to signing and reading one public key, under a network rule per workload.
- Bad, because signing becomes a network call to OpenBao, and OpenBao has one replica: while it is
  down, no application can sign. Accepted for a license, which is signed once a week per
  installation and whose 30 days absorb an outage; an application that signs on a user's request
  has to say what it does meanwhile.
- Bad, because it adds a field to `ehos.yaml`, work in the operator, and a peer to the network
  rules; it is an EHOS feature, built before `get-license.empowered.house` signs its first license.

### Confirmation

Tests to write with the code (none exists yet):

- A workload that declares a signing key can sign and read its public key; a workload of another
  application, or of the same application in another environment, is refused by OpenBao.
- The key cannot be exported or read: the transit key's `exportable` is false, and the policy grants
  no path that reads it.
- Nothing the operator gives a workload at start contains private key material.
- Removing the application removes its transit keys and its policy.

## Pros and cons of the options

### A key in OpenBao's transit engine

- Good, because the key never leaves OpenBao.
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
  against a governance plane that writes secrets and never reads them.
- Bad, because a compromised governance plane would then sign as any application.

## More information

No issue. Decided in the same discussion as
[D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md),
on 2026-11-29.

Revisit if OpenBao runs with more than one replica, or if an application needs to sign so often
that a call per signature costs too much.
