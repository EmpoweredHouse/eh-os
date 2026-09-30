---
status: proposed
date: 2026-09-30
decision-makers: []
consulted: [cert-manager trust-manager v0.25.0, CloudNativePG 1.30 certificates]
---

# D-59 · trust-manager copies each data resource's CA certificate, and EHOS's own, into every environment's namespace, so the operator never reads a Secret that holds a CA's key

Settles what [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) leaves to Stage 5's
step 5, and gives [D-56](0056-what-a-workload-is-given-at-start.md)'s `DATABASE_CA_CERT_FILE` and
`EHOS_CA_FILE` their source.

## Context and problem statement

A workload verifies its database's certificate against the instance's CA
([D-30](0030-distribution-chart-waits-and-encrypts.md)), and, where the installation's CA is its
own, EHOS's address against that CA ([D-45](0045-local-cluster-serves-ehos-over-tls.md)). A pod can
mount only what is in its own namespace, so both certificates have to be copied into every
environment's namespace, `ehos-env-<name>`, and kept there when they change.

CloudNativePG keeps an instance's CA in one Secret, `<instance>-ca` in `ehos-data`, whose keys are
`ca.crt` and `ca.key`. Reading `ca.crt` through the API means reading the Secret, key included,
and whoever holds the key can sign a certificate that impersonates the database. D-55 therefore
gives the operator no right to read a Secret in `ehos-data` (it may create and delete there only),
and D-45 keeps the local CA's key in `ehos-system`, where the operator reads no Secret either. The
operator cannot make the copy itself. CloudNativePG renews its certificates by itself, so a copy
made once goes stale.

On the local cluster, `test/apps/ledger/deploy/ledger.yaml` is given EHOS's CA as the ConfigMap
`ehos-ca`, which `mix ehos.cluster` writes from `_build/k3d/ca.crt`, by hand. That does not scale
to environments the operator makes.

## Decision drivers

1. Neither of EHOS's service accounts reads a Secret that holds a CA's key (D-45, D-54, D-55).
2. A certificate that CloudNativePG renews reaches every environment again, with nobody acting.
3. A standard, maintained tool before anything EHOS writes (`CONTRIBUTING.md`).
4. One mechanism for both certificates, since D-56 mounts both the same way.
5. As few prerequisites for an installation as the drivers above allow.

## Considered options

1. **trust-manager**, from the cert-manager project: `Bundle` objects that copy `ca.crt` from each
   instance's CA Secret, and EHOS's CA from a chart value, into a ConfigMap in every namespace the
   operator made. Its trust namespace, the only one whose Secrets it reads, is `ehos-data`.
2. **CA certificates the chart makes**: Helm's `genCA` and `genSignedCert` make each instance's
   server CA and certificate, which CloudNativePG is given as `serverCASecret` (`ca.crt` alone) and
   `serverTLSSecret`; the chart also writes `ca.crt` into a ConfigMap in `ehos-data`, which the
   operator may read and copies into each environment.
3. **cert-manager issues each instance's server certificate** from a CA whose key lives in
   cert-manager's namespace, and trust-manager copies that CA's certificate from there.
4. **ClusterTrustBundle**, Kubernetes' own: a cluster-scoped object holding the certificates, which
   a pod mounts with a `clusterTrustBundle` projected volume, with no copy per namespace.

## Decision outcome

Chosen option: **"trust-manager"**, because it is the tool built for exactly this copy, it reads
the CA Secret so that neither of EHOS's accounts does, and it follows CloudNativePG's renewals by
itself.

- **trust-manager is a prerequisite release**, as CloudNativePG is (D-30), installed with its trust
  namespace set to `ehos-data` and Secret targets off, so it writes ConfigMaps only. `mix ehos.cluster
  up` installs it, pinned by the digest of its chart, as it does cert-manager.
- **One `Bundle` per data resource**, named `ehos-data-<instance>-ca`, whose source is the key
  `ca.crt` of the Secret `<instance>-ca`, and whose target is the key `ca.crt` of a ConfigMap of the
  same name in every namespace labelled `app.kubernetes.io/managed-by: ehos-operator`. The chart
  writes it beside the instance.
- **One `Bundle` for EHOS's CA**, `ehos-ca`, from a chart value holding its certificate in PEM
  (`environments.caCertificate`), which is not secret. It is written only when the value is set:
  an installation whose address is certified by a public CA gives workloads no `EHOS_CA_FILE`, and
  they trust the image's store (D-56). The local cluster sets it from `_build/k3d/ca.crt`.
