---
status: proposed
date: 2026-11-04
decision-makers: [Emil]
---

# D-157 · An installation at a domain of the company's own serves the console and every address under certificates from a public ACME issuer, and one on sslip.io moves there once

Amends [D-45](0045-local-cluster-serves-ehos-over-tls.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
[D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)
and [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md).

## Context and problem statement

An installation outside the local cluster answers at `ehos.<a-b-c-d>.sslip.io`, and every
application's address is under it, `<application>.<environment>.<the console's host>` (D-55). The
installation administrator can give the console another name today: `ehosctl install --host
ehos.client.example`, with a DNS record for the server, and `--host` moves an installation that
runs to a new name, issuing the installation's CA again for it (D-124, `docs/INSTALLING.md`). What
the name does not change is who signs the certificates: the installation's own CA, constrained to
the console's host (D-45, D-62), which no browser trusts.

That is what keeps a company from going live on EHOS:

- its people see a warning at every application, and at EHOS's sign-in, which is on the console's
  host (`/authorize`), so a mapped domain (D-155) under a public certificate still sends them to a
  page their browser warns about;
- its test environments, which come and go, cannot each be mapped, as D-155 says.

The first production installation asked for both on 4 November 2026.
[#248](https://github.com/EmpoweredHouse/eh-os/issues/248) holds the idea since Stage 10.

The console's certificate is the hard part, for two reasons:

- **Where it can be issued.** The governance plane ends the console's TLS itself, in
  `ehos-system`, and the ingress controller passes it through unopened, so that Traefik holds no key
  of the console (D-117). cert-manager makes an HTTP-01 solver, a pod and an Ingress, in the
  `Certificate`'s namespace, and Traefik reads neither `ehos-system` nor its Secrets, on purpose.
- **Who can get one.** Today a workload trusts only the installation's CA for the console's host,
  and Traefik cannot read that CA's key. A public CA issues to whoever answers its challenge: Traefik
  answers port 80 of every host, so a compromised Traefik could get a public certificate for the
  console's host from an account of its own, and then forge the keys and credentials applications
  trust. That is the outcome D-117 removed.

## Decision drivers

1. A company's people see no warning: not at an application, not at sign-in.
2. A compromised Traefik cannot answer as the console to a workload or a browser (D-117).
3. Nothing new runs in `ehos-system`, and Traefik reads no namespace that holds EHOS's own secrets.
4. EHOS needs nothing from the company but DNS records: no DNS provider credentials.
5. Every environment, an ephemeral one included, is under the company's domain without a step per
   environment.
6. An installation on sslip.io moves to the company's domain once, by the installation
   administrator, without changing an application's code, and a move that fails changes nothing.
7. Standard tools before code of EHOS's own.

## Considered options

Who issues the console's certificate:

1. **cert-manager by ACME DNS-01 through acme-dns, which runs in the installation.**
2. **cert-manager by ACME DNS-01 with credentials for the company's DNS.**
3. **The governance plane as its own ACME client, by HTTP-01.**
4. **cert-manager by HTTP-01, in `ehos-addresses`**, the governance plane reading the Secret there.

How every application's address is certified:

1. **One certificate per address**, from D-155's ACME `ClusterIssuer`, by HTTP-01.
2. **One wildcard certificate**, by DNS-01, with addresses flattened to one label
   (`ledger--production.<host>`), since a wildcard covers one label.

## Decision outcome

Chosen: **cert-manager by DNS-01 through acme-dns in the installation**, because DNS-01 makes no
pod and no Ingress, so the console's `Certificate` stays in `ehos-system` where the governance plane
mounts it today (driver 3), and acme-dns takes one `CNAME` from the company instead of its DNS
credentials (driver 4). It keeps cert-manager as the only ACME client (driver 7). Chosen: **one
certificate per address**, because it keeps the addresses' form; the wildcard is revisited when an
installation reaches Let's Encrypt's limits, and acme-dns makes it cheap then.

**When.** An installation has public certificates when the installation administrator says so, with
a host of the company's own: `ehosctl install --host ehos.client.example --public-certificates`. An
installation on sslip.io keeps its own CA: it is a trial.

**The company's DNS records**, created once, before the certificates are asked for. The installer
prints them with this installation's values:

```text
ehos.client.example                  A      203.0.113.10
*.ehos.client.example                A      203.0.113.10
acme.ehos.client.example             NS     ehos.client.example.
_acme-challenge.ehos.client.example  CNAME  <id>.acme.ehos.client.example.
ehos.client.example                  CAA    0 issue "letsencrypt.org; accounturi=<account>"
```

The installer checks them at the domain's authoritative name servers, not a caching resolver. It
refuses `--public-certificates` until each is there, and while the host or a name under it has an
`AAAA` record that is not the server's, or another `CAA` record. It refuses a host that is a
registered domain itself: the cluster's DNS rule (D-62) would then capture every name of the
company. It warns that a record of its own under the host, which the wildcard does not override,
sends that name elsewhere.

**acme-dns.** The installer runs acme-dns, in a namespace of its own, `ehos-acme-dns`, with its
database (SQLite) on a volume there. It answers DNS for `acme.<host>` alone, authoritatively, and
nothing recursive. Its port 53 is the server's, for UDP and TCP, which the server modules open
(D-77). Its HTTP API, which updates a TXT record, has no public route: a network rule admits only
cert-manager's controller. The installer registers one account with it; the account's key is a
Secret in cert-manager's namespace, which the issuer names.

**One ACME account, held by cert-manager.** Both `ClusterIssuer`s, the DNS-01 one for the console
and D-155's HTTP-01 one for the addresses, use the same Let's Encrypt account, whose key is a Secret
in cert-manager's namespace. The `CAA` record on the console's host names that account, and Let's
Encrypt checks it for every name under the host, so no other account, Traefik's included, gets a
certificate for the console or an address. A mapped domain whose `CNAME` points at the console's host
is checked against the same record.

**The console's certificate.** The chart's `Certificate` for the console's host, in `ehos-system`,
names the DNS-01 `ClusterIssuer` instead of the installation's CA. cert-manager writes the Secret
the governance plane mounts, as today, and the governance plane reads the new one without a restart
(`EhosWeb.TLSCertificate`). D-62's policy on `ehos-system` admits that issuer for the console's host
alone, a `CertificateRequest` for it from cert-manager alone, and no `CertificateSigningRequest` for
its signer.

**Every address's certificate.** The canonical addresses get the annotations of
`environments.ingress` with D-155's HTTP-01 `ClusterIssuer` in place of the installation's CA.
D-155's rules for that issuer's `Certificate`s and solver Ingresses admit, beside the mapped
domains, names of exactly the form `<label>.<label>.<the console's host>`, never the console's host
itself and never a wildcard. The solver, its policies, its network rules and the port-80 route are D-155's, built
once for both.

**What a workload trusts.** The installer gives the chart Let's Encrypt's root certificates (ISRG
Root X1 and X2, pinned in the installer) as `environments.caCertificate`, in place of the
installation's CA, so a workload is still given `EHOS_CA_FILE` and trusts no other public CA for
EHOS. A certificate for a name under a wildcard the company holds from Let's Encrypt for its own
domain (`*.client.example`) would still verify; the installer says so, and that such a wildcard's
key reaches the console's host. The installation's CA is no longer made for the console's host; the
data authority, OpenBao's and CloudNativePG's are unchanged (D-59).

**Inside the cluster.** CoreDNS's rewrite (D-62) still sends every name under the console's host to
Traefik, which passes the console's through unopened.

**Moving an installation from sslip.io**, with `ehosctl install --host ehos.client.example
--public-certificates` on the installation that runs. The installer does it in an order in which a
failure leaves the installation as it was:

1. it checks the records above, and runs and registers acme-dns;
2. it asks for the console's certificate for the new host into a Secret of its own, while the old
   host keeps serving, and waits until it is issued;
3. only then does it change the host: the chart gets the new host, the new certificate and Let's
   Encrypt's roots. The issuer every credential names changes with it, so EHOS refuses the
   credentials it issued before and each person signs in again. The operator gives every workload
   the new `EHOS_ISSUER`, `EHOS_SIGN_IN_APPLICATIONS` and `EHOS_CA_FILE`, so each rolls out once,
   without a change to its code;
4. it removes the installation's CA for the old host, and its key.

If step 1 or 2 fails, nothing has changed and the installer says why. Every old address stops
answering: the guide says to give pipelines the new `EHOSCTL_URL` and Let's Encrypt's roots as
`EHOSCTL_CA_FILE` in one edit, to remove the old CA from people's trust, and to tell people of the
new addresses, as it does for D-124's move. A move back to sslip.io is refused while a domain is
mapped (D-155); otherwise it is the same move, with the installation's CA made again.

**The console's session cookie** becomes host-only with the `__Host-` prefix, since the console's
host now shares a parent with the company's other sites, which could set a cookie of its name.

### Consequences

- Good, because a company's people use EHOS and its applications at the company's domain, sign-in
  included, with no warning and no CA to install.
- Good, because every environment, ephemeral or not, is under the company's domain from records made
  once, and D-155's mappings point at the console's host by `CNAME`.
- Good, because no other ACME account gets a certificate under the console's host, and workloads
  trust no other public CA for EHOS, so a compromised Traefik still cannot answer as the console.
- Good, because nothing new runs in `ehos-system`, and the governance plane gets no ACME code.
- Bad, because the installation now runs a DNS server that the internet reaches on port 53. It
  answers one zone, a few TXT records, authoritatively; it is still a new process facing the world,
  which a DNS reflection can abuse in a small way. Mitigation: no recursion, responses only for its
  zone, and acme-dns pinned by digest like the other prerequisites.
- Bad, because the company creates five records, two of them unusual (`NS` and `CAA`), and keeps
  them. A `CAA` record removed later lets any CA issue under the host again; a `CNAME` removed stops
  the console's renewal, which the console and `ehosctl installation` show while the certificate
  still has a third of its lifetime.
- Bad, because every address of every environment is a certificate of its own, within Let's
  Encrypt's limits: 300 new orders per account in 3 hours; 50 certificates per registered domain in
  a week, shared with the company's other certificates, so EHOS's ephemeral environments can use up
  the company's own; 5 certificates for the same names in a week, which an ephemeral environment
  made again under the same name reaches; and 5 failed validations per host in an hour. Renewals are
  exempt from most. Then the wildcard is revisited.
- Bad, because every name, ephemeral environments' included, is in the public Certificate
  Transparency logs within minutes, where scanners read it: the names of applications and branches,
  and an environment running code not yet reviewed is probed as soon as it is certified.
- Bad, because the move from sslip.io signs everyone out, rolls every workload out once, and breaks
  every old link. It is meant once, before the company's people use the installation.
- Bad, because a wildcard certificate the company holds from Let's Encrypt for its parent domain
  reaches the console's host for a workload that trusts Let's Encrypt's roots.
- Neutral: the server modules open port 53 as well as 80 and 443 (D-77).

### Confirmation

What must be written, since no test holds it yet:

- the installer's tests refuse `--public-certificates` with a host under sslip.io or one that is a
  registered domain, and until each record is at the authoritative name servers, an `AAAA` record
  is not the server's, or another `CAA` record is there;
- a cluster test, against a Pebble ACME server and acme-dns in the cluster, installs with public
  certificates and sees the console and an application's address served under Pebble's chain, a
  workload verify EHOS with Pebble's roots as `EHOS_CA_FILE`, and the console's certificate renewed
  without a restart;
- the same test moves an installation from its own CA to public certificates and another host, sees
  each workload roll out with the new `EHOS_ISSUER`, a credential issued before refused, and a person
  sign in again; and a move whose certificate is never issued changes nothing;
- the admission tests refuse a `Certificate` naming either ACME issuer for the console's host
  outside `ehos-system`, for a name under the console's host of another form, and for a wildcard;
- acme-dns's network rule admits its API to cert-manager's controller alone, and no pod runs in
  `ehos-system` but those that run there today; the ingress controller's access test still finds no
  right in `ehos-system` (`test/cluster/controller_access_test.exs`).

## Pros and cons of the options

### DNS-01 through acme-dns in the installation

- Good, because no solver pod or Ingress is made, so the console's `Certificate` stays in
  `ehos-system`.
- Good, because the company gives a `CNAME`, not credentials; acme-dns's own key reaches one TXT
  record.
- Good, because the same `CNAME` serves a wildcard for the addresses later.
- Bad, because the installation runs a public DNS server, and the company creates an `NS` record.

### DNS-01 with credentials for the company's DNS

- Good, because nothing new runs.
- Bad, because EHOS holds credentials that reach the company's zone, one integration per provider,
  and a company's IT often does not give them.

### The governance plane as its own ACME client

- Good, because the console's key stays in the process that ends its TLS.
- Bad, because the governance plane needs an ACME client (`site_encrypt` keeps its state in a local
  folder and takes over the endpoint's TLS), a place to write its key, which it has no right to
  today, an exception to the redirect of plain HTTP, a first certificate before its first order, and
  shared challenge state for more than one replica.

### HTTP-01 in `ehos-addresses`

- Good, because it is D-155's issuer, unchanged.
- Bad, because Traefik reads every Secret of `ehos-addresses`, so it would hold the console's key,
  which D-117 took from it.

### One certificate per address

- Good, because it needs only the wildcard DNS record, and the addresses keep their form.
- Bad, because of Let's Encrypt's limits and the names in the public logs.

### One wildcard certificate

- Good, because one certificate covers every environment: no limit is reached, and no name is
  logged but the wildcard's.
- Bad, because every address changes form, which changes D-55's hosts, the admission rules, the
  CoreDNS rule and how sign-in reads a host (`Ehos.SignIn.Token`), with a move of its own.

## More information

Decided under [#248](https://github.com/EmpoweredHouse/eh-os/issues/248).

D-155 depends on this record: a mapped domain reaches no person's browser without a warning until
the console's host has a public certificate.

acme-dns is [acme-dns/acme-dns](https://github.com/acme-dns/acme-dns), v2.0.2 on 5 February 2026,
checked on 4 November 2026; cert-manager has a solver for it (`acmeDNS`).

Revisit when an installation reaches Let's Encrypt's limits, or a company does not want its
environments' names in the public logs: the wildcard, through the same acme-dns.
