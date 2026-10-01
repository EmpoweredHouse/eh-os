# Stage 9 · Browser sign-in through EHOS

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

| Step | State | Evidence |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md and TESTING.md | in review on `plan/browser-sign-in` | — |
| 1 · The spike: attesto against D-64's six gates | desk part done on 1 October 2026: gates 1, 2, 4, 5 and 6 likely pass with attesto's core behind EHOS's own controllers, and `attesto_phoenix` is not used; gate 3 needs the code, on `spike/attesto-gate`, never merged | the desk result under step 1, from the released packages attesto 2.1.0, attesto_phoenix 3.3.3, oidcc 3.9.0 and jose 1.11.12 |
| 2 · Clients: a key pair per workload × environment, from the operator | not started | — |
| 3 · Which applications a client may get credentials for | not started | — |
| 4 · The provider in the governance plane | not started | — |
| 5 · The conformance suite in CI | not started | — |
| 6 · The browser-session Plug in `eh_os_contract_auth` | not started, in `eh-os-contract` | — |
| 7 · The template and `ehos-ledger` sign people in | not started, in `ehos-tools` and `ehos-ledger` | — |
| 8 · The closing test | not started | — |
| 9 · Close the stage | not started | — |

**Current:** steps 0 and 1, started on 1 October 2026, in parallel with the end of Stage 5 (the
user's choice). Steps 2 onwards wait for two things: Stage 5 closed, since they change the operator,
`ehos.yaml` and the console that its steps 7 and 8 are still changing; and the spike's result, which
decides whether the provider is attesto or Hydra.

**Next:** the code part of the spike: the endpoints on attesto's core, then the conformance suite
against them (gate 3), and the gates checked by tests (1, 2, 4, 5, 6).

## Context

[D-64](../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), accepted on
1 October 2026, decides how a person signs in to an application's pages through EHOS. Stage 5
shipped without it: there, "signs in to it" means "is accepted by it with a credential EHOS issued",
copied from `/credentials` ([stage-5 plan](stage-5-first-deployment.md)). Its plan says browser
sign-in is "a stage of its own, with a record amending D-24, before the first link is handed to a
client". This is that stage.

**Why it is numbered 9.** Stages are ordered by what each needs from the one before, and this one
needs only Stage 5. Their numbers are cited by accepted records, Stage 8's in more than a dozen of
them, so they are never shifted. It must close before Stage 8 hands a client its first link.

Where it starts:

- People sign in to the console with `phx.gen.auth` (D-24, D-35); a session token lives 14 days
  (`Ehos.Accounts.PersonToken`, `@session_validity_in_days 14`).
- `Ehos.Credentials.issue/2` decides and records a credential for the signed-in person and one
  audience, and is reached only from the console (`/credentials`) and the API.
- Keys are Ed25519 in a Secret the chart keeps; `GET /.well-known/jwks.json` publishes them with
  `"alg": "Ed25519"` (`Ehos.Credentials.Keys.jwks/1`).
- The operator realises an `EhosDeployment` as a workload behind an address EHOS assigns, writes its
  status, and the governance plane reads it (D-55). A workload is given its environment variables at
  start (D-56), `EHOS_ISSUER` and `EHOS_AUDIENCE` among them.
- `eh_os_contract_auth` verifies a bearer credential locally and refuses one without `cap`.
- D-44, the `ehos-issuer` document, is proposed and not implemented.

Decisions it builds on: [D-24](../adr/0024-identity-issued-by-ehos.md),
[D-31](../adr/0031-roles-and-the-union-credential.md),
[D-33](../adr/0033-credential-format-and-keys.md),
[D-34](../adr/0034-verifier-in-ehos-contract.md) as amended by
[D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md),
[D-39](../adr/0039-audit-record-of-platform-decisions.md),
[D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md),
[D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md),
[D-55](../adr/0055-operator-realises-environments-and-deployments.md) and
[D-56](../adr/0056-what-a-workload-is-given-at-start.md).

What D-64 leaves to this plan, and what this plan proposes (the user's to agree; see *Open
questions*):

| What | Proposed |
| --- | --- |
| A sign-in's absolute limit, from `auth_time` | 12 hours: a working day, then sign in again |
| A refresh token's idle limit | 1 hour |
| The `ehos.yaml` key naming other applications | `sign_in.applications`, a list of application names, in `ehos.yaml/v2` |
| Where pages return after sign-in | `/auth/ehos/callback`, as D-64 says |

## Work in other repositories

- **`eh-os-contract`**: the browser-session Plug in `eh_os_contract_auth` (step 6), on `oidcc` at
  least 3.9.0 and `oidcc_plug` at least 0.5.1. It also has to tolerate the new `client_id` claim,
  which it ignores today, and later record it in an application's decision rows (G-3).
- **`ehos-tools`**: the `ehos_app` template signs people in through the new Plug, reads
  `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`, and keeps sessions in a table of its own schema
  (step 7). `ehos-ledger` is regenerated or updated from it.

## Steps

Each step is a branch `stage-9/NN-short-name`, merged by pull request with a merge commit, except
the spike, which is never merged.

### 1 · The spike: attesto against D-64's six gates

**Branch:** `spike/attesto-gate` in this repository, never merged. What it proves is written here
and in step 1's row; the code is thrown away, and the real provider is built in step 4 from what it
learned.

**What it builds.** The smallest provider that can answer the six questions: attesto in EHOS's
supervision tree, its keystore on EHOS's key, a refresh store on a table in EHOS's database, one
hard-coded client with a key pair, and the authorization, token, discovery and end-session
endpoints. Sign-in reuses the console's session. A throwaway relying party in the scratchpad, on
`oidcc`, signs in against it.

**The gates, each passed or failed with what showed it:**

1. **EHOS's credential as the access token.** The token endpoint returns the JWT
   `Ehos.Credentials` signs, not attesto's own format, for both the code exchange and a refresh.
2. **Stores in EHOS's tables and transactions.** A refresh and its audit row commit or roll back
   together; a rotated refresh token and its family live in EHOS's schema.
3. **The conformance suite.** The OpenID Foundation's suite, run locally in its container against
   the spike, for the Basic OP and Config OP profiles: every check passes except those that require
   RS256, and those are listed by name.
4. **`resource`.** A `resource` outside the client's agreed applications is `invalid_target`; one
   inside yields one credential with that one audience; a refresh may narrow the granted set and
   never widen it.
5. **`private_key_jwt`.** A client assertion is refused when expired, replayed (same `jti`), or
   signed by a key other than the client's.
6. **Nothing else reachable.** No dynamic registration, implicit, hybrid, CIBA, PAR, device flow or
   verifiable-credential route answers.

**Also settled by the spike:**

- whether `oidcc` 3.9 verifies an ID token whose header says `alg: "Ed25519"` (RFC 9864), or only
  `EdDSA`; and so what the ID token's header, the JWKS keys' `alg` member and
  `id_token_signing_alg_values_supported` say (D-64, *ID tokens are signed with Ed25519*);
- whether EHOS's code can sit on attesto's behaviours alone, without `attesto_phoenix`'s generated
  controllers, and what pinning both would mean;
- the exact versions to pin.

**If any gate fails,** the provider is Ory Hydra, D-64 is amended before anything depends on it,
and this plan's steps 4 and 5 are rewritten.

**Desk result, 1 October 2026.** Read from the released packages (attesto 2.1.0, attesto_phoenix
3.3.3, oidcc 3.9.0, jose 1.11.12), not from a branch:

| Gate | Verdict | Why |
| --- | --- | --- |
| 1 · EHOS's credential | likely pass, with the core only | `Attesto.AuthorizationCode.redeem/4` checks and spends a code and returns the grant, and `Attesto.RefreshToken.rotate/3` rotates and returns the context; neither mints an access token, so EHOS mints its own. `attesto_phoenix`'s token controller always calls `Attesto.Token.mint/3`, which adds `typ`, `scope` and a prefixed `sub` that EHOS's credential does not have, and has no hook to replace it: it fails this gate |
| 2 · EHOS's tables and transactions | likely pass, with two rules | The core's stores (`CodeStore`, `RefreshStore`, `LogoutSessionStore`, `Keystore`) are behaviours EHOS implements; the core opens no transaction and starts no process, so its calls join EHOS's. `attesto_phoenix`'s Ecto stores roll back nested transactions, another reason not to use them |
| 3 · The conformance suite | needs the code | attesto's certification covers attesto with `attesto_phoenix`, not its core behind EHOS's controllers, so EHOS earns its own result |
| 4 · `resource` | likely pass, handled by EHOS | `Attesto.ResourceIndicator` validates absolute URIs and checks an allowlist; the code carries the list into the grant |
| 5 · `private_key_jwt` | likely pass, with replay kept by EHOS | `Attesto.ClientAssertion.verify/5` checks `iss`, `sub`, `aud`, `exp` without leeway, `iat`, and takes the keys from the caller; it does not remember `jti`, so EHOS does |
| 6 · Nothing else reachable | likely pass, without `attesto_phoenix` | its router macro always mounts PAR, revocation and introspection; EHOS's own routes mount only what D-64 lists |

What it means for step 4, each to be proved by the code part:

- EHOS writes the endpoints itself, on the core's primitives: about 1,000 to 1,200 lines (authorize,
  token, discovery and JWKS, userinfo, end-session), plus tests. Conformance is then EHOS's own, not
  borrowed: the suite in CI (step 5) is what stands behind it.
