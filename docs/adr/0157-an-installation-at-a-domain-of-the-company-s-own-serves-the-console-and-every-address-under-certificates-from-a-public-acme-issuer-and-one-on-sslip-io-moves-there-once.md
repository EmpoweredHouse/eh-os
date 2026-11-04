---
status: proposed
date: 2026-11-04
decision-makers: [Emil]
---

# D-157 · An installation at a domain of the company's own serves the console and every address under certificates from a public ACME issuer, and one on sslip.io moves there once

Amends [D-45](0045-local-cluster-serves-ehos-over-tls.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md),
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
and [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md).

## Context and problem statement

An installation outside the local cluster answers at `ehos.<a-b-c-d>.sslip.io`, and every
application's address is under it, `<application>.<environment>.<the console's host>` (D-55). The
installation administrator can give the console another name today: `ehosctl install --host
ehos.client.example`, with a DNS record for the server, and `--host` moves an installation that
runs to a new name (D-124, `docs/INSTALLING.md`). What the name does not change is who signs the
certificates. The installation's own CA, constrained to the console's host, signs the console's
and every address's (D-45, D-62), and no browser trusts it.

That is what keeps a company from going live on EHOS:

- its people see a warning at every application, and at EHOS's sign-in, which is on the console's
  host (`/authorize`), so a mapped domain (D-155) under a public certificate still sends them to a
  page their browser warns about;
- its test environments, which come and go, cannot be under the company's domain with a mapping
  each, as D-155 says.

The first production installation asked for both on 4 November 2026.
[#248](https://github.com/EmpoweredHouse/eh-os/issues/248) holds the idea since Stage 10.

The console's certificate is the hard part. The governance plane ends the console's TLS itself, in
`ehos-system`, and the ingress controller passes it through unopened, so that Traefik holds no key
of the console (D-117). cert-manager makes an HTTP-01 solver, its pod and its Ingress, in the
namespace of the `Certificate`, and Traefik reads neither `ehos-system` nor its Secrets, on
purpose.

## Decision drivers

1. A company's people see no warning: not at an application, not at sign-in.
2. Traefik holds no key of the console, and reads no namespace that holds EHOS's own secrets
   (D-117).
3. Every environment, an ephemeral one included, is under the company's domain without a step per
   environment.
4. EHOS needs nothing from the company but DNS records: no DNS provider credentials.
5. A development installation on sslip.io moves to the company's domain once, by the installation
   administrator, without changing an application's code.

## Considered options

Who issues the console's certificate:

1. **The governance plane, by ACME HTTP-01**, answering the challenge on its own plain listener.
2. **cert-manager in `ehos-addresses`**, the governance plane reading the Secret from there.
3. **cert-manager in `ehos-system`**, with Traefik reading that namespace for the solver.
4. **ACME DNS-01** for the console alone.

How every application's address is certified:

1. **One certificate per address**, from the ACME `ClusterIssuer` of D-155, by HTTP-01.
2. **One wildcard certificate**, by DNS-01, with addresses flattened to one label
   (`ledger--production.<host>`), since a wildcard covers one label.

## Decision outcome

Chosen: **the governance plane issues the console's certificate by ACME HTTP-01**, because it is
the only option that keeps the console's key in the process that already holds it, and keeps
Traefik out of `ehos-system` (driver 2). Chosen: **one certificate per address**, because it needs
nothing from the company but a wildcard DNS record (driver 4) and reuses D-155's issuer; the
wildcard waits for the installation that reaches its limits.

**When.** An installation has public certificates when the installation administrator says so at
install or upgrade, with a host of the company's own: `ehosctl install --host ehos.client.example
--public-certificates`. An installation on sslip.io keeps its own CA: it is a trial, and its
addresses share one public registered domain with everyone's. The installer refuses the option
until `<host>` and a name under it, one it makes up, resolve to the server's address, and says
which records to create:

```text
ehos.client.example     A  203.0.113.10
*.ehos.client.example   A  203.0.113.10
```

**The console's certificate.** The governance plane is the ACME client for its own host. It
answers the HTTP-01 challenge on the plain listener that port 80 of the console's host already
reaches (D-117), and keeps the certificate's key where it keeps the one it serves today; the key
never leaves the governance plane. It reaches Let's Encrypt through its proxy, which admits that one
host more (D-125). It renews at two thirds of the certificate's lifetime and reads the new one
without a restart, as `EhosWeb.TLSCertificate` does. With more than one replica, one orders and the
others read what it stored. An Elixir ACME client is preferred to one of EHOS's own: `site_encrypt`
0.7.0 (hex.pm, 5 December 2025) is the candidate, and whether it stores its account and certificate
where EHOS needs them, across restarts, is the plan's first check.

**Every address's certificate.** The canonical addresses get the annotations of
`environments.ingress` with the ACME `ClusterIssuer` of D-155 in place of the installation's CA,
and D-155's admission rule for a `Certificate` naming that issuer admits names under the console's
host, as it admits names under an allowed domain. The solver, its policies, its network rules and
the port-80 route are D-155's, built once for both. The chart's `environments.ehosCa` turns off, so
workloads are given no installation CA and verify EHOS and each other against the system's roots.

**What the installation's CA still signs.** Nothing that a browser or a workload reaches by a public
name: it is no longer made for the console's host. The data authority, OpenBao's and
CloudNativePG's are unchanged (D-59).

**Inside the cluster.** CoreDNS's rewrite (D-62) still sends every name under the console's host to
Traefik, so pods do not reach their own installation through the internet.

**Moving an installation from sslip.io.** The installation administrator runs `ehosctl install
--host ehos.client.example --public-certificates` on the installation that runs, once the records
resolve. It is D-124's move of the host, with the certificates changing too:

- the issuer every credential names changes with the host, so EHOS refuses the credentials it
  issued before, and each person signs in again; an application signed in before refuses EHOS's
  new credentials until it has the new issuer;
- the operator gives each workload the new `EHOS_ISSUER` and `EHOS_SIGN_IN_APPLICATIONS`, and no
  `EHOS_CA_FILE`, so every workload rolls out once, without a change to its code;
- every address changes, and the old ones stop answering: links, bookmarks and pipelines'
  `EHOSCTL_URL` are given the new ones, and `EHOSCTL_CA_FILE` is no longer needed;
- the guide says, before the move, what to tell whom, as it does for D-124's.

A move back to sslip.io is the same move, with the installation's CA made again.

### Consequences

- Good, because a company's people use EHOS and its applications at the company's domain, sign-in
  included, with no warning and no CA to install.
- Good, because every environment, ephemeral or not, is under the company's domain from two DNS
  records, and D-155's mappings can point at the console's host by `CNAME`.
- Good, because Traefik still holds no key of the console and reads no namespace of EHOS's own.
- Bad, because the governance plane becomes an ACME client: a library, an account key and its
  storage, a renewal loop and one more host through its proxy. A renewal that fails is shown in the
  console and reported by `ehosctl`; the certificate still has a third of its lifetime.
- Bad, because every address of every environment is a certificate of its own, within Let's
  Encrypt's limits: 300 new orders per account in 3 hours, and 50 certificates per registered
  domain in a week, shared with the company's other certificates under it. A company that opens
  many pull requests a day, each an ephemeral environment with several public entries, reaches
  it. Then the wildcard is revisited.
- Bad, because every name, ephemeral environments' included, is in the public Certificate
  Transparency logs: the names of applications and of branches the company may not want public.
- Bad, because the move from sslip.io signs everyone out, rolls every workload out once, and breaks
  every old link. It is meant once, before the company's people use the installation.
- Bad, because HTTP-01 needs port 80 open, which the server modules open already, and DNS that the
  company keeps pointed at the server; a record changed later stops renewals, and the console says
  so.
- Neutral: a workload verifies EHOS against the system's roots, which eh_os_contract_auth does when
  it is given no CA (`EhOsContract.Auth.Workload`), so its image must carry them. Phoenix's release
  image installs `ca-certificates`; an image without them fails to reach EHOS, and its logs say so.

### Confirmation

What must be written, since no test holds it yet:

- the installer's tests refuse `--public-certificates` with a host under sslip.io, and before the
  host and a name under it resolve to the server;
- a cluster test against a Pebble ACME server installs with public certificates, and sees the
  console and an application's address served under Pebble's chain, an application's workload
  verify EHOS without `EHOS_CA_FILE`, and the console's certificate renewed without a restart;
- the same test moves an installation from its own CA to public certificates and another host, sees
  each workload roll out with the new `EHOS_ISSUER`, a credential issued before refused, and a
  person sign in again at the new host;
- the policy test of `ehos-system` still finds no pod the solver made there, and the ingress
  controller's access test still finds no right in `ehos-system`
  (`test/cluster/controller_access_test.exs`).

## Pros and cons of the options

### The governance plane, by ACME HTTP-01

- Good, because the console's key stays in the process that ends its TLS, and nothing new reads
  `ehos-system`.
- Good, because port 80 of the console's host reaches the governance plane already.
- Bad, because the governance plane gets an ACME client, its storage and a host more.

### cert-manager in `ehos-addresses`

- Good, because it is D-155's issuer, unchanged.
- Bad, because Traefik reads every Secret of `ehos-addresses`, so it would hold the console's key,
  which D-117 took from it.

### cert-manager in `ehos-system`

- Good, because the Secret is where the governance plane mounts it.
- Bad, because the solver's pod would run beside EHOS's signing keys, and Traefik would have to read
  `ehos-system`, Secrets included.

### ACME DNS-01 for the console

- Good, because no solver runs anywhere.
- Bad, because EHOS would hold credentials for the company's DNS, one integration per provider.

### One certificate per address

- Good, because it needs only the wildcard DNS record, and the addresses keep their form.
- Bad, because of Let's Encrypt's limits and the names in the public logs.

### One wildcard certificate

- Good, because one certificate covers every environment: no limit is reached, and no name is
  logged but the wildcard's.
- Bad, because it needs DNS-01, so credentials for the company's DNS, a delegated zone or an
  acme-dns server.
- Bad, because every address changes form, which changes D-55's hosts, the admission rules, the
  CoreDNS rule and how sign-in reads a host (`Ehos.SignIn.Token`), with a move of its own.

## More information

Decided under [#248](https://github.com/EmpoweredHouse/eh-os/issues/248).

D-155 depends on this record: a mapped domain reaches no person's browser without a warning until
the console's host has a public certificate.

Revisit when an installation reaches Let's Encrypt's limits, or a company does not want its
environments' names in the public logs: the wildcard, with DNS-01 and the flattened addresses.
