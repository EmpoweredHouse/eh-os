# Certificates inside an installation

<!-- generated: concept certificates -->

**Maturity:** [Built](../../evidence/stage-10.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md), [D-45](../../adr/0045-local-cluster-serves-ehos-over-tls.md), [D-59](../../adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md), [D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md), [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-181](../../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-240](../../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md)

**Known gaps:** [G-19](../../ADR.md#g-19)

<!-- /generated -->

Everything inside an installation that is reached over TLS is reached with a certificate the
installation issued itself, from certificate authorities each kept for one purpose. The exception is
the addresses people reach on an installation at a host of the company's own with public
certificates. There a public ACME authority, Let's Encrypt, signs the console's address, every
application's address and each [mapped domain](../glossary.md), and a browser trusts them with no
step of its own ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)). cert-manager issues the data's, OpenBao's, the data gateway's and NATS's, and the installation's own
where the installation has no public certificates; CloudNativePG makes its own. trust-manager
copies the data authority's public certificate into every environment, with the installation's or,
on an installation with public certificates, Let's Encrypt's root certificates, and NATS's into EHOS's namespace; the
others are mounted from where they are kept ([D-59](../../adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)).

## The authorities

| Authority | What it signs | Who trusts it |
| --- | --- | --- |
| **A public ACME authority**, on an installation with public certificates | The console's address, proven over DNS through a DNS server the installation runs, and each application's address and mapped domain, proven over HTTP. Two ACME accounts: one for the console's address, and one that every address and mapped domain share. Three `CAA` records at the company's DNS bind each account to its names and refuse a wildcard to both ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)) | Every browser and `ehosctl`; workloads, which are given Let's Encrypt's root certificates in place of the installation's own, as [below](#the-public-authority-and-what-a-workload-trusts) says |
| **The installation's own** | Where the installation has no public certificates, the console's address, and each application's address in each environment ([D-45](../../adr/0045-local-cluster-serves-ehos-over-tls.md), [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)) | People's browsers and `ehosctl`, once they trust it; workloads, which are given it |
| **The data authority** | The certificate of each PostgreSQL instance that holds applications' data ([D-59](../../adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)) | Workloads, which verify their database with it |
| **OpenBao's own** | OpenBao's server certificate | The governance plane and the operator |
| **The data gateway's** | The data gateway's certificate and the internal listener's, and nothing else ([`gateway.yaml`](../../../deploy/charts/ehos/templates/gateway.yaml), [D-181](../../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md)) | `ehosctl`, which keeps it from a person's first login; the data gateway and the MCP server, for the internal listener; its key is kept in EHOS's namespace |
| **NATS's**, where events run | The NATS server's certificate, and nothing else ([`events-nats-ca.yaml`](../../../deploy/charts/ehos/templates/events-nats-ca.yaml), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)) | The operator and the bus proxies; its key is kept in cert-manager's namespace |
| **CloudNativePG's**, for EHOS's own database when the chart runs it | Its server certificate, and the replication certificate it admits, which reaches all of EHOS's data ([D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md)) | The governance plane; its key is kept in EHOS's namespace |
| **CloudNativePG's**, one per data instance | The replication certificate the instance admits, which reaches all of its data | The instance; its key is kept in the data's namespace |

