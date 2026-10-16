---
status: accepted
date: 2026-09-23
decision-makers: [Emil]
---

# D-24 · EHOS signs people in and issues the credentials applications verify locally

Partly superseded by [D-31](0031-roles-and-the-union-credential.md) (roles bound to principals replace identities a person holds and chooses), [D-33](0033-credential-format-and-keys.md) (the algorithm, library and lifetime) and [D-34](0034-verifier-in-ehos-contract.md) (the seam in `ehos-contract` is a command check, not the dashboard's resolver).

*Amended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) (accepted, 1 October 2026):* EHOS is an OpenID Connect provider for the workloads it deploys that serve pages, and for nobody else; a general provider for third parties stays excluded.

## Context and problem statement

Almost every later part of EHOS starts with "who is asking?" ([ROADMAP.md](../ROADMAP.md), the
identity stage). The architecture has already fixed what the answer must look like, but not what
produces it:

- five kinds of principal reach one authorization decision, and a person may hold more than one
  identity and choose which to act as ([D-07](../ADR.md#d-07),
  [ARCHITECTURE.md §2.5](../architecture/ARCHITECTURE-legacy.md#25-how-it-is-reached));
- an application verifies a caller's credential **locally**, against a key it already holds, and
  keeps serving while the governance plane is down
  ([§6.4](../architecture/ARCHITECTURE-legacy.md#64-when-something-breaks), [D-14](../ADR.md#d-14));
- grants are scoped to application × environment × capability and live in the governance database
  ([D-10](../ADR.md#d-10)).

The research repository never chose a provider. The prototype ran a Zitadel proof of concept in
August and removed it on 23 September; its findings and a survey of seven providers are kept in
`pns_prototype/docs/adr/identity-seam.md`.

## Decision drivers

1. Local verification without a call to EHOS per request ([§6.4](../architecture/ARCHITECTURE-legacy.md#64-when-something-breaks)).
2. The identity model of [D-07](../ADR.md#d-07): identities held by a person, chosen per call, never
   asserted by a flag.
3. The smallest thing that lets the first application accept one caller and refuse another.
4. Replaceable later: a client's own identity provider must become configuration, not a project.
5. Footprint on a small on-premises k3s server ([D-23](../ADR.md#d-23)).

## Considered options

1. **EHOS is the issuer.** People sign in to EHOS with the authentication `mix phx.gen.auth`
   generates. EHOS keeps the directory of people, identities and grants, signs short-lived tokens
   with an asymmetric key and publishes the public keys as a JWKS document.
2. **Zitadel** as a component of the EHOS distribution, EHOS reading identities from it.
3. **Keycloak** as a component of the EHOS distribution.
4. **Ory Kratos and Hydra.**

## Decision outcome

Chosen option: **"EHOS is the issuer"**, because it is the only option in which the identity model
the architecture requires is ours to shape, it satisfies local verification with the least
machinery, and it adds no second system with its own user model. An external provider is deferred,
not rejected: when it arrives it sits *upstream* of EHOS as a way of signing in, and applications do
not notice.

What this covers in v1:

- **People** sign in to the console with the flows `phx.gen.auth` generates, kept as generated
  unless a change is recorded.
- **Identities** are separate records a person holds: themselves, and roles they operate under.
  A token's subject is the identity chosen, never the person implicitly.
- **Tokens** are short-lived JWTs signed with an asymmetric key, carrying a key ID so keys can be
  rotated. The public keys are served from a well-known JWKS endpoint. Each token names the
  application and environment it is for as its audience.
- **Applications** verify tokens with a small Elixir library that fetches and caches the JWKS. The
  library is the seam `ehos-contract`'s resolver plugs into.
- **Every decision is audited**, refusals as carefully as grants ([FM-21](../TESTING.md#authority)).

What it deliberately does not cover: being a general OpenID Connect provider for third parties,
federation to a client's identity provider, SSO/SAML (Enterprise, [D-20](../ADR.md#d-20)), MFA,
deployment identities for CI, runtime identities of workloads (proposed in [D-23](../ADR.md#d-23)
as projected Kubernetes service-account tokens), and acting on behalf of another person
([G-3](../ADR.md#g-3)). Each of these gets its own record when it is built.

### Consequences

- Good, because local verification is the default path, not a configuration of someone else's
  product. The Zitadel PoC showed machine tokens arriving as encrypted JWE that only introspection
  can read, which is exactly the per-request network call §6.4 rules out.
- Good, because "a person holds several identities and picks one" is a table and a query, not a
  mapping onto a vendor's notion of organizations, projects and roles.
- Good, because the governance database is the single store for people, identities, grants and
  audit, which [Where the state lives](../architecture/ARCHITECTURE-legacy.md#where-the-state-lives) already requires.
- Good, because nothing extra runs on the cluster.
- Bad, because we own security-sensitive code. Mitigated by keeping the scope to what is listed
  above, using the generated authentication rather than writing our own, and using established
  libraries for signing and verification rather than implementing JOSE.
- Bad, because password reset, account recovery and MFA are ours to operate until an upstream
  provider takes them over.
- Bad, because a revoked grant takes effect only when the token expires. The token lifetime is that
  bound, and it is still unset ([G-20](../ADR.md#g-20), [FM-20](../TESTING.md#authority)).
- Neutral: the choice of signing algorithm and JWT library is an implementation detail recorded in
  the identity component's specification, not here.

### Confirmation

The identity stage closes on tests, not on this record:

- [FM-16](../TESTING.md#authority): acting as an identity the caller does not hold is refused and
  recorded.
- [FM-19](../TESTING.md#authority): an expired or foreign-signed token is refused by the application
  while the governance plane is stopped.
- [FM-21](../TESTING.md#authority): every refusal leaves an audit record.
- An application built on `ehos-contract` accepts a token carrying a grant and refuses one without,
  with no network call to EHOS during the request.

## Pros and cons of the options

### EHOS is the issuer

- Good, because it fits drivers 1, 2, 3 and 5 directly.
- Good, because `phx.gen.auth` is the standard Phoenix answer to signing people in, and is code in
  our repository that we can read and test, not a dependency we configure.
- Bad, because driver 4 has to be earned later, by adding upstream sign-in without changing tokens.

### Zitadel

- Good, because browser sign-in, MFA and SSO work out of the box; the PoC confirmed sign-in end to end.
- Bad, because machine tokens are JWE and need introspection, breaking driver 1.
- Bad, because roles appear in the token only when granted and requested with the right scope,
  which is a second grant model beside ours.
- Bad, because it is another workload with its own database on a small server.

### Keycloak

- Good, because it is the most proven against corporate identity providers.
- Bad, because it is heavy to bundle and painful to upgrade, and it too brings its own model of
  users and roles.

### Ory Kratos and Hydra

- Good, because the protocol implementation is strong and API-first.
- Bad, because there is no SAML service provider, so enterprise SSO fails; the prototype's survey
  already ruled it out.

## More information

- Provider survey and PoC findings: `pns_prototype/docs/adr/identity-seam.md`.
- Revisit when a client requires sign-in through its own identity provider. The expected answer is
  an upstream provider in front of EHOS's sign-in, with tokens unchanged, recorded as a new decision.
