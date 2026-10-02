---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [Stage 9 spike (spike/attesto-gate, never merged), OpenID Foundation conformance suite, RFC 9700, OpenID Connect Core 1.0]
---

# D-66 · PKCE stays required of every client, the conformance gate runs the Basic OP modules with private_key_jwt, and only a conformance build lets the suite's clients omit PKCE

*Amended by [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) (accepted, 2 October 2026):* `ehos.yaml/v1` signs nobody in, rather than meaning only the workload's own application;
in `ehos.yaml/v2`, the presence of `sign_in` is what makes an application a client.

*Amended by [D-71](0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md) (accepted, 2 October 2026):* the list of expected failures also names `oidcc-ensure-request-without-nonce-succeeds`, since `nonce` stays required.

Amends [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md): its gate 3, the
details it left to the spike, and the two limits and the key it left to the stage's plan.

## Context and problem statement

D-64 held its provider library to six gates, to be proved by a spike before anything depends on
it. Gate 3 reads: "the OpenID Foundation's conformance suite passes for the Basic OP and Config OP
profiles, against EHOS, in CI, except the checks that require RS256". The spike
([stage-9 plan](../plans/stage-9-browser-sign-in.md), step 1) ran the suite against attesto's core
behind EHOS's own controllers and found that the gate, as worded, cannot be met by any provider
that keeps the rest of D-64:

1. **The suite's OIDC plans send no PKCE.** Of the Basic OP modules, only
   `oidcc-ensure-request-with-valid-pkce-succeeds` does. D-64 requires PKCE of every client, so
   every other module fails at the authorization endpoint before it tests anything.
2. **The Basic OP certification plan fixes client authentication** to `client_secret_basic`, and
   then `client_secret_post`. D-64 has clients prove themselves with `private_key_jwt` only, and no
   shared secret exists for them, so that plan cannot pass.

With the suite's clients allowed to omit PKCE and the Basic OP modules run in the suite's generic
plan with `private_key_jwt`, the spike passed every module apart from what D-64 already accepts and
modules a person judges. The gate needs wording that says that, and the PKCE exception needs a
place where it cannot reach a client EHOS serves.

D-64 also left three details to the spike, which it settled: the ID token's algorithm name,
whether `attesto_phoenix` is used, and one rule about transactions. They are recorded here so that
step 4 builds on a decision, not on a plan's notes.

## Decision drivers

1. **No weaker rule for real clients to pass a test.** What the conformance run needs must not be
   something a production release can be configured into.
2. **The gate measures what EHOS serves.** The suite's run uses the same endpoints, the same client
   authentication and the same algorithms as production, and differs only where it must.
3. **Expected failures are named, not tolerated.** Every check allowed to fail is listed with its
   reason, and anything else failing fails the build.
4. **Standards where they fit** ([RFC 9700](https://www.rfc-editor.org/rfc/rfc9700),
   OpenID Connect Core), and a deviation said aloud where they do not.

## Considered options

For PKCE:

1. **PKCE stays required of every client; only a conformance build lets the suite's clients omit
   it**, through configuration a production release cannot load.
2. **PKCE, or `nonce`, for a confidential client**, as RFC 9700 §2.1.1 allows: PKCE is required of
   public clients and recommended for confidential ones, which may rely on `nonce` instead.
3. **PKCE stays required, and the conformance run is given up** for the modules that send none.

For gate 3's wording:

1. **The Basic OP modules in the suite's generic plan, with `private_key_jwt`, and the Config OP
   plan as it is**, with a named list of expected failures.
2. **The Basic OP certification plan**, which needs `client_secret_basic` and `client_secret_post`
   added for the run.

## Decision outcome

Chosen: **PKCE stays required of every client (option 1), and gate 3 runs the Basic OP modules in
the generic plan with `private_key_jwt` and the Config OP plan (option 1)**, because both keep what
production serves exactly as D-64 decided and still let the suite test everything else.

**PKCE.**

- Every client EHOS serves must send PKCE with `S256`, as D-64 says. There is no per-client
  switch in what a production release reads.
- A **conformance build** is the one exception: a Mix environment of its own (`MIX_ENV=conformance`),
  built only by the CI job that runs the suite. Only there may a client configuration say that its
  client may omit PKCE, and only the suite's two clients say so. The option is read at compile time
  (`Application.compile_env/3`), so a release built for production carries no code path that skips
  the check, and `config/runtime.exs` cannot add one.
- PKCE itself stays covered: by the suite's own PKCE module, which runs in the same job, and by
  EHOS's tests (a missing, a `plain` and a wrong verifier each refused).

**Gate 3, as it now reads.** In CI, against a conformance build of EHOS:

- the suite's `oidcc-test-plan` with `client_auth_type=private_key_jwt`, `response_type=code`,
  `response_mode=default` and `client_registration=static_client`, which runs the Basic OP
  modules; and the `oidcc-config-certification-test-plan`;
- the suite pinned by image digest and the plans by name and variant, as every CI input is;
- every module passes, except, by name, in an expected-failures file the job reads:

  | Module | Check | Why it may fail |
  | --- | --- | --- |
  | `oidcc-discovery-endpoint-verification` (both plans) | `OIDCCCheckDiscEndpointIdTokenSigningAlgValuesSupported` | RS256 is not offered ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)) |
  | `oidcc-server-rotate-keys` | `VerifyNewJwksHasNewSigningKey` | keys rotate by hand ([D-33](0033-credential-format-and-keys.md)) |
  | `oidcc-claims-essential` | warning, no `name` in userinfo | EHOS offers only `openid` |
  | `oidcc-ensure-request-with-acr-values-succeeds` | warning, no `acr` | EHOS asserts no authentication context |
  | `oidcc-codereuse-30seconds` | warning, the first credential still works | a credential cannot be revoked and expires within ten minutes (D-33) |

