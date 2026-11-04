---
status: accepted
date: 2026-09-27
decision-makers: [Emil]
consulted: [eh_os_contract_auth as merged, k3s v1.36.4 CoreDNS manifest, cert-manager v1.21.2]
---

# D-45 · The local cluster serves EHOS at `https://ehos.localhost`, with a certificate from cert-manager and a CA of the cluster's own, under the same name from inside the cluster

*Amended by [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)
(accepted, 4 November 2026, not built yet):* an installation with public certificates serves the
console's address under a certificate from Let's Encrypt, which cert-manager proves by DNS-01
through acme-dns in the installation, in place of the installation's CA.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* the console's TLS no longer ends at an Ingress through k3s's bundled Traefik: a Traefik EHOS
installs in `ehos-ingress` passes the console's address through by SNI, and the governance plane
ends TLS itself and sends the redirect and HSTS from its own listener; the name rewrite points at
that Traefik.

Clarified by [D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) for
applications' addresses: the CA moves behind a `ClusterIssuer` an admission policy confines, and
CoreDNS gives pods every name under `ehos.localhost`.

Amends [D-27](0027-local-toolchain-and-cluster.md) on the local cluster's address. Adds an optional
TLS section to the chart's Ingress ([D-30](0030-distribution-chart-waits-and-encrypts.md)).

## Context and problem statement

