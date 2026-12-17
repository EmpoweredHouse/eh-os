---
status: accepted
date: 2026-09-30
decision-makers: [Emil]
consulted: [cert-manager trust-manager v0.25.0, CloudNativePG 1.30 certificates, the pre-PR security review of step 5a]
---

# D-59 · cert-manager issues each data resource's server certificate from a CA kept outside ehos-data, and trust-manager copies that CA's certificate, and EHOS's own, into every environment's namespace

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* for a resource outside the installation, trust-manager copies the CA bundle the chart names for it, and cert-manager issues nothing for it.

Amended by [D-61](0061-no-channel-binding-until-postgrex-has-it.md): workloads connect without
channel binding, which Postgrex does not offer, and the relay below is an accepted risk.

Amended by [D-240](0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md) (accepted, 16 December 2026), which supersedes D-61:
Postgrex 0.23.1 offers channel binding, and a workload on a data instance requires it, through
`DATABASE_CHANNEL_BINDING`, not `DATABASE_URL`. An application applies it to the connection that the
installer of `ehos_app` 0.50.0 or later wrote
([certificates](../architecture/operation/certificates.md#connections-to-a-database)).

Settles what [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) leaves to Stage 5's
step 5, and gives [D-56](0056-what-a-workload-is-given-at-start.md)'s `DATABASE_CA_CERT_FILE` and
`EHOS_CA_FILE` their source. Makes cert-manager a prerequisite of every installation, where
[D-45](0045-local-cluster-serves-ehos-over-tls.md) needed it on the local cluster only.

## Context and problem statement

A workload verifies its database's certificate against the instance's CA
([D-30](0030-distribution-chart-waits-and-encrypts.md)), and, where the installation's CA is its
own, EHOS's address against that CA (D-45). A pod can mount only what is in its own namespace, so
both certificates have to be copied into every environment's namespace, `ehos-env-<name>`, and
kept there when they change.

Left to itself, CloudNativePG makes one CA per instance and keeps it in one Secret,
`<instance>-ca` in `ehos-data`, with `ca.crt` and `ca.key`. The same CA verifies client
certificates: on the local cluster `status.certificates.clientCASecret` is `shared-ca` too, and
CloudNativePG's own `pg_hba` rules, ahead of any the chart writes, admit `streaming_replica` by
certificate from any address, to `replication` and to `postgres`. Whoever holds `ca.key` can
therefore sign a `streaming_replica` certificate and replicate the whole instance, every
application's schema included, from any pod that reaches 5432. Reading `ca.crt` through the API
means reading the Secret, key included. So nothing EHOS runs, and nothing that copies for it, may
read a Secret in `ehos-data`: D-55 gives the operator no right to, and this record keeps it so for
whatever makes the copy. CloudNativePG also renews its own CA, whose certificate lasts three
months on the local cluster, and a copy that lags a renewal fails every connection verified
against it.

On the local cluster, `test/apps/ledger/deploy/ledger.yaml` is given EHOS's CA as the ConfigMap
`ehos-ca`, which `mix ehos.cluster` writes from `_build/k3d/ca.crt`, by hand. That does not scale
to environments the operator makes.

## Decision drivers

1. Nothing reads a Secret in `ehos-data` but the controllers that must write there, CloudNativePG
   and whatever issues its certificates: the client CA's key there gives every instance's data
   (D-54, D-55).
2. Neither of EHOS's service accounts reads a Secret that holds a CA's key (D-45, D-55).
3. A certificate that is renewed reaches every environment before it is used, with nobody acting.
4. Standard, maintained tools before anything EHOS writes (`CONTRIBUTING.md`).
5. One mechanism for both certificates, since D-56 mounts both the same way.
6. As few prerequisites for an installation as the drivers above allow.

## Considered options

1. **trust-manager alone, with `ehos-data` as its trust namespace**, copying `ca.crt` from each
   instance's own CA Secret.
2. **cert-manager issues the server certificates, trust-manager copies the CA's certificate**: a
   `ClusterIssuer` whose CA's key lives in cert-manager's namespace signs a `Certificate` per
   instance in `ehos-data`, which CloudNativePG is given as `serverTLSSecret` and
   `serverCASecret`; trust-manager, with its default trust namespace, copies the CA's certificate.
3. **CA certificates the chart makes**: Helm's `genCA` and `genSignedCert`, the CA's key kept in
   `ehos-system`, the CA's certificate in a ConfigMap the operator copies.
4. **ClusterTrustBundle**, Kubernetes' own, mounted with a `clusterTrustBundle` projected volume.

## Decision outcome

Chosen option: **"cert-manager issues the server certificates, trust-manager copies the CA's
certificate"**, because it keeps the copy's reader, trust-manager, out of `ehos-data`, keeps the
key a workload's trust rests on unchanged until a person rotates it, and has every copy made by a
maintained tool.

- **cert-manager and trust-manager are prerequisite releases**, as CloudNativePG is (D-30), each
  pinned by the digest of its chart in `mix ehos.cluster up`. trust-manager keeps its default
  trust namespace, cert-manager's own, with Secret targets off, so it writes ConfigMaps only.
- **One CA for the data resources**, a `Certificate` with `isCA: true` in cert-manager's namespace,
  valid for ten years, with `privateKey.rotationPolicy: Never`, and a `ClusterIssuer` `ehos-data`
  that signs with it. The chart writes them. cert-manager renews the CA's certificate at two
  thirds of its life, and since the key stays, a server certificate signed before verifies
  against the renewed one too; a new key is a rotation, below.
- **Each instance's server certificate** is a `Certificate` in `ehos-data` issued by `ehos-data`,
  for each of the instance's Services (`<instance>-rw`, `-ro` and `-r`) in all four of its forms:
  the bare name, `.ehos-data`, `.ehos-data.svc` and `.ehos-data.svc.cluster.local`, as
  CloudNativePG's own certificate does. cert-manager renews it. CloudNativePG is given it as
  `serverTLSSecret`, and the same Secret, whose `ca.crt` is the CA's certificate, as
  `serverCASecret`. CloudNativePG keeps its own client CA in `<instance>-ca`, which trust-manager
  never reads.
- **An admission policy** lets a `Certificate` or a `CertificateRequest` name the `ClusterIssuer`
  `ehos-data` (`kind: ClusterIssuer`, group `cert-manager.io`) only in `ehos-data`, and refuses a
  Kubernetes `CertificateSigningRequest` for the signer `clusterissuers.cert-manager.io/ehos-data`
  from anyone. cert-manager signs a `CertificateRequest` its default approver approves, which is
  every one, so a policy on `Certificate` alone would leave any namespace a way to a certificate
  the workloads trust for a database.
- **A workload connects with `channel_binding=require`** (D-56's `DATABASE_URL`, step 6), so a
  certificate for the database's name, however obtained, cannot relay its SCRAM login to the real
  server.
- **One `Bundle`, `ehos-data-ca`**, from the key `ca.crt` of the CA's Secret, to the key `ca.crt`
  of a ConfigMap of that name in every namespace labelled `app.kubernetes.io/managed-by:
  ehos-operator`, which only the operator may set. Every instance's certificate verifies against
  it.
- **One `Bundle`, `ehos-ca`, for EHOS's CA**, from a chart value holding its certificate in PEM
  (`environments.caCertificate`), which is not secret. It is written only when the value is set:
  an installation whose address a public CA certifies gives workloads no `EHOS_CA_FILE`, and they
  trust the image's store (D-56). The local cluster sets it from `_build/k3d/ca.crt`.
- **A workload mounts both ConfigMaps**; the operator names them in the workload's spec (step 6),
  and reads and writes neither.

### Consequences

- Good, because trust-manager, which copies into every environment, reads no Secret in
  `ehos-data`: the client CA's key and the roles' passwords are read only by the two controllers
  that write there.
- Good, because the key workloads trust stays while cert-manager renews the certificates, so no
  renewal breaks what a workload verifies against: CloudNativePG's own CA, of three months, would
  have, and a lagging copy would have failed connections.
- Good, because the operator's rights stay as D-55 wrote them.
- Bad, because cert-manager becomes a prerequisite of every installation, not of the local cluster
  only, and so does trust-manager: two releases with their own upgrades.
- Bad, because cert-manager's controller may read Secrets in every namespace, as its chart grants
  by default, since it writes certificates there: `ehos-data`'s client CA key among them, which
  gives every instance's data. It is trusted as CloudNativePG is. Mitigation: none beyond that
  trust, which every installation running cert-manager already gives it; the operator's
  confinement is unchanged.
- Bad, because cert-manager and trust-manager read the Secrets in cert-manager's namespace, the
  data CA's key among them. Its holder, on the network path, can present a certificate for a
  database; `channel_binding=require` keeps it from relaying a workload's login, so it learns no
  data. Mitigation: the key is in no namespace EHOS or an application runs in.
- Bad, because rotating the data CA, once in ten years or after a compromise, is a person's work:
  the new CA's certificate is added to the Bundle beside the old one, the server certificates are
  reissued, then the old one is removed. The chart documents it.
- Bad, because a `ClusterIssuer` can be named from any namespace; only the admission policy keeps
  it to `ehos-data`, over `Certificate`, `CertificateRequest` and `CertificateSigningRequest`, and
  a cluster test fails without each.
- Bad, because trust-manager's `Bundle` API is `v1alpha1`: trust-manager is introducing a
  `ClusterBundle` in another group, and EHOS's objects will move to it when it is released.
- Neutral: the certificates are public, and a person who may label a namespace as an environment's
  would make it receive them; the label is the operator's alone (step 5a).

### Confirmation

Cluster tests in step 5b:

- an environment's namespace holds `ehos-data-ca` with the CA's certificate and nothing else, and
  `ehos-ca` when the chart names EHOS's CA;
- a workload's connection to its database verifies the server's certificate against the mounted
  file (`sslmode=verify-full`);
- a `Certificate` and a `CertificateRequest` naming the `ClusterIssuer` `ehos-data` outside
  `ehos-data` are refused, and so is a `CertificateSigningRequest` for its signer;
- a workload's connection without channel binding is refused by its own configuration;
- the operator's service account is refused `get` on every Secret in `ehos-data` (D-55), and
  trust-manager's has no right to read one there.

## Pros and cons of the options

### trust-manager alone, with ehos-data as its trust namespace

- Good, because it is one prerequisite and follows CloudNativePG's renewals.
- Bad, because trust-manager reads every Secret in its trust namespace, the client CA's key among
  them, and with it could replicate every instance. The security review of step 5a found this; it
  was this record's first choice.
- Bad, because CloudNativePG renews its CA, every three months on the local cluster, and
  connections verified against a copy that has not caught up fail.
- Bad, because a trust-manager has one trust namespace, which an installation may need for its
  own bundles.

### cert-manager issues the server certificates, trust-manager copies the CA's certificate

- Good, because trust-manager reads nothing in `ehos-data`, and the key workloads trust is stable.
- Bad, because it is two prerequisites, cert-manager still reads `ehos-data`'s Secrets, and a
  `ClusterIssuer` needs an admission policy to stay in `ehos-data`.

### CA certificates the chart makes

- Good, because it adds no prerequisite, and the operator copies a ConfigMap, which is not secret.
- Bad, because Helm renews nothing: server certificates last until someone reissues them, and a
  chart that keeps them across upgrades needs `lookup`, which renderers such as Argo CD do not
  run, as for the signing keys.
- Bad, because the copy is code EHOS writes and keeps, which trust-manager already is.

### ClusterTrustBundle

- Good, because it is Kubernetes' own and needs no copy per namespace.
- Bad, because the projection is GA only from Kubernetes 1.37, and the local cluster runs 1.36.4,
  where it needs feature gates and an API the API server does not serve by default.
- Bad, because something must still write the certificate into it.

## More information

- trust-manager v0.25.0, released on 11 September 2026: `Bundle` sources (`secret` with a `key`,
  `inLine`), a `configMap` target and a `namespaceSelector`; its chart's `app.trust.namespace` is
  `cert-manager` by default.
- CloudNativePG 1.30, "Certificates": `serverTLSSecret` and `serverCASecret` may be given, the
  latter holding `ca.crt` alone; CloudNativePG then still manages the client CA. Its fixed
  `pg_hba` rules admit `streaming_replica` by certificate.
- The findings that changed this record, in the pre-PR reviews of step 5a on 30 September 2026:
  `shared`'s client CA is `shared-ca` (first round); cert-manager signs a `CertificateRequest` as
  well as a `Certificate`, reads Secrets in every namespace, renews a CA with a new key unless told
  not to, and a server certificate lets a relay log in without channel binding (second round).
- Revisit when the installation runs on Kubernetes 1.37 or later, where a ClusterTrustBundle could
  replace the copies, or when trust-manager's `ClusterBundle` is released.