- On a detected reuse, `rotate/3` revokes the family and then returns `{:error, :reuse_detected}`;
  `redeem/4` spends a code before checking it. EHOS commits on both paths: rolling back would undo
  the revocation, or bring a spent code back.
- `rotate/3` is not given `:resource`: that would narrow the successor refresh token for good.
  EHOS checks the one requested `resource` against the rotated grant and sets `aud` itself.
- `rotation_grace_seconds: 0`, so the store never keeps a successor token's plaintext.
- A client assertion's `jti` goes into a table with a unique constraint, not `attesto_phoenix`'s
  single-node ETS cache.
- `max_age` against `auth_time` is EHOS's to enforce: the core passes it through.
- **ID tokens keep `alg: "Ed25519"` and carry no `at_hash`.** The keystore can sign with that name
  (`signing_alg` and `key_algs`), and jose 1.11.12 verifies it, so oidcc accepts the signature;
  but oidcc maps only `EdDSA` to a digest for `at_hash` and refuses an ID token that has one.
  `at_hash` is optional in the code flow (OpenID Connect Core §3.1.3.6), so EHOS leaves it out, and
  the JWKS and discovery keep saying `Ed25519`. This settles D-64's open detail without a second
  algorithm name.

### 2 · Clients: a key pair per workload × environment, from the operator — D-64, D-56

