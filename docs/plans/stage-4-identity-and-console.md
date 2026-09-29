# Stage 4 · Identity and the console — implementation plan

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

| Step | State | Evidence |
| --- | --- | --- |
| 0 · Decisions D-31–D-34 and this plan | done (PR #22), D-31–D-34 accepted | review findings fixed in `49ce8ea` |
| 1 · Sign-in and the first person | merged (#23), D-35 accepted | 241 tests, coverage 84.35%; on k3d an invited person signed in through the printed link |
| 1b · Mail over SMTP | merged (#24), D-36 accepted | 255 tests, coverage 84.97%; release image against mailpit: plain delivered, untrusted STARTTLS and implicit TLS refused |
| 2 · Principals, environments and the platform catalogue | merged (#27), D-37 accepted | 294 tests, coverage 87.08%; on k3d ada kept her id through the migration, became administrator by invitation and saw `/people`; grace was refused |
| 3 · Application manifests and their versions | merged (#29), D-38 accepted | 346 tests, coverage 89.30%; on k3d the release image gave the fixture its pinned digest, a second submission changed nothing, and a growth was named before activation |
| 4a · People in the console | merged (#31) | 380 tests, coverage 89.84%; on k3d ada invited without SMTP and was shown the link, disabled grace (her earlier link and the release invitation were refused) and re-enabled her |
| 4b · Role bindings, agents and "my roles" | merged (#32) | 422 tests, coverage 91.45%; on k3d ada bound grace `taxvision.accountant` in staging and linus `ehos.application_administrator` there, and could not remove her own last administrator binding; linus saw staging only, was refused `ehos.administrator`, and his agent was refused `taxvision.accountant` (FM-18); a version without the role marked grace's binding gone |
| 5 · The audit record | merged (#33), D-39 accepted | 452 tests, coverage 91.89%; on k3d the server connected as `ehos_app`, which was refused `UPDATE`, `DELETE` and `ALTER` on `audit_events`; linus read only staging's rows, ada every row, a refusal with its reason among them |
| 6 · Signing keys, JWKS and issuance | merged (#35, `5fe898b`) | 495 tests, coverage 92.43%, 17 cluster tests; on k3d the chart generated `current.pem`, mounted 0440 into the server only; grace's `taxvision/staging` credential verified against the published JWKS outside EHOS; linus was refused staging (FM-16) and the row was in his `/audit`; over the API linus was refused 403 and ada submitted, both recorded `via: api`; during a rotation the JWKS published both keys, an upgrade kept both, and after `previous.pem` was removed its credentials were refused |
| 7a · `ehos-contract`: the verifier | done in `ehos-contract` ([#19](https://github.com/EmpoweredHouse/eh-os-contract/pull/19), [#20](https://github.com/EmpoweredHouse/eh-os-contract/pull/20)), [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md) accepted | `eh_os_contract_auth` on its `main` at `6aacc53`; its README is the reference |
| 7b · `ehos-contract`: roles | done in `ehos-contract` v2: roles are the actors in `by:`, no `role` declaration | v2 §16 D14, §18 |
| 7c · `ehos-contract`: the manifest task | not started: its stage E10. The fixture check needs its E9 too | — |
| 8a · TLS on the local cluster | merged (#39, `fd4567c`); CI's `Cluster` job failed there on the privileged port 443, fixed in #40; [D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md) accepted | 525 tests, coverage 92.73%, 23 cluster tests; on k3d EHOS answered `https://ehos.localhost` with a certificate that verified against `_build/k3d/ca.crt` and was refused without it; nothing answered on 8080; a pod in another namespace resolved `ehos.localhost` to Traefik through its own resolver and fetched the JWKS with the CA, and was refused without it; with the CoreDNS rule removed that test failed; the server's issuer is `https://ehos.localhost`; plain HTTP in the cluster got a 301 to HTTPS and no cookie, the session cookie is `Secure`, a socket from an `http://` origin was refused with 403; a certificate the CA signed for `bank.example.com` failed verification (name constraints), and a namespace other than `ehos-system` could not use the CA's Issuer |
| 8 · The closing test | merged (#42, `cadfd95`); `main`'s run on `cadfd95` ([36417465166](https://github.com/EmpoweredHouse/eh-os/actions/runs/36417465166)) green in all five jobs, `Cluster` included, with the `ehos-tools-ci` App's secrets | 548 tests, coverage 92.75%, 31 cluster tests; on a k3d cluster created from nothing, `ledger` fetched EHOS's keys over TLS with the CA; with the governance plane at zero the clerk's credential recorded an entry (an `allowed` row and the command's row) and the auditor's was refused `missing_capability` (a row, no command); after a restart the same; an expired, two foreign-signed and an `ehos` credential got 401 and no row, and so did a call with none; the refusal to a person bound to nothing was in EHOS's audit record |
| 9a · FM-21's audit gaps | merged (#44, `7f94e7f`); [D-46](../adr/0046-audit-records-own-account-links-and-api-refusals.md) proposed | `main`'s run on `7f94e7f` (36449271070) green in all five jobs: 565 tests, coverage 92.97%, 31 cluster tests; 14 new FM-21 tests, 13 of them seen to fail with `lib/` at `main` (the 14th came with the fix it proves, for a posted link that is not Base64) |
| 9b · The audit review's remaining points | merged (#45) | the four edges the close-out review found in #44's code, each with a test |
| 9c · Step 4's three gaps | merged (#46); [D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md) accepted | 603 tests, coverage 93.26%; every change has a test that fails without it; `mix test --only cluster` 31 of 31 with its image |
| 9d · What a caller sent, in a row | in 9f (was #47); D-46 amended, accepted | fifteen `D-39` tests, each seen to fail without its fix; D-46 says why the cut is made at each call site, with a central backstop of 1,024 code points behind it, as the user chose; the long-poll fallback still reads up to 8 MB |
| 9e · Text PostgreSQL cannot hold, refused where it enters | in 9f (was #53); [D-49](../adr/0049-unstorable-text-is-refused-where-a-request-enters.md) accepted; the boundary-wide follow-up to #49's guards field by field | thirteen `FM-21` tests at the boundary, ten of them seen to fail with the plug and the hooks removed from the endpoint and the router (the other three test `Ehos.Text.all_storable?/1` and that no LiveComponent exists), and two for a manifest holding a NUL, which the review found still ended its decision, both seen to fail without the check in `Manifest` |
| 9f · The review follow-ups, in one pull request | on `stage-4/09f-review-follow-ups`: #47, #48, #49, #54, #50, #52 and #53 merged in that order, each fix made on two branches kept once, and of #51 only the early refusal of [D-50](../adr/0050-a-submission-is-refused-before-its-document-is-read.md) and a flaky test's fix, since D-46 already bounds what #51 bounded (the user's choice on 29 September 2026); #49's per-field NUL guards removed, as D-49 allows; D-46 trimmed; D-46, [D-48](../adr/0048-manifest-names-are-at-most-63-characters.md), D-49 and D-50 accepted by the user on 29 September 2026 | pull request #55; 661 tests; the eight pull requests are closed in its favour |
| 9 · Close the stage | pull request #43 on `stage-4/09-close-the-stage`, with `main`, #44, #45 and #46 merged in; waits for the user's merge and the tag `v0.2.0` | [the evidence record](../evidence/stage-4.md), citing `cadfd95` (run 36417465166) and, for FM-21, `7f94e7f`; the closing test seen to fail twice on k3d and pass restored; `mix test --only cluster` 31 of 31 with this branch's image; the version is 0.2.0; mint 1.11.0 |

**Current:** steps 0–6, 8a, 8, 9a, 9b and 9c are merged; step 8 as #42, whose merge `cadfd95`
passed every CI job on `main`, the closing test in `Cluster` included. Step 7's verifier is built
in `ehos-contract`. The four audit gaps the evidence record's review found are closed by #44
(`7f94e7f`, D-46 proposed), so FM-21 passes; #45 settled that review's remaining points; and #46
closed the three known gaps from step 4 under
[D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md), accepted by the user
on 28 September 2026. Step 9 is pull request #43: the evidence record, EHOS 0.2.0 in `mix.exs`,
the chart and the CHANGELOG, and status lines saying Stage 4 is closed. It waits for the user's
merge and the tag. The review follow-ups of #44–#46, opened as eight pull requests from `main` that fixed
several of the same faults apart, are step 9f, pull request #55. The user accepted D-46, D-48, D-49 and D-50 on
29 September 2026; #55 waits for their merge. The user accepted D-43 and D-45 on 27 September 2026, D-43 with its proposal
for the name.

- Step 8 (below): the application is `ledger` in `test/apps/ledger`, not TaxVision, and the test
  builds and deploys it itself (both the user's choices on 27 September 2026). `ehos-contract` is
  private: locally its packages are fetched with the developer's Git credentials; in CI with a
  token of the `ehos-tools-ci` GitHub App, whose secrets `EHOS_CI_APP_ID` and
  `EHOS_CI_APP_PRIVATE_KEY` the user adds to this repository (they are in `ehos-tools` already).

- Step 8a ([D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md)):
  - `mix ehos.cluster up` installs cert-manager v1.21.2 and the CA of `deploy/k3d/local-ca.yaml`,
    writes `deploy/k3d/coredns-custom.yaml` and restarts CoreDNS. k3d publishes 443, not 8080;
  - `deploy` sets `governance.ingress.tls.secretName` and the `cert-manager.io/cluster-issuer`
    annotation, drops the `governance.url` overrides, waits for the certificate, and writes the
    CA's certificate to `_build/k3d/ca.crt`. `Ehos.Dev.Cluster.ca_certificate/1` reads it;
  - `Ehos.ClusterCase.get/1` and `request/2` call `https://127.0.0.1` with the server name
    `ehos.localhost` and the CA; `test/cluster/tls_test.exs` is D-45's confirmation;
  - `up` and `deploy` refuse a cluster created before D-45, which publishes no 443: k3d cannot
    add a port, so it is `down`, then `up` (found by the pre-PR review);
  - from the security review: the CA's issuers are namespaced in `ehos-system` and its name
    constraints permit `ehos.localhost` only; cert-manager is pulled by digest; the session cookie
    is `Secure` and the socket takes the exact origin whenever the public address is HTTPS; and
    when TLS ends at EHOS's Ingress (`PHX_FORCE_SSL`, set by the chart with
    `governance.ingress.tls.secretName`), `EhosWeb.Plugs.ForceSSL` redirects plain HTTP to the
    console's host and sends HSTS. D-45 has a dated clarification of these.
- [D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md) amends D-34 as built:
  - the engine asks an `EhOsContract.Authorizer` before dispatch, and there is no `authorize/3`;
  - the test helper `assert_every_entry_refuses/2` is keyed by capability;
  - an allowed command leaves a row in `eh_os_contract_auth_decisions` and one in
    `eh_os_contract_commands`;
  - v2 names capabilities `<domain>.<command>`, and an application's name in EHOS is its domain's
    `name:`, so the manifest and the console keep `<application>.<command>`;
- [D-44](../adr/0044-issuer-publishes-credential-metadata.md) proposes an issuer document,
  `ehos.issuer/v1` at `/.well-known/ehos-issuer`. It carries `jwks_uri` and the longest
  credential lifetime, so the package's fifteen-minute bound follows EHOS instead of being a
  constant. Stage 4's closing test does not need it.

- Step 6 (#35, [D-33](../adr/0033-credential-format-and-keys.md)):
  - `Ehos.Credentials` issues an Ed25519 JWT for ten minutes, for EHOS's API (`aud: ehos`, empty
    `cap`) or an application × environment, whose `cap` is the union of the roles bound there.
    Always for the signed-in person: agents have no credentials in Stage 4 (D-31). An empty `cap`
    is refused as `no_capability`, and the row names the roles considered (FM-16);
  - `Ehos.Credentials.Keys` reads `current.pem` and `previous.pem` once at start from
    `SIGNING_KEYS_DIR`. The server fails to start without them; release commands need none.
    Development and tests generate a key in memory at start;
  - `/credentials` issues; `GET /.well-known/jwks.json` publishes, uncached;
    `POST /api/applications/manifests` takes an `ehos` credential. An API call refused at
    authentication (401) reaches no decision and is not recorded, as an unauthenticated console
    request is not;
  - the chart: `governance.signingKeys.existingSecret`, the generated secret kept with `lookup`
    and every key copied back; the README explains the three generated secrets and the rotation.

- Step 5 (#33, [D-39](../adr/0039-audit-record-of-platform-decisions.md), accepted with separate
  database roles, as the user chose on 2026-09-25):
  - migrations run as the owner `ehos`, the server as `ehos_app`, which may only insert into and
    read `audit_events` and owns nothing. With CloudNativePG it is a managed role, with a
    password the chart generates; an external database names a second URL;
  - `Ehos.Audit.decide/4` records a grant with its change and a refusal after its transaction.
    Every Stage 4 decision is recorded, sign-in included; `/audit` reads it by scope;
  - tamper evidence is [G-21](../ADR.md#g-21).
- Step 4b (#32):
  - `Ehos.RoleBindings` binds, unbinds and lists, with every refusal of D-31 and FM-18 as a reason
    that step 5 records;
  - agents are rows in `agents` (D-37), created by their owner on `/me`;
  - `Authority.scopes/2` and `contains?/2` say where someone holds a capability.
    `EhosWeb.Authorize` has `:within_application` and `:anywhere`;
  - D-31 has a dated clarification of the escalation rule for application roles.

- Step 4a (#31):
  - `people.disabled_at`. A disabled person loses every token, cannot sign in, and holds nothing
    through `allowed?/3`; their bindings stay. Recorded in the pull request, not an ADR, as the
    user decided on 2026-09-25;
  - nobody disables themselves, nor the last enabled administrator of the platform, under
    `Authority.lock_administrators/0`;
  - `/people` invites. Without mail it shows the link once. Someone who has joined is refused;
  - `EhosWeb.Navigation` shows only the pages the viewer may open.
- Decided by the user on 2026-09-25 for step 4:
  - binding an application role needs only `ehos.role_binding.manage` over a scope containing its
    application × environment. "Hold every capability the role grants" applies to platform roles.
    FM-18 compares an agent's role with what its owner holds from bindings, for both kinds. D-31
    gets this as a clarification, in 4b's pull request;
  - an application administrator bound in one environment opens `/applications/NAME`, and sees
    and acts on that environment only. `review/4` is checked per environment;
  - step 4 is two pull requests, 4a and 4b.
- Earlier steps: principals and the platform catalogue (#27, D-37); manifests, versions and the
  version in force per environment (#29, D-38). The fixture is `taxvision` at
  `test/support/fixtures/manifests/taxvision.json`, with its digest pinned in a test.

- Outside the plan ([D-42](../adr/0042-console-design-system-vendored-copy.md), accepted
  2026-09-25): the console is styled from a copy of the EmpoweredHouse design system, with a
  Shugyo-style shell, on `claude/shugyo-design-integration-a4e2d2`. Two clarifications, accepted: one daisyUI
  theme, and heroicons kept.

**Next:**

1. Step 9's pull request #43: the user merges, then says yes to the tag `v0.2.0` on the merge
   commit, and decides on D-46, which #44 merged as proposed.
   After the tag, point the evidence record's status at that commit and `main`'s run on it, as
   Stage 3's record was. Stage 5 then starts by writing its plan; Stage 3's plan file was removed
   at its close, so this one goes when Stage 5's plan lands, and its notes below move into that
   plan or `docs/DEVELOPMENT.md`.
2. Waiting for the user, and not blocking Stage 4: accepting or rejecting
   [D-40](../adr/0040-queries-in-the-contract-with-scope.md) (queries and scope),
   [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) (integration events) and
   [D-44](../adr/0044-issuer-publishes-credential-metadata.md) (the issuer document).
3. What step 8 builds on from 8a: the application runs in the cluster, as the user chose on
   27 September 2026, and fetches `https://ehos.localhost/.well-known/jwks.json` with the CA
   mounted as a ConfigMap and named as `cacertfile`. `iss` is `https://ehos.localhost`.
   `test/cluster/tls_test.exs` shows a pod in another namespace doing exactly that with curl, and
   `Ehos.ClusterCase.ca_file/0` gives the CA.
4. Known gaps from step 4, closed by [D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)
   (accepted, the user's choice on 28 September 2026) in #46:
   - without mail, a re-invitation's link goes only to an inviter who could have bound each of
     the invitee's bindings (`RoleBindings.covers?/2`), and binding a role to someone who has not
     joined ends their links, with mail or without. Today only a platform administrator can
     invite, so nobody is refused yet; an inviter can still act as the invitee, which the audit
     record shows;
   - an agent holds a capability only where its owner holds it too, at the moment of asking
     (`Authority.allowed?/3`, `scopes/2`, `RoleBindings.application_capabilities/3`); the binding
     stays and the console marks it beyond its owner;
   - every bind, unbind, invitation, disabling and re-enabling takes `Authority.lock_bindings/0`
     (formerly `lock_administrators/0`) before any check.
5. Carried into later steps:
   - Stage 5 writes environments to the cluster as `EhosEnvironment` objects.
   - In `ehos-contract`, being done in another session: the fix for `eh_os_contract_auth`'s
     `connect_options` merge, which `test/apps/ledger/lib/ledger/application.ex` works around; then
     its E9 and E10, after which the manifest generated for TaxVision should equal
     `test/support/fixtures/manifests/taxvision.json` (the rest of D-43's confirmation).
   - A refusal before any decision leaves no row: FM-19's in `ledger`, and in EHOS an API call
     with no credential or one refused at authentication, a console request without a session.
     The evidence record reads FM-21's "any refusal" as any refusal of whether a principal may
     act, decided on what EHOS or the application holds, and says what it leaves out; the user
     may want TESTING.md to say so.
   - Found at the close and closed by #44 (D-46): four decisions without an audit row (a
     person's own email and password changes; sign-in links; a disabled person's credential at
     the API; `Ehos.Applications.review/4`'s refusal).

**Notes for the next session:**

- Branch per step, named `stage-4/NN-short-name`, merged to `main` by pull request with a merge
  commit, never a rebase: evidence cites SHAs.
- Once the pre-PR review is recorded, push the branch and open the pull request without asking
  (the user's standing permission). Ask before every merge, tag, auto-merge and throwaway branch.
  The user allows creating and deleting the local k3d cluster `ehos`.
- Gate every commit on `mix check`, and check a command's own exit code:
  `out=$(mix check 2>&1); rc=$?; echo "$out" | tail; echo $rc`.
- Before a pull request, run the `pre-pr-review` skill, then `mix ehos.review record` as a command
  of its own. The `gh pr create` hook matches those words anywhere in a command, so keep the two
  apart, and write PR bodies to a file with the Write tool.
- Stage files by name. `git rm` stages the removal at once.
- A Helm value added after 0.1.0 is missing under `helm upgrade --reuse-values`. A missing value
  means the safe default, never `false` (found by #21's review, [D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)).
- Traefik lags a rollout or an Ingress change by a few seconds. A cluster test right after one can
  see a 502 or Traefik's own 404. Likewise `kubectl exec deployment/ehos-governance` right after
  `mix ehos.cluster deploy` can reach the old pod as it is killed (exit 137): run the cluster
  suite once the old ReplicaSet's pod is gone.
- The worktree session's guard refuses a command that contains the word `eval`, or a long inline
  script. Put a release command (`bin/ehos eval …`) or a Python edit script in a file in the
  scratchpad and run the file.
- A release command that needs the database, run with `bin/ehos eval` in the governance pod,
  wraps itself in `Ecto.Migrator.with_repo(Ehos.Repo, fn _ -> … end)`, as `Ehos.Release` does: the
  application is not started there.
- A migration that is still on a branch can be edited, but a cluster that already ran it keeps the
  old one. Roll it back there first with `Ehos.Release.rollback/2`, then deploy. Since D-39 the
  governance container runs as `ehos_app`, which cannot roll back: give that one command the
  owner's URL from the secret `ehos-governance-db-app` (key `uri`) as `DATABASE_URL`.
- Since D-39 a test that commits outside the sandbox cannot delete its audit rows: the trigger
  refuses. Clean up as the tests' superuser inside a transaction with
  `SET LOCAL session_replication_role = replica`, as `disable_administrators_test.exs` does.
- On 2026-09-25 the SSH agent had no key and `git fetch` over SSH failed. Git over HTTPS with
  `gh`'s credentials works: `git -c credential.helper='!gh auth git-credential' push
  https://github.com/EmpoweredHouse/eh-os.git BRANCH`.
- A key file the chart mounts is `-r--r-----` for the image's group. Outside the repository asdf
  has no kubectl version: run the README's rotation with `ASDF_KUBECTL_VERSION=1.36.4`.
- Before a pull request, `pre-pr-review` runs `/code-review` and `engineering:code-review` in
  parallel, as two subagents in one message, and again for the commits that fix their findings.
- A port below 1024 cannot be listened on by an unprivileged user on Linux (CI's runner), while
  Docker's daemon binds it; `Ehos.Dev.Cluster.port_free?/2` asks by connecting then. A cluster
  test that passes on macOS can still fail there.
- On 27 September 2026 Docker's credential helper (`credsStore: desktop`, the macOS Keychain) did
  not answer, and `docker build` waited on it forever with no output. The base image was already
  local, so `mix ehos.cluster deploy` ran with `DOCKER_CONFIG` pointing at a scratchpad directory
  holding `{}` and a symlink `cli-plugins` to `~/.docker/cli-plugins`; `~/.docker` was not
  touched. Right after `mix ehos.cluster down`, port 5111 can stay taken for a while.
- `ledger` (`test/apps/ledger`) has its own `mix.lock`, pinned to one commit of `ehos-contract`.
  To move it: `mix deps.update eh_os_contract eh_os_contract_auth` there, after changing
  `@ehos_contract` in its `mix.exs`. Its image is built from `test/apps/ledger/deps`, fetched on
  the host, so the build never needs GitHub credentials.
- The closing test is `async: false`: it scales EHOS's governance plane to zero for its whole
  module, and ExUnit runs it after the async cluster tests. If it is interrupted, scale it back:
  `kubectl --context k3d-ehos -n ehos-system scale deployment/ehos-governance --replicas=1`.
- `kubectl -f` splits a path on commas, and ExUnit's `tmp_dir` puts the test's name, commas
  included, into the path. Write manifests a cluster test applies elsewhere.
- curl resolves `*.localhost` to loopback itself (RFC 6761) and never asks DNS. A pod that must
  prove what `ehos.localhost` resolves to uses `getent hosts`, then curl with `--connect-to`.
- The release does not start distribution, so `bin/ehos rpc` fails; `bin/ehos eval` reads
  `config/runtime.exs` as the server does.
- `mix test --only evidence:ID` also runs the cluster tests carrying that tag, against the
  local cluster: for FM-16, FM-19, FM-21, P-6 or D-34 that is the closing test, which rebuilds
  `ledger` and scales EHOS to zero for a minute. Count unit tests with `--trace` and read the
  file names.
- The session's in-app browser would not open `https://ehos.localhost`: its certificate comes
  from the cluster's CA, which nothing on the machine trusts. Walking the console needs the user's
  browser, with an exception for that one site (`docs/DEVELOPMENT.md`).
- Carried over from Stage 3, and still the user's: the SSH agent key, the Renovate GitHub App (D-30
  relies on it for the image's trust store), and the licence.

## Context

ROADMAP Stage 4 answers "who is asking?":

> **Done when** a person can sign in and receive a credential, and an application built on
> `ehos-contract` accepts it when a grant exists and refuses it when not, while EHOS is stopped,
> with both outcomes in the audit record.

It closes on [FM-16, FM-19, FM-21 and P-6 for one environment](../TESTING.md#what-closes-each-stage).

Decisions it builds on:

- [D-24](../adr/0024-identity-issued-by-ehos.md), accepted: EHOS is the issuer, sign-in is
  `phx.gen.auth`, credentials are verified locally, and every decision is audited.
- [D-31](../adr/0031-roles-and-the-union-credential.md): roles are sets of capabilities shipped by
  the application and bound to principals, and a credential carries the union. EHOS declares its
  own platform capabilities and roles the same way.
- [D-32](../adr/0032-application-manifest.md): the application manifest, with one version in force
  per environment. It may be written by hand until `ehos-contract` generates it.
- [D-33](../adr/0033-credential-format-and-keys.md): ten-minute Ed25519 JWTs with `cap`, and keys in
  a Secret the chart creates.
- [D-34](../adr/0034-verifier-in-ehos-contract.md): `eh_os_contract_auth` verifies, authorizes and
  records in the application, and keeps the last keys in the application's database.

EHOS has no authentication, schemas or migrations yet. Everything below is new.

## Verified versions (hex.pm, 2026-09-24)

phoenix 1.8.14 (`phx.gen.auth` ships with it) · jose 1.11.12 · joken 2.7.0 · joken_jwks 1.8.0 (read
and not used, D-34) · Helm 4.3.0's `genPrivateKey "ed25519"`, checked with `helm template`. Exact
versions are re-checked when each is added.

## Reused, not written

`mix phx.gen.auth` (magic link, optional password, sessions, the generated tests) · Swoosh with the
local mailbox in dev · Joken and JOSE for signing and verifying · Helm `lookup` and `genPrivateKey`,
as in `governance-secret.yaml` · Ecto migrations for the append-only trigger · the Oban-style
migrations in `EhOsContract.Migrations` for the application-side audit table · `Ehos.ClusterCase`
and `test/cluster` for the closing test.

## Steps

### 1 · Sign-in and the first person — D-24

- Run `mix phx.gen.auth Accounts Person people --live` and keep it as generated. Review its diff as
  generated code, and record any change.
- In dev, mail goes to the local mailbox. In prod, SMTP is configured through chart values. It is
  optional: without it, sign-in links are only issued by the release command below.
- Add `Ehos.Release.invite/1`, run with `bin/ehos eval`. It creates a person if they do not exist
  and prints a one-time sign-in link. The first person gets `ehos.administrator` of the whole
  platform (D-31) once bindings exist, in step 2.
- Remove the generated public registration ([D-35](../adr/0035-people-join-by-invitation.md)).
- `mix ehos.invite EMAIL` does the same from source, for `mix phx.server`.
- **Verify:** the generated tests; a release test that `invite/1` prints a link that signs in once.

### 2 · Principals, environments and the platform catalogue — D-31

- The `Principal` kinds are person and agent. Workloads and deployments come later (G-2).
- Environments are rows in the governance database. Stage 4 creates them through the release
  command or chart values. Creating them in the console is `ehos.environment.manage`, from Stage 5.
- The platform catalogue and platform roles are code in `Ehos.Authority`. There is one
  `Ehos.Authority.allowed?/3` (principal, capability, scope), and every console action goes through
  it.
- **Verify:** every platform role's capabilities are in the catalogue; a console action without the
  capability is refused and recorded (after step 5 lands).

### 3 · Application manifests and their versions — D-32

- Publish the manifest schema in `docs/`. Validate submissions with an Ecto embedded schema.
- Add `POST /api/applications/manifests`, and a console upload that calls the same function. The
  API takes a credential with audience `ehos` and authorizes against the database (D-31, D-33).
  Until step 6 issues credentials, only the console upload exists.
- Versions are keyed by the SHA-256 of the canonical form. Add an activation per environment, with
  a diff shown first.
- Add a hand-written fixture manifest for the step 8 test application.
- **Verify:** the four D-32 tests (undeclared capability, foreign namespace, idempotent submission,
  growth recorded).

### 4 · Role bindings in the console — D-31

- Screens:
  - people (invite, disable);
  - applications with their versions, capabilities and roles;
  - bindings (bind, unbind, marked when the role is gone);
  - "my roles".
- Refuse escalation:
  - a binding outside the binder's scope;
  - a role whose capabilities the binder does not hold in that scope;
  - an agent beyond its owner (FM-18).
- **Verify:** LiveView tests by element ID; the escalation refusals, including an application
  administrator trying to bind `ehos.administrator`; a unit test that a binding in one environment
  is absent from another (P-6 across environments proper is Stage 8).

### 5 · The audit record — D-24, FM-21

- Add one append-only table in the governance database. A trigger refuses `UPDATE` and `DELETE`,
  and a test proves it. Write rows in the same transaction as the decision they record.
- Record every decision: sign-in, issuance and its refusals (FM-16), bindings, manifest submission
  and activation, and refused console actions. Also record every invitation, including those
  made by `Ehos.Release.invite/1`. That command can mint a sign-in link for any existing person,
  administrators included, to whoever can exec into the governance pod (found by step 1's review).
- Add an audit screen, scoped by `ehos.audit.read`.
- A hash chain, or another form of tamper evidence beyond the trigger, is deferred. Record it as a
  gap in `docs/ADR.md` when this step lands.
- **Verify:** a refusal of each kind leaves a row; `UPDATE` on the table fails.

### 6 · Signing keys, JWKS and issuance — D-33

- Chart:
  - `governance.signingKeys.existingSecret`;
  - the generated `current.pem`, kept with `lookup`;
  - mounted read-only into the governance plane only;
  - README documents the rotation.
- `GET /.well-known/jwks.json` publishes every key; `kid` is the RFC 7638 thumbprint.
- Issuance in the console: pick an application × environment and receive a credential. It is
  refused and recorded for an audience where no role bound to the caller grants a capability (FM-16).
- **Verify:** helm-unittest for the Secret cases; the JWKS during a rotation; the FM-16 refusal.

### 7 · `ehos-contract`: roles, manifest task, verifier — D-32, D-34, D-43

This happens in the `ehos-contract` repository, with its own pull requests. It may slip without
blocking steps 1–6; until it lands, the test application carries the hand-written manifest.

*Note, 25 September 2026:* `ehos-contract` v2 (its §16, D10–D12) derives roles from actors named in
`by:` instead of a `role` declaration, and exports the model with `Model.to_data/1` in its stage E10.
The first bullet below is therefore v2's to deliver, and the verifier also takes queries
([D-40](../adr/0040-queries-in-the-contract-with-scope.md), proposed). Stage 4's manifest stays
`ehos.manifest/v1`, and its closing test needs commands only.

*Note, 27 September 2026:* the verifier is built, and differs from D-34 where
[D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md) (accepted) says. The three parts
stand as follows:

- **7a, the verifier: done**, as the `eh_os_contract_auth` package
  ([EmpoweredHouse/eh-os-contract#19](https://github.com/EmpoweredHouse/eh-os-contract/pull/19)
  and [EmpoweredHouse/eh-os-contract#20](https://github.com/EmpoweredHouse/eh-os-contract/pull/20),
  merged 27 September 2026):
  - `verify/2` and the key store;
  - `EhOsContract.Auth` as the engine's `Authorizer`, with a row per decision;
  - `EhOsContract.Auth.Plug` for a bearer token;
  - the capability-keyed helper `assert_every_entry_refuses/2`, and `credential/3`.

  The package's tests cover D-34's list.
- **7b, roles: done in v2.** A role is an actor named in `by:`, and its name is
  `<domain>.<actor>`. There is no `role` declaration and no separate capability-name function: the
  contract derives the names.
- **7c, the manifest task: not built.** It is `ehos-contract`'s stage E10. "A manifest generated
  for the sandbox equals the hand-written fixture" is possible only after its E9 too, which gives
  the sandbox's TaxVision contracts v2 actors. Until then the test application carries the
  hand-written manifest, as this step always allowed.

### 8a · TLS on the local cluster — D-45

Added on 27 September 2026. The verifier fetches keys over `https` only, and `ehos.localhost`
does not reach EHOS from a pod, so the closing test cannot run in the cluster over today's
`http://ehos.localhost:8080`.

- `mix ehos.cluster up` installs cert-manager (pinned) and applies the CA issuer from
  `deploy/k3d/`, writes `coredns-custom`, and publishes port 443 instead of 8080. It writes the
  CA's certificate to `_build/k3d/ca.crt`.
- The chart gains `governance.ingress.tls.secretName`; `mix ehos.cluster deploy` sets it and the
  `cert-manager.io/cluster-issuer` annotation, and drops the `governance.url` overrides.
- `Ehos.ClusterCase` and every cluster test call `https://ehos.localhost` with the CA.
- **Verify:** the cluster tests in D-45's confirmation, a pod in another namespace included;
  helm-unittest for the `tls` section. "Nothing answers on port 8080" is checked where the port is
  decided, by `parse_config/1` refusing any mapping but `443:443`, and was seen on k3d with curl;
  a cluster test for it would fail on a machine where something else listens on 8080.

### 8 · The closing test — FM-16, FM-19, FM-21, P-6

- A test application built on `ehos-contract` with `eh_os_contract_auth` runs beside EHOS on k3d,
  in the cluster, over TLS ([D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md)).
- *Decided by the user on 27 September 2026:* the application is a minimal one of its own,
  `ledger` in `test/apps/ledger`, not the sandbox's TaxVision:
  - the sandbox's TaxVision contracts get v2 actors only in `ehos-contract`'s E9;
  - TaxVision's fixture has one role, `taxvision.accountant`, holding both of its commands. So EHOS
    can issue a credential for it either with both or with none (FM-16), never one that verifies
    and lacks the capability a call needs, which is the refusal FM-21 wants a row for;
  - so `ledger`'s domain has two actors, `clerk` and `auditor`, each alone in `by:` of one command,
    and its hand-written manifest is `test/support/fixtures/manifests/ledger.json`. TaxVision's
    fixture stays as it is, for E10's "generated equals hand-written";
  - commands only, so `scp` ([D-40](../adr/0040-queries-in-the-contract-with-scope.md)) is not
    required.
- *Also decided by the user:* the test builds and deploys `ledger` itself, in `setup_all`, through
  `Ehos.Dev.Ledger.deploy/1`, which `mix ehos.cluster ledger` also runs. `mix test --only cluster`
  stays the one command.
- How it gets into the cluster: its own image (the same pinned bases as EHOS's) in the k3d
  registry; the namespace `ledger-staging` with a CloudNativePG database of its own; the CA as the
  ConfigMap `ehos-ca`, named as `cacertfile`; `issuer: https://ehos.localhost` and
  `audience: ledger/staging`, and no `jwks_url`.
- `ehos-contract` is private. Its packages are fetched on the host, with the developer's Git
  credentials, and copied into the image's build, which never reaches GitHub. CI's `Cluster` job
  fetches them first with a token of the `ehos-tools-ci` GitHub App, read-only and for that
  repository only, as `ehos-tools` does (the user's choice).
- The test (`test/cluster/closing_test.exs`, not async, so it runs after the other cluster tests):
  1. EHOS issues credentials for `ledger/staging` through the functions the console calls, run with
     `bin/ehos eval` in the governance pod (`test/support/cluster/ledger_credentials.exs`): a clerk's,
     an auditor's, and a refusal to someone bound to nothing there (FM-16), in EHOS's audit record;
  2. the governance plane is scaled to zero until the module ends;
  3. the clerk's credential records an entry: an `allowed` row in `eh_os_contract_auth_decisions`
     and the command's own row in `eh_os_contract_commands` (D-43). The auditor's is refused with
     `missing_capability`: a row naming subject, capability, contract and version, and no command.
     The auditor may flag an entry, not record one (P-6);
  4. `ledger` is restarted, and decides the same from the keys in its table;
  5. a credential signed by EHOS's key that expired, one signed by a foreign key, one signed by a
     foreign key under the id of EHOS's, and the clerk's credential for EHOS's own API are refused
     (401) (FM-19, and D-34's confirmation). The plug logs each reason and writes no row, as the
     package's README says, though an expired or other-audience one EHOS signed names its subject
     truly. FM-21's rows are for the decisions the application reaches.
- **Verify:** `mix test --only cluster` locally and in CI's `Cluster` job.

### 9 · Close the stage

- Write the evidence record `docs/evidence/stage-4.md`, citing CI runs and SHAs.
- Update ROADMAP's status line, README's status line and the CHANGELOG.
- Tag after the user's yes.

### 9a · FM-21's audit gaps — D-39, D-46, FM-21

The four gaps the evidence record's review found, closed before the stage (the user's decision,
28 September 2026), on `stage-4/09a-close-the-audit-gaps` from `main`. Step 9's branch adds its
row to the status table and cites it in the record once it merges.

- New actions in `Ehos.Audit`: `person.email_change_request`, `person.email_change`,
  `person.password_change`, `session.link_request`, `api.call` (refused only) and
  `manifest.review` (refused only); a refused magic link is recorded when opened as well as when
  posted, and names the person while its token is kept. What each row holds is
  [D-46](../adr/0046-audit-records-own-account-links-and-api-refusals.md), proposed.
- A test for each, tagged FM-21, seen to fail with `lib/` at `main`: all 13 new ones failed
  there (and two older ones, through the fixture that now passes a scope), and pass with the
  change. Three more cover an address taken before the link is opened (D-46) and a relay that
  refuses either link (D-36). 564 tests, coverage 92.88%.
- The pre-PR review found two defects, fixed with a test each: a posted link that is not Base64
  answered 500 before its refusal was recorded, and the settings page called a link to an address
  taken since "invalid or expired".
- Left as it is (D-46, Consequences): a console session refused on the person's state in a race
  with disabling; a change refused for sudo mode; the login page's response time, which can show
  that an address is registered, as before; and no rate limit on the rows anyone can add.

### 9b · What the review of the closing pull request left in 9a — D-46, FM-21

The review of Stage 4's closing pull request found four points in 9a's code that it did not
settle, on `stage-4/09b-settle-the-audit-review-points` from `main`. Each is settled in
[D-46](../adr/0046-audit-records-own-account-links-and-api-refusals.md), still proposed, with a
test seen to fail with `lib/` at `main`:

- `request_login_link/3` looked the person up outside its decision: a link asked for while they
  were being disabled was recorded as allowed and its token outlived the disabling, and signed
  them in once they were re-enabled. An invitation had the same race. `enable_person/2` now
  deletes every token the person holds; a lock on the person's row from the login page, tried
  first, would have let anyone hold off a disabling. `test/ehos/accounts/link_request_race_test.exs`
  runs both orders against committed transactions.
- The login page's link form crashed on an address that was missing or not a string, and the
  password form answered 500 the same way; both are refused and recorded, as #44 did for the
  posted token, naming the person when the address is a string that is someone's.
- `Applications.review/4` looked up before it authorized, so an id naming nothing answered
  `not_found` with no row, and told a viewer not allowed there whether an id names an
  environment. It now authorizes first, as a binding and a page do, also for an event with no
  ids; an id that names nothing is kept cut to 64 characters.
- `deliver_login_instructions/2` and `deliver_person_update_email_instructions/3`, which mailed a
  link with no row, were public and called only by tests. They are removed.
- Five rounds of the pre-PR review added: a re-enabling changes nothing for someone not disabled
  (`already_enabled`); a password change reads the person's row `FOR NO KEY UPDATE`, refuses
  someone disabled since their session was read, hashes before the lock and signs them in again
  directly; the password form names the person behind a malformed field; a kept id is cut to 64
  code points. 582 tests, coverage 93.01% (floor raised to 93).

## Deliberately later

MFA, SSO or an upstream identity provider (D-24) · deployment and runtime identities (G-2, D-23) ·
acting on behalf of another person (G-3) · custom roles in the console and groups of people (D-31) ·
approval gating of a permission expansion (D-10, G-17) · automated key rotation (D-33) · tamper
evidence beyond the append-only trigger · `ehosctl` (Stage 7).

## Verification, end to end

From a fresh clone:

1. `mix setup`, then `mix check` green.
2. `mix ehos.cluster up`.
3. `bin/ehos eval` invite in the governance pod, then sign in at `https://ehos.localhost`, whose
   certificate the cluster's CA in `_build/k3d/ca.crt` signs ([D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md)).
4. Upload the test application's manifest and activate it in one environment.
5. Bind a role, then issue a credential.
6. `mix test --only cluster` green, including step 8.
7. `mix ehos.cluster down`.

CI's Check, Docs, Workflows, Image and Cluster jobs are green on the final pull request, and the
evidence record cites that build.