- the modules that end waiting for a person's judgement (`oidcc-prompt-login`, `oidcc-max-age-1`,
  and the three that show EHOS's error page for a redirect URI it refuses) pass when every check
  they ran passed. The job asserts that the error pages are EHOS's own and that nothing was
  redirected; certification, if EHOS ever seeks it, needs a person's screenshots.
- the modules skipped because EHOS offers neither profile scopes nor request objects are expected
  skips, listed the same way.

EHOS does not claim the Basic OP certification profile: it needs shared secrets that D-64 rules out.

**The two limits and the key D-64 left to the stage's plan**, agreed by the user on 1 October 2026:

- a sign-in's **absolute limit is 12 hours** from `auth_time`: a working day, then the person signs
  in again;
- a refresh token's **idle limit is 1 hour**;
- the `ehos.yaml` key naming the other applications a workload's pages get credentials for is
  **`sign_in.applications`**, a list of application names, in `ehos.yaml/v2`; `ehos.yaml/v1` means
  only the workload's own application.

**D-44 is accepted** (the user, 1 October 2026), so `ehos-issuer` is served beside
`/.well-known/openid-configuration` from step 4, with `issuer` and `jwks_uri` identical in both, as
D-64 says.

**What the spike settled, recorded here.**

- **ID tokens say `alg: "Ed25519"` and carry no `at_hash`.** jose verifies that name, so oidcc
  accepts the signature; oidcc maps only `EdDSA` to a digest for `at_hash` and refuses an ID token
  that has one. `at_hash` is optional in the code flow (OpenID Connect Core §3.1.3.6). The JWKS and
  discovery keep saying `Ed25519`; there is one algorithm name everywhere.
- **`attesto_phoenix` is not used.** Its token controller always mints attesto's own token, which
  fails gate 1, and its router always mounts PAR, introspection and revocation, which fails gate 6.
  EHOS writes its endpoints on attesto's core and pins `attesto` alone.
- **A credential's refusal is decided before the transaction that issues it.**
  `Ehos.Audit.decide/4` records a refusal after its own transaction rolls back; inside a transaction
  EHOS opened, that rollback dooms the outer one and the refusal's row with it. So the token
  endpoint decides a refusal on a read that consumes nothing, under the lock D-47 gives role
  bindings, and only then rotates and issues.

### Consequences

- Good, because production keeps the strictest rule D-64 chose, and the only exception is code a
  production release does not contain.
- Good, because the gate is now one that a provider meeting the rest of D-64 can pass, and what it
  allows to fail is a short, named list.
- Good, because the details step 4 needs are decisions, with their reasons, not notes in a plan.
- Bad, because the conformance job tests a build that differs from production in one place. It is
  mitigated by the difference being a compile-time option in a Mix environment of its own, by PKCE
  being tested in the same job and in EHOS's tests, and by the job building the same commit.
- Bad, because a fourth Mix environment is one more thing to keep compiling. It is mitigated by the
  CI job building it on every change to the provider.
- Bad, because EHOS cannot be Basic OP certified while it refuses shared secrets. Accepted: the
  certification is not a requirement, and the same modules run.
- Neutral: the modules a person judges pass in CI on their checks alone; a certification would add
  the screenshots.

### Confirmation

- The conformance job in CI (Stage 9, step 5) runs both plans against a conformance build and fails
  on any failure, warning or skip not in its expected lists.
- A test builds the production configuration and asserts that the PKCE exception is absent: a
  client configured to omit PKCE is still refused one without a challenge.
- EHOS's tests refuse a missing, a `plain` and a wrong PKCE verifier.
- The token endpoint's tests show a refusal recorded, with the refresh token kept, when a binding is
  removed between the read and the issue.

## Pros and cons of the options

### PKCE: required, with a conformance build

- Good, because no production client can omit PKCE.
- Bad, because the suite's run is not on a production build. Mitigated as above.

### PKCE, or `nonce`, for a confidential client

- Good, because RFC 9700 allows it, and the suite would run against production as it is.
- Bad, because it weakens D-64 for every client to suit a test suite, and `nonce` protects only an
  OpenID Connect request, where PKCE protects every code.

### PKCE required, and no conformance run for those modules

- Good, because nothing differs between builds.
- Bad, because almost every Basic OP module sends no PKCE: the gate would test discovery and little
  else.

### Gate 3: the Basic OP modules in the generic plan

- Good, because the modules are the same, run with the client authentication EHOS offers.
- Bad, because a certification profile cannot be claimed from it.

### Gate 3: the Basic OP certification plan

- Bad, because it needs `client_secret_basic` and `client_secret_post`, which D-64 rules out.

## More information

- The spike's result, gate by gate: [stage-9 plan](../plans/stage-9-browser-sign-in.md), step 1.
- Revisit if the suite's OIDC plans start sending PKCE, which would retire the conformance build, or
  if a relying party outside the BEAM needs RS256 (D-64).