- The operator generates an Ed25519 key pair for each workload × environment that serves pages,
  once, as a Secret in the environment's namespace, mounted into the workload, and keeps it across
  redeploys.
- It writes the public key, as a JWK, into the `EhosDeployment`'s status. The governance plane
  reads it there and never holds the private key.
- The workload is given `EHOS_CLIENT_ID` (`<workload>/<environment>`) and `EHOS_CLIENT_KEY_FILE`.
- Tests: the governance plane's account is still refused the Secret; a redeploy keeps the key; a
  removed deployment's client stops existing.

### 3 · Which applications a client may get credentials for — D-64, D-51, D-39

- `ehos.yaml/v2` with `sign_in.applications`; v1 stays valid and means "only its own application".
- The console's decision: someone who could deploy application B in an environment agrees that
  workload A's pages may get credentials for B there. A page, a capability check, an audit row; a
  later deployment whose list grows waits for the same agreement.
- Tests: declared without agreement is not agreed; agreed by someone who could not deploy B is
  refused and recorded; a grown list waits.

### 4 · The provider in the governance plane — D-64

Built on what the spike chose. In order, each with its tests from D-64's *Confirmation*:

- discovery at `/.well-known/openid-configuration`, with `issuer` and `jwks_uri` from the same
  function D-44's document will use;
- the authorization endpoint: the console's sign-in, the granted set from `resource`, the refusal
  page and its audit row, `iss` in the response, the absolute limit enforced from `auth_time`;
