# Evidence · Stage 9 · Browser sign-in through EHOS

The record that closes Stage 9, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build.

**Status: closed** on the merge of this record, without a release of EHOS: 0.4.0 already carries
sign-in, and steps 7 and 8 change nothing EHOS ships apart from D-88, which the next release
carries (the user, 9 October 2026, #199). Each step's record of decisions and proof is its issue
under the [Stage 9 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/1), or, for steps 0
to 6, which predate issues, its row in the plan,
[stage-9-browser-sign-in.md](../plans/stage-9-browser-sign-in.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `6a8eaf2`, the merge of PR #316, the stage's last code: the closing test and [D-88](../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md). #316's own [run 38179259540](https://github.com/EmpoweredHouse/eh-os/actions/runs/38179259540) on its last commit `8543fa0`, merged with `main`, passed every job: Cluster's 122 tests, the closing test included, and Conformance. `main`'s [run 38216777163](https://github.com/EmpoweredHouse/eh-os/actions/runs/38216777163) on `d2b1ebc`, started by hand, is under Deviations |
| The relying party | `eh_os_contract_auth` at eh-os-contract `da9f56f` (step 6), which `ehos_app` 0.3.0 and ehos-ledger pin |
| The template | `ehos_app` 0.3.0, tag `ehos_app-v0.3.0` on ehos-tools `bc23245` ([ehos-tools#13](https://github.com/EmpoweredHouse/ehos-tools/pull/13)) |
| The application | [EmpoweredHouse/ehos-ledger](https://github.com/EmpoweredHouse/ehos-ledger) `main` at `ece1675` (ehos-ledger#6); its image `ghcr.io/empoweredhouse/ehos-ledger@sha256:b05ff29313806d477670ef96ba1dfa50617e5f2303076546460653802be4cf5c`, one index over `linux/amd64` and `linux/arm64`, built and published by its [run 38178291779](https://github.com/EmpoweredHouse/ehos-ledger/actions/runs/38178291779), deployed by the closing test as `ledger` and as `journal` |
| The conformance suite | The OpenID Foundation's suite at `release-v5.3.1`, its images pinned by digest in `conformance/docker-compose.yml` |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 9. The tests
named below are on `6a8eaf2`; `test/cluster/browser_sign_in_test.exs` runs only in CI's Cluster
job.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| FM-16 through a browser session | pass | `8543fa0`, run 38179259540 | The closing test's "a person with no role in ledger is refused at EHOS, and the refusal is recorded". In Check, `authorize_test.exs`, "a person with no role in the client's own application or any the request names": refused on EHOS's page, `access_denied` with `prompt=none` |
| FM-19 through a browser session | pass | `8543fa0`, run 38179259540 | The closing test's third test, second half: with the governance plane at zero replicas, a credential ledger holds still decides a command, the token endpoint answers 503, and a session whose credential expired cannot renew |
| FM-20 through a browser session | pass | `8543fa0`, run 38179259540 | The closing test's "a session renews past its credential's lifetime, a removed binding stops the person within it, …": the session renews past ten minutes, and a person whose binding was removed is stopped within one credential's lifetime. In Check, `token_test.exs`, "a binding removed while the session lives refuses the next renewal, recorded, the token kept", and "a person disabled while the session lives is refused every renewal, recorded" |
| FM-21 through a browser session | pass | `8543fa0`, run 38179259540 | The refusal above is read back from the audit record by the closing test. In Check, `authorize_test.exs`, "is recorded as refused, naming the client" |
| The OpenID Foundation's suite as D-66 words gate 3 | pass | `8543fa0`, run 38179259540 | CI's Conformance job runs `mix ehos.conformance` against a conformance build (`config/conformance.exs`): the Basic OP modules with `private_key_jwt` (`oidcc-test-plan`, 38 modules) and the Config OP plan (2 modules). Every failure, warning and skip is in `conformance/expected-failures.json` or `expected-skips.json`, and a listed one that does not happen fails the run too |
| [D-64](../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)'s and [D-66](../adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)'s *Confirmation* | pass, three in part | `6a8eaf2`; eh-os-contract `da9f56f` | Each item and its tests in the table below; the three in part are under Deviations |

### D-64's and D-66's *Confirmation*

| Item | Tests |
| --- | --- |
| No role in the client's applications: refused at the authorization endpoint, recorded | `authorize_test.exs`, as under FM-16 and FM-21; the closing test's FM-21 test |
| A role only in another application of the granted set | Under D-88, one the request names: `authorize_test.exs`, "a person with a role only in another application the request names signs in", and one it does not name is refused; `token_test.exs`, "a person with a role only in another application of the granted set gets that one's credential" at the code exchange, and "an exchange naming nothing never falls back to an application the request did not name" |
| A redirect URI or post-logout redirect URI other than the derived one | `authorize_test.exs`, "a redirect URI that is … is refused on EHOS's page" (another address, a query added, none); `end_session_test.exs`, "a return address other than the client's derived one" and "a return address with no client to derive it from" |
| A missing or wrong PKCE verifier | `token_test.exs`, "a wrong PKCE verifier is refused, and spends the code", "a missing verifier and another redirect URI are refused" |
| A reused authorization code | `token_test.exs`, "a code used twice is refused, and revokes the sign-in it started" |
| An expired or replayed client assertion | `token_test.exs`, "an expired, a replayed, and a foreign-signed assertion are each refused", and the two on a used assertion kept by the pruner |
| A client that is not a deployed workload × environment | `authorize_test.exs` and `token_test.exs`, "a client that is not a deployed workload × environment is refused" |
| An ID token presented to an application as a bearer credential | eh-os-contract `da9f56f`, `verify_test.exs`, "an ID token presented as a bearer credential is refused"; in EHOS, the ID token carries no `cap` (`token_test.exs`) and userinfo refuses one |
| A logout without `id_token_hint` | `end_session_test.exs`, "a request that does not prove it is the person's signs nobody out until the person confirms on EHOS's page", and three with another session's or person's ID token |
| The idle and absolute limits, and a fresh code that does not extend them | `token_test.exs`, "a refresh token idle past an hour is refused", "a sign-in past its absolute limit renews no more, and its tokens never outlive it", "a code from a sign-in past the absolute limit is refused"; `authorize_test.exs`, the code keeps the time the person signed in at EHOS, not the time it was issued |
| A binding removed, or a person disabled, while a session lives | As under FM-20 |
| `issuer` and `jwks_uri` in both documents | `token_test.exs`, "discovery names the issuer and the keys exactly as /.well-known/ehos-issuer does" |
| A refresh token used twice; two renewals of one session at once; a refused renewal keeps the token | `token_test.exs`, "a refresh token used twice revokes the sign-in", and each refused renewal "the token kept"; eh-os-contract `da9f56f`, `renewal_test.exs`, "two processes of one session, whose credential is stale, make one renewal" |
| An application not declared, or not agreed; a refresh outside the granted set | `authorize_test.exs`, "a resource the client may not get credentials for is invalid_target, and recorded"; `clients_deployments_test.exs`, an application is a client's resource only once its side agrees; `token_test.exs`, "a resource outside the granted set is invalid_target, recorded, and the refresh token is kept" |
| Two applications, two credentials, each refused by the other; a role in only one | in part: the closing test's D-70 test; `token_test.exs`, "a resource in the granted set where the person holds a role gets that one audience", and the refusals where the person holds no role (Deviations) |
| With EHOS stopped, a held credential decides and an expired one does not renew | As under FM-19 |
| A template application signs a browser in, keeps its session past ten minutes, calls its engine | The closing test, with ehos-ledger's image, generated from the template |
| D-66: the conformance job and its expected lists | As under the suite above |
| D-66: no PKCE exception in a production build | in part: `authorize_test.exs`, "a release asks PKCE of every client: its configuration names no exception" (Deviations) |
| D-66: a missing, a `plain` and a wrong verifier | in part: `authorize_test.exs`, "a request without PKCE" and "with PKCE's plain method" are `invalid_request`; a wrong and a missing verifier as above (Deviations) |
| D-66: a binding removed between the read and the issue | `binding_race_test.exs`, "a binding removed while a renewal waits for it refuses the renewal, recorded, the token kept", and the same for a code exchange (#123, #159) |

## The roadmap's "done when"

From [ROADMAP.md, Stage 9](../ROADMAP.md#stage-9--browser-sign-in-through-ehos).

| Part | Result | Notes |
| --- | --- | --- |
| An invited person opens an application EHOS deployed, is sent to EHOS, signs in, comes back signed in and keeps working past one credential's lifetime | pass, in CI on the local cluster | The closing test's third test, with ehos-ledger's image, over HTTP with a cookie jar, run 38179259540 |
| A binding removed stops them within ten minutes | pass | The same test, FM-20 above |
| Pages that call a second application get its credential only after its side agreed | pass | The closing test's D-70 test: refused `credential_refused` before journal's side agrees, served after |
| The provider passes the conformance suite as D-66 words it | pass | Above |

## Found by the stage and fixed in it

- **Pages could not get another application's credential at all** with the relying party as built:
  `eh_os_contract_auth` names no `resource` when it signs in, so every request for another
  application was `invalid_target`. Found by the closing test; [D-88](../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md),
  accepted by the user, puts every agreed application in the granted set, and keeps who may sign
  in to the applications the request names (#198, PR #316).
- **A refresh returned no ID token**, so `oidcc` could not renew (#133, PR #137).
- **ehos-ledger's call to another application answered 500**: its action was named `call/2`, the
  controller's Plug callback. Found by the closing test (ehos-ledger#6, `fc3f0d1`). The same pull
  request's review found that another application's HTML would run under ledger's origin, and a
  command not sent as JSON answered 500; both fixed there.
- **The follow-ups the stage's reviews filed and fixed in it:** the token endpoint's and
  userinfo's refusals before the router in OAuth's JSON (#168, PR #309), an application's name
  checked once (#152, PR #306), a sign-in's audiences resolved once (#121, PR #310), the
  pruner's batches (#162, PR #312), and those listed in the plan's row for step 4.

## Left open

Under the milestone, each taken up by priority (CONTRIBUTING.md), and left open when the milestone
closes (the user, 9 October 2026, #199):

- #143: only the operator should write a workload's client key Secret;
- #156, #157: a local conformance run's address and time, and its runner in a container;
- #165: the sign-in tests' shared helpers;
- #171: how many refusal rows a client of sign-in may write;
- #307: a per-pass budget for the pruner;
- #308: userinfo with two `Authorization` headers;
- #311: a token exchange's audience resolved once;
- #388: the audit row of a refused sign-in should record the set the decision read;
- #395: the closing test should play the browser with `Ehos.ClusterBrowser`.

In ehos-ledger#6's description: the relay's timeouts, the size of its answer, and the fields of a
page's body it forwards.

## Deviations

- **No release of EHOS**, by the user's choice (9 October 2026, #199). D-88 is on `main` and goes
  out in the next release.
- **The browser in the closing test** is played over HTTP with a cookie jar, not by a real browser,
  and a credential's lifetime is not shortened for it: the test waits the real ten minutes once
  (#198).
- **D-70's "each refused by the other"** is checked on the cluster in one direction: journal's
  credential sent to ledger is refused 401. Ledger's credential sent to journal is not: both are
  the same image and the same verifier, whose audience check is `eh_os_contract_auth`'s, and EHOS's
  `token_test.exs` shows each renewal's credential has the one audience it names. Nor does the
  cluster check a person with a role in only one of the two; `token_test.exs` does.
- **D-66's production build** is checked by reading the configuration each environment builds,
  which names no PKCE exception, not by a request to a production-built endpoint.
- **D-66's `plain` verifier** is refused at the authorization endpoint, as a challenge method,
  so a `plain` verifier never reaches the token endpoint.
- **A person disabled** is shown stopped by EHOS's own tests (`token_test.exs`,
  `end_session_test.exs`), not on the cluster; the cluster removes a binding.
- **Two renewals at once, and an ID token as a bearer credential**, are the relying party's and are
  tested in eh-os-contract at `da9f56f`, the version ehos-ledger runs.
- **Step 1's spike** was never merged, as planned: its result is in the plan, and D-66 records
  what it decided.
- **`main`'s run started by hand**, [38216777163](https://github.com/EmpoweredHouse/eh-os/actions/runs/38216777163)
  on `d2b1ebc`: its result is in this record's pull request.
