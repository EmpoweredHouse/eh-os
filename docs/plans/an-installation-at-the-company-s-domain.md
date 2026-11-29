# An installation at the company's domain

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[An installation at the company's domain milestone](https://github.com/EmpoweredHouse/eh-os/milestone/23).
The plan runs beside the stages, as the user decided on 4 November 2026. It builds
[D-158](../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md),
an installation at a host of the company's own under certificates from Let's Encrypt, and then
[D-155](../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md),
a domain of the company's own mapped to an application's entry. Both were accepted that day in
[#1182](https://github.com/EmpoweredHouse/eh-os/pull/1182). D-158's work runs through
[#248](https://github.com/EmpoweredHouse/eh-os/issues/248), D-155's through
[#1164](https://github.com/EmpoweredHouse/eh-os/issues/1164); each step below opens an issue of
its own when it starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decisions | ☑ | D-155 and D-158, proposed in [#1165](https://github.com/EmpoweredHouse/eh-os/pull/1165) and [#1176](https://github.com/EmpoweredHouse/eh-os/pull/1176), accepted on 4 November 2026 in [#1182](https://github.com/EmpoweredHouse/eh-os/pull/1182) |
| 1 · What acme-dns and Let's Encrypt really do | ☑ | [#1191](https://github.com/EmpoweredHouse/eh-os/issues/1191), D-158 amended in [#1194](https://github.com/EmpoweredHouse/eh-os/pull/1194) |
| 2 · The chart issues the console's and the addresses' certificates from ACME issuers | ☑ | [#1195](https://github.com/EmpoweredHouse/eh-os/issues/1195), [#1203](https://github.com/EmpoweredHouse/eh-os/pull/1203); ehos-tools [#809](https://github.com/EmpoweredHouse/ehos-tools/pull/809), [#811](https://github.com/EmpoweredHouse/ehos-tools/pull/811) (`ehos_platform` 0.13.0), [#812](https://github.com/EmpoweredHouse/ehos-tools/pull/812) |
| 3 · The installer installs with public certificates | ☑ | [#1236](https://github.com/EmpoweredHouse/eh-os/issues/1236), [#1253](https://github.com/EmpoweredHouse/eh-os/pull/1253), [#1276](https://github.com/EmpoweredHouse/eh-os/pull/1276); ehos-tools [#824](https://github.com/EmpoweredHouse/ehos-tools/pull/824), [#828](https://github.com/EmpoweredHouse/ehos-tools/pull/828), [#830](https://github.com/EmpoweredHouse/ehos-tools/pull/830), [#831](https://github.com/EmpoweredHouse/ehos-tools/pull/831) (`ehos_platform` 0.14.0) |
| 4 · The governance plane checks the company's records, and the console shows them on a page of their own | ☑ | [#1282](https://github.com/EmpoweredHouse/eh-os/issues/1282), [#1293](https://github.com/EmpoweredHouse/eh-os/pull/1293); ehos-tools [#833](https://github.com/EmpoweredHouse/ehos-tools/pull/833) |
| 5 · An installation moves from sslip.io once | ☑ | [#1301](https://github.com/EmpoweredHouse/eh-os/issues/1301), [#1312](https://github.com/EmpoweredHouse/eh-os/pull/1312), [#1337](https://github.com/EmpoweredHouse/eh-os/pull/1337); ehos-tools [#838](https://github.com/EmpoweredHouse/ehos-tools/pull/838), [#842](https://github.com/EmpoweredHouse/ehos-tools/pull/842) (`ehos_platform` 0.15.0) |
| 6 · The chart and the operator serve a mapped domain | ☑ | [#1250](https://github.com/EmpoweredHouse/eh-os/issues/1250), [#1258](https://github.com/EmpoweredHouse/eh-os/pull/1258), [#1280](https://github.com/EmpoweredHouse/eh-os/pull/1280), [#1296](https://github.com/EmpoweredHouse/eh-os/pull/1296), [#1358](https://github.com/EmpoweredHouse/eh-os/pull/1358) |
| 7 · A person maps a domain in the console and through the API | ☑ | [#1371](https://github.com/EmpoweredHouse/eh-os/issues/1371), [#1378](https://github.com/EmpoweredHouse/eh-os/pull/1378), [#1430](https://github.com/EmpoweredHouse/eh-os/pull/1430); the Cluster test in [#1446](https://github.com/EmpoweredHouse/eh-os/issues/1446), [#1448](https://github.com/EmpoweredHouse/eh-os/pull/1448) |
| 8 · `ehosctl` | ☑ | ehos-tools [#853](https://github.com/EmpoweredHouse/ehos-tools/issues/853), [#832](https://github.com/EmpoweredHouse/ehos-tools/issues/832), [#861](https://github.com/EmpoweredHouse/ehos-tools/pull/861); [#1437](https://github.com/EmpoweredHouse/eh-os/pull/1437); a move with a mapping not yet served is [#1467](https://github.com/EmpoweredHouse/eh-os/issues/1467) |
| 9 · On a server: an installation moved to the company's domain, an application mapped | ☑ | [#1488](https://github.com/EmpoweredHouse/eh-os/issues/1488); ehos-tools [#887](https://github.com/EmpoweredHouse/ehos-tools/issues/887), [#889](https://github.com/EmpoweredHouse/ehos-tools/pull/889) (`ehosctl` 0.38.1), [#891](https://github.com/EmpoweredHouse/ehos-tools/issues/891) |

**Current:** the plan is done (23 November 2026). Two production installations answer at hosts of
their companies under certificates from Let's Encrypt, and each maps an application to a domain of
its company ([#1488](https://github.com/EmpoweredHouse/eh-os/issues/1488)). Its code is released
in EHOS 0.26.0 to 0.28.0, with fixes in 0.30.0, and its installer in `ehosctl` up to 0.38.1. What
it left is in the Hardening milestone, and the fault of Oracle's resolver in
[ehos-tools#1038](https://github.com/EmpoweredHouse/ehos-tools/issues/1038).

**Next:** none.

## Context

An installation outside the local cluster answers at `ehos.<a-b-c-d>.sslip.io`, under a certificate
authority of its own. A browser warns until a person trusts that authority, and an application's
address is under sslip.io too. A company that puts its people on an application needs the console
and each application at a host of its own, and a browser that trusts them with no step of its own.
D-158 says how an installation gets there, and D-155 how one application's entry answers at a
domain the company already has. D-155 depends on D-158: a mapped domain goes through `edge.<host>`,
whose `CAA` record D-158 makes, and EHOS's sign-in is at the console's host.

What there is to build on:

- cert-manager, its `ClusterIssuer` for the installation's own authority, and the admission
  policies that hold where it issues (D-59, D-62, D-117; `local-ca.yaml` in ehos-tools'
  `ehos_platform`).
- CoreDNS's rewrite of every name under the console's host to the ingress controller
  (`coredns-custom.yaml` in `ehos_platform`).
- `ehosctl install --host`, which already moves an installation to another host (D-124's move), and
  the server modules under `deploy/tofu/` (D-77).
- The governance plane's TLS listener, which reads a renewed certificate without a restart
  (`EhosWeb.TLSCertificate`), and the canonical addresses the operator writes in `ehos-addresses`
  (`Ehos.Operator.Workload`, `addresses.yaml`).

The order: D-158's pieces first, since every later step needs an installation with public
certificates to run on; the HTTP-01 issuer, its solver and its route on port 80 are built once in
step 2 for both records; D-155's steps follow.

## Steps

### 1 · What acme-dns and Let's Encrypt really do

D-158 leaves three facts to check before code depends on them:

- what acme-dns v2.0.2 answers for a name outside its zone: no answer, `REFUSED` or `NXDOMAIN`;
- whether acme-dns serves a zone `_acme-dns.<host>`, whose first label starts with an underscore;
- whether Let's Encrypt's staging server refuses an order from an account a `CAA` record's
  `accounturi` does not name, since Pebble does not check `CAA`.

Each is checked on a throwaway server or in the local cluster, and the result goes on the issue. A
fact that contradicts the record changes the record first (`ehos-dev:write-adr`). Ends with a
comment on the issue for each fact, and the records amended where one was wrong.

### 2 · The chart issues the console's and the addresses' certificates from ACME issuers

The chart, when the installer turns public certificates on: the DNS-01 `ClusterIssuer` for the
console with the `acmeDNS` solver, and the HTTP-01 `ClusterIssuer` for the addresses with its
solver, each naming an account key the installer made; the console's `Certificate` in `ehos-system`
naming the DNS-01 issuer; the canonical addresses' annotations naming the HTTP-01 issuer; Let's
Encrypt's roots as `environments.caCertificate`; the admission policies of D-158 and D-155 for both
issuers, the solver's Pod, Service and Ingress, and the route on port 80; CoreDNS's rewrite leaving
out `_acme-challenge.<host>` and `_acme-dns.<host>`; and the console's cookies with the `__Host-`
prefix over HTTPS. Without public certificates the chart renders as today. In ehos-tools'
`ehos_platform`, released and pinned: CoreDNS's rule, cert-manager's DNS-01 check through the
cluster's resolver alone (`--dns01-recursive-nameservers-only`, since the zone's `NS` record names
the console's host, which inside the cluster is Traefik), and its HTTP-01 solver image pinned by
digest. Depends on step 1. Ends
with the admission tests D-158 and D-155 list for the issuers, and a cluster test against Pebble and
acme-dns in the cluster that serves the console and an address under Pebble's chain, has a workload
verify EHOS with Pebble's roots, and renews the console's certificate without a restart.

### 3 · The installer installs with public certificates

In ehos-tools' `ehos_platform`, `ehosctl install --host <host> --public-certificates`: acme-dns's
image, built by ehos-tools from its pinned tag for `amd64` and `arm64` and pinned by digest, since
the project publishes `amd64` alone; acme-dns in `ehos-acme-dns` under Pod Security `restricted`, as
a user that is not root and on a port above 1024 behind the Service's port 53, its account
registered once and registration then turned off, the two account keys made before either issuer, as
RSA keys, which cert-manager requires, both kept on uninstall; the chart's `publicCertificates`
values set from the installer's own pins, the solver's image among them, so the chart's policy and
cert-manager name the same digest; the first pass prints the company's seven records with this
installation's values; the second, which the guide says to run once every record is made, since a
resolver keeps a missing answer for a while, checks them at the authoritative name servers and
refuses while one is missing, an `AAAA` record is not the server's, another `CAA` record is there,
`edge.<host>` has a record of its own, or the host is a registered domain; and it warns of other
records under the host and lists the certificates the Certificate Transparency logs hold for it. A
run again reuses acme-dns's account and both keys, and an install or upgrade later keeps public
certificates; an installation that already runs under its own authority is refused, since moving it
is step 5. The server modules under `deploy/tofu/` open port 53 over UDP and TCP on a server with
public certificates, which `ehosctl server up --public-certificates` makes. Before the console can answer at the new
host, the installer is the only place that shows the records: it prints each with its value and one
line on what it is for, and points to the guide. `docs/INSTALLING.md` gets the guide to the records:
what each is for, then a section for each DNS provider (Route 53, Cloud DNS, Cloudflare, and any
other), since the values are the same everywhere and only the way a provider takes them differs: a
full or a relative name, a trailing dot, `CAA` as one string or as three fields, Cloudflare's proxy
turned off for the `A` records, and a provider that takes no `CAA` record or no `NS` record under
the zone. Depends on step 2. Ends with the installer's tests D-158 lists, and an install against
Pebble in CI's Cluster job.

### 4 · The governance plane checks the company's records, and the console shows them on a page of their own

The governance plane checks the seven records each day at the authoritative name servers, and that
`edge.<host>` still has no record of its own, and on a person's request at once. The console gets a
page for the installation's domain, as the user asked on 4 November 2026: each record with its value
and a button that copies it, one sentence on what it is for, and a tab for each DNS provider of
step 3's guide, saying where in that provider the record goes; beside each record its state from the
last check (there, missing, or another value) and, for one that is not right, what to change and
where; each address still without a certificate; and a button that checks now. EHOS's API gives the
same states; `ehosctl`'s part is step 8's. The installer passes the records' values the governance
plane cannot know (the server's address, acme-dns's name for the challenge, the two accounts' URIs)
as chart values; the governance plane reaches port 53 of public addresses to ask the name servers,
and lists the addresses' `Certificate`s, which a decision record says first. A record at
`edge.<host>` stops new mappings once step 7 exists. Depends on step 3.
Ends with the governance plane's tests for each record that changes, and the LiveView tests for the
page: each state, the copy buttons, the provider tabs and the check on request.

### 5 · An installation moves from sslip.io once

`ehosctl install --host <host> --public-certificates` on an installation that runs, in D-158's four
steps: acme-dns and the accounts first; the records checked and the console's certificate for the
new host issued while the old host serves; the host changed, every workload rolled out with the new
`EHOS_ISSUER`, `EHOS_SIGN_IN_APPLICATIONS` and `EHOS_CA_FILE`; the old authority and its policy
removed. The installer refuses while a domain is mapped and while the addresses do not fit in Let's
Encrypt's weekly limit, waits at most 15 minutes for the addresses' certificates, and lists those
still without one. `docs/INSTALLING.md` says what pipelines and people change. Depends on steps 3
and 4. Ends with the cluster test that moves an installation from its own authority to Pebble's and
another host, sees a credential issued before refused and a person sign in again, and sees a move
whose certificate is never issued leave the old host serving.

### 6 · The chart and the operator serve a mapped domain

The chart's `environments.domains.allowed`, checked as D-155 says, and only with public
certificates and addresses on HTTPS alone; the route on port 80 for the allowed
domains; and the admission rules for a mapped Ingress, and for the ACME account's certificates and
solvers at an allowed domain. The operator reads each mapping from the `EhosDeployment`'s
`spec.domains`, which the governance plane writes in step 7: it writes the mapped Ingress beside
the canonical one, rolls the workload out with `PHX_HOST` set to the domain only once the mapping
is marked switched, withdraws the canonical Ingress once that rollout is complete, brings it back
when the mapping is being removed, and reports the certificate's state in `status.domains`.
Depends on step 2. Ends with the admission tests D-155 lists, in a cluster test module of their
own in the Cluster job's public-certificates step, and the operator's tests.

### 7 · A person maps a domain in the console and through the API

The mapping as a record of the governance plane, its states from *Waiting for DNS* to *Active*,
*Failed* and *Lost*, a mapping refused under an allowed domain that is a public suffix (from a
library the dependency updates keep current, with the list's private section, wildcards and
exceptions, as D-155 says), the DNS check, the client's accepted return and sign-out addresses, the capability `ehos.domain.manage`, the audit, the console's list of mappings, and EHOS's API. A
mapping's page in the console is step 4's page for one record: the `CNAME` to create, with a copy
button, the provider tabs, the mapping's state and, while it waits or is lost, what is wrong and what
to change. The console refuses a mapping until the installation has public certificates, and
the installer refuses a move while one is mapped. Depends on steps 4 and 6. Ends with the governance
plane's tests D-155 lists and the cluster test against Pebble that maps a domain, signs in and out
there, sees the canonical host withdrawn, and removes the mapping.

### 8 · `ehosctl`

`ehosctl install` takes the allowed domains (`environments.domains.allowed`) and refuses one on the
Public Suffix List, with its private section, wildcards and exceptions, as D-155 says. `ehosctl`
lists, makes and removes a mapping, and checks the installation's domain: each record
and each mapping with its state, what is wrong and what to change, `--json` for a pipeline, and an
exit status that fails while one is not right. It gives no guide to a provider: its messages point
to the console's page and to step 3's guide, as the user decided on 4 November 2026. Each route's
row in `docs/ehosctl.md`. Depends on steps 4 and 7. Its issue is in ehos-tools, linked from the row.

### 9 · On a server: an installation moved to the company's domain, an application mapped

On a trial installation with the releases of steps 2 to 8: a move from sslip.io to a host of a
domain the user names, with the records made at its DNS; the console and an application's address
reached from a browser with no warning; a domain mapped to a production application, signed in to
and removed. The architecture pages then cite the work as built.

## Open questions

- **Which domain step 9 runs under.** It needs a domain whose DNS the user can change, not
  `empowered.house`'s production zone. The user has not decided whether to get one for test
  installations instead of sslip.io.
- **Whether the `CAA` records stay required.** Without them everything works, and any other
  authority or Let's Encrypt account can issue for the installation's names. D-158 requires
  three since its amendment of 5 November 2026
  ([#1236](https://github.com/EmpoweredHouse/eh-os/issues/1236)); making them recommended would
  amend D-158, and is the user's decision.
- **The wildcard.** D-158 leaves it until an installation reaches Let's Encrypt's limits or a
  company does not want its environments' names in the public logs.