- the token endpoint: `private_key_jwt`, the code exchange's audience rule, one credential per
  request with `client_id`, refresh rotation with family revocation, a refused request keeping its
  refresh token, the idle limit;
- end-session: `id_token_hint` or a confirmation, the derived post-logout address, revocation of
  every client's refresh tokens of that session, and the same on signing out of the console;
- §6.4's dependency, measured: with EHOS stopped, requests holding a credential are decided until
  it expires.

### 5 · The conformance suite in CI — D-64

A CI job, or a step of Cluster, that runs the OpenID Foundation's suite against a built EHOS for
the Basic OP and Config OP profiles, and fails on anything but the RS256 checks the evidence lists.
Its image and test plans pinned by digest and version, as every CI input is.

### 6 · The browser-session Plug in `eh_os_contract_auth` — D-64

In `eh-os-contract`, by its own pull requests, recorded here:

- sign-in and callback through `oidcc_plug`, `iss` checked;
- the refresh token and one credential per application in a table of the workload's schema, keyed
  by the session, never in the cookie session;
- renewal on demand, under a lease on the session's row, re-read after taking it, no transaction
  across the call to EHOS, timeouts on both;
- `resource` sent when the pages call more than one application;
- the engine handed the same verified credential the bearer Plug hands it.

### 7 · The template and `ehos-ledger` sign people in

- `ehos_app` in `ehos-tools` wires the Plug, its migration and the two new variables; a new tag.
- `ehos-ledger` follows it, with an image built by its CI.

### 8 · The closing test

A cluster test, against `ehos-ledger` deployed by digest, driving the browser flow over HTTP with
a cookie jar (no real browser in CI):

- an invited person with a role is sent to EHOS, signs in, returns signed in, and calls a command;
- the session renews past ten minutes (the credential lifetime shortened for the test, if it can be
  without a second code path);
- a binding removed while the session lives stops the person within one credential lifetime
  (FM-20);
- a person with no role is refused at EHOS and the refusal is recorded (FM-16, FM-21);
- with the governance plane at zero replicas, a request holding a credential is decided, and the
  session cannot renew once it expires (FM-19, §6.4);
- pages that call a second application get its credential only after its side agreed, and each
  credential is refused by the other application.

### 9 · Close the stage

The evidence record `docs/evidence/stage-9.md`, the release, ROADMAP's status line, and this plan's
status closed.

## Deliberately later

End users who are not EHOS people ([#100](https://github.com/EmpoweredHouse/eh-os/issues/100),
G-3) · pages with authority of their own (G-3) · back-channel logout · MFA · sign-in through a
client's own identity provider · an RS256 key for relying parties outside the BEAM · the client
recorded in an application's decision rows (`eh-os-contract`, G-3) · a frontend as a workload
without a contract (D-19, D-22).

## Open questions, the user's

- The three numbers in *Context*: 12 hours absolute, 1 hour idle, and the key
  `sign_in.applications` in `ehos.yaml/v2`.
- Whether D-44 is accepted before step 4, so that `ehos-issuer` is served beside discovery from
  the start.

## Verification, end to end

From a fresh clone, once step 8 is merged:

1. `mix setup`, then `mix check` green.
2. `mix ehos.cluster up`, create `production`, deploy `ehos-ledger` by digest.
3. Open `https://<application>.production.ehos.localhost` in a browser, be sent to EHOS, sign in, come
   back signed in.
4. Remove your binding on `/bindings`; within ten minutes the application refuses you.
5. `mix test --only cluster` green, the closing test included; the conformance job green.

## Notes for the next session

The notes of [Stage 5's plan](stage-5-first-deployment.md#notes-for-the-next-session) hold here
too: branches, the pre-PR review, pushing over HTTPS, the worktree guard. Added for this stage:

- The spike branch is never merged and never opened as a pull request; its result is written into
  step 1 here, and the branch is deleted once step 4 is merged.
- The OpenID Foundation's conformance suite runs as containers (the suite and its database);
  start them with `docker compose` from the suite's own repository, pinned to a release, not from
  a copy kept here.
