---
status: proposed
date: 2026-11-04
decision-makers: [Emil]
---

# D-155 · An application's entry in a production environment answers at a domain of the company's own, mapped in the console, under a certificate from a public ACME issuer

Amends [D-55](0055-operator-realises-environments-and-deployments.md),
[D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
[D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)
and [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md).

## Context and problem statement

An application's public entry answers at one host, `<entry label>.<environment>.<installation
domain>` (D-55), and nothing else: the operator's admission policy holds every Ingress in
`ehos-addresses` to exactly that host, so no route claims the console's host or another
application's (D-117). On an installation outside the local cluster the installation domain is
`ehos.<a-b-c-d>.sslip.io` and the certificate comes from the installation's own CA, whose name
constraint admits only names under that domain (D-62).

That is right for a trial and for test environments. It is not what a company puts in front of the
people who use its production application: they are given `ledger.client.example`, not
`ledger.production.ehos.203-0-113-10.sslip.io`, under a certificate their browser already trusts.
The first production installation asked for it on 4 November 2026. Every hosting platform people
know offers it the same way: Cloud Run's *domain mappings*, for one, take a domain in the console,
show the DNS record to create, and show the mapping's status until its certificate is issued.

A domain the company owns cannot be certified by the installation's CA, which is constrained to the
installation's domain and which no browser trusts; it needs a public issuer. Today none is
admitted: the policy on `ehos-addresses` refuses what an ACME issuer makes there
(`deploy/charts/ehos/templates/addresses.yaml`). And the host is more than a route: a workload
builds its sign-in's return address from `PHX_HOST` (ehos_app's `runtime_sign_in.exs.eex`), EHOS
compares it as an exact string (D-68), and Phoenix checks a socket's origin against the same host.

Moving the whole installation to a domain of the client's
([#248](https://github.com/EmpoweredHouse/eh-os/issues/248)) and replacing sslip.io for test
installations are separate decisions, and neither is needed for this one.

## Decision drivers

1. No route claims a host that is not its own: not the console's, not another application's
   canonical host, not another application's mapped domain. Held by the API server, not by the
   operator's code (D-55, D-117).
2. P-7: EHOS configures the path and is not on it. A mapping keeps serving while the governance
   plane is down.
3. A person maps a domain without reading Kubernetes: one form, one DNS record to copy, a status
   that says what it waits for.
4. Nothing EHOS needs from the company but the DNS record: no DNS provider credentials, no
   certificate or key handed over.
5. Kubernetes' and cert-manager's own mechanisms before anything EHOS writes itself.

## Considered options

How the certificate is issued:

1. **cert-manager with an ACME `ClusterIssuer` (Let's Encrypt), HTTP-01 through Traefik**, its
   solver admitted in `ehos-addresses` by the policy.
2. **Traefik's own ACME resolver**, with the certificates in Traefik's storage.
3. **ACME DNS-01** with credentials for the company's DNS provider.
4. **The company uploads a certificate and its key** in the console.

How a mapping reaches the cluster and is confined:

1. **In the spec of the deployment in force**, under its entry, and an Ingress named after the
   domain itself.
2. **A cluster-scoped `EhosDomainMapping` object** per mapping, as an admission policy's parameter.

What the canonical host does once the mapping is active:

1. **Redirects permanently to the mapped domain.**
2. **Keeps serving the application beside it.**

## Decision outcome

Chosen: **cert-manager with an ACME `ClusterIssuer`, HTTP-01**, because it uses the issuer
cert-manager already runs for every other address, needs only the DNS record (driver 4), and keeps
each certificate's key in a Secret of `ehos-addresses` as every address's is. Chosen: **the
mapping in the deployment's spec, with an Ingress named after the domain**, because Kubernetes then
refuses a second route for the same domain by the name alone. Chosen: **the canonical host
redirects**, because an application has one address its sign-in returns to and its sockets accept.

**What a mapping is.** A record of the governance plane: a domain, the application, the
environment and the entry it serves, who made it and when, and its state. A domain is mapped at
most once in the installation. It is refused when it is not a valid DNS name, when it is the
console's host or a name under the installation's domain, or when the environment is ephemeral
(D-98): an ephemeral environment's addresses come and go, and a DNS record left behind would point
at an address the installation no longer serves. An entry has at most one mapped domain.

**Who maps one.** A person with the new capability `ehos.domain.manage` on the platform, in the
console, through EHOS's API, and with `ehosctl`; each mapping and removal is recorded in the audit.
The console lists the mappings as Cloud Run does: domain, what it is mapped to, state, who added it,
when.

**The DNS record.** The console shows the record to create: a `CNAME` to the installation's name
when the installation has a name of its own (#248), otherwise an `A` record to its address. The
installer sets that target as `environments.domains.target`.

**The states.**

- *Waiting for DNS*: the governance plane resolves the domain and compares it with the target. It
  asks for nothing until they agree, so a mapping whose record is missing spends none of Let's
  Encrypt's failed validations.
- *Issuing the certificate*: the governance plane writes the mapping into the spec of the
  deployment in force, under its entry, as `domains`, and keeps it there across deployments. The
  operator writes the Ingress, cert-manager asks Let's Encrypt.
- *Active*: the operator reports the certificate ready. The workload is restarted with `PHX_HOST`
  set to the domain, and EHOS's client for it returns to `https://<domain>/auth/ehos/callback`.
- *Failed*, with cert-manager's reason, until it is retried or removed.

Removing a mapping reverses the same steps: the workload is restarted with the canonical host, then
the Ingress and its certificate are removed.

**What the operator writes**, in `ehos-addresses`, beside the entry's canonical Ingress:

- an Ingress whose name is the domain, with that one host, the entry's own `ExternalName` Service,
  TLS with the Secret `ehos-tls-<domain>`, and the annotations of the chart's
  `environments.domains.annotations`, which name the ACME `ClusterIssuer`;
- a Traefik `Middleware` of kind `redirectRegex`, named after the canonical Ingress, that sends the
  canonical host permanently (308) to the domain with its path and query, and the canonical
  Ingress's annotation naming it.

**What the admission policies hold, amending D-55 and D-117:**

- an Ingress labelled as a mapping has a name that is its one host and its TLS host; that host is
  not the console's and not under the installation's domain; its labels, Service and Secret are
  tied to its application and environment as a canonical Ingress's are; its annotations are exactly
  `environments.domains.annotations`;
- a canonical Ingress may carry, beyond `environments.ingress`'s annotations, only the one naming
  its own `Middleware`; that `Middleware` is a `redirectRegex` and nothing else;
- in `ehos-addresses`, cert-manager's controller may create the HTTP-01 solver's Pod, Service and
  Ingress, labelled `acme.cert-manager.io/http01-solver`, whose Ingress has one path under
  `/.well-known/acme-challenge/`; the solver's Pod runs under Pod Security `restricted`;
- Traefik's CRD provider watches `ehos-addresses` for `Middleware` only.

**What does not change.** The canonical host is still the application's name as `resource`
(D-68): EHOS also accepts the mapped address as the application's own `resource`, and other
applications are still given the canonical one in `EHOS_SIGN_IN_APPLICATIONS`. The installation's
CA still issues every canonical address's certificate, and the console's.

### Consequences

- Good, because the company's people see the company's domain under a certificate their browser
  trusts, with nothing but a DNS record to create.
- Good, because a second route for a mapped domain cannot exist: Kubernetes refuses a second
  Ingress of the same name, and the policy refuses an Ingress whose name is not its host.
- Good, because the mapping is in the cluster's objects, so it keeps serving while the governance
  plane is down (P-7).
- Bad, because the installation depends on Let's Encrypt for every mapped domain, for its first
  certificate and every renewal. Mitigation: cert-manager renews 30 days ahead, and a failed renewal
  is a state the console shows.
- Bad, because HTTP-01 needs port 80 open to the internet and the cluster able to reach its own
  public address for cert-manager's self-check. The server modules open 80 already
  (`deploy/tofu/*/main.tf`); a server behind a network that does not loop back fails here, and the state says so.
- Bad, because cert-manager's controller now makes pods in `ehos-addresses`, a namespace where until
  now nothing ran. Mitigation: the policy admits only the solver's, under `restricted`, and the
  network rule lets only Traefik reach it.
- Bad, because the canonical host stops serving the application once its entry is mapped. A link to
  it still works, by the redirect; a client that does not follow a 308 does not.
- Bad, because a mapping restarts the workload twice, when it becomes active and when it is
  removed.
- Neutral: an ACME account key is a new Secret of cert-manager's, in its namespace, and Let's
  Encrypt's address is a new host cert-manager reaches.
- Neutral: every mapped domain's certificate is in the public Certificate Transparency logs, as
  every public certificate is.

### Confirmation

What must be written, since no test holds it yet:

- the operator's admission tests (`deploy/charts/ehos/tests/operator_admission_test.yaml` and the
  Cluster job's) refuse a mapped Ingress for the console's host, for a name under the installation's
  domain, with a name other than its host, and with another issuer; and a second Ingress for a
  mapped domain;
- a cluster test maps a domain against a Pebble ACME server in the cluster, sees the state reach
  *Active*, signs in at the domain, and is redirected from the canonical host;
- the governance plane's tests refuse a domain mapped twice, under the installation's domain, or
  into an ephemeral environment, and a person without `ehos.domain.manage`;
- `docs/ehosctl.md` has the mapping's routes, held to the router by its test.

## Pros and cons of the options

### cert-manager, ACME HTTP-01

- Good, because cert-manager already issues every address's certificate, and its `Certificate`
  carries the state the console shows.
- Good, because it needs nothing from the company but the DNS record.
- Bad, because the solver's pods and Ingress are made in `ehos-addresses`, which the policy must
  admit.

### Traefik's own ACME resolver

- Good, because no solver pod is made anywhere.
- Bad, because the keys are in Traefik's storage, not Secrets the policies see, and the state is
  in Traefik's logs, not an object the operator reads.
- Bad, because it gives the internet-facing process an account with Let's Encrypt and storage of its
  own, which D-117 kept small.

### ACME DNS-01

- Good, because it needs no open port 80, and can issue wildcards.
- Bad, because EHOS would hold credentials for the company's DNS provider, one integration per
  provider (driver 4).

### The company uploads a certificate

- Good, because a company that must use its own CA can.
- Bad, because a person handles a private key, and renewing it is theirs to remember.
- Neutral: it can be added later beside ACME, for that company, without changing the mapping.

### The mapping in the deployment's spec

- Good, because the operator already reads that spec, and a mapping is a property of an entry in an
  environment.
- Bad, because the governance plane must carry `domains` into every next deployment's spec.

### An `EhosDomainMapping` object

- Good, because a mapping is an object of its own, apart from deployments.
- Bad, because an admission policy evaluates a request against every parameter a selector matches,
  so an allowlist of hosts does not fit its parameters, and the operator would read one more kind.

### The canonical host redirects

- Good, because the application has one address: its sign-in returns there, its sockets accept it,
  and its links name it.
- Bad, because a `Middleware` per mapped entry, and a provider that reads it in `ehos-addresses`.

### The canonical host keeps serving

- Good, because nothing in front of it changes.
- Bad, because the application would have to accept two origins and two return addresses, which
  every generated application's configuration would have to learn.

## More information

Decided under [#1164](https://github.com/EmpoweredHouse/eh-os/issues/1164).

Revisit when the installation itself gets a domain of the client's (#248): the `CNAME` target
becomes the installation's name, and a test environment's addresses are under the client's domain
without any mapping. Revisit too when a company needs its own CA (an uploaded certificate) or a
wildcard (DNS-01).