- **A workload mounts the ConfigMaps** of the resource its binding names and of EHOS's CA. The
  operator reads neither and writes neither. It names them in the workload's spec (step 6).

### Consequences

- Good, because the operator's rights stay as D-55 wrote them: it never reads a Secret in
  `ehos-data` or `ehos-system`, whatever its code does.
- Good, because a renewed CA reaches every environment as trust-manager sees the Secret change,
  and a pod sees a ConfigMap's new content without restarting.
- Good, because both certificates travel the same way, and a new environment gets them as soon as
  its namespace carries the operator's label.
- Bad, because trust-manager reads every Secret in its trust namespace, `ehos-data`, and so could
  read the passwords of the roles the operator writes there (D-54). It is a third party's
  controller, trusted as CloudNativePG already is, which reads them too. Mitigation: none beyond
  that trust; the operator's own confinement is unchanged.
- Bad, because a trust-manager has one trust namespace. An installation that already runs one for
  its own bundles, with another trust namespace, must run a second for EHOS or move its sources.
- Bad, because it is one more prerequisite release, with its own upgrades, and its `Bundle` API is
  `v1alpha1`: trust-manager is introducing a `ClusterBundle` in another group, and EHOS's objects
  will move to it when it is released.
- Bad, because the ConfigMap is written to every namespace carrying the operator's label, and a
  person who may label namespaces can make one receive them. The certificates are public, so this
  gives nothing away.
- Neutral: trust-manager's own webhook needs a certificate. Its chart gets one from cert-manager,
  which the local cluster runs, or makes one itself.

### Confirmation

Cluster tests in step 5b:

- an environment's namespace holds `ehos-data-<instance>-ca` with the instance's `ca.crt` and
  nothing else, and `ehos-ca` when the chart names EHOS's CA;
- a workload's connection to its database verifies the server's certificate against the mounted
  file (`sslmode=verify-full`), and fails against another instance's;
- the operator's service account is refused `get` on `<instance>-ca` in `ehos-data` (D-55's
  confirmation already requires it).

## Pros and cons of the options

### trust-manager

- Good, because it is maintained by the cert-manager project for this job, and follows a source's
  changes.
- Bad, because it reads every Secret in its trust namespace, and there is one per installation of
  it.

### CA certificates the chart makes

- Good, because it adds no prerequisite, and the operator copies a ConfigMap, which is not secret.
- Bad, because Helm renews nothing: a certificate made at install lasts until someone reissues it,
  and a chart that keeps it across upgrades needs `lookup`, which renderers such as Argo CD do not
  run, as for the signing keys.
- Bad, because the copy is code EHOS writes and keeps, which trust-manager already is.

### cert-manager issues the instances' certificates

- Good, because the CA's key lives in cert-manager's namespace, not beside the role passwords, and
  trust-manager keeps its default trust namespace.
- Bad, because it makes cert-manager a prerequisite of every installation, not of the local
  cluster only (D-45), as well as trust-manager.
- Bad, because an `Issuer` must be in the namespace of the CA Secret it signs with, so a CA kept in
  cert-manager's namespace needs a `ClusterIssuer`, which a `Certificate` in any namespace may name.

### ClusterTrustBundle

- Good, because it is Kubernetes' own and needs no copy per namespace.
- Bad, because the projection is GA only from Kubernetes 1.37, and the local cluster runs 1.36.4,
  where it needs feature gates and an API the API server does not serve by default.
- Bad, because something must still copy `ca.crt` out of CloudNativePG's Secret into it.

## More information

- trust-manager v0.25.0, released on 11 September 2026: `Bundle` sources (`secret` with a `key`,
  `inLine`), a `configMap` target and a `namespaceSelector`; its chart's `app.trust.namespace`
  must exist before it is installed, so the local cluster creates `ehos-data` with the EHOS chart
  first and installs trust-manager after, or the chart's `Bundle` objects wait for its CRD.
- CloudNativePG 1.30, "Certificates": `<cluster>-ca` holds `ca.crt` and `ca.key`; `serverCASecret`
  may hold `ca.crt` alone when the server certificate is provided.
- Revisit when the installation runs on Kubernetes 1.37 or later, where a ClusterTrustBundle could
  replace the copies, or when trust-manager's `ClusterBundle` is released.
