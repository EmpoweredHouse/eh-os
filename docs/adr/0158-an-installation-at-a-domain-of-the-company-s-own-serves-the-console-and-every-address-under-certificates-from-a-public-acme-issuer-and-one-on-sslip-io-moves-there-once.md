---
status: accepted
date: 2026-11-04
decision-makers: [Emil]
---

# D-158 · An installation at a domain of the company's own serves the console and every address under certificates from a public ACME issuer, and one on sslip.io moves there once

Amends [D-45](0045-local-cluster-serves-ehos-over-tls.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
[D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)
and [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md).

*Amended on 4 November 2026 ([#1191](https://github.com/EmpoweredHouse/eh-os/issues/1191)):* the
three facts this record left to its plan were checked, and two things change. acme-dns's project
publishes its image for `amd64` alone, and the servers EHOS makes are `arm64`, so ehos-tools builds
acme-dns from its pinned tag for both and publishes the image EHOS pins by digest. acme-dns answers
a name outside its zone with a non-authoritative `NXDOMAIN` as long as the question, and an answer
inside its zone is up to about three times the question. It serves `_acme-dns.<host>`, and Let's
Encrypt refused an order from an account that a `CAA` record's `accounturi` did not name, and
issued to the account it named. The project's `amd64` image run under emulation on an `arm64`
server would have kept the project's own build, but adds a slower emulated process that faces the
internet; an `arm64` release from the project has no date. The choice of ehos-tools was the
user's.

*Amended on 5 November 2026 ([#1195](https://github.com/EmpoweredHouse/eh-os/issues/1195)):*
building the chart's issuers showed two things the record did not say. cert-manager checks a
DNS-01 record before it asks for validation, and by default asks the zone's name servers directly,
by name; the `NS` record of `_acme-dns.<host>` names `<host>`, which inside the cluster is
Traefik, so the check would never pass. cert-manager therefore checks through the cluster's
resolver alone (`--dns01-recursive-nameservers-only`), which the rule below lets reach what Let's
Encrypt reads. And CoreDNS's patterns cannot leave out two names alone, so the rule leaves out
every name under the host with an underscore in a label: `_acme-challenge.<host>` and the names
under `_acme-dns.<host>` among them, and no address, since no address has one.

*Amended on 5 November 2026 ([#1236](https://github.com/EmpoweredHouse/eh-os/issues/1236)):* the
company makes seven records, not six: a third `CAA` record at the console's host,
`0 issuewild ";"`, which forbids a wildcard certificate at the host and under it. Let's Encrypt
checks a wildcard certificate at the name under its `*`, and there, with no `issuewild`
property, the `issue` property admits the console's account by `dns-01`: that account could
otherwise get `*.<host>`, which covers every application's address and `edge.<host>`, past the
addresses' account and its `http-01`. The admission policy refuses that wildcard inside the
cluster; the record refuses it to the key used anywhere. The wildcard this record leaves to
revisit would change it to name an account. The user decided it on 5 November 2026, after the
installer's review found it. acme-dns's image stays a private package, as the organisation keeps
them: an installation pulls it with the credential it pulls EHOS's image with.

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
mounts it today (driver 3), and acme-dns takes a `CNAME` and an `NS` record from the company
instead of its DNS credentials (driver 4). It keeps cert-manager as the only ACME client
(driver 7). Chosen: **one certificate per address**, because it keeps the addresses' form; the
wildcard is revisited when an installation reaches Let's Encrypt's limits, and acme-dns makes it
cheap then.

**When.** An installation has public certificates when the installation administrator says so, with
a host of the company's own: `ehosctl install --host ehos.client.example --public-certificates`. An
installation on sslip.io keeps its own CA: it is a trial. The ACME issuers below exist only on an
installation with public certificates, so the admission rules that name them admit nothing on any
other.

**Two Let's Encrypt accounts, held by cert-manager.** The DNS-01 `ClusterIssuer` for the console
has an account of its own; D-155's HTTP-01 `ClusterIssuer` for the addresses has another. The
installer makes each account key as a Secret in cert-manager's namespace before either issuer, so
neither issuer makes one. Two `CAA` records bind each account to its names and its method:

- the console's host: only the console's account, and only by `dns-01`, so neither the addresses'
  account nor port 80 can get the console's certificate;
- `*.<host>`, which covers every name under the host the company has no record of its own for: only
  the addresses' account, and only by `http-01`.

Let's Encrypt checks them for every order (RFC 8657), so no other account, Traefik's included,
gets a certificate for the console or an address. A mapped domain points by `CNAME` at
`edge.<host>`, a name the wildcard covers and no address can have (an address has two labels under
the host), and so is held to the addresses' account.

**acme-dns.** The installer runs acme-dns in a namespace of its own, `ehos-acme-dns`, under Pod
Security `restricted`, with its database (SQLite) on a volume there. It is authoritative for
`_acme-dns.<host>` alone, a label no environment can have, since an environment's name has no
underscore, and does no recursion. Two Services expose it: port 53 over UDP and TCP through the
cluster's load balancer, which the server modules open on a server with public certificates
(D-77, UDP added beside the TCP rules); and its HTTP API on a cluster address, which a network rule
admits from cert-manager's controller and, while the installer registers, the installer's tunnel.
The installer registers one account, records its `<id>`, and then runs acme-dns with registration
turned off and the account's `allowfrom` set to the cluster's pod addresses; `use_header` stays off,
so a header cannot claim another address. The API is plain HTTP inside the cluster; its credential
reaches one TXT record. The database holds that account's password hash and the TXT values. Its
volume and the account keys are kept on uninstall (`helm.sh/resource-policy: keep`) and in the
installation's backups, and an `ehosctl install` run again reuses them, since the company's
records name them.

**Inside the cluster.** CoreDNS's rewrite (D-62) still sends every name under the console's host to
Traefik, except `_acme-challenge.<host>` and names under `_acme-dns.<host>`, so cert-manager's own
check of the TXT record sees what Let's Encrypt sees.

**The company's DNS records.** The `<id>` exists once acme-dns has registered, and each account's
URI once cert-manager has registered it, so a first install or a move runs in two passes. The first
pass makes acme-dns and the accounts, and prints the records with this installation's values:

```text
ehos.client.example                  A      203.0.113.10
*.ehos.client.example                A      203.0.113.10
_acme-dns.ehos.client.example        NS     ehos.client.example.
_acme-challenge.ehos.client.example  CNAME  <id>._acme-dns.ehos.client.example.
ehos.client.example                  CAA    0 issue "letsencrypt.org; accounturi=<console account>; validationmethods=dns-01"
*.ehos.client.example                CAA    0 issue "letsencrypt.org; accounturi=<addresses account>; validationmethods=http-01"
```

The second pass checks them at the domain's authoritative name servers, not a caching resolver, and
goes on only when each is there. It refuses while the host or a name under it has an `AAAA` record
that is not the server's, or another `CAA` record; and it refuses a host that is a registered domain
itself, since the cluster's DNS rule would then capture every name of the company. It refuses while
`edge.<host>` has a record of its own: the wildcard must answer there, since a mapped domain's `CAA`
is found through it (D-155). It warns that any other record of the company's own under the host,
which the wildcard does not override, sends that name elsewhere, and lists the certificates the
public Certificate Transparency logs already hold for the
host or a wildcard above it. The governance plane checks the same records each day, and that
`edge.<host>` still has no record of its own, and shows, in the console and in `ehosctl
installation`, one that changed. A record that appears at `edge.<host>` also stops new mappings
(D-155) until it is gone, since their `CAA` would no longer be the addresses' account's; mappings
already active keep their certificates until renewal, which then shows the same.

**The console's certificate.** The chart's `Certificate` for the console's host, in `ehos-system`,
names the DNS-01 `ClusterIssuer` instead of the installation's CA. cert-manager writes the Secret
the governance plane mounts, as today, and the governance plane reads the new one without a restart
(`EhosWeb.TLSCertificate`). D-62's policy on `ehos-system` admits that issuer for the console's host
and, while the installer moves the installation, for the host it moves to; a `CertificateRequest`
for it from cert-manager alone; and no `CertificateSigningRequest` for its signer.

**Every address's certificate.** The canonical addresses get the annotations of
`environments.ingress` with D-155's HTTP-01 `ClusterIssuer` in place of the installation's CA.
D-155's rules for that issuer's `Certificate`s and solver Ingresses admit, beside the mapped
domains, names of exactly the form `<label>.<label>.<the console's host>`, never the console's host
itself and never a wildcard. The solver, its policies, its network rules and the port-80 route are
D-155's, built once for both.

**What a workload trusts.** The installer gives the chart Let's Encrypt's root certificates (ISRG
Root X1 and X2, pinned in the installer) as `environments.caCertificate`, in place of the
installation's CA, so trust-manager's bundle gives every workload `EHOS_CA_FILE` with those roots,
and a workload trusts no other public CA for EHOS. When Let's Encrypt announces a root its chains
will end at, an EHOS release adds it to the pin before that chain is served, and an upgrade gives
it to every workload. A certificate for a name under a wildcard the company holds from Let's Encrypt
for its own domain (`*.client.example`) would still verify; the installer says so. The
installation's CA is no longer made for the console's host; the data authority, OpenBao's and
CloudNativePG's are unchanged (D-59). EHOS's own processes do not read that bundle.

**Moving an installation from sslip.io**, with `ehosctl install --host ehos.client.example
--public-certificates` on the installation that runs. The installer refuses while a domain is mapped
(D-155) and while the installation's addresses do not fit in Let's Encrypt's weekly limit per
registered domain, and otherwise moves it in an order in which nothing the company's people use
changes until the last step can succeed:

1. the first pass makes acme-dns and the accounts and prints the records; the old host keeps serving;
2. the second pass checks the records, admits the new host in D-62's policy, and asks for the
   console's certificate for the new host into the Secret the chart will use, by a `Certificate` of
   its own that it deletes once it is issued, so that the chart's `Certificate` of the same name
   finds the Secret current and issues nothing again;
3. only then does it change the host: the chart gets the new host, the new certificate and Let's
   Encrypt's roots. The issuer every credential names changes with it, so EHOS refuses the
   credentials it issued before and each person signs in again. The operator gives every workload
   the new `EHOS_ISSUER`, `EHOS_SIGN_IN_APPLICATIONS` and `EHOS_CA_FILE`, so each rolls out once,
   without a change to its code, and every address asks for its certificate;
4. it removes the installation's CA for the old host, and its key, and the old host from D-62's
   policy.

If the second pass stops before step 3, the installation still serves at its old host; what the
first pass made stays, for the next run to reuse. The addresses' certificates are outside that
promise: each address asks for its certificate under the new host only in step 3, since its Secret
holds the old host's until then. The installer waits after step 3 for the addresses'
certificates, for
at most 15 minutes, then ends: it reports the move done and lists every address still without a
certificate. cert-manager keeps asking for those on its own, and the console and `ehosctl
installation` show each until it is issued. Every old
address stops answering after step 3:
the guide says to give pipelines the new `EHOSCTL_URL` and Let's Encrypt's roots as
`EHOSCTL_CA_FILE` in one edit, to remove the old CA from people's trust, and to tell people of the
new addresses, as it does for D-124's move. A move back to sslip.io, or to another host, is refused
while a domain is mapped; otherwise it is the same move.

**The console's cookies** carry the `__Host-` prefix when the console's address is HTTPS, the
session's and the one that remembers a person, since the console's host now shares a parent with
the company's other sites, which could set a cookie of the same name. Those sites are also the same
site as the console for a browser, so `SameSite` no longer keeps them out; the console's CSRF tokens
do.

### Consequences

- Good, because a company's people use EHOS and its applications at the company's domain, sign-in
  included, with no warning and no CA to install.
- Good, because every environment, ephemeral or not, is under the company's domain from records made
  once, and D-155's mappings point at `edge.<host>` by `CNAME`.
- Good, because no account but the two cert-manager holds gets a certificate under the console's
  host, and workloads trust no other public CA for EHOS, so a compromised Traefik alone still cannot
  answer as the console.
- Bad, because whoever reads the console's account key, and whoever can write acme-dns's TXT record
  for it, can get the console's certificate; with Traefik, they could then answer as the console to
  workloads. cert-manager's namespace is read by cert-manager, trust-manager, cainjector and
  CloudNativePG's operator, which D-117 already counts as the platform. Whoever reads either key can
  also revoke what it issued, which stops the console or the addresses until they are issued again.
- Good, because nothing new runs in `ehos-system`, and the governance plane gets no ACME code.
- Bad, because the installation now runs a DNS server that the internet reaches on port 53. It
  answers one zone, a few TXT records, authoritatively and without recursion; it is still a new
  process facing the world, and it has no rate limit of its own, so a DNS reflection can abuse it in
  a small way. A name outside its zone gets a non-authoritative `NXDOMAIN` exactly as long as the
  question, and an answer inside it is up to about three times the question (its `SOA`).
  acme-dns's project publishes an image for `amd64` alone, so ehos-tools builds acme-dns from its
  pinned tag for `amd64` and `arm64` and publishes the image, which the installer pins by digest
  like the other prerequisites; EHOS then follows acme-dns's releases itself.
- Bad, because the company creates six records, three of them unusual (`NS` and two `CAA`), in two
  passes, and keeps them. A `CAA` record removed later lets any CA issue under the host again; a
  `CNAME` removed stops the console's renewal. The governance plane's daily check shows either, and
  the certificate still has a third of its lifetime then.
- Bad, because the company's records name acme-dns's account and the two ACME accounts: a volume or
  a key lost means new values the company must put in its records again before the next renewal.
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
- Neutral: the server modules open port 53, over UDP and TCP, on a server with public certificates
  (D-77).
- Neutral: Pebble, the ACME server the tests use, does not check `CAA`, so no test shows that
  another account is refused. It was checked once against Let's Encrypt's staging server
  ([#1191](https://github.com/EmpoweredHouse/eh-os/issues/1191)): the account the `CAA` record did
  not name was refused with a `caa` error after it had answered its DNS-01 challenge, and the
  account it named got its certificate.

### Confirmation

What must be written, since no test holds it yet:

- the installer's tests refuse `--public-certificates` with a host under sslip.io or one that is a
  registered domain, and until each record is at the authoritative name servers, an `AAAA` record
  is not the server's, or another `CAA` record is there; a run again reuses acme-dns's account and
  both ACME keys; and a move is refused while a domain is mapped;
- a cluster test, against a Pebble ACME server and acme-dns in the cluster, installs with public
  certificates and sees the console and an application's address served under Pebble's chain, a
  workload verify EHOS with Pebble's roots as `EHOS_CA_FILE`, and the console's certificate renewed
  without a restart, with the production CoreDNS rule in place;
- the same test moves an installation from its own CA to public certificates and another host, sees
  each workload roll out with the new `EHOS_ISSUER`, a credential issued before refused, and a person
  sign in again; and a move whose certificate is never issued leaves the old host serving;
- the admission tests refuse a `Certificate` naming either ACME issuer for the console's host
  outside `ehos-system`, for a name under the console's host of another form, and for a wildcard;
- acme-dns's API is on no public address, its network rule admits cert-manager's controller, and it
  refuses a registration once the installer's is done; no pod runs in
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
