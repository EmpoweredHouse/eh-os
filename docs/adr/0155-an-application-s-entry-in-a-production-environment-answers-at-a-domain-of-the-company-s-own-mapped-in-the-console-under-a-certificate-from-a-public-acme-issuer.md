---
status: accepted
date: 2026-11-04
decision-makers: [Emil]
---

# D-155 · An application's entry in a production environment answers at a domain of the company's own, mapped in the console, under a certificate from a public ACME issuer

*Amended by [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)
(accepted, 4 November 2026, not built yet):* a mapped domain's `CNAME` points at
`edge.<the console's host>`, which a `CAA` record holds to the addresses' ACME account, and
admission also admits that account's names of two labels under the console's host.

Amends [D-55](0055-operator-realises-environments-and-deployments.md),
[D-56](0056-what-a-workload-is-given-at-start.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
and [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md).
Depends on [D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md).

## Context and problem statement

An application's public entry answers at one host: `<application>` for its entry `web`, or
`<application>-<entry>` for another, then `.<environment>.<the console's host>`
(`Ehos.Operator.Workload.host/4`, D-55). The operator's admission policy holds every Ingress in
`ehos-addresses` to exactly that host and to the annotations of `environments.ingress`, so no route
claims the console's host or another application's (D-117,
`deploy/charts/ehos/templates/operator-admission.yaml`). On an installation outside the local
cluster the console's host is `ehos.<a-b-c-d>.sslip.io`, and every certificate comes from the
installation's own CA, whose name constraint admits only names under it (D-62).

That is right for a trial and for test environments. It is not what a company puts in front of the
people who use its production application: they are given `ledger.client.example`, under a
certificate their browser already trusts. The first production installation asked for it on
4 November 2026. Hosting platforms offer it the same way: Cloud Run's *domain mappings*, for one,
take a domain in the console, show the DNS record to create, and show the mapping's state until its
certificate is issued.

A domain the company owns cannot be certified by the installation's CA; it needs a public issuer,
and today none is admitted: the policy on `ehos-addresses` refuses the orders, challenges and solvers
an ACME issuer makes there (`deploy/charts/ehos/templates/addresses.yaml`). And the host is more
than a route. A workload builds both its sign-in's return address and its sign-out's from
`PHX_HOST` (ehos_app's `runtime_sign_in.exs.eex`), EHOS compares each as an exact string (D-68), and
Phoenix checks a socket's origin against the same host. `PHX_HOST` is the host of the workload's
entry `web`, or of its first public entry (D-56, `Ehos.Operator.Workload`).

A mapped domain is not enough alone. EHOS's sign-in is on the console's host (`/authorize`), so a
person who opens the mapped domain is sent to a page under the installation's own CA, and the
browser warns there. The console's host needs a public certificate first, which D-158 decides
with the installation at a domain of the company's own. Replacing sslip.io for test installations
is a separate decision.

## Decision drivers

1. Nobody signs people in at a domain the company does not own. A mapping can send every sign-in of
   a production application, with its authorization codes, to the domain's host.
2. No route claims a host that is not its own: not the console's, not another application's, not a
   domain the company did not list. What the API server can hold, it holds (D-55, D-117), and the
   record says where the operator's code holds the rest.
3. Plain HTTP never serves a production application.
4. P-7: EHOS configures the path and is not on it. A mapping keeps serving while the governance
   plane is down ([FM-11](../TESTING.md#outages)).
5. A person maps a domain without reading Kubernetes, and EHOS needs nothing from the company but a
   DNS record: no DNS provider credentials, no certificate or key handed over.
6. The ingress controller reads no more than D-117 gave it.

## Considered options

Which domains may be mapped:

1. **The domains the installation administrator lists**, in the chart, held by admission.
2. **A TXT record per domain**, proving the domain is the company's, as Cloud Run proves it through
   Search Console.
3. **Any domain whose DNS points at the installation.**

How the certificate is issued:

1. **cert-manager with an ACME `ClusterIssuer` (Let's Encrypt), HTTP-01 through Traefik.**
2. **Traefik's own ACME resolver.**
3. **ACME DNS-01** with credentials for the company's DNS provider.
4. **The company uploads a certificate and its key.**

What the canonical host does while its entry is mapped:

1. **Its route is withdrawn.**
2. **It redirects permanently to the mapped domain**, by a Traefik `Middleware`.
3. **It keeps serving the application beside the domain.**

## Decision outcome

Chosen: **the domains the installation administrator lists**, because it is the only option under
which the API server holds which domains can be mapped, against a compromised governance plane or
operator too (driver 2); a TXT record proves ownership to the governance plane alone. Chosen:
**cert-manager with an ACME `ClusterIssuer`, HTTP-01**, because it is the issuer that already
issues every address's certificate and needs only the DNS record (driver 5). Chosen: **the canonical
route is withdrawn**, because an application has one host its sign-in returns to and its sockets
accept, and a redirect would need the ingress controller to read Traefik's own kinds in
`ehos-addresses` (driver 6) for a target the API server cannot check.

Driver 1 is held by the governance plane: its client returns a sign-in only to the addresses of a
mapping it made under an allowed domain, compared as exact strings (D-68). That holds against a
compromised operator, which can set a workload's `PHX_HOST` but not what EHOS returns to. Against a
compromised governance plane nothing holds it, as today (D-115).

"A production environment" is an environment whose type is `production`: every environment but an
ephemeral one (D-98). An ephemeral environment's addresses come and go, and a DNS record left
behind would point at an address the installation no longer serves.

**The allowed domains.** The chart gains `environments.domains.allowed`, a list of DNS names the
installation administrator sets at install (`client.example`), empty by default. The chart fails on
a value that is not a lowercase A-label of at least two labels, or that is the console's host or
under it. A value on the Public Suffix List, such as `co.uk`, is refused by the installer when it
sets the list, and by the governance plane, which maps nothing under it: both read the list from a
library that the dependency updates keep current. Helm cannot fetch the list when it renders, and a
copy kept in the chart would go stale. Here and below, a name is *under* an allowed domain when
it is that domain or ends with `.` and that domain, on a label boundary. With the list empty,
nothing can be mapped.

**What a mapping is.** A record of the governance plane: a domain, the application, the
environment and the entry it serves, who made it and when, and its state. The governance plane
keeps a domain in one form, lowercase and as its IDNA A-label, with no trailing dot, at most 200
characters. It refuses a domain that is not under an allowed one, the console's host or a name
under it, one already mapped, and a zone's apex, which has an `SOA` record: an apex cannot be a
`CNAME`, and its own `CAA` record is the company's, so no record of D-158's holds which account may
issue for it. An entry has at most one mapped domain. A
mapping comes only from this record: a deployment that names a domain is refused.

**Applications that name it.** Another application's workload is given this application's
canonical address in `EHOS_SIGN_IN_APPLICATIONS` (D-68). The address stays its name as `resource`,
so its credentials keep working; a call it makes to that address finds no route once the entry
`web` is mapped. The console shows, before a person maps the entry `web` and while it is mapped, the
applications whose deployments in that environment name it in `sign_in.applications`, and says that
their calls to the canonical address stop. It refuses neither the mapping nor their deployments: a
deployment right must not veto a mapping, nor a mapping a rollback.

**Only with public certificates.** The console refuses a mapping, and says why, until the
installation has public certificates (D-158). While a domain is mapped, the installer refuses to
move the installation to another host, or back to its own CA.

**Who maps one.** A person with the new capability `ehos.domain.manage` on the platform, in the
console, through EHOS's API, and with `ehosctl`. Each mapping and removal is recorded in the audit.
The console lists the mappings: domain, what it is mapped to, state, who added it, when.

**The DNS record.** The console shows the record to create: a `CNAME` to `edge.<the console's host>`,
which D-158's wildcard `CAA` record holds to the addresses' ACME account and to `http-01`. The
server's address, which `edge` resolves to, should be one that outlives the server
([D-124](0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md)).

**The DNS check.** The governance plane asks the domain's authoritative name servers, not a caching
resolver, with a timeout, one check per mapping at a time. A check *agrees* when the domain is
the record the console showed, a `CNAME` to `edge.<the console's host>`, followed to that name's
`A` records, which are the server's address; and when no name on the way has an `AAAA` record,
which Let's Encrypt would try first; it *disagrees* on
any other answer, a missing name included; a timeout or a server failure is *unknown*. It detects a
record that the company changed or left behind. It is no defence against the owner of the domain's
DNS, who can answer the governance plane and the rest of the world differently: the allowed domains
are that defence. Nor does it see the server's address go to someone else while the target stays
the same, which a reserved address (D-124) prevents.

**The states.** Only the entry `PHX_HOST` names (D-56) changes the client and the workload; a
mapping of another entry goes from *Issuing* to *Active* once the certificate is ready.

- *Waiting for DNS*: the governance plane checks the DNS, with backoff, until it agrees, and the
  console says what it waits for. A missing or stale record so spends none of Let's Encrypt's failed
  validations. A domain behind a proxying CDN never agrees, and stays here.
- *Issuing*: the client still accepts the canonical addresses alone. The governance plane adds the
  mapping, under its entry, to the `EhosDeployment` it writes for the deployment in force, and to
  each one it writes after it; the recorded decision's spec is not changed. The operator writes the
  mapped Ingress and cert-manager asks Let's Encrypt. The mapped Ingress answers, but the
  application is not usable at the domain until *Active*.
- *Switching*: the operator reports the certificate ready, and the governance plane checks the DNS
  again. If it disagrees, the mapping goes back to *Waiting for DNS*. If it agrees, the client
  accepts the mapped return and sign-out addresses beside the canonical ones, and then the
  governance plane marks the mapping switched, in this and every later `EhosDeployment`. The mark is
  in the spec, which only the governance plane writes. On the mark, the operator rolls the workload
  out with `PHX_HOST` set to the domain. An operator that follows the mark so never starts a
  workload whose return address the client does not accept; a compromised one can, and the client's
  list still decides where a sign-in returns.
- *Active*: the rollout is complete. The operator withdraws the canonical Ingress, keeping the
  entry's `ExternalName` Service, which the mapped Ingress names, and the client accepts the mapped
  addresses alone.
- *Failed*, with cert-manager's reason. The operator withdraws the mapped Ingress, and with it its
  `Certificate`, so cert-manager's own backoff spends no more of Let's Encrypt's limits; a person
  retries it or removes the mapping.
- *Lost*: the governance plane checks the DNS of a switching or active mapping every hour. When two
  checks in a row disagree, the client stops accepting the mapped addresses, since whoever answers at
  the domain would receive the sign-ins, and the console says so. One unknown check changes nothing,
  so a short failure of the name servers does not stop sign-in; six checks in a row that do not
  agree, unknown or not, make the mapping *Lost* too. Sign-in then fails closed: the workload still
  returns to the domain, and nothing returns there. The mapping stays *Lost* until two checks in a
  row agree and the operator reports its certificate ready and unexpired, when the client accepts the
  mapped addresses again and the mapping is *Active*, or until a person removes it. A change of the
  company's DNS so stays unseen for up to two hours, or six while its name servers do not answer,
  and while the governance plane is down. A failed renewal while active is shown too; the
  certificate still has a third of its lifetime.

Removing a mapping, from any state, runs these steps in order: the canonical Ingress comes back and
its certificate is issued; the client accepts the canonical addresses again, and keeps the mapped
ones beside them only for a *Switching* or *Active* mapping, which it already accepts them for; it
never starts to accept the mapped addresses during removal; the governance plane clears the
switched mark, and the operator rolls the workload out with the canonical `PHX_HOST`; once that
rollout is complete, the client accepts the canonical addresses alone; and only then is the mapped
Ingress removed, its `Certificate` and Secret with it, by the owner reference cert-manager sets
(`enableCertificateOwnerRef`, which ehos_platform's installer turns on). The console then says to
delete the DNS record.

**What the operator writes**, in `ehos-addresses`: an Ingress whose name is the domain, so
Kubernetes refuses a second one for it, with that one host, the entry's `ExternalName` Service, TLS
with the Secret `ehos-tls-<its name>`, and the annotations of `environments.domains.annotations`.
The chart makes those from `environments.ingress`'s, with the same entrypoint, TLS and HSTS
annotations, and the ACME `ClusterIssuer` in place of the installation's.

**What the chart and the installer add:**

- the ACME `ClusterIssuer`, with its directory (`environments.domains.acme.server`, Let's Encrypt's
  by default) and the CA to trust it by (`caBundle`, for a test server), and its HTTP-01 solver with
  the Traefik class annotation and `serviceType: ClusterIP`;
- a route on port 80 at the lowest priority that redirects to HTTPS every allowed domain and every
  name under one, as one `HostRegexp`, `^(.+\.)?(<d1>|<d2>)$`, from the values the chart checked,
  beside the one `application-https.yaml` makes for names under the console's host, so
  cert-manager's solver route wins for its one path;
- default-deny network rules in `ehos-addresses`, which admit the solver's pods from Traefik on
  8089 only and let them reach nothing, and a rule that lets Traefik reach those pods on 8089;
- the namespace's `default` service account with `automountServiceAccountToken: false`, and a
  `ResourceQuota` on its pods;
- in ehos_platform's installer (ehos-tools), cert-manager's solver image pinned by digest from the
  same release it installs.

**What the admission policies hold:**

- an Ingress labelled as a mapping has a name that is its one host and its TLS host, under an
  allowed domain and not the console's or under it, a backend Service and a Secret named after its
  labels, and exactly `environments.domains.annotations`; the rules that hold a canonical Ingress
  today get a branch for it;
- in `ehos-addresses`, cert-manager's controller, by its username, may also write ACME `orders` and
  `challenges` and the solver's Pod, Service and Ingress. The Pod runs the pinned solver image under
  Pod Security `restricted`, with no volume. The Service is `ClusterIP`. The Ingress has one host,
  not a wildcard, under an allowed domain and not the console's or under it, or, by D-158, of the
  form `<label>.<label>.<the console's host>`, one path under
  `/.well-known/acme-challenge/`, a backend Service carrying the solver's label, no `tls`, and the
  solver's annotations alone;
- a `Certificate` naming the ACME `ClusterIssuer` is admitted only in `ehos-addresses`, with
  `dnsNames` under an allowed domain and not the console's or under it, or, by D-158, of the form
  `<label>.<label>.<the console's host>`, and no other name, address
  or URI; a `CertificateRequest` naming it only there, from cert-manager; and a Kubernetes
  `CertificateSigningRequest` for its signer is refused, as for the data CA.

The ACME account key stays a Secret in cert-manager's namespace: an `Issuer` of `ehos-addresses`
would put it where Traefik reads Secrets, and whoever holds it can revoke every mapped certificate.

**What the API server does not hold.** It holds which domains can be mapped, never the console's,
and one route for a domain at a time. It does not hold which application and entry a domain belongs
to: CEL cannot tie an Ingress's backend to an application, only to a name, so a compromised operator
can withdraw one application's mapped Ingress and make the same name for another, within the
allowed domains. That is held by the governance plane and the operator's code.

**Sign-in.** EHOS's client of a workload holds a list of return addresses and a list of sign-out
addresses instead of one of each (`Ehos.SignIn.Client`), both checks compare against the list, and
`Ehos.SignIn.Clients.Deployments` derives them from the entry `PHX_HOST` names and its mapping's
state. The canonical address stays the application's name as `resource` (D-68), and other
applications are still given it in `EHOS_SIGN_IN_APPLICATIONS`; a workload names no `resource` for
its own application (eh_os_contract_auth's `EhOsContract.Auth.SignIn.Renewal`).

**D-117, revisited** as its condition asks: cert-manager's controller still takes no connection from
outside. What the internet reaches is the solver's pod, through Traefik, with no volume, no token and
no network path of its own; Traefik still reads its two namespaces alone, and D-117's choice stands.

### Consequences

- Good, because the company's people see the company's domain under a certificate their browser
  trusts, with nothing but a DNS record to create.
- Good, because no mapping can claim a domain the installation administrator did not list, whoever
  asks for it.
- Good, because the mapping is in the cluster's objects, so it keeps serving while the governance
  plane is down (P-7).
- Bad, because a mapping needs the installation administrator first, when the company adds a domain
  to the list; a person with `ehos.domain.manage` cannot map a new one alone.
- Bad, because a person with `ehos.domain.manage` can still move a production application to
  another name under an allowed domain, and with it every sign-in. That person holds a platform
  capability, and the move is recorded.
- Bad, because the installation depends on Let's Encrypt for every mapped domain, within its
  limits: 300 new orders per account in 3 hours, 5 failed validations per host in an hour, 5
  certificates for the same names in a week, which mapping and removing a domain again and again
  reaches, and 50 certificates per registered domain in a week, shared with the company's other
  certificates under it. Renewals are exempt from most of them. cert-manager renews at two thirds of
  a certificate's lifetime, and a failed renewal is shown in the console.
- Bad, because HTTP-01 needs port 80 open to the internet, which the server modules open already
  (`deploy/tofu/*/main.tf`), and the cluster able to reach its own public address for
  cert-manager's self-check; a network that does not loop back fails, and the state says so.
- Bad, because pods now run in `ehos-addresses`, which holds every address's certificate, and are
  reached from the internet through Traefik. Admission holds them to the solver's image, with no
  volume and no token, and the network rules to Traefik alone.
- Bad, because the canonical host stops answering once its entry is mapped. A bookmark of it breaks,
  and so does anything outside EHOS that calls the application there.
- Bad, because a workload of another application that calls a mapped application at its canonical
  address, the one in `EHOS_SIGN_IN_APPLICATIONS`, finds no route there. The console warns before
  the mapping. Giving that workload the domain would change D-68's variable, and is left to a record
  of its own when such an application needs it.
- Bad, because a lost mapping stops sign-in at the domain until its DNS agrees again or a person
  removes it, and the canonical host has no route meanwhile.
- Bad, because a mapping of the entry `PHX_HOST` names rolls the workload out twice, when it is
  switched and when it is removed, and a person signed in at one host signs in again at the other.
- Bad, because a DNS record the company leaves behind can be taken over: when the server's address
  goes to someone else, they can get a certificate for the domain. The console says to delete the
  record, a lost mapping stops being a return address, and a reserved address (D-124) makes it less
  likely.
- Bad, because `Ehos.SignIn.Client` changes shape, which the conformance build compiles against.
- Neutral: every mapped domain is in the public Certificate Transparency logs, as every public
  certificate is. A mapped domain shares its cookie scope with the company's other sites under the
  same parent, and with the console when the console's host is under it (D-158).

### Confirmation

What must be written, since no test holds it yet:

- the Cluster job's admission tests refuse a mapped Ingress outside the allowed domains, for the
  console's host or a name under it, with a name other than its host, and with other annotations; a
  solver Pod with a volume or another image; a solver Service that is not `ClusterIP`; a solver
  Ingress for a host outside the allowed domains, for the console's host, with a wildcard or with
  `tls`; a `Certificate` naming the ACME issuer outside `ehos-addresses` or for another name; a
  `CertificateSigningRequest` for its signer; and any of these from an account that is not
  cert-manager's. A second Ingress for a mapped domain is refused by Kubernetes, by its name;
- the chart's tests fail a value of `environments.domains.allowed` that is not a lowercase A-label,
  or is the console's host or under it;
- a cluster test against a Pebble ACME server in the cluster, on an installation with public
  certificates (D-158), maps a domain, sees it reach *Active*,
  signs in and out at the domain, sees plain HTTP to it redirected
  to HTTPS with HSTS, sees the canonical host withdrawn, and removes the mapping, signing in at the
  canonical host again, with sign-in working through both rollouts; after removal a return address
  at the domain is refused;
- the governance plane's tests refuse a domain outside the allowed ones, under an allowed one that
  is a public suffix, mapped twice, the console's host or under it, a zone's apex, longer than 200
  characters, or into an ephemeral environment, a deployment that names a domain, and a person without `ehos.domain.manage`
  ([FM-21](../TESTING.md#authority)); the mapped return address before *Switching*, and after two
  checks in a row disagree or six do not agree; one timeout of the name servers changes no state; a
  mapping goes back to *Waiting for DNS* when the check at *Switching* disagrees, and back to
  *Active* when a lost one's DNS agrees again and its certificate is ready and unexpired, never
  before; a deployment written while a mapping is switched carries the mark; removal keeps both
  addresses until the rollout back is complete; and removal from *Waiting for DNS*, *Issuing*,
  *Failed* or *Lost* refuses the mapped addresses throughout. The operator's tests roll a workload
  out with the domain only once the mapping is marked switched;
- `docs/ehosctl.md` has the mapping's routes, held to the router by its test.

## Pros and cons of the options

### The domains the installation administrator lists

- Good, because the API server holds it, whoever asks.
- Bad, because adding a domain is a change to the installation, not to the console.

### A TXT record per domain

- Good, because a person proves a new domain without the installation administrator.
- Bad, because the proof is checked by the governance plane alone; a compromised one, or a person
  with the capability and a domain of their own, maps what they like.

### Any domain whose DNS points at the installation

- Good, because it is the simplest.
- Bad, because the domain's owner controls that DNS: whoever holds the capability maps a domain of
  their own, then points it elsewhere, and every sign-in goes with it.

### cert-manager, ACME HTTP-01

- Good, because cert-manager already issues every address's certificate, and its `Certificate`
  carries the state the console shows.
- Good, because it needs nothing from the company but the DNS record.
- Bad, because its solver runs pods in `ehos-addresses`, which the policies, the network rules and a
  quota must hold.

### Traefik's own ACME resolver

- Good, because no solver pod runs anywhere.
- Bad, because the keys are in Traefik's storage, not Secrets the policies see, and the state is in
  Traefik's logs, not an object the operator reads.
- Bad, because the internet-facing process gets an account with Let's Encrypt and storage of its
  own, which D-117 kept small.

### ACME DNS-01

- Good, because it needs no open port 80, and can issue wildcards.
- Bad, because EHOS would hold credentials for the company's DNS provider, one integration per
  provider.

### The company uploads a certificate

- Good, because a company that must use its own CA can.
- Bad, because a person handles a private key, and renewing it is theirs to remember.
- Neutral: it can be added later beside ACME without changing the mapping.

### The canonical route is withdrawn

- Good, because the application has one host, and nothing new is read by the ingress controller.
- Bad, because the canonical host stops answering.

### The canonical host redirects

- Good, because a link to the canonical host still works.
- Bad, because Traefik's CRD provider takes namespaces, not kinds: reading a `Middleware` in
  `ehos-addresses` means reading every Traefik kind there, `IngressRouteTCP` and `TLSStore`
  included.
- Bad, because the API server cannot check the redirect's target against the mapping, so a
  compromised operator makes every canonical host an open redirect.
- Bad, because the canonical Ingress's middleware annotation already names HSTS, so the policy
  would have to parse one comma-separated value.

### The canonical host keeps serving

- Good, because nothing in front of it changes.
- Bad, because the application would have to accept two origins and two return addresses, which
  every generated application's configuration would have to learn.

## More information

Decided under [#1164](https://github.com/EmpoweredHouse/eh-os/issues/1164).

How a mapping reaches the cluster was also weighed as a cluster-scoped `EhosDomainMapping` object,
read by the admission policy as a parameter. The allowed domains in the chart hold what the API
server can hold without one, and which application a domain belongs to could not be held either way.

With D-158, the `CNAME` target is `edge.<the console's host>`, and a test environment's addresses
are under the company's domain without any mapping. Revisit when a company needs its own CA (an
uploaded certificate) or a wildcard (DNS-01).
