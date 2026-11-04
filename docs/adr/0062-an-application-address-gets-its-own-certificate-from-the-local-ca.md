---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [cert-manager v1.21 ingress-shim and ClusterIssuer, CoreDNS 1.14.6 rewrite plugin on the local cluster, D-59's data CA]
---

# D-62 · On the local cluster, each application's address gets a certificate of its own from the cluster's CA, through a `ClusterIssuer` an admission policy confines to EHOS's namespaces and their names, and CoreDNS gives pods every name under `ehos.localhost`

*Amended by [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)
(accepted, 4 November 2026, not built yet):* on an installation with public certificates,
each address's certificate comes from Let's Encrypt by HTTP-01, workloads are given Let's Encrypt's
root certificates in place of the installation's CA, and that CA is no longer made. The policy on
`ehos-system` admits the DNS-01 issuer for the console's host, and the host a move goes to.
CoreDNS's rewrite leaves out `_acme-challenge.<host>` and the names under `_acme-dns.<host>`.

*Amended by [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)
(accepted, 4 November 2026, not built yet):* a mapped domain's certificate comes from the same ACME
issuer, beside the addresses'.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* an address's certificate is issued in `ehos-addresses`, and the authority's policy ties its name
to its environment by label rather than by namespace.

Clarifies [D-45](0045-local-cluster-serves-ehos-over-tls.md) for the addresses
[D-55](0055-operator-realises-environments-and-deployments.md) gives applications, as Stage 5's plan
asks in step 6. D-45 stays in force for the console.

## Context and problem statement

D-55 gives each public entry of a deployment an `Ingress` with one host:
`<application>.<environment>.ehos.localhost` for the entry `web`, and
`<application>-<entry>.<environment>.ehos.localhost` for any other. It left two things to this step,
as clarifications of D-45.

**The certificate.** D-45 made the local cluster's CA, and its `Issuer`, namespaced in `ehos-system`,
so that only that namespace can obtain a certificate from it. An `Ingress` in `ehos-env-production`
cannot use a namespaced issuer of another namespace. Whatever replaces it must keep the CA's key out
of every namespace the operator can read (D-55), and must not let anything but EHOS obtain a
certificate the cluster's clients trust, above all not one for `ehos.localhost`, the console's name.

**The name inside the cluster.** D-45's CoreDNS rule rewrites the exact name `ehos.localhost` to
Traefik. A pod asking for `ledger.production.ehos.localhost`, a cluster test or another
application, gets no answer from the cluster's DNS.

Two facts shape the options:

- The operator's policy `ehos-operator-writes` already holds an `Ingress` to one host,
  `<its name>.<its environment>.ehos.localhost`, and every host in its `tls` to that one. A wildcard
  in `tls` is refused today.
- A cert-manager `ClusterIssuer` reads its CA from cert-manager's own namespace (the controller's
  `--cluster-resource-namespace`, `cert-manager` on the local cluster), which neither of EHOS's
  service accounts can read. D-59 keeps the data resources' CA there already.

## Decision drivers

1. The CA's key never reaches a namespace the operator or the governance plane can read (D-45,
   D-55).
2. Nothing outside EHOS's namespaces obtains a certificate from the CA, and an environment's
   namespace obtains one only for its own environment's names. The console's name stays
   `ehos-system`'s.
3. One CA that clients trust: `_build/k3d/ca.crt`, the `ehos-ca` ConfigMap (D-59) and a developer's
   trust store stay one file.
4. The chart knows nothing about cert-manager (D-45): how an installation certifies its addresses is
   the installer's choice, given to the chart as values.
5. The operator gains no new kind of object to write.

## Considered options

1. **The cluster's CA moves to cert-manager's namespace behind one `ClusterIssuer`, confined by an
   admission policy; each `Ingress` gets its own certificate through cert-manager's ingress-shim.**
2. **A second CA for applications**, in cert-manager's namespace behind a `ClusterIssuer`, beside
   D-45's namespaced one for the console.
3. **One wildcard certificate per environment**, `*.<environment>.ehos.localhost`, which the
   operator requests with a `Certificate` in the environment's namespace, and every `Ingress` there
   names.
4. **Traefik's default certificate**: a `TLSStore` in `kube-system` holding one wildcard per
   environment.

## Decision outcome

Chosen option: **option 1**, because it is the only one that keeps one CA for every client, gives the
operator no new right, and needs no change to the rule already holding an `Ingress` to its one host.

**The certificate.**

- `deploy/k3d/local-ca.yaml` makes the CA in cert-manager's namespace, from a self-signed `Issuer`
  there, with D-45's name constraint (`ehos.localhost` and the names under it) and a key that
  renewal keeps, as D-59's is. The `ClusterIssuer` `ehos-local-ca` signs from it. The namespaced
  `Issuer`s in `ehos-system` go.
- The console's `Ingress` names it with `cert-manager.io/cluster-issuer: ehos-local-ca`, which
  `mix ehos.cluster deploy` sets through `governance.ingress.annotations`, as D-45 first wrote it.
