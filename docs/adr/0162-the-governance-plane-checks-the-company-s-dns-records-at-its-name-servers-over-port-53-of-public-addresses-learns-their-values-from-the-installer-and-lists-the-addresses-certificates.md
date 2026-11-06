---
status: accepted
date: 2026-11-06
decision-makers: [Emil]
---

# D-162 · The governance plane checks the company's DNS records at its name servers over port 53 of public addresses, learns their values from the installer, and lists the addresses' certificates

Amends [D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)
and [D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md):
D-125 for an installation with public certificates
([D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).

## Context and problem statement

D-158 has the company make seven DNS records for an installation with public certificates, and
says the governance plane checks them each day, with `edge.<host>`, and shows one that changed in
the console. A `CNAME` removed stops the console's renewal; a `CAA` record removed lets any
authority issue under the host again. The installer checks the same records once, at the
authoritative name servers of the zone that holds the host, never through a resolver that keeps
an answer ([step 3, #1236](https://github.com/EmpoweredHouse/eh-os/issues/1236)). The console's
page for the installation's domain, which the user asked for on 4 November 2026, shows each
record's state from that check, and each application address still without a certificate
([#1282](https://github.com/EmpoweredHouse/eh-os/issues/1282)).

The governance plane can do none of it today:

- **It cannot ask the company's name servers.** D-125 lets it reach the cluster's DNS and nothing
  else on port 53. The cluster's DNS is the wrong one to ask twice over: it is a resolver, which
  keeps a missing answer for the zone's negative TTL, and CoreDNS's rule (D-62, D-158) answers
  every name under the console's host with Traefik's address, so it never shows the company's
  `A` records.
- **It does not know four of the values.** It knows the console's host. The server's public
  address, acme-dns's name for the console's challenge (`<id>._acme-dns.<host>`) and the two Let's
  Encrypt accounts' URIs are known to the installer, which learns them before it installs the
  chart. The account URIs are in the two `ClusterIssuer`s' status; the challenge's name is in a
  Secret in cert-manager's namespace, beside acme-dns's password; the public address is in no
  object of the cluster.
- **It cannot see an address's certificate.** Every address's `Certificate` is in `ehos-addresses`
  (D-117), which the governance plane may not read. The operator reports a mapped domain's
  certificate in `status.domains` (D-155), and no canonical address's.

## Decision drivers

- The check sees what Let's Encrypt sees: the zone's authoritative answer, now.
- The governance plane faces the internet: what it may reach grows by as little as the check
  needs, and only on an installation that has records to check.
- One source for each value: the installer's, which the company's records were made from.
- Nothing that holds a secret is readable by the governance plane for this.

## Considered options

For asking the name servers:

1. **Port 53 over UDP and TCP to every public IPv4 address, from the governance plane, with public
   certificates alone.**
2. **The operator checks**, with the same rule, and writes the result to an object the governance
   plane reads; a person's "check now" is a mark the governance plane writes.
3. **A public resolver over HTTPS** (DNS over HTTPS, through D-125's proxy).
4. **No check in the cluster**: the installer and `ehosctl` check from a person's machine.

For the values: **the installer passes them as chart values**, or **the governance plane reads
the `ClusterIssuer`s and the Secret**.

For the certificates: **`list` on `Certificate`s in `ehos-addresses`**, or **the operator reports
each canonical address's certificate in the deployment's status**.

## Decision outcome

Chosen: **port 53 from the governance plane, with public certificates alone; the values from the
installer as chart values; `list` on `Certificate`s in `ehos-addresses`.**

- **The rule.** With `publicCertificates.enabled`, the governance plane's NetworkPolicy also admits
  port 53, UDP and TCP, to every public IPv4 address: `0.0.0.0/0` except the ranges D-125 excepts
  for the SMTP relay. Without public certificates the rule is not there. The check asks each
  authoritative name server of the zone by its address, with no recursion, as the installer does.
  The zone above the host and its servers' addresses are found through the cluster's DNS, which
  answers names outside the console's host as any resolver does; that zone's own servers then say
  whether the host is a zone of its own, since the cluster's DNS answers no name under the host
  truly.
- **The values.** The installer gives the chart `publicCertificates.records`: `address`,
  `challenge`, `consoleAccount` and `addressesAccount`, the values it printed and checked. The chart
  gives them to the governance plane as `EHOS_DOMAIN_RECORDS`, a JSON object, which it reads at
  start and refuses to start on when it is not one it knows. Without them, on an installation
  with public certificates that an installer before this one made, the page says the values are
  not known and how to give them: run `ehosctl install` again.
- **The certificates.** A Role in `ehos-addresses` lets the governance plane `list`
  `certificates.cert-manager.io`, and nothing else there, on every installation: the page lists
  the addresses still without a certificate whoever issues them. A `Certificate` holds the names,
  the issuer, the Secret's name and the status, not the key.
- **The bounds.** A check is claimed in the database before it runs, so two never run at once and
  a person's check comes at most once a minute. Each question gets at most 5 seconds, its retries
  and a fall back to TCP included; the name servers, at most 8, are asked at once, so a check takes
  a few seconds and less than a minute. What a name server gives is kept to 16 records a section
  and 255 characters a value, with control characters replaced.

### Consequences

- Good, because the console shows what the company's name servers say, each day, with no step of
  a person's, and the check is the installer's: the same questions, the same answers.
- Good, because the rule exists only where there are records to check: an installation on sslip.io
  keeps D-125's rule as it is.
- Bad, because a flaw in the governance plane can open a connection to a server of its own on
  port 53, as it already can on the SMTP port by default (D-125). Mitigated by the rule existing
  only with public certificates; it cannot be narrowed by address, since the company's name
  servers are wherever its DNS provider runs them, and may change.
- Bad, because the values are a contract between the installer and the chart: an installer that
  passes none leaves the page without values, and an installation that changes one (a key lost,
  so a new account) shows the new value only once the installer runs again, which it does when
  the company has to change the records anyway.
- Bad, because the governance plane now reads every address's name and certificate state, which it
  could already derive from its own deployments. It reads no key.
- Neutral: the result of a check is the governance plane's own row in its database. A compromised
  governance plane can show a state that is not true (D-115), as it can show anything.

### Confirmation

- `helm unittest`: the governance plane's egress has the port-53 rule with public certificates and
  not without; the Role in `ehos-addresses` lists `Certificate`s and has no other verb or resource;
  `EHOS_DOMAIN_RECORDS` holds the four values, and the chart fails on a value that is not one.
- The governance plane's tests of the check, with a mocked DNS, for each state of each record.
- The Cluster job's governance test, which asks the API server what the governance plane's account
  may do, refuses `get` on a `Certificate` and any verb on a Secret in `ehos-addresses`.

## Pros and cons of the options

### Port 53 from the governance plane

- Good, because it is the smallest change that asks the right server, in the component that
  serves the page and the API.
- Bad, because it widens the most exposed component's way out (Consequences).

### The operator checks

- Good, because the component that faces the internet keeps D-125's rule.
- Bad, because the operator's own rule widens the same way, and the operator reads every secret
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)):
  a way out from it is worth more to an attacker.
- Bad, because a person's "check now" becomes an object to write, a watch, and a result to wait for,
  for a check that takes a few seconds.

### A public resolver over HTTPS

- Good, because no port is opened; the proxy names one more host.
- Bad, because a resolver keeps a missing answer for the zone's negative TTL, often an hour: a
  record just made shows as missing, which is what the installer's check exists to avoid; and it
  makes the result depend on a third party.

### No check in the cluster

- Good, because nothing changes in the cluster.
- Bad, because it is not what D-158 decided: a `CNAME` removed is seen when the certificate fails to
  renew, not when it is removed.

### The governance plane reads the `ClusterIssuer`s and the Secret

- Good, because the installer passes nothing new.
- Bad, because the challenge's name is in the Secret that holds acme-dns's password, and the
  server's public address is in no object: the governance plane would need a secret it must not
  have, and still miss a value.

### The operator reports each address's certificate

- Good, because the governance plane's reach does not grow: it reads the deployments' status.
- Bad, because each deployment's status grows by a certificate for each of its entries, and the
  operator reads each `Certificate` on every pass, for a page that lists the few not ready.

## More information

Decided under [#1282](https://github.com/EmpoweredHouse/eh-os/issues/1282). The installer's check is
`EhosPlatform.DomainRecords` in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_platform/lib/ehos_platform/domain_records.ex).
Revisit when the governance plane's way out can be narrowed by name for DNS as for HTTPS, or when
the operator reports addresses' certificates for another reason.
