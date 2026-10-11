# Stage 9 · Browser sign-in through EHOS

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

From step 7 on (6 October 2026), a step's row holds its state (☐ / ◐ / ☑), its issue and its pull
requests, and the reasons, decisions and evidence go on the issue (`CONTRIBUTING.md`, "Where the work
is recorded"); the Evidence column then points to the issue. The rows of steps 0 to 6 predate that and
stay as they were, and so does what steps 7 and 8 recorded before it. Everything this stage
opened, follow-ups included, is under the
[Stage 9 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/1).

| Step | State | Evidence |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md and TESTING.md | merged: PR #102, `c1abb5c`, on 1 October 2026, with D-66 and D-44 accepted by the user | CI on PR #102's last commit `73c792b` (run 36873159050): all five jobs green |
| 1 · The spike: attesto against D-64's six gates | done on 1 October 2026, on `spike/attesto-gate` (local, never merged): gates 1, 2, 4, 5 and 6 pass with attesto's core behind EHOS's own controllers; gate 3 passes apart from what D-64 accepts; its two findings decided by the user in D-66 | the spike's result under step 1: 21 tests on the branch, and the OpenID Foundation's suite (image `sha256:0c9f3245…`) run against it, plans `J3sonmWiGSIlG`, `B0uZUXm9QtmFc` and `qzMFkIjc8JeJa` |
| 2 · Clients: a key pair per workload × environment, from the operator | merged on 2 October 2026: 2a, the operator's key, its mount and `status.clientKey`, keyed on `spec.signIn` (PR #144, `fafc33e`); 2b, clients derived from deployments, `Clients.Deployments` in place of `Clients.None` (PR #148, `2cd95cb`). D-68 (PR #140, `e1988f9`; accepted in PR #141, `520efed`) and D-69 (PR #145, `57f6b2f`) fix what it writes and when | CI on `fafc33e` (run 37014473349): all five jobs green. On `2cd95cb`: not read at the time of writing |
| 3 · Which applications a client may get credentials for | 3a merged on 2 October 2026: `ehos.yaml/v2` with `sign_in` (D-69), carried by the manifest into `spec.signIn` (PR #147, `3305ec6`). 3b-1, `EHOS_SIGN_IN_APPLICATIONS` (D-68, #134), merged on 2 October 2026 (PR #150, `f730f04`), with `Workload.application_address/3` named in PR #151 (`e97804b`). 3b-2, the agreement (D-70, accepted by the user on 2 October 2026), merged the same day (PR #153, `754b084`); #134 closed; follow-up #152 | CI on `3305ec6` (run 37018198837): all five jobs green. On PR #153's last commit `a08c7fe` (run 37031422382): Check, Docs, Workflows and Image green, Cluster not finished at the time of writing |
| 4 · The provider in the governance plane | merged on 2 October 2026, in four pull requests: 4a (PR #117, `cdf1452`), 4b (PR #120, `73ba0a7`), 4c (PR #122, `106b991`), 4d (PR #125, `01209f4`); 4e moved to step 8 | CI on each pull request's last commit, all five jobs green: 4a `eac5e79`, 4b `ab76167`, 4c `69163c4`, 4d `070deff`; #133 fixed by PR #137 (`801f758`), #129 by PR #139 (`b6775eb`), #127 by PR #142 (`6834175`); #118 fixed by PR #161 (`dc5aa81`), #138 by PR #163 (`3d78e24`), #123 by step 8a; #124's part 1 (repeated parameters) on `stage-9/09b-token-parameters`, its part 2 (refusal rows) waiting for the user; #173, the login page an application's sign-in lands on (bare, naming the application and why), fixed by PR #180 (`749bce1`), with follow-ups #178 and #179; #121 fixed by PR #310 (`098330b`) and #162 by PR #312 (`7088623`), on 11 October 2026 |
| 5 · The conformance suite in CI | merged on 2 October 2026 (PR #158, `ace0b79`): the conformance build, `mix ehos.conformance` and the CI job `Conformance`; follow-ups #156 (where a local run listens, and its time) and #157 (the runner in a container, not on the host's Python) | `mix ehos.conformance` locally on `68472f7` against the suite at `release-v5.3.1`: 38 modules of the Basic OP plan and 2 of the Config OP plan, every failure, warning and skip the listed ones. CI on `68472f7` (run 37050540720): Check, Conformance and Cluster not finished at the time of writing |
| 6 · The browser-session Plug in `eh_os_contract_auth` | done on 2 October 2026, in `eh-os-contract`, by its PRs #82 and #84–#88; [eh-os-contract#78](https://github.com/EmpoweredHouse/eh-os-contract/issues/78) and #83 closed. `main` there is `da9f56f`; no tag carries it yet, `v0.2.1` is the last | eh-os-contract's own CI on each of its pull requests |
| 7 · The template and `ehos-ledger` sign people in | ◐ [#197](https://github.com/EmpoweredHouse/eh-os/issues/197). Done outside EHOS on 3 October 2026: [ehos-tools#13](https://github.com/EmpoweredHouse/ehos-tools/pull/13) for [ehos-tools#8](https://github.com/EmpoweredHouse/ehos-tools/issues/8), tagged `ehos_app-v0.3.0`; [ehos-ledger#5](https://github.com/EmpoweredHouse/ehos-ledger/pull/5). Open: [ehos-ledger#6](https://github.com/EmpoweredHouse/ehos-ledger/pull/6), pages that act as the person, and the digest of its image | Before 6 October, ehos-tools#13: `mix check` in `packages/ehos_app`, 75 tests; a project generated from it passes `mix precommit` and its manifest carries `sign_in`. From then on: #197 |
| 8 · The closing test | ◐ [#198](https://github.com/EmpoweredHouse/eh-os/issues/198). Before 6 October: 8a, D-66's race test (#123), merged on 2 October 2026 (PR #160, `786afe1`), and its follow-up #159 (PR #166, `fdb012b`); the cluster test and D-88 in PR #316 (draft), waiting for ehos-ledger#6's image | 8a: the test passes, and fails with "the second call did not wait" when `lock_bindings(:shared)` is taken out of the renewal (checked by its review). #159: the exchange's test fails the same way when it is taken out of `exchange_decided/5`. From then on: #198 |
| 9 · Close the stage | ◐ [#199](https://github.com/EmpoweredHouse/eh-os/issues/199): no release, and the follow-ups sorted (the user, 9 October 2026); #164 closed. The fixes merged on 11 October 2026: #152 (PR #306, `2127040`), #168 (PR #309, `2d68f39`), #121 (PR #310, `098330b`), #162 (PR #312, `7088623`); open follow-ups #307, #308, #311 | — |

**Current:** steps 0 to 6 are done (1 and 2 October 2026), and EHOS's `main` now serves real
clients of sign-in: an application whose `ehos.yaml/v2` declares `sign_in` and whose deployment is
active gets a client key from the operator and is a client (`Ehos.SignIn.Clients.Deployments`);
its pages get credentials for another application it names once that application's side agrees
on its environment tab (D-70). No release carries it yet: 0.3.0 is the last tag. Step 6 is done
in `eh-os-contract` (`da9f56f`, untagged), and step 8a, D-66's race test, is merged, with its
follow-up #159 (the code exchange's race). Step 4's follow-up #124, part 1 (a token request's
repeated parameters refused), is merged (PR #167, `079ae14`), and userinfo's repeated
`access_token` with it is on `stage-9/09d-repeated-token-params` (PR #169); part 2, how many
refusal rows a client may write, waits for the user's decision.

**Order of the steps (the user's choice, 2 October 2026; amended the same day for #133–#135).**
What waited for Stage 5 was only what touches the code its closing test exercises, and Stage 5 is
closed:

- **Step 4 first**, done. It was mostly new code (`Ehos.SignIn`, its routes, its tables, and
  `Ehos.Credentials`); until step 2 is merged its clients come from configuration, in tests only.
- **Step 6 alongside**, in `eh-os-contract`: D-64 and D-66 fix the protocol, so the Plug does not
  wait for EHOS's endpoints, except where the issues below say it does.
- **Then #133, before anything else here**, as a follow-up to step 4: a refresh returned no ID
  token, so `oidcc` could not renew, and step 6's renewal waits for its fix (below, under step 4),
  on `stage-9/04f-refresh-id-token`. #129, also in `Ehos.SignIn`, goes with it or right after.
- **Then D-68**, one record of what a workload that serves pages is given for sign-in, amending
  D-56 and D-64: the key file's format and `kid` (#135), the exact post-logout address (#135), and
  the addresses of the other applications its pages call (#134). Step 6 needs all three, and step
  2's operator code writes the first two, so it is written before step 2's pull request and
  accepted by the user.
- **Then step 2.** It changes the operator, the `EhosDeployment`'s status and what D-56 gives a
  workload. #127, the chart's JSON answer while EHOS is unavailable, is merged before step 2
  (or with it), so that no client is ever served HTML by the token endpoint.
- **Then step 3**, with the other applications' addresses from D-68, and clients derived from
  deployments wired into step 4's provider; then steps 5, 7 and 8.

**Next (11 October 2026):** the follow-ups' pull requests are merged, and PR #316 is brought up
to date with `main` (Stage 7's terminal sign-in, D-89, included). Then: merge
[ehos-ledger#6](https://github.com/EmpoweredHouse/ehos-ledger/pull/6), put its CI-built digest in
`test/cluster/browser_sign_in_test.exs`'s `@image` on PR #316 and make it ready for the Cluster
job; then step 9, for which the user names the next stage (its milestone takes the follow-ups
that move). The closing test passed locally with ledger's
image built from the pull request (#198).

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
- D-44, the `ehos-issuer` document, is accepted (1 October 2026) and not implemented.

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

What D-64 left to this plan, agreed by the user on 1 October 2026 and recorded in
[D-66](../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md):

| What | Agreed |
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

**The spike's result, 1 October 2026.** On `spike/attesto-gate`: the endpoints on attesto's core
(discovery, authorization, token, userinfo; about 520 lines in `Ehos.SignIn` and
`EhosWeb.SignInController`), the code and refresh stores on EHOS tables (about 210 lines), and 21 tests on their own
database. Then the OpenID Foundation's suite, from its prebuilt images
(`registry.gitlab.com/openid/conformance-suite@sha256:0c9f3245ce48…`), against the spike served over
HTTPS on its own database, with a form-free sign-in for the suite's browser.

| Gate | Result | Evidence |
| --- | --- | --- |
| 1 · EHOS's credential | pass | the code exchange and a refresh return the JWT `Ehos.Credentials` signs, `alg: "Ed25519"`, one `aud`, `cap`, and `client_id`; the ID token has neither `cap` nor `at_hash` |
| 2 · EHOS's tables and transactions | pass, with a rule for step 4 | the refresh family is in `sign_in_refresh_tokens`; a rotation inside a transaction that rolls back is undone; a reused token revokes its family and the revocation is kept; a reused code is refused and revokes its family |
| 3 · The conformance suite | passes, apart from what D-64 accepts and the two questions below | below |
| 4 · `resource` | pass | a resource outside the client's agreed applications is refused at authorization; one outside the granted set is refused at refresh, and the refresh token is kept; one where the person has no role is refused, and the token is kept; with a role, the credential has that one audience and the other application refuses it |
| 5 · `private_key_jwt` | pass | an expired, a replayed and a foreign-signed client assertion are each refused |
| 6 · Nothing else reachable | pass | registration, PAR, introspection, revocation, device, CIBA, credential-issuer and RFC 8414 metadata paths answer 404 |

Gate 3 in detail. The Basic OP modules ran in the suite's generic plan `oidcc-test-plan` with
`client_auth_type=private_key_jwt`, and the Config OP plan as it is:

- **Passed (20):** the happy flow, refresh, a request without nonce, `prompt=none` signed in and
  not, `id_token_hint`, `login_hint`, `max_age=10000`, userinfo by GET, POST header and POST body,
  an unknown parameter, `ui_locales`, `claims_locales`, both `display` values, a valid PKCE, a
  client assertion with `iss` as `aud`, code reuse, `response_type` missing.
- **Every check passed, then waiting for a screenshot:** `prompt=login` (the second `auth_time` is
  later) and `max_age=1`. In certification a person uploads the screenshot.
- **Shown correctly, judged by a person:** an unregistered redirect URI, a request object naming
  another redirect URI, a query added to the redirect URI. EHOS shows its error page and does not
  redirect; the suite's runner cannot judge a page.
- **Skipped (7):** the five profile scopes and the alternate happy flow, since EHOS offers only
  `openid`; unsigned request objects, since EHOS takes none.
- **Failed, as D-64 accepts:** RS256 not listed (in both plans), and key rotation during the test
  (D-33 rotates by hand).
- **Warnings, accepted:** no `name` in userinfo, no `acr`, and after code reuse the first
  credential still works: credentials cannot be revoked and expire within ten minutes (D-33).

The run found six defects in the spike, all fixed there and to be carried into step 4:
`prompt=login` must always sign the person in again; `request` and `request_uri` are refused by
name (`request_not_supported`, `request_uri_not_supported`); `error_description` holds only RFC
6749's characters; a reused code revokes its refresh family; userinfo takes the token in a form
body; discovery must not advertise DPoP or an end-session it does not serve.

Two findings that changed how D-64 reads, decided by the user in
[D-66](../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md): PKCE stays required, with a conformance build for the suite's clients,
and gate 3 runs the Basic OP modules with `private_key_jwt`:

1. **The suite's OIDC plans send no PKCE.** Only one module does. With D-64's PKCE required of every
   client, every other module fails at the authorization endpoint. The spike let its conformance
   clients alone omit PKCE to measure the rest. RFC 9700 §2.1.1 requires PKCE of public clients and
   recommends it for confidential ones, which may rely on `nonce` instead.
2. **The Basic OP certification plan fixes `client_secret_basic` and `client_secret_post`.** D-64
   uses `private_key_jwt` only, so that plan cannot pass by design; the same modules run in the
   generic plan, as above. D-64's gate 3 names the Basic OP profile.

And one rule for step 4 from gate 2: issuing a credential inside a transaction EHOS opened must not
refuse there. `Ehos.Audit.decide/4` records a refusal after its own transaction rolls back, and
inside an outer one that rollback dooms the outer transaction, so the refusal's row fails with it.
The spike decides refusals before the transaction, on a read; step 4 does the same, under the lock
D-47 gives role bindings.

The spike's setup, to run it again: the branch's `config/dev.exs` (under `SPIKE_CONFORMANCE`), a
self-signed certificate for `host.docker.internal`, a seed script and the suite's
`docker-compose-prebuilt.yml`; the scripts are kept on the branch under `spike/conformance/`.

### 2 · Clients: a key pair per workload × environment, from the operator — D-64, D-56

- The operator generates an Ed25519 key pair for each workload × environment that signs people in
  (D-69: its manifest declares `sign_in`), once, as a Secret in the environment's namespace,
  mounted into the workload, and keeps it across redeploys.
- It writes the public key, as a JWK, into the `EhosDeployment`'s status. The governance plane
  reads it there and never holds the private key.
- The workload is given `EHOS_CLIENT_ID` (`<workload>/<environment>`) and `EHOS_CLIENT_KEY_FILE`.
- The key file is in the format D-68 fixes
  ([#135](https://github.com/EmpoweredHouse/eh-os/issues/135)). The relying party loads it with JOSE
  and hands it to `oidcc`, which copies the key's `kid` into each client assertion's header, and
  attesto narrows the client's keys by that `kid` (`Attesto.JWS.verification_candidates/2`). So the
  private file and the public JWK in the status carry the same `kid`, or neither does. The
  proposal for D-68: a JWK in JSON, OKP `Ed25519`, `kid` its RFC 7638 thumbprint; a PEM file
  cannot carry a `kid`.
- `Ehos.SignIn.Client` is derived from the deployment: `redirect_uri`
  `https://<address>/auth/ehos/callback` and `post_logout_redirect_uri` exactly as D-68 writes it
  (#135; proposed `https://<address>/`, what the tests use today); `jwks` from the status; `own`
  and `resources` from the application and, after step 3, its agreed applications.
- #127 before this step's pull request: the chart answers `POST /oauth/token` and
  `/oauth/userinfo` with JSON while EHOS is unavailable, OAuth's `temporarily_unavailable` beside
  `errors.detail`, with a test of the chart (branch `stage-9/02c-chart-oauth-json`).
- Tests: the governance plane's account is still refused the Secret; a redeploy keeps the key; a
  removed deployment's client stops existing; the key file the operator writes signs an assertion
  that the token endpoint accepts.

In two pull requests:

| Part | What | Branch |
| --- | --- | --- |
| 2a | The operator (admission for the key's Secret is #143): a workload signs people in when its spec has `signIn` (D-69), which needs a public `web`; its key in the Secret `ehos-sign-in-key-<application>`, made once like `SECRET_KEY_BASE`, mounted read-only (`0440`) into the serving container alone at `/etc/ehos/sign-in/client.jwk`; `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`; the public half as `status.clientKey`, declared in the CRD; a Secret that is not D-68's key is reported (`SignInKeyInvalid`), never replaced | `stage-9/02d-operator-client-key` |
| 2b | On `stage-9/02e-clients-from-deployments`. The governance plane: the poller keeps each deployment's `clientKey` (column `client_key`), and `Ehos.SignIn.Clients` derives the clients from deployments in force, replacing `Clients.None`. A status keeps the `clientKey` of the last pass that reached the key, even when a later step of a pass failed, so 2b must check the spec in force itself: a client exists only while that spec has `signIn`. A rollout that stalls on a spec dropping `signIn` leaves pods with a key and no client, which fails closed, as it should | — |

### 3 · Which applications a client may get credentials for — D-64, D-51, D-39

- `ehos.yaml/v2` declares `sign_in` (D-69): `sign_in: {}` for its own application only,
  `sign_in.applications` naming the others; refused without a public entry `web`. `ehos.yaml/v1`
  stays valid and makes no client of sign-in.
- The console's decision: someone who could deploy application B in an environment agrees that
  workload A's pages may get credentials for B there. A page, a capability check, an audit row; a
  later deployment whose list grows waits for the same agreement.
- The workload is given the address of each application in `sign_in.applications`, so its pages
  can name it as `resource` ([#134](https://github.com/EmpoweredHouse/eh-os/issues/134)): today it
  knows their names only, and D-56 gives it its own host and no other. D-56's own *More
  information* asks to be revisited for exactly this. D-68 chooses how; the proposal is #134's
  option 1, one variable from D-56's list holding a JSON object from each name to its address. The
  operator computes each address from D-55's rule (`<application>.<environment>.<installation
  domain>`, for the entry `web`), so it is known before B is deployed and A need not be rolled
  when B appears. D-68 also says which of B's addresses is the one a `resource` names when B
  serves more than one entry. Until it is chosen, the Plug takes the addresses from configuration.
- From the review of `ehos.yaml/v2`: `sign_in` is not in a manifest's authority form, so the
  agreement is recorded per client × application × environment, never inferred from an unchanged
  authority digest, and a deployment whose `sign_in.applications` grows waits for it. The deploy
  preview says when a deployment adds `sign_in` or names a new application.
- Tests: declared without agreement is not agreed; agreed by someone who could not deploy B is
  refused and recorded; a grown list waits; the workload is given an address for every declared
  application, agreed or not (an address is not a grant), and an agreed one's address is a key of
  its client's `resources`, mapped to that application's audience.

In three pull requests:

| Part | What | Branch |
| --- | --- | --- |
| 3a | `ehos.yaml/v2` with `sign_in` (D-69), carried by the manifest into `spec.signIn` | `stage-9/03b-ehos-yaml-v2` |
| 3b-1 | The operator gives a workload whose spec has `signIn` `EHOS_SIGN_IN_APPLICATIONS` (D-68, #134): a JSON object from each name in `signIn.applications`, sorted by name, to `https://<name>.<environment>.<domain>`; `{}` for none. A workload without `signIn`, every v1 one included, gets none of the sign-in variables: D-69 amends D-68's "`{}` for v1" | `stage-9/03c-sign-in-applications` |
| 3b-2 | The agreement (D-70): `sign_in_agreements`, one row per client × application × environment; `Ehos.SignIn.Agreements`' `agree/4` and `withdraw/4`, for a holder of `ehos.application.deploy` for the application there, each recorded as `sign_in.agree` or `sign_in.withdraw`; a section on the application's environment tab; the agreed applications the active deployment names in the client's `resources`, and nothing else, so a code exchange naming none no longer picks a withdrawn one; the deploy preview's `sign_in` | `stage-9/03d-sign-in-agreement` |

### 4 · The provider in the governance plane — D-64

Built on what the spike chose, alongside Stage 5's step 8. Until step 2 is merged, the clients
it serves come from configuration, in tests only; step 2 replaces that with the clients EHOS derives
from deployments, and no release serves a configured client. In order, each with its tests from
D-64's and D-66's *Confirmation*:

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

**Its pull requests (2 October 2026).** The step is about 1,200 lines and their tests, so it was
split into five parts, one logical change each, on branches `stage-9/04a-…` to `04e-…`; 4a to 4d
were merged as four pull requests, and 4e moved to step 8 (below):

| Part | What | Branch |
| --- | --- | --- |
| 4a | D-44's `/.well-known/ehos-issuer`, and `Ehos.Credentials.published/0`, the one function both documents take `issuer` and `jwks_uri` from | `stage-9/04a-issuer-document` |
| 4b | attesto pinned, the clients' behaviour, the code store, and the authorization endpoint | `stage-9/04b-authorize` |
| 4c | the token endpoint, userinfo, and `/.well-known/openid-configuration` | `stage-9/04c-token` |
| 4d | end-session, and the console's sign-out revoking the same refresh tokens | `stage-9/04d-end-session` |
| 4e | §6.4's dependency, measured: moved to step 8 (below) | — |

4e moved to step 8 on 2 October 2026. Measuring §6.4's dependency means stopping EHOS while an
application holds a credential, which only a cluster can do; step 8's closing test already scales
the governance plane to zero and checks that a request holding a credential is decided and that
the session cannot renew once it expires. A unit test in the governance plane would only repeat
what D-33's verification tests already show: a credential is checked against the published keys,
without a call to EHOS.

Discovery comes with the token endpoint, not first: the spike's run showed that a provider must
not advertise an endpoint it does not serve, and `openid-configuration` must name both the
authorization and the token endpoint. 4d adds `end_session_endpoint` to it.

The authorization endpoint answers `GET` only. OpenID Connect Core §3.1.2.1 asks for `POST` as
well, but a form posted from an application's site reaches EHOS without the console's session
cookie (`SameSite=Lax`) and would need the browser pipeline's CSRF check lifted; the suite's run
passed without it, and discovery says nothing that suggests it.

A person signed in at EHOS's form returns to the request through `/oauth/authorize/continue`, a
page that makes it again with a meta refresh. Returned to by the form's redirects, the last one,
to the application, is refused by Chrome under the console's `form-action 'self'`; checked in
Chromium on 2 October 2026. A request with `prompt=none` from a person with no role is sent back
`access_denied`, and recorded, rather than shown D-64's page: OpenID Connect Core §3.1.2.6 says
such a request shows nothing.

How 4d knows a browser's session: a random `sign_in_sid` on the console's session token, kept
when the token is reissued or the same person signs in again, and named by every code, refresh
token and ID token it leads to. A browser restart with remember-me restores the same token, so
the same sid. Ending a console session ends its sid: signing out, through end-session or the
console, another person signing in on the browser, a password change and disabling, which end
every session; ending one deletes every token it was reissued as. Sessions from before the sid
were given one by the migration, and a session whose token names none is asked to sign in again.
An ended sid is kept for twelve hours under a lock that a code exchange and a renewal share, so
one under way when it ends is refused; several are ended in one transaction, their locks in one
order. A hint skips confirmation only when it names the browser's own sid and was issued since the
person last signed in to it. With nobody signed in on the browser, end-session ends nothing, even
when its hint names a session that still lives elsewhere: the hint alone does not prove the
request is that person's. End-session is served by `GET` only: a form posted from an
application's site would reach EHOS without the session cookie (`SameSite=Lax`); after EHOS's own
confirmation form, the sign-out returns through a page that leaves by itself, as sign-in does.

For 4d and later, from 4c's review: an ID token and a credential are told apart by their claims,
not their header, and in the usual case a credential's `aud` equals the client's `client_id`. So
end-session must refuse, as `id_token_hint`, a token that carries `cap` or `client_id`. And
D-66's *Confirmation* asks for a test of a binding removed between the token endpoint's read and
its issue: the shared bindings lock closes that window, but the test needs two transactions
outside the sandbox, with applications and environments of their own. It is written before the
stage closes, with step 8's cluster test if not earlier.

`nonce` is required, as D-64 says. The spike did not require it, and the suite's module
`oidcc-ensure-request-without-nonce-succeeds` passed there; with it required, that module fails.
The user chose on 2 October 2026 to keep `nonce` required, and
[D-71](../adr/0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md)
names the module in D-66's list of expected failures.

**A refresh returned no ID token, so `oidcc` could not renew
([#133](https://github.com/EmpoweredHouse/eh-os/issues/133), found by step 6 on 2 October 2026).**
As step 4 merged it, `rotated/5` in `Ehos.SignIn.Token` answered a refresh with the access and
refresh tokens only. `oidcc` 3.9.0's `oidcc_token:refresh/3` then matches the response's ID token `sub` against the
sign-in's and, finding none, returns `{error, sub_invalid}`, after EHOS has already rotated the
refresh token; the relying party keeps the spent one, and its next renewal revokes the family. So
every session would end at its first renewal, ten minutes in. The spike's suite run did not show
it: the suite's refresh module accepts a response without an ID token. The fix keeps D-64 as
written: on a successful refresh, mint an ID token as the code exchange does (OpenID Connect Core
§12.2), with the same `iss` and `sub`, `aud` the `client_id`, the sign-in's `auth_time` and
`sid`, a new `iat`, no `nonce` and no `at_hash` (D-66). Its test compares `iss`, `sub`, `aud`,
`auth_time` and `sid` with the ID token of the code exchange the refresh token came from, and
checks separately that `iss` is EHOS's issuer, that `iat` is the refresh's, that it lives as long
as a credential, and that `nonce` and `at_hash` are absent; the call
through `Oidcc.refresh_token/5` is proved in `eh-os-contract`'s suite, so EHOS takes no
dependency on `oidcc` for a test. It is a pull request of its own, before step 2, on
`stage-9/04f-refresh-id-token`.

Right after it, [#129](https://github.com/EmpoweredHouse/eh-os/issues/129), on
`stage-9/04g-prune-ended-sessions`: as step 4 merged it, `sign_in_ended_sessions` was pruned only
after a successful code exchange, so with no clients it grew without bound. It is now pruned on a
schedule, by `Ehos.SignIn.Pruner` on each governance node, within a minute of its start and then
every fifteen minutes; the code exchange no longer prunes it. Not on each write, as first proposed: the review of that version
found that a password change and a disabling end sessions inside the console's own transaction,
where the delete would run under the bindings lock, and that a delete failing after a console
sign-out had committed left the browser's console session alive. Its tests: a pass forgets the
rows older than twelve hours with no code exchanged, a pass that fails is logged and the next one
prunes, the first pass comes soon after start, and the governance plane starts it when enabled.
The codes and refresh tokens were still pruned on the request path, after its commit, so a
database error there answered 500 for a code or a token already issued and, at renewal, already
rotated. [#138](https://github.com/EmpoweredHouse/eh-os/issues/138), on
`stage-9/09b-prune-off-request`, moves them to the same schedule: a pass prunes the three stores
one after another, each independently of the others, and the authorization, the code exchange and the
renewal prune nothing. The codes' delete skips the rows another holds, as the other two do, since
every governance node now runs it. Its tests: a pass prunes all three with no request made, a store
that fails is logged and the next is still pruned, and the three requests leave expired rows to
the pruner (its assertion on the expired code fails before the change).

Until step 2, the clients come from a behaviour, `Ehos.SignIn.Clients`, chosen at compile time: a
release gets the implementation that knows no client, and tests a Mox mock. Step 2 replaces the
first with the clients derived from deployments. PKCE is required of every client throughout; the
compile-time exception D-66 allows is step 5's, with the conformance build it belongs to.

### 5 · The conformance suite in CI — D-64

A CI job that builds EHOS with `MIX_ENV=conformance` (D-66: the only build whose clients may omit
PKCE) and runs the OpenID Foundation's suite against it: `oidcc-test-plan` with `private_key_jwt`,
and the Config OP plan. It fails on any failure, warning or skip outside D-66's named lists. The
suite's image is pinned by digest and the plans by name and variant, as every CI input is. D-71 adds the module without `nonce` to the expected failures; the suite runs it as
`oidcc-ensure-request-without-nonce-succeeds-for-code-flow`.

What the first runs found, on 2 October 2026, against the suite at `release-v5.3.1`:

- a code exchange without a verifier was refused even for a code issued without a challenge:
  EHOS sent attesto an empty verifier, where attesto redeems such a code only without one
  (`Ehos.SignIn.Token`); a release's codes are all bound, so only the conformance build saw it;
- a request carrying a request object but no `nonce` was refused as `invalid_request`, not by
  name as `request_not_supported`, since `nonce` became required after the spike
  (`Ehos.SignIn.validate/2`); the suite then skips the module, as D-66 expects;
- the suite's browser waited up to a minute for its own pages' styles from `cdn.jsdelivr.net`,
  past the sixty seconds an EHOS code lives, so the suite's container resolves that host to
  loopback;
- everything else as D-66 and D-71 list: the run passes in about a minute.

How it is run, as the spike ran it (`spike/conformance/` at `3cffbea`, kept in the local
repository), with nothing the spike added to EHOS itself but the PKCE exception D-66 allows:

- **The suite's own runner.** `scripts/run-test-plan.py` from the suite's repository, at the commit
  its pinned image was built from, fetched with the two files it imports, each checked against its
  own SHA-256. It is the
  standard tool for this, and it already does what D-66 and D-71 ask: it fails on an unexpected
  failure, warning or skip, and on an expected one that did not happen (`--expected-failures-file`,
  `--expected-skips-file`). EHOS writes no runner of its own.
- **The suite's browser signs in through the console's own form.** The login page's password form
  posts to `/people/log-in` without JavaScript, so the suite's `browser` tasks fill the email and
  password of a person the seed creates and click "Log in only this time". No automatic sign-in,
  as the spike had: the build differs from production only where D-66 says.
- **HTTPS with a certificate made for the run** (`mix phx.gen.cert` for `host.docker.internal`),
  reached by the suite's containers through Docker's host gateway.

In one pull request, since each part is proved only by the others (`stage-9/05b-conformance-build`):

| Part | What | Branch |
| --- | --- | --- |
| 5a | The conformance build: `MIX_ENV=conformance` and `config/conformance.exs`; `Ehos.SignIn` asks PKCE of every client unless the build is compiled with `conformance: true`, and then of every client but those its configuration names, read at compile time, so a release has only the first branch; the suite's two clients from a file the seed writes (`Ehos.Conformance.Clients`, compiled only in that environment) | `stage-9/05b-conformance-build` |
| 5b | `mix ehos.conformance`: the certificate, the seed (a person with a password and a role, the two clients with their keys, the suite's configuration), EHOS started in that build, the suite's containers pinned by digest, its runner at the pinned commit, both plans, and the expected-failures and expected-skips files under `conformance/` | the same |
| 5c | The CI job `Conformance`, running `mix ehos.conformance` and keeping the suite's exported results as an artifact | the same |

### 6 · The browser-session Plug in `eh_os_contract_auth` — D-64

In `eh-os-contract`, by its own pull requests, recorded here:

- sign-in and callback through `oidcc_plug`, `iss` checked;
- the refresh token and one credential per application in a table of the workload's schema, keyed
  by the session, never in the cookie session;
- renewal on demand, under a lease on the session's row, re-read after taking it, no transaction
  across the call to EHOS, timeouts on both;
- `resource` sent when the pages call more than one application;
- the engine handed the same verified credential the bearer Plug hands it.

What it waits for here, from the issues it filed on 2 October 2026: its renewal for #133 (an ID
token in a refresh response); the key file's format, and the exact post-logout address it sends,
for D-68 (#135), accepting PEM and JWK until then; the other applications' addresses for D-68
(#134), taking `applications: %{name => address}` from configuration until then. Told to
`eh-os-contract` on 2 October 2026: #133 merged, so its renewal can start
([eh-os-contract#80](https://github.com/EmpoweredHouse/eh-os-contract/issues/80)), and what D-68
proposes, to follow once accepted
([eh-os-contract#81](https://github.com/EmpoweredHouse/eh-os-contract/issues/81)).

### 7 · The template and `ehos-ledger` sign people in

- `ehos_app` in `ehos-tools` wires the Plug, its migration and the two new variables; a new tag.
- `ehos-ledger` follows it, with an image built by its CI.
- `ehos-ledger`'s pages act as the person (added 9 October 2026, #197): `/session/api` sends a
  command as them, and `/session/applications/<name>/commands/<capability>` calls another
  application with the credential EHOS issues them there. Step 8 deploys the image built from it.

### 8 · The closing test

A cluster test, against `ehos-ledger` deployed by digest, driving the browser flow over HTTP with
a cookie jar (no real browser in CI):

- an invited person with a role is sent to EHOS, signs in, returns signed in, and calls a command;
- the session renews past ten minutes (the lifetime is a constant, so the test waits it out once,
  for every check that needs a credential to expire: #198);
- a binding removed while the session lives stops the person within one credential lifetime
  (FM-20);
- a person with no role is refused at EHOS and the refusal is recorded (FM-16, FM-21);
- with the governance plane at zero replicas, a request holding a credential is decided, and the
  session cannot renew once it expires (FM-19, §6.4); its renewal is answered 503 with OAuth's
  `temporarily_unavailable` JSON, not the console's HTML page (#127);
- pages that call a second application get its credential only after its side agreed, and each
  credential is refused by the other application. The second application is `ehos-ledger`'s
  image deployed as `journal` (#198).

`test/cluster/browser_sign_in_test.exs`, with `test/support/cluster/browser_sign_in.exs`.

### 9 · Close the stage

The evidence record `docs/evidence/stage-9.md`, ROADMAP's status line, and this plan's status
closed. No release: 0.4.0 carries sign-in, and steps 7 and 8 change nothing EHOS ships (the user,
9 October 2026, #199). The follow-ups #121, #152, #162 and #168 are fixed in the stage, #164 was
closed as fixed by #169, and the rest move to the next stage's milestone.

## Deliberately later

End users who are not EHOS people ([#100](https://github.com/EmpoweredHouse/eh-os/issues/100),
G-3) · pages with authority of their own (G-3) · back-channel logout · MFA · sign-in through a
client's own identity provider · an RS256 key for relying parties outside the BEAM · the client
recorded in an application's decision rows (`eh-os-contract`, G-3) · a frontend as a workload
without a contract (D-19, D-22).

## Open questions, the user's

None open. Decided on 2 October 2026: `nonce` stays required, and the conformance gate expects the
suite's request without it to fail (D-71). Decided on 1 October 2026: the two limits and the
`ehos.yaml` key in *Context*, and D-44 accepted, so `ehos-issuer` is served beside discovery from
step 4; and, in
[D-66](../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md):
PKCE stays required, with a conformance build; gate 3 runs the Basic OP modules with
`private_key_jwt` and the Config OP plan.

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

- The spike branch was never merged and never opened as a pull request; its result is written
  into step 1 here. It was kept on `origin` as a backup from 2 October 2026 and deleted there and
  locally once step 4 was merged, the same day; its last commit was `3cffbea`. The spike's
  databases and the suite's containers were removed on 2 October 2026 too.
- Tests of this stage run on a database of their own, `MIX_TEST_PARTITION=s9`: the shared
  `ehos_test` is migrated by other sessions' branches and may hold migrations this one lacks.
- The OpenID Foundation's conformance suite runs as containers (the suite and its database);
  start them with `docker compose` from the suite's own repository, pinned to a release, not from
  a copy kept here.
- A test that changes global configuration (`Application.put_env`) breaks other asynchronous
  tests even when it is `async: false` itself; it is how #161 looked flaky. Tests hand values to
  the functions they test instead.
- Tests outside the sandbox (`Ehos.Unboxed`) register their cleanup before they create anything:
  an administrator left behind breaks the first-administrator tests. A spent code in
  `sign_in_codes` has `data = NULL` and its person in `consumed_meta->>'subject'`.
- The hook in front of opening a pull request checks the review marker for `HEAD`, and fires on
  any command whose text names that command: commit, `mix ehos.review record` and the pull
  request are three separate commands.
- `mix format` rewraps lines, so an exact-match edit written before formatting may no longer
  match after it.
- CodeRabbit reviews about once an hour; answer its thread with the commit's hash only after the
  commit exists.
- A new worktree has no `deps` or `_build`: `mix deps.get` first.
