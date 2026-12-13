# A GitHub account is linked by signing in with GitHub

Status: shipped · 2026-12-13 · EHOS 0.41.0 and `ehosctl` 0.70.0

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[A GitHub account linked by signing in milestone](https://github.com/EmpoweredHouse/eh-os/milestone/33).
The plan runs beside the stages. It builds
[D-222](../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md),
accepted on 11 December 2026 under [#2310](https://github.com/EmpoweredHouse/eh-os/issues/2310).
Each step runs in a session of its own, which the session that keeps this plan starts and checks.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-222, accepted on 11 December 2026, in [#2311](https://github.com/EmpoweredHouse/eh-os/pull/2311) |
| 1 · GitHub accepts the app D-222 registers | ☑ | [#2314](https://github.com/EmpoweredHouse/eh-os/issues/2314), no pull request: a trial against GitHub |
| 2 · The data model and the way out to GitHub | ☑ | [#2317](https://github.com/EmpoweredHouse/eh-os/issues/2317), [#2325](https://github.com/EmpoweredHouse/eh-os/pull/2325) |
| 3 · Linking an account | ☑ | [#2333](https://github.com/EmpoweredHouse/eh-os/issues/2333), [#2336](https://github.com/EmpoweredHouse/eh-os/pull/2336) |
| 4 · The console, the API and the architecture | ☑ | [#2349](https://github.com/EmpoweredHouse/eh-os/issues/2349), [#2363](https://github.com/EmpoweredHouse/eh-os/pull/2363) |
| 5 · The chart | ☑ | [#2318](https://github.com/EmpoweredHouse/eh-os/issues/2318), [#2320](https://github.com/EmpoweredHouse/eh-os/pull/2320) |
| 6 · `ehosctl`, the releases and the run on Kestrow | ☑ | ehos-tools [#1581](https://github.com/EmpoweredHouse/ehos-tools/issues/1581), [#1582](https://github.com/EmpoweredHouse/ehos-tools/pull/1582); EHOS [0.41.0](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.41.0) in [#2418](https://github.com/EmpoweredHouse/eh-os/pull/2418); `ehosctl` [0.70.0](https://github.com/EmpoweredHouse/ehos-tools/releases/tag/v0.70.0) in [ehos-tools#1589](https://github.com/EmpoweredHouse/ehos-tools/pull/1589) |

**Current:** D-222 shipped. EHOS 0.41.0 and `ehosctl` 0.70.0 hold it, released on
13 December 2026. On Kestrow, the judge's run on 13 December 2026 showed:

- the GitHub App that `ehosctl upgrade --github-app` registered asks for no permission and no
  event;
- the user linked their account from the console, with `proof: github_sign_in`;
- the audit record holds `github_account.link`, and `github_account.remove` with
  `not_proven_by_github` for each of the two links made by a claim.

The user left out the deployment from GitHub Actions and the check of *Authorized GitHub Apps*.
The upgrade needed the gateway's memory limit raised by hand, a fault that
[#2284](https://github.com/EmpoweredHouse/eh-os/issues/2284) holds. The retro's findings are in
[docs/lessons.md](../lessons.md) and in the follow-ups it names.

**Next:** none in this plan.

Steps 2, 3 and 4 each depend on the one before. Step 5 touches only `deploy/` and depends on
nothing but step 1. No release of EHOS is made between steps 2 and 5: the eh-os side is released
once, when steps 2 to 5 are merged, and `ehosctl` the same day (decision 3). Step 6 needs that
release.

## Outcome

In an installation with a GitHub App, a developer links their own GitHub account alone, by signing
in with GitHub from the console or with `ehosctl github link`. From then on their pipeline deploys
with no people manager confirming anything. An installation without a GitHub App refuses linking,
and its refusals name `ehosctl upgrade --github-app`. The links made under D-110 go only once the
installation's app has answered once.

## Judge

1. The tests D-222's *Confirmation* lists, in `mix precommit` and CI, with GitHub as a Hammox mock
   (D-160). The assistant runs them.
2. One run against GitHub on the Kestrow installation, which the user starts, since GitHub asks
   them to confirm:
   - `ehosctl upgrade --github-app --github-app-owner EmpoweredHouse`;
   - `ehosctl github link` for the user's account;
   - a deployment from GitHub Actions in a test repository that Kestrow trusts.

## Expected

- The *Confirmation* tests pass in CI.
- On Kestrow:
  - the app on GitHub asks for no permission;
  - the link holds with `proof: github_sign_in`;
  - GitHub's *Authorized GitHub Apps* shows no grant for the app after the link;
  - the run deploys to an ephemeral environment;
  - the audit record holds `github_account.link`, and `github_account.remove` with the reason
    `not_proven_by_github` for each D-110 link Kestrow had.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | The shape of `github_accounts` | Rebuilt to D-222's shape: `linked_at` and `proof` (`github_sign_in` \| `run_claim`), no `claimed_at`, `confirmed_at`, `confirmed_by_id` or `exchange_id`, one unique index on `github_id` where not removed. `GET /api/v1/me/github-accounts` gives `linked_at` and `proof` | Keeping the columns: they would name a confirmation D-222 removes. A second table: two tables and two reads in the exchange for nothing |
| 2 | Where a link attempt lives | A table, `github_link_attempts`, holding hashes only: the state's, the console session's. The PKCE verifier stays in the browser's Phoenix session. Pruned by the existing pruner pattern | Memory of one replica: `ehosctl`'s polls and the callback may reach another replica, and a restart loses the notice of a grant not revoked. A signed cookie: not single-use, and `ehosctl` cannot read it |
| 3 | The order of the releases | The eh-os side in several pull requests, released once, then `ehosctl` the same day | Two releases of EHOS keeping claim and confirm meanwhile: both ways would hold for a while, which D-222 does not want. `ehosctl` first: `github link` cannot be tried without EHOS's routes |

The user decided all three on 11 December 2026. The outcome, the judge and what is expected were
agreed the same day, with the app registered under the EmpoweredHouse organization.

## Current state

- `lib/ehos/deployment_identities/github_account.ex` and `github_accounts.ex`: D-110's claim,
  confirm and remove, with D-152's self-confirmation, under D-47's lock.
- `lib/ehos/deployment_identities/exchange.ex`: a run whose actor has no confirmed link is refused
  as `actor_unknown`.
- `lib/ehos_web/controllers/github_account_controller.ex` and `lib/ehos_web/live/github_accounts_live.ex`,
  routed in `lib/ehos_web/router.ex` as `/github-accounts` (console), `/api/v1/me/github-accounts`
  and `/api/v1/github-accounts` (API).
- `priv/repo/migrations/20261016130000_create_github_accounts.exs` and the two after it.
- The way out to the internet: `lib/ehos/egress_proxy.ex`; the bounded fetch to copy is
  `Ehos.SignIn.ClientDocumentImpl` in `lib/ehos/sign_in/client_document.ex`.
- A recent sign-in: `Accounts.sudo_mode?/2` and `EhosWeb.PersonAuth`'s `:require_sudo_mode`.
- The chart: `deploy/charts/ehos/values.yaml` (`governance.egress.proxy.allowedHosts`),
  `templates/_governance_env.tpl` (SMTP's Secret, the pattern for `ehos-github-app`),
  `templates/governance-egress.yaml`, tests in `deploy/charts/ehos/tests/`.
- In ehos-tools: `ehosctl`'s `install` and `upgrade`, which keep SMTP's settings, and D-89's
  loopback sign-in, the pattern for the manifest's return.

## Out of scope

- Checking a person's organization membership or anything else on GitHub: D-222 keeps no token.
- Webhooks and acting as the app: the app has no permission.
- #1144's other points and #638's other rows: only what D-222 names as no longer applying is closed.

## Step 1: GitHub accepts the app D-222 registers

A throwaway script, not committed, tries the manifest flow against GitHub under the EmpoweredHouse
organization. It checks that GitHub accepts a loopback `redirect_url`, a manifest with no
permission and an inactive webhook, that the app's user access token reads `GET /user`, and that
`DELETE /applications/{client_id}/grant` ends the grant. The user confirms the app on GitHub and
deletes it after.

Done when: a comment on #2314 says what GitHub answered to each check. Stop after: yes.

- [ ] the trial, with what GitHub answered on #2314
- [ ] the trial app deleted

## Step 2: The data model and the way out to GitHub

The tables of decisions 1 and 2, and the call to GitHub.

Done when: the migration and module tests pass, and `mix precommit` is green. Stop after: yes.

- Tests first:
  - the migration withdraws each waiting claim and records `github_account.withdraw` under no
    principal; confirmed links get `proof: run_claim`;
  - the GitHub client refuses a redirect, a body over 64 KiB, an answer after 10 seconds, and a
    `GET /user` answer whose `id` is not a positive integer or whose `login` is not a GitHub login;
  - the app's settings: no client id means no app.
- `priv/repo/migrations/` (new): rebuild `github_accounts`, create `github_link_attempts`.
- `lib/ehos/deployment_identities/github.ex` (new): a behaviour with the code exchange, the user
  and the revocation, and its `Req` implementation through the egress proxy; its mock in
  `test/support/mocks.ex`.
- `lib/ehos/deployment_identities/github_app.ex` (new): the app's settings as a behaviour, read
  from `GITHUB_APP_CLIENT_ID` and `GITHUB_APP_CLIENT_SECRET`.
- [ ] focused tests
- [ ] `mix precommit`

## Step 3: Linking an account

Starting an attempt, the callback, the link and what D-222 says around them, in
`Ehos.DeploymentIdentities.GitHubAccounts`. Claim and confirm are removed.

Done when: each test of D-222's *Confirmation* that the domain can hold passes, and
`test/ehos/binding_lock_test.exs` races linking against disabling. Stop after: yes.

- Tests first, in `test/ehos/deployment_identities/github_accounts_test.exs`:
  - a link only from the same person's attempt in the same console session; `not_yours` for
    another session, a reused or expired state, or a wrong verifier, recorded, with no link and
    no exchange of the code;
  - the grant is revoked before the callback answers; a failed revocation still links and marks
    the notice; no token in any column, log line or audit detail;
  - `already_linked`, `not_permitted`, `denied`, `github_unavailable`, `no_github_app`;
  - refusals past 60 a minute for a person are not recorded (D-169);
  - the first valid answer removes every `run_claim` link once, each recorded, even when that link
    is then refused; a second removes nothing;
  - the person is mailed once the link is committed, where mail is set up.
- `lib/ehos/deployment_identities/github_accounts.ex`, `github_account.ex` (modified),
  `exchange.ex` (modified: the message of `actor_unknown`).
- [ ] focused tests
- [ ] `mix precommit`

## Step 4: The console, the API and the architecture

The console's GitHub accounts page, the callback route, the attempts routes for `ehosctl`, and the
pages that say what the step built. It also takes what step 3 left: the PKCE verifier in the signed
session cookie, `state` and `code` in `filter_parameters`, and paging the list of links. The page
uses the frame of an object that the console's plan built (#2344); that plan's step 6 waits for
this step on the same page.

Done when: the LiveView and controller tests pass, the router's test against `docs/ehosctl.md`
passes, and `mix ehos.docs.check` and `mix ehos.gen.diagrams --check` pass. Stop after: yes.

- Tests first: the page asks for a recent sign-in and names the person; a callback with no console
  session ends its state, records nothing and sends the browser to sign in; an attempt `ehosctl`
  started, opened in another person's session, is refused there and ended; the API returns an
  attempt's outcome to its own person only; trusting a repository warns without a GitHub App;
  neither `state` nor `code` reaches a log.
- `lib/ehos_web/live/github_accounts_live.ex`, `lib/ehos_web/controllers/github_account_controller.ex`,
  `lib/ehos_web/router.ex` (modified): `/github-accounts/callback`,
  `POST /api/v1/me/github-accounts/attempts`, `GET /api/v1/me/github-accounts/attempts/:id`.
- `docs/ehosctl.md`: the routes' rows and the audit table's rows.
- `docs/INSTALLING.md`, `docs/deployment-identity-api.md`, `docs/refusals.md`: linking by sign-in
  in place of claim and confirm.
- `docs/architecture/`: the threat model's rows for GitHub's redirect into the console and the way
  out to GitHub, `cross-cutting/governance-plane-trust.md`, `operation/deployment-identity.md`, the
  Secret among what the governance plane's pods are given, `maturity.yml`.
- A changelog fragment.
- [ ] focused tests
- [ ] `mix precommit`, `mix ehos.docs.check`, `mix ehos.gen.diagrams --check`

## Step 5: The chart

`governance.github.app.clientId`; the Secret `ehos-github-app` given as `GITHUB_APP_CLIENT_SECRET`;
`github.com` and `api.github.com` admitted by the proxy only with a client id.

Done when: the chart's unit tests show both hosts with an app and neither without one. Stop after:
yes.

- Tests first: `deploy/charts/ehos/tests/egress_test.yaml`, `governance_test.yaml`.
- `deploy/charts/ehos/values.yaml`, `templates/_governance_env.tpl`,
  `templates/governance-egress.yaml`, `README.md` (modified).
- [ ] `helm unittest deploy/charts/ehos`
- [ ] `mix precommit`

## Step 6: `ehosctl`, the releases and the run on Kestrow

One issue in ehos-tools: `ehosctl install --github-app` and `upgrade --github-app
[--github-app-owner <organization>]`, registering from the manifest as step 1 tried it;
`ehosctl github link`; `github list` on the new shape; `github claim` and `people github confirm`
removed. Then the release of EHOS and of `ehosctl`, and the judge on Kestrow.

Done when: the user's run on Kestrow shows what *Expected* lists. Stop after: yes.

- [x] the ehos-tools pull request, merged
- [x] the release of EHOS, then of `ehosctl`
- [x] the run on Kestrow, without the deployment from GitHub Actions
- [x] the retro (`ehos-core:retro`)

## Docs

When it ships: D-222's status line says it is built; `docs/ehosctl.md` holds the routes and audit
rows (step 4); `docs/INSTALLING.md` says what `--github-app` does; the architecture pages move
from "the target" to what runs (step 4). This plan's status line becomes `shipped`.
