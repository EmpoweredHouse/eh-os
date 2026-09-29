# Evidence · Stage 4 · Identity and the console

The record that closes Stage 4, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, never a date.

**Status: closed** on `9f3cbae`, the merge of PR #43, as EHOS 0.2.0, tagged `v0.2.0` with the
user's yes. Every required result passes: on `cadfd95`, the merge of PR #42 (the closing test), and
for FM-21 in EHOS on `7f94e7f`, the merge of PR #44, which closed four audit gaps this record's
review found ([D-46](../adr/0046-audit-records-own-account-links-and-api-refusals.md), accepted by
the user on 29 September 2026). The closing pull request also changes documentation, sets the
version to 0.2.0, and updates mint to 1.11.0 for three advisories published after the run on
`cadfd95` (Deviations). `main`'s run on `9f3cbae`,
[run 36492078731](https://github.com/EmpoweredHouse/eh-os/actions/runs/36492078731), is the
release's build: it passed all five jobs and published the image in Build identity.

## Build identity

| Item | Value |
| --- | --- |
| Commit | `cadfd95` (merge of PR #42 into `main`), for every result but FM-21 in EHOS |
| Image digest | `ghcr.io/empoweredhouse/ehos@sha256:fa2209c9888fe7e85bb91c8868934bdc3e8806acb354684be58c0b7aad5352a0` (tags `main`, `sha-cadfd95…`), built, scanned and published by [run 36417465166](https://github.com/EmpoweredHouse/eh-os/actions/runs/36417465166) |
| Second commit | `7f94e7f` (merge of PR #44 into `main`), for FM-21 in EHOS |
| Its image digest | `ghcr.io/empoweredhouse/ehos@sha256:c48f6e4102848f95a4e139e750600cfe53fcfa20c98f0ef8f37a2bbf372de040` (tags `main`, `sha-7f94e7f…`), published by [run 36449271070](https://github.com/EmpoweredHouse/eh-os/actions/runs/36449271070) |
| Release build | `9f3cbae` (merge of PR #43 into `main`, tag `v0.2.0`): `ghcr.io/empoweredhouse/ehos@sha256:ac65a4f390ff628610c7f47e5de95e12666ac91361b961c235dccb4e352a31b4` (tags `main`, `sha-9f3cbae…`), built, scanned and published by [run 36492078731](https://github.com/EmpoweredHouse/eh-os/actions/runs/36492078731) |
| Toolchain | See `.tool-versions` at that commit. The local cluster is k3s `v1.36.4-k3s1` (`deploy/k3d/ehos.yaml`) with cert-manager v1.21.2 ([D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md)) |

## Versions

| Item | Value |
| --- | --- |
| Engine and verifier | `eh_os_contract` and `eh_os_contract_auth` at [EmpoweredHouse/eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract) commit `bce10fa`, as `test/apps/ledger/mix.lock` pins them |
| Contract in force | `Ledger.Contracts.Entries`, version `3a084adae5da`, as `ledger`'s decision rows record it on the local cluster |
| Manifest | `ehos.manifest/v1` ([D-32](../adr/0032-application-manifest.md)), `test/support/fixtures/manifests/ledger.json`, written by hand and put in force in `staging` |
| Credential | An Ed25519 JWT for ten minutes ([D-33](../adr/0033-credential-format-and-keys.md)), issuer `https://ehos.localhost`, audience `ledger/staging` |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 4, and the
roadmap's "done when" for [Stage 4](../ROADMAP.md#stage-4--identity-and-the-console).

The closing test is `test/cluster/closing_test.exs`. `ledger` (`test/apps/ledger`) is a minimal
application on `ehos-contract`, in its own namespace with its own database, configured as a
production host is: EHOS's issuer, its audience, and the CA that certifies EHOS's address. Before
the tests, EHOS issues credentials through the functions the console calls, run in the governance
pod: a clerk's (bound `ledger.clerk`), an auditor's (bound `ledger.auditor`), and a refusal to a
person bound to nothing in `staging`. Then the governance plane is scaled to zero until every test
in the module has run.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| A credential accepted with a grant and refused without, while the governance plane is stopped | pass | `cadfd95` | The Cluster job of [run 36417465166](https://github.com/EmpoweredHouse/eh-os/actions/runs/36417465166). With `deployment/ehos-governance` at zero replicas and its pod deleted, EHOS's address answers 503 with no key set. The clerk's credential records an entry (200) and the auditor's is refused `missing_capability` (403). After `ledger` is restarted it decides the same, from the keys it kept in its table (D-34) |
| FM-16 | pass, for its first clause; the second cannot arise yet (Deviations) | `cadfd95` | EHOS refused `ledger/staging` to a person with no role bound there, as `no_capability`, and the refusal is in its audit record (cluster). The same at the function and in `/credentials`, and for a role the version in force no longer has (unit) |
| FM-19 | pass | `cadfd95` | With the governance plane stopped, `ledger` refused with 401: a credential signed by EHOS's key that expired five minutes earlier (`expired`), one signed by a key EHOS never published (`unknown_key`), the same under the `kid` of EHOS's key (`bad_signature`), and the clerk's credential for EHOS's own API (`wrong_audience`). Each reason is in `ledger`'s log. None leaves a row: see Deviations |
| FM-21 | pass | `cadfd95`; in EHOS `7f94e7f` | In `ledger`: the auditor's refusal is a row in `eh_os_contract_auth_decisions` with subject, capability, contract, contract version, outcome and reason, and no row in `eh_os_contract_commands`. The clerk's grant is an `allowed` row there and the command's own row (D-43). In EHOS, on `7f94e7f` ([run 36449271070](https://github.com/EmpoweredHouse/eh-os/actions/runs/36449271070)), each action `Ehos.Audit` lists leaves a row when refused: sign-in and sign-in links, a person's own email and password changes (a password the settings page itself rejects never reaches the decision), invitation, disabling and re-enabling, binding, agents, manifests, a review of an activation and the activation, environments, credentials, a page a capability guards, and a disabled person's call to the API (D-39, D-46). The table refuses `UPDATE` and `DELETE`. What leaves no row is under Deviations |
| P-6 for one environment | pass | `cadfd95` | The auditor's grant holds what was bound and nothing more: flagging an entry is accepted, recording one refused (cluster). A binding in one environment holds nothing in another, and a credential is refused where the caller's role is not bound (unit). The clause on a release that asks for more is not Stage 4's: see Deviations |
| "A person can sign in and receive a credential" (roadmap) | pass | `cadfd95` | Sign-in and its audit rows: `test/ehos_web/controllers/sign_in_audit_test.exs` and the `phx.gen.auth` tests. Receiving a credential in the console: `test/ehos_web/live/credentials_live_test.exs`. By hand on k3d: an invited person signed in through the printed link (step 1, #23), and a credential issued in `/credentials` verified against the published JWKS outside EHOS (step 6, #35). In the closing test, credentials are issued to invited people without a browser sign-in |

On `cadfd95`, the unit tests ran in the Check job of the same run: 548 passed (13 doctests, 535
tests), 31 excluded, coverage 92.84% against a floor of 92. The same EHOS code measured 92.75%
locally, on `38a908a` (the plan's figure for step 8) and on `68419ec`, which differs in the version,
mint and hpax; CI's figure is the one cited here. The Cluster job brought the cluster up from
nothing (`mix ehos.cluster up`, EHOS's image `sha256:b32a2ce3…2d20` built in the job) and ran `mix
test --only cluster`: 31 passed, 548 excluded.

On `7f94e7f`, run 36449271070's Check job passed 565 (13 doctests, 552 tests), 31 excluded, coverage
92.97%, and its Cluster job, on a cluster brought up from nothing (EHOS's image
`sha256:a1245f23…5c20` built in the job), 31 of 31.

Locally (Docker Desktop, arm64): on `f017459` (whose code is `cadfd95`'s), `mix test --only
cluster` passed 31 of 31, and the closing test's module 8 of 8 three times more, around the
mutations below. With `main` and #44 merged into this record's branch, and its image deployed to
the local cluster, `mix test --only cluster` passed 31 of 31 again (a first run, started while
the old governance pod was still being killed, failed one test on that pod's exit 137).

## Tests by ID

Tests carry `@tag evidence: "<ID>"`. Each row is what `mix test --only evidence:<ID>` selects.
That filter includes the cluster tests carrying the tag, which then run against the local cluster
(Stage 3's record reads as if they needed a separate filter; they do not). The counts are those of
the tree this record is tagged with. Those that existed on `cadfd95` passed there, in the Check and
Cluster jobs of run 36417465166. Those #44 added (14 for FM-21, 1 for D-46, 2 for D-36) passed on
`7f94e7f`, in run 36449271070; those #45 added (14 for FM-21, 1 each for D-31, D-32 and D-39) on
`07c5e5f`, in [run 36460015232](https://github.com/EmpoweredHouse/eh-os/actions/runs/36460015232);
and those #46 added (20 for D-47, 1 for D-31) on `95e59ec`, in
[run 36489066052](https://github.com/EmpoweredHouse/eh-os/actions/runs/36489066052). All of them
passed again locally.

| ID | Unit tests | Cluster tests | Files |
| --- | --- | --- | --- |
| FM-16 | 3 | 1 | `test/ehos/credentials_test.exs` (2), `test/ehos_web/live/credentials_live_test.exs`; "EHOS refused a credential for ledger/staging…" in `test/cluster/closing_test.exs` |
| FM-19 | — | 1 | "expired, foreign-signed and other-audience credentials are refused locally, with no row" in `test/cluster/closing_test.exs` |
| FM-21 | 39 | 2 | `test/ehos/audit_test.exs`, "every kind of refusal leaves a row" (7); `test/ehos_web/controllers/sign_in_audit_test.exs` (13); `test/ehos_web/live/person_live/own_account_audit_test.exs` (11); `test/ehos/accounts/link_request_race_test.exs` (4); `test/ehos_web/live/application_live_test.exs` (2); `test/ehos_web/controllers/manifest_controller_test.exs` and `test/ehos/accounts_test.exs` (1 each); the accepted and the refused credential in `test/cluster/closing_test.exs` |
| P-6 | 3 | 1 | `test/ehos/authority_test.exs`, `test/ehos/role_bindings_test.exs`, `test/ehos/credentials_test.exs`; "a grant holds what was bound and nothing more" in `test/cluster/closing_test.exs` |

The decisions Stage 4 made are tagged the same way:

| ID | Unit tests | Cluster tests | Files |
| --- | --- | --- | --- |
| FM-18 | 3 | — | `test/ehos/role_bindings_test.exs` (an agent is refused a binding for more than its owner holds when it is bound); its use-time half is D-47's |
| D-30 | 5 | — | `test/ehos/repo/tls_test.exs` |
| D-31 | 94 | — | `test/ehos/authority_test.exs`, `authority_scopes_test.exs`, `role_bindings_test.exs`, `accounts/disable_person_test.exs` and the console's LiveView tests, 14 files |
| D-32 | 45 | — | `test/ehos/applications/manifest_test.exs`, `test/ehos/applications_test.exs`, `test/ehos_web/controllers/manifest_controller_test.exs` and the application pages, 8 files |
| D-33 | 29 | 2 | `test/ehos/credentials_test.exs`, `credentials/keys_test.exs`, `credentials/keys_start_test.exs`, `test/ehos_web/controllers/jwks_controller_test.exs`, `live/credentials_live_test.exs`; `test/cluster/signing_keys_test.exs` |
| D-34 | — | 1 | the restart in `test/cluster/closing_test.exs` |
| D-35 | 7 | — | `test/ehos/release_invite_test.exs` |
| D-36 | 18 | — | `test/ehos/mailer/smtp_test.exs`, `accounts/person_notifier_test.exs`, the pages without mail, and `test/ehos_web/live/person_live/own_mail_refused_test.exs` (2, from #44), 5 files |
| D-37 | 19 | — | `test/ehos/accounts/principal_test.exs`, `agents_test.exs`, `authority_test.exs`, `release_invite_test.exs` and 3 more |
| D-38 | 8 | — | `test/ehos/applications/manifest_test.exs`, `test/ehos/applications_test.exs` |
| D-39 | 18 | 1 | `test/ehos/audit_test.exs`, `repo/runtime_role_test.exs`, `test/ehos_web/live/audit_live_test.exs`; `test/cluster/governance_database_test.exs` |
| D-42 | 10 | — | `test/ehos_web/design_system_test.exs`, `navigation_test.exs` |
| D-45 | — | 6 | `test/cluster/tls_test.exs` |
| D-47 | 20 | — | `test/ehos/role_bindings_test.exs` (10: an agent holds only what its owner holds when asked, and `covers?/2`), `test/ehos/role_bindings_lock_test.exs` (3: bind, disable and re-enable wait on the bindings lock), `test/ehos_web/live/bindings_live_test.exs` (3) and `people_live_mail_test.exs` (4), from #46 |
| D-46 | 1 | — | `test/ehos_web/live/person_live/own_account_audit_test.exs` (an email change is refused as invalid when someone has taken the address since); its gaps are the FM-21 tests above |

D-43 carries no tag of its own: its rows in both of `ledger`'s tables are the FM-21 tests above.

## Gates seen to fail

A test that has never failed proves nothing. These are the Stage 4 checks seen to fail on a
deliberate violation ([TESTING.md A.3](../TESTING.md#a3-testing-the-checkers)).

| Check | Violation used | Where | Result |
| --- | --- | --- | --- |
| Closing test: the rows FM-21 needs | `ledger` with no `authorizer` configured, so the engine decides with its default and records nothing | local k3d, on `f017459` | pass: 3 of 8 failed (the accepted and the refused credential found no decision row; the restart found none either). The auditor was still refused: the engine runs its own `check/2` whatever authorizer is configured, so configuration cannot turn enforcement off |
| Closing test: enforcement | `check/2` in `ledger`'s copy of `eh_os_contract` allowing a missing capability | local k3d, on `f017459` | pass: 3 of 8 failed (the auditor recorded an entry with 200 in the P-6 test, the FM-21 refusal and the restart). With the dependency restored, 8 of 8 passed |
| D-45: a pod resolves `ehos.localhost` to Traefik | the CoreDNS rule removed on the live cluster | local k3d, PR #39 | pass: the pod test failed, and passed again once the rule was restored |
| `Ehos.Dev.Cluster.port_free?/2` | `:eacces` treated as taken; a timeout treated as free | unit, PR #40 | pass: each turned exactly one new test red |
| The first administrator is made once | the advisory lock removed | unit, PR #27 | pass: the concurrency test failed with `the second call did not wait` |
| Two administrators disabling each other at once | the lock removed | unit, PR #31 | pass: the test failed, both ended disabled |
| An installation without mail says so | the no-mail assertion mutated | unit, PR #24 | pass: seen to fail |

## CI runs

Every Stage 4 pull request was merged with a merge commit. The runs on `main`:

| Build | Where | Result |
| --- | --- | --- |
| `17e38da` (merge of PR #21, D-30) | [run 35978320846](https://github.com/EmpoweredHouse/eh-os/actions/runs/35978320846) | fail: the Image job's "Start PostgreSQL". `createdb` ran before the server listened on its socket, though the health check had passed. Fixed by PR #26 (`df227db`), which checks health over TCP |
| `81ff473` (merge of PR #24, step 1b) | [run 36023600261](https://github.com/EmpoweredHouse/eh-os/actions/runs/36023600261) | fail: the same race, fixed by PR #26 |
| `528c1a0`, `1f05164`, `bbc3922`, `df227db`, `68c61d7`, `bc6a700`, `087df53`, `39ac441`, `0029536`, `5fe898b` (decisions, steps 1–6) | runs [36016568068](https://github.com/EmpoweredHouse/eh-os/actions/runs/36016568068), [36023267320](https://github.com/EmpoweredHouse/eh-os/actions/runs/36023267320), [36063173876](https://github.com/EmpoweredHouse/eh-os/actions/runs/36063173876), [36063189432](https://github.com/EmpoweredHouse/eh-os/actions/runs/36063189432), [36065763114](https://github.com/EmpoweredHouse/eh-os/actions/runs/36065763114), [36070594885](https://github.com/EmpoweredHouse/eh-os/actions/runs/36070594885), [36109457746](https://github.com/EmpoweredHouse/eh-os/actions/runs/36109457746), [36111644973](https://github.com/EmpoweredHouse/eh-os/actions/runs/36111644973), [36117031322](https://github.com/EmpoweredHouse/eh-os/actions/runs/36117031322), [36125497360](https://github.com/EmpoweredHouse/eh-os/actions/runs/36125497360) | pass |
| `fd4567c` (merge of PR #39, step 8a) | [run 36321792532](https://github.com/EmpoweredHouse/eh-os/actions/runs/36321792532) | fail: the Cluster job's "Bring up the cluster". On Linux an unprivileged user cannot listen on port 443 to see whether it is free. Fixed by PR #40 |
| `acfbfdf` (merge of PR #40) | [run 36323019050](https://github.com/EmpoweredHouse/eh-os/actions/runs/36323019050) | pass: all five jobs |
| `242248f` (PR #42's head) | [run 36349801546](https://github.com/EmpoweredHouse/eh-os/actions/runs/36349801546), attempt 4 | pass: all five jobs, the closing test in Cluster. The first attempts failed at the token step until the repository secrets `EHOS_CI_APP_ID` and `EHOS_CI_APP_PRIVATE_KEY` existed |
| `cadfd95` (merge of PR #42) | [run 36417465166](https://github.com/EmpoweredHouse/eh-os/actions/runs/36417465166) | pass: Check, Docs, Workflows, Image and Cluster; published the image in Build identity |
| `7f94e7f` (merge of PR #44, FM-21's gaps) | [run 36449271070](https://github.com/EmpoweredHouse/eh-os/actions/runs/36449271070) | pass: Check, Docs, Workflows, Image and Cluster; published the second image in Build identity |
| `9f3cbae` (merge of PR #43, the release) | [run 36492078731](https://github.com/EmpoweredHouse/eh-os/actions/runs/36492078731) | pass: Check (603 tests, 13 of them doctests, 31 excluded; coverage 93.34%, floor 93), Docs, Workflows, Image and Cluster (31 passed); published the release build in Build identity |

## Deviations

Anything that differs from the plan or from TESTING.md's wording, and who decided.

- **The closing test's application is `ledger`, not TaxVision** (the user, 27 September 2026).
  TaxVision's fixture has one role holding both of its commands, so EHOS could issue a credential
  for it with both capabilities or none, never one that verifies and lacks the capability a call
  needs. That refusal is the one FM-21 wants a row for. The test also builds and deploys `ledger`
  itself (the user's choice).
- **The manifest is written by hand.** `ehos-contract` does not generate manifests yet (its stage
  E10, which needs E9). "A manifest generated for the sandbox equals
  `test/support/fixtures/manifests/taxvision.json`", the rest of D-43's confirmation, is open, and
  is `ehos-contract`'s to do. The plan's step 7 always allowed this.
- **What leaves no row, and four gaps closed at the close.** This record's review found four
  decisions EHOS made about a known person without a row: a person's own email and password changes;
  sign-in links, asked for or refused when opened; a disabled person's credential at the API; and
  `Ehos.Applications.review/4`, the console's only way to an activation. By the reading below FM-21
  failed in EHOS on them. The user decided on 28 September 2026 that they close before the tag; PR
  #44 closed them (`7f94e7f`), with a test for each gap tagged FM-21, seen to fail without the
  change, and [D-46](../adr/0046-audit-records-own-account-links-and-api-refusals.md), accepted
  by the user on 29 September 2026, says what the new rows hold.

  What still leaves no row, in `ledger`: a credential refused at authentication (FM-19). The plug
  logs the reason and writes no decision, as `eh_os_contract_auth`'s README says, for one EHOS
  really signed, expired or for another audience, as well as for a forged one. In EHOS: a request
  refused at authentication (an API call with no credential or one that does not verify, or whose
  subject EHOS does not hold; a console request without a session, or asked to sign in again),
  a body over the size limit, pages opened and lists read, signing out and a session token
  reissued, and what D-46 names in its consequences, such as a session refused in a race with
  disabling.

  FM-21's "any refusal" is read as any refusal of whether a principal may act, decided on what
  EHOS or the application holds: a person's state, wherever it is checked; a capability; a
  binding; an issuance; a sign-in, by password or by a link EHOS keeps; another link EHOS keeps
  that names a person, as an email change's. Three kinds are not counted:
  - authentication refused on the credential's own claims, or with none: no credential, or one
    refused on its signature, key, issuer, audience or expiry, or before any keys are held. It
    leaves no row: `ledger` logs the reason of a credential that does not verify, and EHOS
    answers 401 without logging why;
  - a console session EHOS finds missing, expired, or too old for the settings page. These are
    checks on EHOS's own session rows, left out as authentication by this reading: they redirect
    to sign-in and leave no row;
  - a refusal of what a request says (malformed input, a conflict, something not found, a body
    too large). In EHOS a malformed manifest is recorded as a refused submission. In `ledger`,
    input to a capability it serves reaches the Authorizer first, whose decision is the row, and
    the refusal of the input itself is not recorded; a capability it does not serve is a 404
    with no row.

  Whether this reading goes into TESTING.md's wording is the user's to say.
- **D-34 is amended by [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)**
  (accepted 27 September 2026): the engine asks an `EhOsContract.Authorizer` before a command or a
  query runs, and an allowed command leaves a row in both `eh_os_contract_auth_decisions` and
  `eh_os_contract_commands`.
- **FM-16's second clause cannot arise yet.** FM-16 also covers a credential asked "on behalf of an
  agent the caller does not own". In Stage 4 agents have no credentials at all (D-31, and
  `Ehos.Credentials` issues only to the signed-in person), so there is nothing to ask for and
  nothing tested. What is tested of agents is FM-18: when an agent is bound, it is refused more
  than its owner holds then; since #46 (D-47) an agent also holds nothing its owner no longer holds.
  The clause is proven when agents receive credentials.
- **"Both outcomes in the audit record" while EHOS is stopped means `ledger`'s record.** With the
  governance plane at zero, EHOS cannot write to `audit_events`, so the roadmap's "done when" is read
  as the application's own table, `eh_os_contract_auth_decisions`, where both outcomes are rows
  (D-34, D-43). EHOS's record holds what EHOS decided while running: every credential issued or
  refused (FM-16), and the other decisions under FM-21 above. This reading is the record's;
  whether it stands is the user's to say.
- **P-6's third clause is not Stage 4's.** "A release that asks for more than the last one stays
  waiting for approval" needs approval gating (D-10, G-17), deliberately later in the plan. Stage
  4 shows the other two: asking is not having at the call, and a grant belongs to one environment.
  P-6 across environments proper is Stage 8.
- **The console was not walked end to end in one sitting at the close.** The plan's "Verification,
  end to end" was done in parts, each on k3d with its step's image: invitation and sign-in (#23),
  a manifest uploaded and activated (#29), bindings (#32), and a credential issued in
  `/credentials` and verified outside EHOS (#35). The closing test repeats everything after sign-in
  through the same functions. At the close, the session's in-app browser would not open
  `https://ehos.localhost`, whose certificate comes from the cluster's own CA.
- **`ledger` works around a defect in `eh_os_contract_auth`.** Its `connect_options` replace the
  package's own whole, so `test/apps/ledger/lib/ledger/application.ex` restates the two-second
  connect timeout. The fix is `ehos-contract`'s.
- **mint moved after the evidence was taken.** On 28 September, after the run on `cadfd95`,
  CVE-2026-91043 (high), CVE-2026-92103 and CVE-2026-94194 (moderate) were published
  against mint 1.10.1, which reaches EHOS through `req` and `k8s`, and `mix deps.audit` failed.
  It was updated to 1.11.0 in EHOS (`68419ec`, with `hpax` to 1.1.0) and in `ledger` (`72e85a8`,
  whose lock had `hpax` 1.1.0 already), on the closing pull request's branch and, the same way,
  in PR #44, which reached `main` first. Locally, `mix check` passed on
  `68419ec` (548 tests, coverage 92.75%), and the closing test 8 of 8 on k3d on `72e85a8`.
- **Closed before the tag, after the evidence was taken:** the three known gaps from step 4, by
  #46 under [D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)
  (accepted): an invitation link without mail goes only to an inviter who could have bound the
  invitee's roles, and a binding ends a pending person's links; an agent holds only what its owner
  holds when asked; every change to bindings takes one lock first. D-47 names what stays latent.
  #45 settled four smaller points the review found in #44's code. Neither changes a result above,
  though both add tests to the counts; the CI run on the merge of the pull request that adds this
  record, run 36492078731 on `9f3cbae`, is the release's build.
- **After the tag:** PR #55 (`139c4ea`) landed the follow-ups the reviews of #44–#46 found, under
  D-46 as trimmed, [D-48](../adr/0048-manifest-names-are-at-most-63-characters.md),
  [D-49](../adr/0049-unstorable-text-is-refused-where-a-request-enters.md) and
  [D-50](../adr/0050-a-submission-is-refused-before-its-document-is-read.md), all accepted by the
  user on 29 September 2026. They are not in 0.2.0: `CHANGELOG.md` lists them as unreleased. None
  changes a result above.
- **Open, and the user's:**
  - the audit record has no tamper evidence beyond the trigger and the separate role
    ([G-21](../ADR.md#g-21));
  - [D-40](../adr/0040-queries-in-the-contract-with-scope.md),
    [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) and
    [D-44](../adr/0044-issuer-publishes-credential-metadata.md) are proposed, not accepted. Nothing
    in Stage 4 depends on them.