The installation's own authority is constrained by name: it may sign only names under the
installation's own, and no address by number. A policy in the cluster narrows it again: the console's
name only in EHOS's own namespace, and an application's address under its environment's name,
in the namespace that holds every environment's addresses, for the environment the address's labels
name; no other namespace, once the installation's installer is upgraded to it, before which an
environment's own namespace stays admitted for an address made there
([`local-ca.yaml`](https://github.com/EmpoweredHouse/ehos-tools/blob/ehos_platform-v0.10.0/packages/ehos_platform/priv/manifests/local-ca.yaml),
[D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md),
[#828](https://github.com/EmpoweredHouse/eh-os/issues/828), [#846](https://github.com/EmpoweredHouse/eh-os/issues/846)). There what ties a name to its environment is a label, which only EHOS's
operator writes, on a route admission checks. Each address gets a certificate of its own, which
goes with its route.

### The public authority and what a workload trusts

On an installation with public certificates, no name constraint holds Let's Encrypt. The
`CAA` records at the company's DNS keep every other account and every other public authority from
the installation's host, but only while the company keeps them. Admission narrows what the
installation itself asks for, in place of the name constraint above: the console's certificate
only in EHOS's own namespace, for its host or the host a move goes to; an address only as a name of
two labels under the host, or a name under a domain the installation administrator allows, in the
namespace that holds every environment's addresses; and never a wildcard ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).

A workload verifies EHOS against Let's Encrypt's root certificates, not against an authority of the
installation's own. It accepts any certificate Let's Encrypt signed for the console's host, a
wildcard the company holds for its own domain included. Whoever has such a certificate and can
place themselves between a workload and the console, at the ingress controller or in the cluster's
DNS, can answer to the workload as the console ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).

## Connections to a database

An application's connection to its database is TLS only: the instance refuses anything else. The
application verifies the instance against the data authority, which its environment is given; the
application template configures that. EHOS's own database is reached over TLS, verified by default
against its own authority ([D-30](../../adr/0030-distribution-chart-waits-and-encrypts.md)).

A database outside the installation has a certificate EHOS does not issue. The Job that checks
it verifies it against the authorities the chart names for that resource alone, which the chart
gives the data's namespace and each environment apart from the data authority. An application
bound to one, and its grants Job, verify it against the same, mounted in their pods where the
data authority is ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).

A password login to a database is bound to the TLS channel: EHOS's own and its applications'
require channel binding. So whoever holds the data authority's key and sits on the network path
can neither take the password in clear nor relay the login. A database outside the installation,
and EHOS's own database when the installer names it, can lower it. The check of the first says
so, and the console for the second ([D-240](../../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md)).
The governance plane requires it on its login to its own database unless the installer lowered
it. It shows a lowered value at start, on the console's installation page, in the API and in
`ehosctl status` ([#2621](https://github.com/EmpoweredHouse/eh-os/issues/2621)). The operator's
Jobs require it on a data instance. On a database outside the installation they sign in at the
value its entry sets, which the check tries at `require` first and warns of when lower
([#2625](https://github.com/EmpoweredHouse/eh-os/issues/2625)). The operator gives each workload
the value for its database. An application that `ehos_app` 0.50.0 or later configured applies it
to the connection that the installer wrote, at `require` when the value is not set
([#2645](https://github.com/EmpoweredHouse/eh-os/issues/2645)).

What runs falls short of that for an application that an earlier `ehos_app` configured, and for a
second connection of an application that does not pass the value. Both keep Postgrex's default,
which binds only when the database offers it. An impostor that does not offer it can then ask for
the password. On a Postgrex older than 0.23 they never bind. The installer may not read and raise an
application's Postgrex requirement. Such an application holds `require` only on 0.23.1 or later.
On 0.23.0 it binds when the database offers it. D-240 names the first
departure, and [#2645](https://github.com/EmpoweredHouse/eh-os/issues/2645) the others.
Whoever holds a database's own server key can relay a login even at `require`.

## Who holds the keys

- The authorities' private keys are Kubernetes secrets, in cert-manager's namespace, EHOS's own or
  the data's. Neither the governance plane nor the operator reads them; cert-manager's controller
  reads every one of them, and trust-manager the keys in cert-manager's namespace. cert-manager's
  cainjector and CloudNativePG's operator can read them too, as every secret in the cluster
  ([others who reach as far](../cross-cutting/governance-plane-trust.md#others-who-reach-as-far))
  ([D-59](../../adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)). The client authority's key alone reaches all of an instance's data.
- Anyone the cluster lets make an issuer in cert-manager's namespace, or an issuer for the whole
  cluster, can sign with the data authority, or with the installation's own within its name
  constraint but outside the policy that narrows it. Anyone who may ask for a certificate in EHOS's
  namespace can have one signed by OpenBao's, which no policy narrows, and anyone who may in the
  data's namespace by the data authority. Nothing but the cluster's own permissions guards that.
- On an installation with public certificates, the key of each ACME account is a Kubernetes secret
  in cert-manager's namespace, beside the credential cert-manager uses to write, through the DNS
  server the installation runs, the record that proves the console's address. Whoever reads that
  namespace holds the console's account key and the credential for its challenge; with a pod the
  DNS server's network rule admits, that is enough for the console's certificate. The addresses' account passes its challenge over HTTP, through the ingress
  controller.
- Whoever can write in the DNS server's namespace, its pod, its volume, its configuration or its
  network rule, can write that record without the credential. Its API is plain HTTP inside the
  cluster, admitted from cert-manager's controller and, as every pod is, from its own node; the
  installer registers the one account
  from inside the DNS server's pod, then closes registration
  ([`acme-dns.yaml`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_platform/priv/manifests/acme-dns.yaml),
  [`EhosPlatform.PublicCertificates`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_platform/lib/ehos_platform/public_certificates.ex)).
- Whoever reads either account key can revoke what that account issued, and whoever reads a
  certificate's own key, the ingress controller for every address, can revoke that certificate. A
  client that checks revocation then refuses it until it is issued again.
- The account keys and the DNS server's volume are kept when EHOS is uninstalled. The keys are in
  the cluster's store, and so in any backup of it; nothing backs up the volume
  ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249), [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)).
- The DNS server's namespace holds a copy of the installation's credential for GHCR, since its
  image is in a private package; whoever reads Secrets there reads that token, as in EHOS's own
  namespace.
- The installation administrator holds all of them, with the cluster's own access.

## What is not TLS

The governance plane ends the console's TLS itself: the ingress controller passes the console's
address through by SNI, unopened, and plain HTTP to it reaches the governance plane's plain
listener, which only redirects to HTTPS, its HTTPS answers carrying HSTS
(`EhosWeb.Plugs.ForceSSL`, [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)). It reads its certificate again when
cert-manager renews it, without a restart (`EhosWeb.TLSCertificate`). The same holds for an
application's public address where that controller is Traefik: the application's route is served on
the controller's TLS entrypoint alone, and one route on port 80 redirects every name under the
installation's ([`application-https.yaml`](../../../deploy/charts/ehos/templates/application-https.yaml),
[#578](https://github.com/EmpoweredHouse/eh-os/issues/578)). With another controller the chart's
switch for it must be turned off; then, or where TLS ends at a proxy in front, that controller or
proxy must do both, or the application does. For applications, TLS ends at
the ingress controller.
From there to each workload and to the MCP server, from a workload
to its bus proxy, to a utility service and to the log collector, from the collector and the governance plane to the log store's proxy and on
to the store, and from the
collector to a destination for traces bound inside the cluster over HTTP, traffic is plain HTTP, the
log store's passwords and the destination's credential included. On one server it never leaves the
machine; on several it would cross the network
([#562](https://github.com/EmpoweredHouse/eh-os/issues/562)).

## What stays interim

- **A server's addresses warn.** An installation at a name derived from its server's address
  uses its own authority. A browser warns until a person trusts that authority
  ([D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).
  The chart asks the public ACME authority above for the console's and the addresses'
  certificates, from two accounts, and its admission holds each account to its names, as a test
  against Let's Encrypt's test server shows
  ([`public-certificates.yaml`](../../../deploy/charts/ehos/templates/public-certificates.yaml),
  [#1195](https://github.com/EmpoweredHouse/eh-os/issues/1195)). The installer turns that on for
  a new installation, with the DNS server it proves the console's address through, once the
  company's records are at its name servers
  ([EmpoweredHouse/ehos-tools#828](https://github.com/EmpoweredHouse/ehos-tools/pull/828),
  [#1236](https://github.com/EmpoweredHouse/eh-os/issues/1236)). Two production
  installations run under public certificates, each with an application at a mapped domain
  ([#1488](https://github.com/EmpoweredHouse/eh-os/issues/1488)). The
  governance plane checks the same records at the company's name servers each day and when a
  person asks, and the console shows each with its state and what to change, so a record removed
  is seen before a renewal fails; how it reaches those name servers and the addresses'
  certificates is [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)'s
  ([#1282](https://github.com/EmpoweredHouse/eh-os/issues/1282)). The installer also moves an
  installation that runs under its own authority to the public one at a host of the company's own:
  it makes the two accounts with the policy that holds them to their names before them, has the
  console's certificate for the new host issued while the old host is served, and only then
  changes the host and removes the installation's authority, its key and, last, the policy that
  admitted it ([EmpoweredHouse/ehos-tools#838](https://github.com/EmpoweredHouse/ehos-tools/pull/838)).
  A test against Let's Encrypt's test server moves an installation so, and sees a move whose
  console certificate is never issued leave the old host served
  ([#1301](https://github.com/EmpoweredHouse/eh-os/issues/1301)). The governance plane gives a
  mapped domain to the cluster once its DNS agrees, and withdraws one whose issuance failed, so
  cert-manager's backoff spends no more of Let's Encrypt's limits. A test against Let's Encrypt's
  test server maps a domain and gets its certificate
  ([`mapped_domain_flow_test.exs`](../../../test/cluster/mapped_domain_flow_test.exs)). Admission holds
  the addresses' account to the allowed domains beside the addresses' names
  ([plan](../../plans/an-installation-at-the-company-s-domain.md)). That DNS server answers the internet on port 53, with no
  rate limit of its own, and every address the public authority signs, an ephemeral environment's
  included, is published in the Certificate Transparency logs ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md),
  [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)). An installation on that derived name keeps its own
  authority until the installer moves it: it is a trial.
- **An application that an earlier `ehos_app` configured does not require channel binding.** Its
  driver binds only when the database offers it, and on a Postgrex older than 0.23 never. The
  installer of `ehos_app` 0.50.0 or later must run on it again, and it must be deployed. Then the
  connection that the installer writes requires it, on Postgrex 0.23.1 or later. A second
  connection requires it only if it passes the value. Nothing shows which deployed
  applications still sign in so: PostgreSQL does not record whether a login was bound
  ([D-240](../../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md),
  [#2645](https://github.com/EmpoweredHouse/eh-os/issues/2645)).

Which workloads are reachable from outside is decided by their public entries, one address each
([D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)); a person's credential is checked by the application it is sent to; how one
application's identity reaches another, and any gateway in front of them, is still open
([G-19](../../ADR.md#g-19); [reachability](../application/reachability.md)).

## Where the detail is

Rotating the data authority: the chart's
[README](../../../deploy/charts/ehos/README.md#rotating-the-data-resources-ca). The installation's own
is not rotated; a server made again gets a new one ([INSTALLING.md](../../INSTALLING.md)).

Part of [Operation](../operation.md).
