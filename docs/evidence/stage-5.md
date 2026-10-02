# Evidence · Stage 5 · The first deployment

The record that closes Stage 5, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, never a date.

**Status: closed** on `2294afb`, the merge of PR #131, as EHOS 0.3.0, tagged `v0.3.0` with the
user's yes. Every required result passes on `1d6d30b`, the merge of PR #119 (the closing test), in
`main`'s run on it,
[run 36973821713](https://github.com/EmpoweredHouse/eh-os/actions/runs/36973821713). The closing
pull request changed documentation and the version, and brought in `main` as it stood when it was
written, with Stage 9's PR #125 (Deviations). `main`'s run on `2294afb`,
[run 36980647269](https://github.com/EmpoweredHouse/eh-os/actions/runs/36980647269), is the
release's build: it passed all five jobs, Cluster 106 of 106, and published the image in Build
identity.

## Build identity

| Item | Value |
| --- | --- |
| Commit | `1d6d30b` (merge of PR #119 into `main`), for every result |
| Image digest | `ghcr.io/empoweredhouse/ehos@sha256:0eec821b3d2a81f5c1ab9c3bf1608353a54080bddf2de6f291f926d287ebb147` (tags `main`, `sha-1d6d30b…`), built, scanned and published by [run 36973821713](https://github.com/EmpoweredHouse/eh-os/actions/runs/36973821713) |
| Release build | `2294afb` (merge of PR #131 into `main`, tag `v0.3.0`): `ghcr.io/empoweredhouse/ehos@sha256:6a1abebc654bbbe3056aae12267adaed8595f6f79cd9e392f2063aa9dc098e03` (tags `main`, `sha-2294afb…`), built, scanned and published by [run 36980647269](https://github.com/EmpoweredHouse/eh-os/actions/runs/36980647269) |
| Toolchain | See `.tool-versions` at that commit. The local cluster is k3s `v1.36.4-k3s1` (`deploy/k3d/ehos.yaml`) with Traefik 3.7.8 as k3s bundles it, CloudNativePG (chart 0.29.1), cert-manager v1.21.2 and trust-manager v0.25.0, as `Ehos.Dev.Cluster` installs them |

## Versions

| Item | Value |
| --- | --- |
| The first client application | [EmpoweredHouse/ehos-ledger](https://github.com/EmpoweredHouse/ehos-ledger) at `341fc19`, generated with `ehosctl init` at `d63a27b` from the template `ehos_app-v0.2.0` (`ehos-tools`, `e529ad4`), with the files v0.2.1 (`2db1904`) changes in a generated application, its CI and its image's platforms, copied by hand in its PRs #1 and #3, and the `ehos_app` dependency still at v0.2.0; on `eh_os_contract` and `eh_os_contract_auth` at [EmpoweredHouse/eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract) commit `50eb771`, as its `mix.lock` pins them |
| Its image | `ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89`, one index over `linux/amd64` and `linux/arm64`, built and pushed by its own CI ([run 36776955125](https://github.com/EmpoweredHouse/ehos-ledger/actions/runs/36776955125)), private on `ghcr.io` |
| Manifest | `ehos.manifest/v2` ([D-52](../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)), `test/support/fixtures/manifests/ledger.v2.json`: written from `ehos-ledger`'s `ehos.yaml` and its published v1 (Deviations) |
| `ehos.yaml` | `ehos.yaml/v1` ([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md)), served at `/schemas/ehos.yaml/v1.json` |
| Credential | An Ed25519 JWT for ten minutes ([D-33](../adr/0033-credential-format-and-keys.md)), issuer `https://ehos.localhost`, audience `ledger/production` |
| The page for when EHOS is unavailable | `docker.io/nginxinc/nginx-unprivileged:1.30.5-alpine@sha256:ed04ec1ff34502c339ee5c3ae3f855442398edc1d05591e2b98981dcbbd20b1e` |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 5, and the
roadmap's "done when" for [Stage 5](../ROADMAP.md#stage-5--the-first-deployment).

The closing test is `test/cluster/first_deployment_test.exs` with
`test/cluster/governance_stopped_test.exs`. Before each, EHOS deploys `ehos-ledger`'s image by
digest through the functions the console calls, run in the governance pod (`Ehos.FirstDeployment`,
`test/support/cluster/first_deployment.exs`): the chart's PostgreSQL instance `shared` classified to
serve production, the environment `production` with `shared` as its default database, the
deployment, and a clerk (bound `ledger.clerk`) and an auditor (bound `ledger.auditor`) with a
credential each for `ledger/production`. The second module then scales the governance plane to zero
until every test in it has run. CI's Cluster job brings the cluster up from nothing (`mix
ehos.cluster up`), gives it the pull credential for `ghcr.io` from the job's own `GITHUB_TOKEN`, and
runs `mix test --only cluster`.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| The deployed workload runs the recorded digest | pass | `1d6d30b` | The decision records the image by digest, the manifest's digest and its authority digest (D-52). Every serving pod of ledger's workload runs that image, pulled with `ehos-pull`, and its container's `imageID` ends in the recorded digest. The deployment becomes `active` once the operator reports the digest (D-65), and a later deployment supersedes it |
| P-7 for one application | pass | `1d6d30b` | With `deployment/ehos-governance` at zero replicas and its pods gone: `https://ehos.localhost/` and `/environments` answer 503 with the page saying that EHOS is unavailable, that running applications keep serving, and that deploying, granting and creating environments wait until it returns; `POST /api/deployments`, `/.well-known/jwks.json` and `/schemas/ehos.yaml/v1.json` answer 503 with the same as JSON; a conditional or partial request gets the whole page. A deleted ledger pod is replaced and decides; ledger's `Deployment` scaled to three is put back to one, and its deleted `Ingress` is made again, by the operator alone within 25 s, after which ledger answers at its address. TESTING.md's full P-7, a Sales → Delivery run, needs the applications of a later stage (Deviations) |
| FM-11 | pass | `1d6d30b` | With the governance plane stopped, at ledger's address (`https://ledger.production.ehos.localhost`, its own certificate from the cluster's CA): the clerk's credential records an entry (200) and the auditor's is refused `missing_capability` (403), verified locally with the keys ledger fetched when it started. Nothing new can be deployed, granted or created: EHOS's address answers as above |
| FM-28 | pass | `1d6d30b` | In the ephemeral environment `unbound`, with no resource bound, ledger's deployment is refused `unbound`, recorded with `needs.database: unbound has no resource bound for a postgres database`; no deployment row is written, and no `EhosDeployment` `ledger-unbound` and no workload appear. In unit tests, a database with no binding for its kind, or a version the bound resource does not run, refuses the preview and the decision before anything is decided, with nothing written to the cluster, and the API answers 409 |
| "Someone creates the production environment in the console" (roadmap) | pass, through the functions the console calls | `1d6d30b` | The closing test creates `production` and deploys through `Ehos.Environments.create/2` and `Ehos.Deployments.deploy/5`, which the console's pages call; the pages themselves are covered by LiveView tests (`environments_live_test.exs`, `deploy_live_test.exs`). Not walked in a browser at the close (Deviations) |
| "Signs in to it at the address EHOS gave it" (roadmap, as the user defined it on 29 September 2026) | pass | `1d6d30b` | The application accepts a credential EHOS issued, presented at `https://ledger.production.ehos.localhost`, and refuses one without the capability, each decision a row in its schema `ehos_ledger_production` on `shared` (FM-21). Browser sign-in through EHOS is Stage 9 |
| "Keeps serving when the governance plane is stopped" (roadmap) | pass | `1d6d30b` | FM-11 above |
| "A pod that is killed comes back, and a manual change made with `kubectl` is undone" (roadmap) | pass | `1d6d30b` | With EHOS stopped, in `governance_stopped_test.exs`; with it running, `rollout_test.exs`: a killed pod returns, and a `kubectl` edit of the `Deployment`'s replicas, the `Service`'s selector, and the deletion of the `Ingress` and the network rule are each undone within 25 s (D-55, D-65) |

`test/cluster/unavailable_page_test.exs` proves the rest of the page: with its workload stopped, the
console still answers (traefik/traefik#11078), and a pod in another namespace, or beside it in
`ehos-system`, cannot reach it.

On `1d6d30b`, the unit tests ran in the Check job of run 36973821713: 1336 passed (24 doctests, 1312
tests), 106 excluded, coverage 94.25% against a floor of 94. Its Cluster job, on a cluster brought
up from nothing, ran `mix test --only cluster`: 106 passed. PR #119's last commit, `bdd75db`, which
`1d6d30b` merged with Stage 9's #114, #117, #120 and #122, passed all five jobs in [run
36937976977](https://github.com/EmpoweredHouse/eh-os/actions/runs/36937976977), Cluster 106 of 106.

Locally (Docker Desktop, arm64, k3d): on the tree before PR #119's review fixes, `mix ehos.cluster
deploy` then `mix test --only cluster` passed 105 of 105; after them, the closing modules,
`ingress_test.exs` and Stage 4's `closing_test.exs` passed 24 of 24, and 7a's `rollout_test.exs` 5
of 5 with #113's fix.

## Tests by ID

Tests carry `@tag evidence: "<ID>"`. Unit counts are what `mix test test/ehos test/ehos_web --only
evidence:<ID>` selects on `1d6d30b`; cluster counts are the tests in `test/cluster` carrying the
tag, directly or by `@describetag` or `@moduletag`.

| ID | Unit tests | Cluster tests | Cluster files |
| --- | --- | --- | --- |
| P-7 | — | 4 | `governance_stopped_test.exs` |
| FM-11 | — | 1 | `governance_stopped_test.exs` |
| FM-28 | 5 | 1 | `first_deployment_test.exs`; the units in `test/ehos/deployments_test.exs` (2), `deployment_decisions_test.exs`, `resources_test.exs` and `test/ehos_web/controllers/deployment_controller_test.exs` |
| FM-21 | 63, Stage 4's | 3 | `first_deployment_test.exs` (1), and Stage 4's two in `closing_test.exs` |

The decisions Stage 5 made are tagged the same way:

| ID | Unit tests | Cluster tests | Cluster files |
| --- | --- | --- | --- |
| D-51 | 99 | — | — |
| D-52 | 93 | 2 | `first_deployment_test.exs` |
| D-53 | 10 | 2 | `rollout_test.exs` |
| D-54 | 127 (6 doctests) | 7 | `data_test.exs` (5), `deployment_definition_test.exs` (2) |
| D-55 | 116 | 28 | `operator_access_test.exs` (18), `operator_data_access_test.exs` (3), `environment_test.exs` (2), `rollout_test.exs` (2), `workload_test.exs` (2), `deployment_definition_test.exs` (1) |
| D-56 | 23 (2 doctests) | 1 | `first_deployment_test.exs` |
| D-57 | 7 | — | — |
| D-58 | 21 | 3 | `environment_test.exs` |
| D-59 | — | 3 | `data_ca_test.exs` |
| D-60 | — | 3 | `governance_database_test.exs` (its `describe` for D-60) |
| D-62 | — | 7 | `local_ca_test.exs` (5), `workload_test.exs` (2) |
| D-65 | 45 | 4 | `deployment_status_test.exs` (2), `first_deployment_test.exs`, `rollout_test.exs` |
| P-3 | — | 5 | `binding_test.exs` (D-54's confirmation: one application's roles reach none of another's data; the catalogue stays readable) |

D-61, D-63 and D-67 carry no tag of their own: their tests are among D-54's, D-55's and D-65's.

## Gates seen to fail

A test that has never failed proves nothing. These are the Stage 5 checks seen to fail on a
deliberate violation ([TESTING.md A.3](../TESTING.md#a3-testing-the-checkers)), as the plan's step
records note them. The cluster ones ran on their pull request's branch, against that branch's image
on the local cluster, while it was built, before its review's fixes, on a commit no record names:
each row gives the branch's last commit, which holds the test, and the merge that carries it. The
last row ran in Docker, on the commit it names.

| Check | Violation used | Build, where | Result |
| --- | --- | --- | --- |
| The operator's admission policies (D-55) | each policy's binding deleted from the live cluster | `0877798` (PR #67, merged as `572d113`), local k3d | pass: 7 of 12 refusals failed, and passed restored |
| The data resources' network rule and `pg_hba` (D-54) | the ingress rule deleted, the reject lines removed | `5a91555` (PR #71, merged as `95fa76d`), local k3d | pass: seen to fail, and pass restored |
| EHOS's own database apart (D-60) | its NetworkPolicy removed | `aaad5d6` (PR #77, merged as `96b4a36`), local k3d | pass: written first, seen to fail without the rule |
| The operator's data access, the data CA, a binding's roles (D-55, D-59, D-54) | each mechanism removed on the live cluster | `aaad5d6` (PR #77, merged as `96b4a36`), local k3d | pass: each seen to fail |
| `EhosDeployment`'s CEL rules (D-55) | the rules removed from the live CRD | `aaad5d6` (PR #77, merged as `96b4a36`), local k3d | pass: `deployment_definition_test.exs` failed |
| The local CA's confinement (D-62) | each policy's binding deleted from the live cluster | `63aee2d` (PR #83, merged as `affb0a5`), local k3d | pass: `local_ca_test.exs` and the new `operator_access_test.exs` cases failed, and passed restored |
| The page answers conditional requests whole | the nginx configuration of `14fbe39` (`etag off`, `if_modified_since off`) | `14fbe39` on PR #119's branch, with the chart's image (nginx-unprivileged 1.30.5, `sha256:ed04ec1f…`) in Docker; fixed by `28bc791`, in `bdd75db` (merged as `1d6d30b`) | pass: `If-None-Match: *` got a 304 with no body, `If-Match` and `If-Unmodified-Since` a 412; the chart's tests failed against each fix's earlier templates |

Not run: the closing test with each of its mechanisms removed (the operator's reconciliation, the
network rules, the digest check), which the plan's step 8 asks for, nor several review fixes of
steps 5b, 7a and 7b with their fix taken out. Auto mode refuses running tests on code with a
protection taken out (Deviations).

## CI runs

Every Stage 5 pull request was merged with a merge commit. The runs on `main`, from the plan's merge
to the closing test's, including the records and Stage 9's pull requests merged meanwhile:

| Build | Where | Result |
| --- | --- | --- |
| `9be1faf` (PR #58, the plan and D-51–D-57), `85fc336` (#59, `ehos.yaml`), `27c4645` (#62, manifest v2), `572d113` (#67, environments), `95fa76d` (#71, resources), `96b4a36` (#77, provisioning), `02a0d0a` (#80), `c9b2358` (#81), `66c0605` (#82), `affb0a5` (#83, deploying by digest) | runs [36578432194](https://github.com/EmpoweredHouse/eh-os/actions/runs/36578432194), [36588285875](https://github.com/EmpoweredHouse/eh-os/actions/runs/36588285875), [36614915448](https://github.com/EmpoweredHouse/eh-os/actions/runs/36614915448), [36681165847](https://github.com/EmpoweredHouse/eh-os/actions/runs/36681165847), [36705355225](https://github.com/EmpoweredHouse/eh-os/actions/runs/36705355225), [36769001911](https://github.com/EmpoweredHouse/eh-os/actions/runs/36769001911), [36773277133](https://github.com/EmpoweredHouse/eh-os/actions/runs/36773277133), [36776026241](https://github.com/EmpoweredHouse/eh-os/actions/runs/36776026241), [36780923659](https://github.com/EmpoweredHouse/eh-os/actions/runs/36780923659), [36788775363](https://github.com/EmpoweredHouse/eh-os/actions/runs/36788775363) | pass |
| `e77f44e` (#85, the decision and the API), `c2ea39f` (#87, the console) | runs [36824728288](https://github.com/EmpoweredHouse/eh-os/actions/runs/36824728288), [36834574328](https://github.com/EmpoweredHouse/eh-os/actions/runs/36834574328) | fail: the Image job, for Debian's unfixed CVEs in the pinned base image; fixed by #90 |
| `6da9a0e` (#90, the image takes Debian's security fixes) | [run 36838471715](https://github.com/EmpoweredHouse/eh-os/actions/runs/36838471715) | pass |
| `e525399` (#86, D-63's schema names) | [run 36838511588](https://github.com/EmpoweredHouse/eh-os/actions/runs/36838511588) | fail: Cluster, a schema name its cluster test missed; fixed by #97 |
| `e1a3af9` (#97), `cfe3883` (#101, D-64), `f7b2330` (#99, the first client application), `7af6485` (#103, D-65), `c1abb5c` (#102, Stage 9's plan), `0fe59dc` (#106, the operator's status) | runs [36841211011](https://github.com/EmpoweredHouse/eh-os/actions/runs/36841211011), [36858757439](https://github.com/EmpoweredHouse/eh-os/actions/runs/36858757439), [36858886712](https://github.com/EmpoweredHouse/eh-os/actions/runs/36858886712), [36862406094](https://github.com/EmpoweredHouse/eh-os/actions/runs/36862406094), [36873963626](https://github.com/EmpoweredHouse/eh-os/actions/runs/36873963626), [36874400519](https://github.com/EmpoweredHouse/eh-os/actions/runs/36874400519) | pass |
| `43c0249` (#110, the governance plane's status) | [run 36928521161](https://github.com/EmpoweredHouse/eh-os/actions/runs/36928521161) | fail: Cluster, 90 passed and 8 invalid: two cluster scripts could not run in the governance pod; fixed by #113 |
| `a646e92` (#113, the scripts) | [run 36932716793](https://github.com/EmpoweredHouse/eh-os/actions/runs/36932716793) | pass: all five jobs. On its pull request's `4c7dbc2`, a flaky test of 7a's failed once; fixed in #119 |
| `b92f60b` (#114), `cdf1452` (#117), `73ba0a7` (#120), `106b991` (#122), Stage 9's | runs [36935855936](https://github.com/EmpoweredHouse/eh-os/actions/runs/36935855936), [36940991140](https://github.com/EmpoweredHouse/eh-os/actions/runs/36940991140), [36944007828](https://github.com/EmpoweredHouse/eh-os/actions/runs/36944007828), [36946936738](https://github.com/EmpoweredHouse/eh-os/actions/runs/36946936738) | pass |
| `1d6d30b` (#119, the closing test) | [run 36973821713](https://github.com/EmpoweredHouse/eh-os/actions/runs/36973821713) | pass: Check (1336 tests, 24 of them doctests; coverage 94.25%, floor 94), Docs, Workflows, Image and Cluster (106 passed); published the image in Build identity |
| `01209f4` (#125, Stage 9's sign-out) | [run 36976111150](https://github.com/EmpoweredHouse/eh-os/actions/runs/36976111150) | pass |
| `2294afb` (#131, the release, tag `v0.3.0`) | [run 36980647269](https://github.com/EmpoweredHouse/eh-os/actions/runs/36980647269) | pass: Check (1363 tests, 24 of them doctests; coverage 94.30%, floor 94), Docs, Workflows, Image and Cluster (106 passed); published the release build in Build identity |

## Deviations

Anything that differs from the plan or from TESTING.md's wording, and who decided.

- **P-7 is shown for one application**, as TESTING.md's row 5 asks: ledger serves and decides with
  EHOS stopped, and EHOS's address refuses deploying, granting and creating with a clear message.
  TESTING.md's full P-7, a Sales → Delivery run driven to completion, needs those applications,
  which come later.
- **The manifest is written from `ehos-ledger`'s own files, not generated at deploy.** The image the
  closing test deploys was published by `ehos-ledger`'s CI on `341fc19` with an `ehos.manifest/v1`,
  which a deployment refuses; `mix eh_os_contract.manifest` did not write v2 then (D-52). The
  fixture is that commit's `ehos.yaml`, its keys at their paths, with the v1's capabilities and
  roles as its offers, compared with both by hand on 1 October 2026. Since then `ehos-ledger`
  (`03259bf`) pins `eh_os_contract` at `743e91d`, whose generator writes v2; deploying with the
  manifest its CI publishes is the next stage's to show.
- **Not walked in a browser at the close.** The plan's "Verification, end to end" was done through
  the functions the console calls, in the closing test, and in parts by hand in earlier steps. The
  session's in-app browser does not trust the cluster's CA, so `https://ehos.localhost` needs the
  user's browser.
- **Each closing check was not seen to fail with its mechanism removed.** The plan's step 8 asks for
  the operator's reconciliation, the network rules and the digest check to be removed and the test
  seen to fail. Auto mode refuses running tests on code with a protection taken out, and so did the
  second-round checks of several reviews in steps 5b, 7a and 7b. The mechanisms themselves were seen
  to fail in their own steps (Gates seen to fail), and P-7's page in nginx.
- **Nothing EHOS serves through its Ingress answers 503.** `POST /api/deployments` answers 502 when
  the cluster does not take a decided deployment's objects (PR #119), since the page catches 503 at
  EHOS's address and would replace that body, with the failed deployment's id. The 503 was never
  released. The readiness probe's 503 is on a port no Service or Ingress carries.
- **0.3.0 carries Stage 9's first steps.** Stage 9 (browser sign-in) began alongside, and its merged
  steps are in this release: the issuer document at `/.well-known/ehos-issuer` (D-44), the
  authorization and token endpoints, userinfo and discovery (D-64, D-66), and signing out through
  EHOS, `GET /oauth/end_session`, with the console's sign-out ending the browser's sign-ins (#125,
  with two migrations). A release knows no client yet (`Ehos.SignIn.Clients` is chosen at compile
  time), so no one can sign in through them: they serve a client from Stage 9's step 2. Two parts
  of #125 run without a client: `/oauth/end_session` serves its confirmation page, and every console
  sign-out, password change or disabling records the ended session, whose rows are pruned only by a
  token exchange, so not before a client exists (#129). `CHANGELOG.md` says so. They are not Stage
  5's results; the release build's run tests them with the rest. Whether 0.3.0 ships them, or waits,
  is the user's yes to the tag.
- **Open, and the user's:**
  - #108: what the operator does when the last available spec cannot be put back, because the
    stalled one adds a database; probably an amendment to D-65;
  - [D-40](../adr/0040-queries-in-the-contract-with-scope.md) and
    [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md), carried from Stage 4, are
    proposed. Nothing in Stage 5 depends on them;
  - the follow-ups labelled `follow-up` on GitHub, none of which changes a result above; this
    record's review filed #127 to #130 (the sign-in endpoints' JSON while EHOS is unavailable, the
    governance plane's health port, pruning ended sign-ins, an environment's own objects put back).