Stage 4 closes when an application built on `ehos-contract` accepts a credential that carries a
capability and refuses one that does not, while EHOS is stopped
([ROADMAP.md](../ROADMAP.md#stage-4--identity-and-the-console), FM-19, FM-21). Step 8 of
[the plan](https://github.com/EmpoweredHouse/eh-os/blob/139c4ea/docs/plans/stage-4-identity-and-console.md#8--the-closing-test--fm-16-fm-19-fm-21-p-6) runs that application
beside EHOS on k3d, and the user chose on 27 September 2026 to run it the way a production
application runs: in the cluster, fetching EHOS's keys over TLS from the issuer's own address.

Today the local cluster cannot serve that:

- EHOS answers on `http://ehos.localhost:8080`, and that is also its `iss`
  (`Ehos.Dev.Cluster`, `config/runtime.exs`);
- `eh_os_contract_auth` fetches the key set over `https` only. Plain `http` is allowed for the
  hosts `localhost`, `127.0.0.1` and `::1` exactly (`lib/eh_os_contract/auth.ex` in its
  repository). `ehos.localhost` is none of them, so an application configured with EHOS's issuer
  refuses to boot. That refusal is right: the TLS certificate of the issuer's URL is the trust
  anchor for every credential ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md),
  [D-44](0044-issuer-publishes-credential-metadata.md));
- inside a pod `ehos.localhost` does not reach EHOS at all. Where it resolves, it resolves to the
  pod's own loopback;
- the chart's Ingress has no `tls` section. A production install terminates TLS in front of it or
  adds the section through a patch.

So the local cluster needs a certificate for EHOS's name, a CA an application can be told to trust,
and a name that means the same thing on the developer's machine and inside the cluster.

## Decision drivers

1. The closing test exercises the production path: the application configures only the issuer and
   its audience, fetches `<issuer>/.well-known/jwks.json` over verified TLS, and follows no
   override and no redirect.
2. One URL everywhere. The `iss` in a credential, the console's links, the address the tests call
   and the address the application fetches from are the same string.
3. Nothing on the developer's machine changes without them doing it: no edit to `/etc/hosts`, no
   CA added to the system's trust store behind their back.
4. The same in CI's `Cluster` job as locally, with every tool and chart pinned
   ([D-27](0027-local-toolchain-and-cluster.md)).
5. The chart stays free of cluster prerequisites it does not need in production: cert-manager is a
   prerequisite of the local cluster, as CloudNativePG is of the chart
   ([D-30](0030-distribution-chart-waits-and-encrypts.md)).
6. A standard tool for each part, not scripts of our own.

## Considered options

Where the certificate comes from:

1. **cert-manager in the cluster, with a CA of its own.** A self-signed `ClusterIssuer` issues a CA
   certificate, a CA `ClusterIssuer` signs from it, and the Ingress asks for EHOS's certificate
   through cert-manager's Ingress annotation. This is cert-manager's documented bootstrap of a CA
   issuer.
2. **mkcert on the developer's machine.** `mkcert -install` adds a local CA to the system's and the
   browsers' trust stores, and the tooling loads a certificate it issues into a TLS Secret.
3. **Traefik's default certificate.** Traefik serves a self-signed certificate for any host it has
   none for.

How the name reaches EHOS from inside the cluster:

1. **A CoreDNS rewrite through k3s's `coredns-custom` ConfigMap.** k3s's CoreDNS imports
   `/etc/coredns/custom/*.override` into its server block from that ConfigMap (the k3s v1.36.4
   manifest, `manifests/coredns.yaml`). One entry rewrites `ehos.localhost` to Traefik's Service.
2. **`hostAliases` on each application pod**, pointing `ehos.localhost` at Traefik's ClusterIP.
3. **A public wildcard DNS name** such as `ehos.127.0.0.1.sslip.io`.
4. **The Service's cluster name as the issuer**, `ehos-governance.ehos-system.svc`.

Which port:

1. **443 on the host**, so the URL carries no port: `https://ehos.localhost`.
2. **8443 on the host, and 8443 on Traefik's Service too**, through a `HelmChartConfig` for the
   Traefik k3s bundles, so that `https://ehos.localhost:8443` also works inside the cluster.

## Decision outcome

Chosen: **cert-manager with a CA of the cluster's own, a CoreDNS rewrite, and port 443**, because
together they make `https://ehos.localhost` one address that verifies the same way from the
developer's machine, from CI and from a pod, and they change nothing outside the cluster.

**The certificate.**

- `mix ehos.cluster up` installs cert-manager from its chart, pinned like CloudNativePG
  (`https://charts.jetstack.io`, v1.21.2 on 27 September 2026, re-checked when added), and waits
  for it.
- It applies three objects kept in `deploy/k3d/`:
  - a self-signed `ClusterIssuer`;
  - a `Certificate` with `isCA: true`, whose Secret holds the CA;
  - a `ClusterIssuer` named `ehos-local-ca` that signs from that Secret.
- The chart gains `governance.ingress.tls.secretName`. When it is set, the Ingress has a `tls`
  section for `governance.host` with that Secret. When it is empty or missing, the Ingress is as
  today. `mix ehos.cluster deploy` sets it, and sets the annotation
  `cert-manager.io/cluster-issuer: ehos-local-ca` through the existing
  `governance.ingress.annotations`. The chart itself knows nothing about cert-manager.
- The CA's key never leaves its Secret, and it is deleted with the cluster.

**The name.** `mix ehos.cluster up` writes the ConfigMap `coredns-custom` in `kube-system` with one
`ehos.override` entry: a rule of CoreDNS's `rewrite` plugin from the exact name `ehos.localhost` to
`traefik.kube-system.svc.cluster.local`, with the answer rewritten back to the name that was asked,
since a resolver may drop an answer under another name. A pod that asks for `ehos.localhost` gets
Traefik's address, and Traefik routes by the Ingress's host rule, as it does for the developer's
machine. On the developer's machine `ehos.localhost`
resolves to loopback, as it does today.

**The port.** k3d's load balancer publishes `443:443`, and the `8080:80` mapping is removed. The
URL is `https://ehos.localhost` on the machine and in the cluster, and the chart's defaults for
`governance.url` (`https`, 443) are what k3d runs. The overrides `governance.url.scheme=http` and
`governance.url.port` go away. `mix ehos.cluster up` already refuses to start when one of its
ports is taken, and it says which.

**The CA, where it is needed.** Only the CA's certificate, never its key:

- `mix ehos.cluster up` writes it to `_build/k3d/ca.crt`. The cluster tests verify EHOS against
  it, with `ehos.localhost` as the server name;
- the application of step 8 gets it as a ConfigMap in its own namespace, created by the tooling
  from the same file, mounted read-only, and named to the package through
  `req_options: [connect_options: [transport_opts: [cacertfile: …]]]`. That is exactly how a
  production application behind an internal CA is configured, as the package's README describes;
- a developer who wants the browser to trust the console can add that file to their trust store
  themselves. `DEVELOPMENT.md` says how. Nothing does it for them.

**What changes with it.** `deploy/k3d/ehos.yaml`, `Ehos.Dev.Cluster` and `mix ehos.cluster`,
`Ehos.ClusterCase` and the cluster tests, which call `https://ehos.localhost` with the CA, the
`Cluster` job, `DEVELOPMENT.md`, and the README's status line. The chart gains one value and its
helm-unittest cases.

### Consequences

- Good, because the closing test runs the integration a production application runs: `https`, the
  issuer's own URL, a certificate verified against a named CA, and no `jwks_url`.
- Good, because one string is the issuer everywhere, which D-44's rule that `jwks_uri` is on the
  issuer's origin needs anyway.
- Good, because the chart gains a standard Ingress field that a production install without a TLS
  terminator in front needs as well.
- Good, because the local cluster now matches the chart's defaults instead of overriding them.
- Bad, because port 443 must be free on the developer's machine. A local web server or another
  cluster that holds it stops `up`. Mitigated by the existing port check, which names the port.
  Option 2 for the port is the fallback if this proves common.
- Bad, because the browser warns about the console's certificate until the developer trusts the
  CA, and that CA changes every time the cluster is recreated.
- Bad, because `ehos.localhost` means Traefik inside the cluster, where RFC 6761 expects
  `.localhost` to mean loopback. Only the local cluster does this, and the rewrite is one exact name.
- Bad, because `up` installs one more chart and waits for it, which costs about a minute locally
  and in CI.
- Bad, because cluster tests that call `http://127.0.0.1:8080` with a `Host` header have to move to
  TLS with a server name. That is a change to every cluster test, made once, in `Ehos.ClusterCase`.
- Neutral: `mix ehos.cluster up` on a cluster created before this change keeps it. The new mapping
  needs `mix ehos.cluster down` first, and `DEVELOPMENT.md` says so.

### Confirmation

Cluster tests, written with the change:

- EHOS answers `https://ehos.localhost/.well-known/jwks.json` with a certificate for
  `ehos.localhost` that verifies against `_build/k3d/ca.crt`, and the same request without that CA
  fails verification. The failure is the control;
- from a pod in another namespace, with the CA mounted from its ConfigMap, the same URL verifies.
  Without the CA it fails. This proves the name and the trust together, where the application of
  step 8 will run;
- a credential issued by the console names `https://ehos.localhost` as `iss`;
- nothing answers on port 8080.

helm-unittest: the Ingress has a `tls` section only when `governance.ingress.tls.secretName` is set,
and a missing value renders the Ingress of today.

## Pros and cons of the options

### cert-manager with a CA of its own

- Good, because it is the standard tool for certificates in Kubernetes, and what a production
  install is likely to run.
- Good, because the CA's key stays in the cluster and dies with it.
- Good, because it renews what it issues, so a long-lived local cluster does not expire.
- Bad, because it is one more chart to pin, install and wait for.

### mkcert

- Good, because the browser trusts the console at once.
- Bad, because `mkcert -install` changes the machine's trust store. Every site the developer visits
  can then be impersonated by whoever reads the CA's key from their home directory, and that is a
  change to the machine this project should not make or ask for.
- Bad, because CI would need it too, and the certificate would have to be loaded into the cluster
  by our own code and renewed by hand.

### Traefik's default certificate

- Good, because it needs nothing.
- Bad, because it is issued for no name and by no CA an application could be told to trust. The
  only way to use it is to turn verification off, which the package refuses to do and should.

### A CoreDNS rewrite

- Good, because k3s supports it through a documented ConfigMap, and one entry covers every pod.
- Bad, because it bends `.localhost` inside the cluster.

### `hostAliases` on each pod

- Good, because it touches nothing cluster-wide.
- Bad, because every pod that needs EHOS must carry it, with Traefik's ClusterIP, which changes
  when the cluster is recreated.

### A public wildcard DNS name

- Good, because every resolver understands it.
- Bad, because the name resolves to `127.0.0.1`, which inside a pod is the pod itself, so it does
  not solve the problem.
- Bad, because the cluster and every test would depend on a third party's DNS and on the network.

### The Service's name as the issuer

- Good, because it resolves in every pod without any rewrite.
- Bad, because the developer's machine cannot resolve it, so the console, its links and the cluster
  tests would need a second address, and the issuer would differ from the URL people use.

### Port 443

- Good, because the URL has no port, matches the chart's defaults, and is the same everywhere.
- Bad, because the port may be taken.

### Port 8443 on the host and on Traefik's Service

- Good, because an unprivileged, rarely used port is less likely to be taken.
- Bad, because it reconfigures the Traefik that k3s bundles through a `HelmChartConfig`, so the
  local cluster no longer runs Traefik as k3s ships it (D-27's second driver).

### Clarification, 27 September 2026, from the review of step 8a

Three details differ from the text above, and the decision does not:

- **The CA's issuers are namespaced**, `Issuer` objects in `ehos-system`, not `ClusterIssuer`s,
  and the Ingress names `cert-manager.io/issuer`. The CA's Secret is in `ehos-system` too, where
  neither of EHOS's service accounts may read Secrets. A `ClusterIssuer` would let any namespace
  obtain a certificate from the CA, and the CA may be trusted by the developer's browser.
- **The CA carries name constraints** permitting `ehos.localhost` only, which cert-manager v1.21
  applies by default. A key that leaked, or a certificate asked for another name, is then refused
  by every verifier that applies constraints to a trusted root.
- cert-manager's chart is pulled by the digest of its OCI artifact
  (`oci://quay.io/jetstack/charts/cert-manager@sha256:…`), not by version from its repository.

The same review found that TLS on the Ingress left plain HTTP served on Traefik's port 80, with a
session cookie not marked `Secure`. For every install, not only the local cluster:

- whenever the console's public address is HTTPS, the session cookie is `Secure` and the socket
  accepts that exact origin only;
- when TLS ends at EHOS's own Ingress (`governance.ingress.tls.secretName`, which sets
  `PHX_FORCE_SSL`), EHOS redirects plain HTTP to its own host and sends HSTS
  (`EhosWeb.Plugs.ForceSSL`). When TLS ends at a proxy in front, the Ingress sees plain HTTP and
  a redirect would loop, so that proxy redirects instead.

## More information

- k3s v1.36.4, `manifests/coredns.yaml`: `import /etc/coredns/custom/*.override`, from the
  `coredns-custom` ConfigMap (<https://docs.k3s.io/advanced#coredns-custom-configuration-imports>).
- cert-manager, "Bootstrapping CA issuers" (<https://cert-manager.io/docs/configuration/selfsigned/#bootstrapping-ca-issuers>),
  and its Ingress annotation `cert-manager.io/cluster-issuer`.
- `eh_os_contract_auth`, README, "Where the keys come from, and what to configure at integration":
  the certificate of the issuer's URL as the trust anchor, and `cacertfile` for an internal CA.
- Revisit if port 443 is found taken on developers' machines often enough to prefer 8443, or if a
  production install standardises on another certificate source that the local cluster should
  mirror.