- The chart gains `environments.ingress`: the `className`, the `annotations` and whether to ask for
  `tls`. The operator gives every `Ingress` it makes exactly those, and, with `tls`, one entry for its
  one host with the Secret `ehos-tls-<its name>`. The operator's policy holds each `Ingress` to those
  values (follow-up #64). `mix ehos.cluster deploy` sets `cert-manager.io/cluster-issuer:
  ehos-local-ca` there too.
- cert-manager's ingress-shim then makes a `Certificate` in the environment's namespace for that
  host, and the Secret the certificate lands in. So each address has its own certificate and key,
  and one application's key certifies no other's.
- **The admission policy** `ehos-local-ca`, in `deploy/k3d/local-ca.yaml`, matches every requester:
  - a `Certificate` naming the `ClusterIssuer` is admitted in `ehos-system` only for
    `ehos.localhost`, and in an environment's namespace, `ehos-env-<environment>` labelled
    managed-by `ehos-operator` and as that environment's, only for names of the form
    `<label>.<environment>.ehos.localhost`; it is never a CA, and carries no IP address, URI, email
    address or literal subject;
  - a `CertificateRequest` naming it is admitted only in those namespaces, and only from
    cert-manager's own controller, which makes it from a `Certificate` the rule above checked. Its
    CSR, which CEL cannot read, is not: cert-manager's roles let anyone who may edit a namespace
    create a request, and its approver approves every one;
  - a Kubernetes `CertificateSigningRequest` for its signer is refused, as D-59 refuses one for the
    data CA.

**The name.** `deploy/k3d/coredns-custom.yaml`'s rule becomes a pattern: `ehos.localhost` and every
name under it are rewritten to Traefik, and the answer back to the name that was asked:

```text
rewrite stop name regex ^(.+\.)?ehos\.localhost\.$ traefik.kube-system.svc.cluster.local. answer auto
```

On the local cluster's CoreDNS 1.14.6, a pod resolved `ehos.localhost`,
`ledger.production.ehos.localhost` and `ledger-api.production.ehos.localhost` to Traefik's address
under the names it asked, while `evilehos.localhost` and `ehos.localhost.example.com` were not
rewritten.

### Consequences

- Good, because every client keeps one CA: the cluster tests, EHOS's own `ehos-ca` bundle, which
  already reaches every environment, and a developer who chose to trust it.
- Good, because the operator writes only `Ingress`es, as D-55 says, and the policy it is already held
  by bounds every name cert-manager will certify for it.
- Good, because a certificate per host means an application's key, in its namespace, certifies only
  its own address.
- Good, because the chart stays free of cert-manager: another installation gives
  `environments.ingress` its own issuer's annotation, or none and a default certificate in its
  ingress controller.
- Bad, because the CA's key now sits in cert-manager's namespace, which trust-manager and
  cert-manager can read, as the data CA's already does (D-59). Neither of EHOS's accounts can.
- Bad, because a `ClusterIssuer` is usable from any namespace unless the policy refuses it. The
  policy is one more object whose absence widens what can be certified; a cluster test fails
  without it.
- Bad, because a request is trusted by who makes it, cert-manager's controller, not by what its CSR
  names: a compromised controller could have any name under `ehos.localhost` signed. It holds the
  CA's key already.
- Bad, because the CA changes: a cluster made before this change gets a new CA on its next
  `mix ehos.cluster up`, and a developer who trusted the old one trusts the new file again.
- Bad, because one certificate per host is issued per application and entry, which on a large
  installation is many more than one per environment. Locally it is a handful.
- Neutral: `*.ehos.localhost` means Traefik inside the cluster, which widens D-45's one exact name to
  the names EHOS gives. RFC 6761 still has them loop back on the developer's machine, where Traefik
  listens on 443.

### Confirmation

- Cluster tests, each seen to fail with its rule removed:
  - a `Certificate` from `ehos-local-ca` is refused in `default`, in an environment's namespace for
    `ehos.localhost` or for another environment's name, and as a CA; one for the namespace's own
    environment is admitted;
  - a `CertificateSigningRequest` for the issuer's signer is refused;
  - a deployed application's address answers over TLS with a certificate for its host that verifies
    against `_build/k3d/ca.crt`, from the developer's machine and from a pod in another namespace.
- helm-unittest: an `Ingress` the chart's settings describe, and the operator's policy refusing an
  `Ingress` with another class or other annotations.

## Pros and cons of the options

### The CA behind one confined `ClusterIssuer`, a certificate per `Ingress`

- Good, because of one CA, no new right for the operator, and the existing rule on hosts.
- Bad, because the CA moves, and its confinement is a policy rather than a namespace.

### A second CA for applications

- Good, because D-45's issuer for the console stays as it is.
- Bad, because every client then trusts two CAs, and name constraints cannot keep the second from
  signing `ehos.localhost`: the console's name is the parent of the applications'. It needs the same
  policy as option 1 to be safe, and gives nothing for the second file.

### One wildcard per environment

- Good, because it is one certificate per environment.
- Bad, because the operator would write cert-manager's `Certificate`, so the chart would know
  cert-manager, and the `Ingress` rule would have to admit a wildcard in `tls`.
- Bad, because one key would certify every application in the environment.

### Traefik's default certificate

- Good, because no `Ingress` names a certificate at all.
- Bad, because it is Traefik's alone, and a wildcard per environment would have to be written in
  `kube-system` whenever an environment is created, outside every namespace the operator may write.

## More information

- cert-manager's ingress-shim makes a `Certificate` named after each `tls` entry's `secretName` for
  an `Ingress` annotated with `cert-manager.io/cluster-issuer`, in the `Ingress`'s namespace, with the
  entry's hosts as its names.
- Revisit when an installation is exposed outside the local cluster ([G-19](../ADR.md#g-19)): a
  public CA through ACME is then the installer's choice of `environments.ingress`, and this record's
  policy is the local cluster's alone.
