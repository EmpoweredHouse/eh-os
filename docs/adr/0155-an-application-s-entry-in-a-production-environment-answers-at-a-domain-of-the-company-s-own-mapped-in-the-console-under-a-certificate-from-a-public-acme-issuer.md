---
status: proposed
date: 2026-11-04
decision-makers: [Emil]
---

# D-155 · An application's entry in a production environment answers at a domain of the company's own, mapped in the console, under a certificate from a public ACME issuer

Amends [D-55](0055-operator-realises-environments-and-deployments.md),
[D-56](0056-what-a-workload-is-given-at-start.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
and [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md).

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
entry `web`, or of its first public entry (`Ehos.Operator.Workload.phx_host/2`, D-56).

Moving the whole installation to a domain of the client's
([#248](https://github.com/EmpoweredHouse/eh-os/issues/248)) and replacing sslip.io for test
installations are separate decisions, and neither is needed for this one.

## Decision drivers

1. Nobody signs people in at a domain the company does not own. A mapping can send every sign-in of
   a production application, with its authorization codes, to the domain's host.
2. No route claims a host that is not its own: not the console's, not another application's. What
   the API server can hold, it holds (D-55, D-117), and the record says where the operator's code
   holds the rest.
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

Chosen: **the domains the installation administrator lists**, because it is the only option the API
server can hold, against a compromised governance plane or operator too (drivers 1 and 2); a TXT
record proves ownership to the governance plane, which is the part a mapping would be abused
through. Chosen: **cert-manager with an ACME `ClusterIssuer`, HTTP-01**, because it is the issuer
that already issues every address's certificate and needs only the DNS record (driver 5). Chosen:
**the canonical route is withdrawn**, because an application has one host its sign-in returns to
and its sockets accept, and a redirect would need the ingress controller to read Traefik's own
kinds in `ehos-addresses` (driver 6) for a target the API server cannot check.

"A production environment" is an environment whose type is `production`: every environment but an
ephemeral one (D-98). An ephemeral environment's addresses come and go, and a DNS record left
behind would point at an address the installation no longer serves.

**The allowed domains.** The chart gains `environments.domains.allowed`, a list of DNS names the
installation administrator sets at install (`client.example`), empty by default. A domain may be
mapped only when it is one of them or under one, on a label boundary. With the list empty, nothing
can be mapped.

**What a mapping is.** A record of the governance plane: a domain, the application, the
environment and the entry it serves, who made it and when, and its state. The governance plane
keeps a domain in one form, lowercase and as its IDNA A-label, with no trailing dot, at most 200
characters. It refuses a domain that is not under an allowed one, the console's host, a name under
or above the console's host, or one already mapped. An entry has at most one mapped domain.

**Who maps one.** A person with the new capability `ehos.domain.manage` on the platform, in the
console, through EHOS's API, and with `ehosctl`. Each mapping and removal is recorded in the audit.
The console lists the mappings: domain, what it is mapped to, state, who added it, when.

**The DNS record.** The console shows the record to create: a `CNAME` to the installation's own name
when it has one (#248) and the domain is not a zone's apex, otherwise an `A` record to the server's
address, which the installer sets as `environments.domains.target`. That address should be one that
outlives the server ([D-124](0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md)).

**The states.**

- *Waiting for DNS*: the governance plane resolves the domain's `A` and `AAAA` records, with a
  timeout and backoff, and waits until every address is the target, so a missing or stale record
  spends none of Let's Encrypt's failed validations. The check is advisory: what the cluster's
  resolver answers can differ from what Let's Encrypt sees. A domain behind a proxying CDN never
  matches, and stays here.
- *Issuing*: the governance plane writes the mapping into the spec of the deployment in force, under
  its entry, as `domain`, and keeps it there across deployments. The operator writes the mapped
  Ingress; cert-manager asks Let's Encrypt.
- *Switching*: the certificate is ready. When the entry is the one `PHX_HOST` names, EHOS's client
  for the workload accepts both the canonical and the mapped return and sign-out addresses, and the
  operator rolls the workload out with `PHX_HOST` set to the domain.
- *Active*: the rollout is complete. The operator withdraws the canonical Ingress, and the client
  accepts the mapped addresses alone.
- *Failed*, with cert-manager's reason. A person retries it or removes the mapping; nothing retries
  on its own.

Removing a mapping runs the same steps backwards: the canonical Ingress comes back, the client
accepts both, the workload rolls out with the canonical `PHX_HOST`, and the mapped Ingress, its
certificate and its Secret are removed. The console then says to delete the DNS record. While a
mapping is active, the governance plane checks its DNS again each day and shows when it no longer
points at the installation.

**What the operator writes**, in `ehos-addresses`: an Ingress whose name is the domain, so
Kubernetes refuses a second one for it, with that one host, the entry's own `ExternalName` Service,
TLS with the Secret `ehos-tls-<the mapping's id>`, and the annotations of
`environments.domains.annotations`. The chart makes those from `environments.ingress`'s, with the
same entrypoint, TLS and HSTS annotations, and the ACME `ClusterIssuer` in place of the
installation's.

**What the chart adds:**

- the ACME `ClusterIssuer`, its HTTP-01 solver with the Traefik class annotation and
  `serviceType: ClusterIP`;
- a route on port 80 at the lowest priority that redirects every name under an allowed domain to
  HTTPS, beside the one `application-https.yaml` makes for names under the console's host, so
  cert-manager's solver route wins for its one path;
- default-deny network rules in `ehos-addresses`, which admit the solver's pods from Traefik on
  8089 only and let them reach nothing, and a rule that lets Traefik reach those pods on 8089;
- a `ResourceQuota` on pods in `ehos-addresses`.

**What the admission policies hold:**

- an Ingress labelled as a mapping has a name that is its one host and its TLS host, under an
  allowed domain and not the console's or under it, its own application's `ExternalName` Service, the
  Secret its labels name, and exactly `environments.domains.annotations`;
- in `ehos-addresses`, cert-manager's controller, by its username, may also write ACME `orders` and
  `challenges` and the solver's Pod, Service and Ingress; the Pod runs cert-manager's solver image
  by digest under Pod Security `restricted`, with no volume and no service account token; the
  Service is `ClusterIP`; the Ingress has one host under an allowed domain and one path under
  `/.well-known/acme-challenge/`;
- a `Certificate` or `CertificateRequest` naming the ACME `ClusterIssuer` is admitted only in
  `ehos-addresses`, and only for a host under an allowed domain.

The ACME account key stays a Secret in cert-manager's namespace: an `Issuer` of `ehos-addresses`
would put it where Traefik reads Secrets, and whoever holds it can revoke every mapped certificate.

**What the API server does not hold.** It holds that a mapped host is under an allowed domain and
never the console's, and that there is one route for it at a time. Which application and entry a
domain belongs to is held by the governance plane and the operator's code: a compromised operator
can withdraw one application's mapped Ingress and make the same name for another, within the
allowed domains. Naming the Secret after the mapping keeps the first application's certificate from
going with it.

**Sign-in.** The canonical address stays the application's name as `resource` (D-68), and other
applications are still given it in `EHOS_SIGN_IN_APPLICATIONS`. A workload names no `resource` for
its own application (eh_os_contract_auth's `EhOsContract.Auth.SignIn.Renewal`), so nothing more changes there.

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
- Bad, because the installation depends on Let's Encrypt for every mapped domain, for its first
  certificate and each renewal, within its limits: 300 new orders per account in 3 hours, 5 failed
  validations per host in an hour, and 5 certificates for the same domain in a week, which mapping
  and removing a domain again and again reaches. cert-manager renews 30 days ahead, and a failed
  renewal is a state the console shows.
- Bad, because HTTP-01 needs port 80 open to the internet, which the server modules open already
  (`deploy/tofu/*/main.tf`), and the cluster able to reach its own public address for
  cert-manager's self-check; a network that does not loop back fails, and the state says so.
- Bad, because pods now run in `ehos-addresses`, which holds every address's certificate, and are
  reached from the internet through Traefik. This meets D-117's condition for revisiting it.
  Admission holds them to the solver's image, with no volume and no token, and the network rules to
  Traefik alone.
- Bad, because the canonical host stops answering once its entry is mapped. A bookmark of it breaks,
  and so does anything that calls it: another workload that reaches the application by its canonical
  address must use the domain.
- Bad, because a mapping of the entry `PHX_HOST` names rolls the workload out twice, when it becomes
  active and when it is removed.
- Bad, because a DNS record the company leaves behind can be taken over: when the server's address
  goes to someone else, they can get a certificate for the domain. The console says to delete the
  record and shows when one no longer points at the installation; a reserved address (D-124) makes
  it less likely.
- Neutral: every mapped domain is in the public Certificate Transparency logs, as every public
  certificate is. A mapped domain shares its cookie scope with the company's other sites under the
  same parent.

### Confirmation

What must be written, since no test holds it yet:

- the Cluster job's admission tests refuse a mapped Ingress outside the allowed domains, for the
  console's host or a name under it, with a name other than its host, with other annotations, and
  with another Secret; a solver Pod with a volume or another image; a solver Service that is not
  `ClusterIP`; a solver Ingress for a host outside the allowed domains; a `Certificate` naming the
  ACME issuer outside `ehos-addresses`; and any of these from an account that is not cert-manager's;
- a cluster test against a Pebble ACME server in the cluster maps a domain, sees it reach *Active*,
  signs in and out at the domain, sees plain HTTP to it redirected to HTTPS with HSTS, sees the
  canonical host withdrawn, and removes the mapping, signing in at the canonical host again, with
  sign-in working through both rollouts;
- the governance plane's tests refuse a domain outside the allowed ones, mapped twice, under or
  above the console's host, longer than 200 characters, or into an ephemeral environment, and a
  person without `ehos.domain.manage` ([FM-21](../TESTING.md#authority));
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

Revisit when the installation itself gets a domain of the client's (#248): the `CNAME` target
becomes the installation's name, and a test environment's addresses are under the client's domain
without any mapping. Revisit too when a company needs its own CA (an uploaded certificate) or a
wildcard (DNS-01).
