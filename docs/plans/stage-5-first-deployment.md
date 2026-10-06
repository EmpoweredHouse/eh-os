# Stage 5 · The first deployment — implementation plan

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

| Step | State | Evidence |
| --- | --- | --- |
| 0 · Decisions D-51–D-57 and this plan | merged: PR #58, `9be1faf`; D-51–D-57 accepted by the user on 29 September 2026 | CI on `9be1faf` (run 36578432194): all five jobs green |
| 1 · `ehos.yaml` v1 in EHOS: schema, validator, checking page | merged: PR #59, `85fc336` | CI on `85fc336` (run 36588285875): all five jobs green; Check ran 758 tests and 13 doctests, coverage 94.17% (the floor is 94) |
| 2 · `ehos.manifest/v2` in EHOS: two digests, the check before a deployment | merged: PR #62, `27c4645`; one follow-up filed (#61) | CI on `27c4645` (run 36614915448): all five jobs green; Check ran 796 tests and 13 doctests, coverage 94.29% (the floor is 94) |
| 3 · The first client application, created with `ehosctl init` | done: the template in `ehos-tools` (PRs #3, #4, #5 with #6, #7; tag `ehos_app-v0.2.1`, `2db1904`), and `EmpoweredHouse/ehos-ledger` generated with `ehosctl init` from `ehos_app-v0.2.0` (`d63a27b`), with v0.2.1's generated files copied by hand in its PRs #1 and #3 (`main` at `341fc19`) | `ehos-ledger` CI on `341fc19` (run 36776955125): `check`, both `image` jobs and `publish` green; image `ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89`, one index over `linux/amd64` and `linux/arm64`; its manifest and `ehos.yaml` valid at `POST /api/ehos-yaml/check` on the local cluster |
| 4 · Environments in the console, realised by the operator | merged: PR #67, `572d113`; follow-ups #63, #64, #66 and #68 (#65 fixed there); D-58 accepted by the user on 30 September 2026 | CI on `572d113` (run 36681165847): all five jobs green; Check ran 893 tests and 14 doctests, coverage 94.33% (the floor is 94) |
| 5a · The register of resources, bindings, and the data instances in the chart | merged: PR #71, `95fa76d`; follow-ups #69, #70 and #72 | CI on `95fa76d` (run 36705355225): green; on the PR's last commit `5a91555` (run 36704800290): green |
| 5b · The operator provisions a binding: roles, schema, passwords, grants | merged: PR #77, `96b4a36`; follow-up #73 merged: PR #80, `02a0d0a`; open follow-ups #74–#76, #78 and #79; D-59, D-60 and D-61 accepted by the user | CI on `96b4a36` (run 36769001911): green; on #80's merge `02a0d0a` (run 36773277133): green |
| 6 · Deploying by digest | 6a merged: PR #83, `affb0a5`, on 1 October 2026; follow-up #84; D-62 accepted by the user on 1 October 2026. 6b1 (the decision and the API) merged: PR #85, `e77f44e`, on 1 October 2026. 6b2 (the console) merged: PR #87, `c2ea39f`, on 1 October 2026; follow-ups #88 and #89. 6c (the first client application) merged: PR #99, `f7b2330`, on 1 October 2026; follow-up #98. Step 6 is done | CI on `affb0a5` (run 36788775363): all five jobs green, Cluster included; on #85's last commit `eecfe10` (run 36793692708): all five green; on `e77f44e` (run 36824728288) and `c2ea39f` (run 36834574328): Check, Docs, Workflows and Cluster green, Image red for Debian's unfixed CVEs, which #90 fixed; on #99's `f7a1509` (run 36855374016): all five green, Cluster 90 of 90; on `718d062`, its last commit, a plan wording change (run 36857454325), and on `f7b2330` (run 36858886712): running when step 7 started |
| 6x · Schema names `ehos_<application>_<environment>`, refused when chosen — D-63 | merged: PR #86, `e525399`, on 1 October 2026, with D-63 accepted by the user that day; its cluster test's one missed name fixed in PR #97, `e1a3af9`. Also merged that day: PR #90, `6da9a0e`, which takes Debian's security fixes when the image is built | CI on `6da9a0e` (run 36838471715): all five green; on `e525399` (run 36838511588): Cluster red for the name #97 fixed, the rest green; on `e1a3af9` (run 36841211011): running when 6c started |
| 7 · Status back, and what the operator undoes | D-65 accepted by the user and step 7 planned: PR #103, `7af6485`, on 1 October 2026. 7a (the operator) merged: PR #106, `0fe59dc`, on 1 October 2026; follow-ups #104 and #105. 7b (the governance plane) merged: PR #110, `43c0249`, on 1 October 2026, with D-67 accepted by the user that day; follow-ups #107, #108 and #109. Its cluster scripts fixed in PR #113, merged as `a646e92` on 2 October 2026, just after midnight; the killed-pod test of 7a's `rollout_test.exs` made steady on #113's branch after its merge (`0fd755a`), which reached `main` through #119; follow-up #115. Step 7 is done | CI on `7af6485` (run 36862406094): all five jobs green; on #106's last commit `2957e61` (run 36874345722): all five green; on `0fe59dc` (run 36874400519): all five green, Check 1169 tests and 24 doctests with coverage 94.24% (the floor is 94), Cluster 95 of 95; on #110's `17ef386` (run 36891261900): Check red for a helm-docs download that was not a gzip, Cluster 90 passed and 8 invalid; on #110's last commit `8a6a3c8` (run 36927737882) and on `43c0249` (run 36928521161): Check, Docs, Image and Workflows green, Cluster 90 passed and 8 invalid. The 8 are `first_deployment_test.exs`'s 6, whose script the decision's broadcast on `Ehos.PubSub` broke in the governance pod (5 of them passed on `0fe59dc`), and `deployment_status_test.exs`'s 2, whose script did not compile there: fixed on `stage-5/07b-cluster-scripts`, where `mix test --only cluster` passed 98 of 98 on the local cluster; on #113's `4c7dbc2` (run 36932097363): Check, Docs, Image and Workflows green, Cluster 97 of 98, 7b's cluster tests all passing and 7a's killed-pod test failing on a pod already deleted, which `0fd755a` fixes (on the local cluster, `rollout_test.exs` 5 of 5); on `a646e92` (run 36932716793): all five green |
| 8 · The closing test — P-7, FM-11, FM-28, the recorded digest | merged: PR #119, `1d6d30b`, on 2 October 2026, planned the day before ("Steps → 8"); follow-up #116 | CI on #119's last commit `bdd75db` (run 36937976977): all five jobs green, Cluster 106 of 106; on `1d6d30b` (run 36973821713): all five green, Check 1336 tests and 24 doctests with coverage 94.25% (the floor is 94), Cluster 106 of 106, image `sha256:0eec821b…b147` |
| 9 · Close the stage | merged: PR #131, `2294afb`, on 2 October 2026, tagged `v0.3.0` with the user's yes. Stage 5 is closed | the evidence cites `main`'s run 36973821713 on `1d6d30b`; the release build, `main`'s run 36980647269 on `2294afb`: all five jobs green, Check 1363 tests and 24 doctests with coverage 94.30% (the floor is 94), Cluster 106 of 106, image `sha256:6a1abebc…8e03` |

**Current:** none: Stage 5 closed on 2 October 2026 as EHOS 0.3.0 (`v0.3.0` on `2294afb`). Step 9
started that day, once step 8 was merged (PR #119, `1d6d30b`). Step 8 started on 1 October 2026, and step 7 that day, once step 6 ended with 6c (PR #99, `f7b2330`).
Step 6 started on 30 September 2026. Steps 3 and 5 are done. Step 3 was finished
that day: the template in `ehos-tools` follows D-51, D-55 and D-56, and
`EmpoweredHouse/ehos-ledger` was generated from it, with its image and manifest published by its
own CI. Step 5 ended with 5b (PR #77, `96b4a36`) and its follow-up #73 (PR #80, `02a0d0a`), both
merged on 30 September 2026.

Step 6 is split into three pull requests, as step 5 was (see "Steps → 6"): 6a, what the operator
builds from a deployment's spec and the chart around it, with D-62; 6b, the decision, the deploy
page and `POST /api/deployments`; 6c, the cluster test that deploys `ehos-ledger`'s image by the
digest above and calls it. 6c also needs a pull credential for `ghcr.io` (on a developer's cluster
one that the developer creates; in CI the job's own token, which the package must grant), and an
`ehos.manifest/v2`: `ehos-ledger` publishes a v1, which a deployment refuses (step 2), until
`mix eh_os_contract.manifest` writes v2 (D-52), so 6c deploys with a v2 written from its
`ehos.yaml` and its v1 until then.

**9, merged** (PR #131, `2294afb`, from `1d6d30b` with `main` at `01209f4` merged in, on 2 October
2026, tagged `v0.3.0` with the user's yes): the evidence record `docs/evidence/stage-5.md`, every
required result passing on `1d6d30b`; version 0.3.0 in `mix.exs` and the chart; the CHANGELOG's
0.3.0, with steps 7 and 8 added; the status lines of README, ROADMAP and TESTING; ARCHITECTURE's
tables for what Stage 5 built. 0.3.0 also carries Stage 9's first steps, which serve no client
yet; the user said yes to shipping them with the tag. The review of the closing pull request
filed #127 to #130; CodeRabbit's four comments were settled there.

**8, merged** (PR #119, `1d6d30b`, from `4c7dbc2` with #113's later `0fd755a` merged in, on 2 October
2026): the closing test and the page for when EHOS is unavailable, as "Steps → 8" plans them.

- **The page**: the chart's `unavailablePage`, on by default and Traefik only. nginx-unprivileged
  1.30.5 by digest in `ehos-system`, run as the chart's other pods are, reached by the ingress
  controller alone and reaching nothing; two `errors` middlewares for 503, one on the console's
  Ingress answering with the HTML page, one on a second Ingress for `/api`, `/.well-known` and
  `/schemas` answering with JSON in the API's error shape. nginx answers each page as its own 503,
  so no header Traefik passes on (a Range, If-None-Match: *, If-Match, If-Unmodified-Since) makes it
  a 304, a 412 or part of the page. The page carries the design system's tokens inline, from a copy
  in the chart that `design_system_test.exs` keeps equal to the vendored one. cert-manager's
  annotations go on the console's Ingress only. A missing `unavailablePage`, under `--reuse-values`,
  means off.
- **Nothing EHOS serves through its Ingress answers 503**: `POST /api/deployments` answers 502 when
  the cluster does not take a decided deployment's objects, since behind the page that 503's body,
  with the deployment's id, would be replaced.
- **The closing test**: `governance_stopped_test.exs` (P-7, FM-11), `first_deployment_test.exs`'s
  FM-28 test in the ephemeral environment `unbound`, and `unavailable_page_test.exs` (#11078 and the
  page's network rule), with `Ehos.FirstDeployment` in `test/support` holding what the two closing
  modules share.
- **The pre-PR review**, first round: the security and performance review found the two Ingresses
  contending for one cert-manager Certificate, the page answering a Range or a conditional header
  with part of itself or nothing, no CSP, and no Renovate for the chart's pinned images (#116); the
  correctness review found the FM-28 test able to pass on an earlier run's refusal, the outage
  test accepting Traefik's own 503, `/schemas` answered with HTML, a nil pointer under
  `--reuse-values`, a wrong import and a comment on test order. All fixed but #116; a
  `router.priority` among the Ingress annotations is documented, a capability check for Traefik's
  CRDs left out (`helm template` cannot see them), and a second `deploy!` per run kept (a decision,
  nothing rolls out). The second round found `etag off` and `if_modified_since off` leaving three
  conditional answers (fixed: the page is a 503 from nginx), the FM-28 bound read from the pod's
  clock rather than the database's, and the checksum listing the files apart from the ConfigMap
  (both fixed).
- Not checked by removing each mechanism and rerunning the cluster tests: auto mode refuses it. The
  chart tests were seen to fail on the templates before each fix, and the earlier nginx
  configuration was run against each conditional header.

**7b, merged** (PR #110, `43c0249`, from `0fe59dc`, on 1 October 2026): D-65 for the governance plane.

- **The spec on the row**: `deployments.spec` (a migration), the spec the decision writes, with
  its own id as `spec.deployment`; the id is generated before the insert. A deployment decided
  before this has none, and is never written again: D-65 writes "exactly what was decided, never
  a spec rebuilt later". `Cluster.apply_deployment/1` takes that spec; `deployment_objects/0`
  lists every `EhosDeployment` in `ehos-system`, one request.
- **`Ehos.Deployments.reconcile/2`**, which `Ehos.Deployments.Poller` calls every 5 s on each
  governance node: over the deployments that may be in force (pending, activating, active), in
  environments not removed, with a kept spec, `failed` before `active` (an activating one whose
  object's `status.deployment` is its id: `Progressing` `False`, with its reason and message;
  `Available` `True` with its digest, the earlier ones `superseded` in the same transaction); a
  pending one 30 s old written from its kept spec under the object's lock, or `superseded`; the one
  in force whose object carries another deployment's spec written again. Every move is an
  `UPDATE … WHERE state = <the state seen>`, the decision's own too, so a writer and the poller,
  or two nodes, move a deployment once, and whichever takes the object's lock second finds it
  moved. A move is broadcast on `Ehos.PubSub` (`Deployments.subscribe/1`, by application and by
  environment), and goes into the row only, not the audit record.
- **The operator's stall marker decides two rules**
  ([D-67](../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md), accepted by the user on 1 October 2026, clarifying D-65): an activating deployment is `failed` when
  `Progressing` is `False` and the operator recorded the object's generation stalled
  (`status.stalled == metadata.generation`), which it puts the last available spec back for, or
  scales to zero for. `False` without it, a ReplicaSet a quota refuses for a while or a restart of
  a spec that was available already, is not a stall: Kubernetes retries the one, and the other is
  `active` once available. And an object that carries another deployment's spec is written again
  with the one in force, unless its generation is recorded stalled: then the operator handles
  it, and writing over that would undo its choice, or be refused for ever when the spec in force
  has other data. A later deployment that failed at its write, a write that timed out and landed
  after all, is put right.
- **The console**: the application's open tab and `/environments/:name` read again on a move.
- **Bounded queries**: `taken/3` and `object/2` read the deployments in force, as `history/3` and
  `deployed/2` did, so a superseded one, never written or replaced, no longer holds a name or the
  object; two partial indexes, `WHERE state IN ('pending', 'activating', 'active')`, serve them and
  the poller.
- **Off in tests and in development** (`config :ehos, Ehos.Deployments.Poller, enabled: false`):
  tests make passes themselves, and in development a second poller would compare the local
  cluster's objects with another database and write back what that one decided.
- **Tests**: `deployment_status_test.exs`, each move, a writer that died, a late write, two nodes
  moving one row once with one broadcast, rows left alone; the two pages read again on a move. On
  the cluster, `deployment_status_test.exs` in a new environment `fallback`, served by `shared`
  and kept for the next run: a writer killed after the decision (`deployments.exs`), its object
  written by the poller within 45 s, active, then a deployment whose readiness never passes failed
  with `ProgressDeadlineExceeded` while the previous copy answers and stays active; and
  `first_deployment_test.exs`: ledger active in `production`, superseded by the same image deployed
  again. `environment.exs` holds the environment both scripts set up.

**7a, merged** (PR #106, `0fe59dc`, from `7af6485`, on 1 October 2026): D-65 for the operator.

- **`Ehos.Operator.Rollout`**, pure: which spec a pass applies (the spec, or once its generation
  stalled the one in `status.lastAvailable`, or with none the spec's `Deployment` with no replica),
  whether the `Deployment` made from this generation reports `ProgressDeadlineExceeded`, and the
  status: `image` (the digest every serving pod of the current template reports), `deployment`
  (the spec's new `deployment`), `Available`, `Progressing`, `lastAvailable` and `stalled`. The
  `Deployment` carries the annotation `ehos.empowered.house/generation`, the generation it was made
  from, `-restored` when put back, so what it reports is never read as another generation's.
- **`DeploymentController`** reads the `Deployment` before it applies anything, records a stall,
  applies the workload of the source, its `Service`s, routes and rule too, and writes the status
  from the `Deployment` and the workload's pods.
- **`Ehos.Operator.OwnedController`**: watches of `Deployment`, `Service`, `Ingress` and
  `NetworkPolicy` in every namespace, by the managed-by and application labels; a change
  reconciles the `EhosDeployment` its labels name, for an object in that environment's namespace.
  The periodic list of them is not acted on.
- **The definition**: `spec.deployment`, which the workload ignores, and the status fields, with
  `lastAvailable` carrying the spec's fields but none of its rules.
- **Tests**: `rollout_test.exs` and the controller's new cases (each source, a stall put back with
  its whole workload and kept, a first deployment scaled to zero, a later decision tried again);
  the cluster's `rollout_test.exs`: available with digest, decision and spec; a `kubectl` edit of
  the `Deployment`'s replicas, the `Service`'s selector, and the route and the rule deleted, each
  undone within 25 s; a killed pod back; a spec whose readiness never passes stalled with the
  previous copy answering throughout and put back; a first deployment that stalls scaled to zero.
  On the local cluster, 5 of 5 in 379 s, and the whole cluster suite 95 of 95; `ledger-production`
  from 6c got its status on the first pass after the deploy. `mix precommit`: 1153 tests and 24
  doctests, coverage 94.16%; one run had one failure that two reruns did not show.
- Not checked: each cluster test with its mechanism removed. Auto mode refuses running tests on
  code with a protection taken out; the watch's bound (25 s) is below the periodic pass's 30 s.
- **The pre-PR review**, first round (both reviews), found, and the branch fixed: passes over one
  object could overlap, and one from an older copy re-applied the stalled spec and dropped the
  stall (`Ehos.Operator.OneAtATime` now runs one pass at a time per object, from the object as it
  is now, until its status is written); a later rollout of an available spec, a restart, was taken
  for the decision's stall; the kept spec was put back whatever pair and data it named, and one
  the operator could not build left the migration running; a failed pod list reported a serving
  deployment unavailable; the status was read before the pass applied; a digest outside lowercase
  hex failed every status write; an owner being deleted was reconciled by each removal it made.
  Filed as #104: coalescing events per owner, the periodic lists of the owned kinds, and a policy
  on `ehosdeployments/status`. For 7b: in restore, `Available` is `True` with the previous digest
  under the stalled decision's id, as D-65 says, so the poller checks `failed` first.
- **The second round** found, in those fixes, and the branch fixed: the lock waited inside bonny's
  watch streams, holding every deployment's events behind one busy object, and inside the
  periodic round's five seconds (a pass now never waits: it marks the object taken, held by
  `Ehos.Operator.Taken`, and the holder passes over it once more); a re-rollout of an available
  spec that stalled was reported progressing; the Deployment's reason was read before its
  controller saw the template. Filed as #105: two leaders at a handover, bonny's unbounded calls
  and five seconds, and objects others label.
- **Verified after both rounds**: `mix precommit`, 1169 tests and 24 doctests, coverage 94.20%;
  `mix ehos.cluster deploy` of the tree, then `mix test --only cluster`, 95 of 95.

**6c, as merged** (PR #99, `f7b2330`, from `e1a3af9`, after D-63's code was merged):

- **`test/cluster/first_deployment_test.exs`**, which step 8's closing test can grow from: through
  the functions the console calls, in the governance pod (`test/support/cluster/first_deployment.exs`),
  `shared` classified to serve production unless it does, `production` created with `shared` as its
  default database, `ehos-ledger`'s image deployed there by digest with its v2, a clerk and an
  auditor bound with a credential each. It asserts the decision's digests, the pod running the
  image pulled by its digest with `ehos-pull`, the schema `ehos_ledger_production` and its tables
  owned by its owner role, and, at `https://ledger.production.ehos.localhost`, 401 without a
  credential, the clerk's entry recorded and the auditor refused, each decision a row in that schema.
- **The image**, read from the registry on 1 October 2026: `sha256:a31af836…` is the tag
  `sha-341fc19` of the private package `ehos-ledger`. **The v2** is `ledger.v2.json`: ehos-ledger's
  `ehos.yaml` at `341fc19` and its published v1's offers are exactly that fixture's.
- **CI's pull from `ghcr.io`** (the user's choices, 1 October 2026): first an installation token of
  the `ehos-tools-ci` App, with `packages: read` the user added; the PR's `Cluster` job (run
  36850249402) left the pod in `Init:ImagePullBackOff` with it, while a personal token pulled the
  same image locally. Now the job's own `GITHUB_TOKEN`, with `packages: read`, which the package
  admits once its "Manage Actions access" grants `eh-os` read: written into the cluster as
  `ehos-pull-credential` after `mix ehos.cluster up`, then EHOS is deployed again. It expires with
  the job, and needs no secret. Shown by the `Cluster` job on `f7a1509` (run 36855374016): all five
  jobs green, 90 of 90 cluster tests. The App's `packages: read`
  and `ehos-ledger` are now unused, and the user may take them back.
- `administrator.exs` holds what the Stage 4 script and this one share: inviting without printing
  the link, and finding the administrator. `Ehos.ClusterCase.governance_eval!/3` runs either script
  in the governance pod and redacts a failure's output; `sql_literal/1` quotes for psql.
- `deployment_definition_test.exs` and `operator_data_access_test.exs` dry-ran creates named for
  `ledger` in `production`, which now exist: they use `billing`.
- **Verified** on the local cluster with the user's pull credential (`read:packages` only): the
  image pulled from `ghcr.io`, the migration ran, and `mix test --only cluster` passed 90 of 90;
  `mix precommit` passed, 1121 tests and 24 doctests, coverage 94.19%.
- **The pre-PR review**, first round, found, and the branch fixed: the token was in the environment
  of the step that runs `mix ehos.cluster deploy`; a command could be retried after ledger had
  decided it; a rerun after a new image could test the old pod; a credential made without the
  deploy that mounts it timed out in a rollout; the script took an unsuitable `production` or
  binding; a claim in a test's name was not asserted; the governance runner was copied. The
  second found, in those fixes: Traefik's 502 and ledger's own 404 were retried, the grants Job's
  pods blocked the wait, a mismatched map would print the credentials, and `inspect` cut long
  values. All fixed; what it found beyond them is #98.

**6b2, as merged** (PR #87, `c2ea39f`): the console's side of 6b1. Two rounds of the pre-PR
review are in the pull request; the second's lock fix is below.

- **`/deploy`** (`EhosWeb.DeployLive`, `ehos.application.deploy` at any scope, in the navigation):
  one of the environments the person's capability reaches (`Deployments.environments/1`), the
  image by digest, and the manifest pasted or uploaded; then `preview/3`, with the authority's
  diff, each need's binding and every refusal; then `deploy/5` of what the preview showed, kept on
  the server. Only a preview without refusals can be confirmed. A decision refused after it is
  previewed again with what was confirmed; one that failed in the cluster goes to the tab.
- **`deploy/5`'s `in_force:`**: the digest of the version in force the preview showed; another in
  force by the decision is refused as `:changed`, and recorded, as an activation's `replacing:` is.
- **An environment's tab on `/applications/:name`** (`?environment=<name>`): the page now opens to a
  holder of `ehos.application.register` or `ehos.application.deploy` within the application
  (`EhosWeb.Authorize` takes several capabilities), the versions only to the first. A tab for each
  environment where the person holds either (`Deployments.visible_environments/2`):
  `Deployments.history/3`'s deployment in force (image, manifest digest, state, address), then the
  deployments and the refusals before it, newest first, each refusal said from its audit row as the
  preview says it. A partial index finds those rows by the names the decision recorded, since one
  decided before the application existed has no `application_id`.
- **`/environments/:name`** lists what is deployed there (`Deployments.deployed/2`), to whom those
  tabs would show it.
- **The application's row** is locked `FOR NO KEY UPDATE`, by activations and deployments alike
  (`Applications.lock_application/1`), before a deployment checks what is in force; `FOR UPDATE`
  deadlocked with a submission of the same manifest, whose foreign key waits for the row. One the
  deployment created is locked and checked again once its version is recorded.
- **Left to step 7**, from 6b2's review: until a deployment moves past `activating`, every one
  not `failed` stays in `deployed/2`'s and `history/3`'s query for the one in force, which grows
  with the environment's history; marking the previous one `superseded` bounds it.
- **Found while building it**, and fixed: a `name_taken` or `object_taken` refusal recorded the
  holder under `details.application` (and `details.environment`), over the deploying
  application's own; the holder is now `held_by` (and `held_in`).

**6b1, as merged** (PR #85, `e77f44e`): the decision and the API; the console's pages are 6b2.

- **`deployments`** (`Ehos.Deployments.Deployment`): the application, the environment, the version,
  the image and its digest, both of the manifest's digests, its entries' names there, the state of
  D-53's lifecycle and who deployed it.
- **`Ehos.Deployments.deploy/4`**: a decision, in one transaction that deployments to the
  environment take one after another (an advisory lock) and that shares the environment's row
  against its removal: `ehos.application.deploy`, and `ehos.application.register` when the
  authority digest is not the one in force; each need bound as the preview says, or `unbound`
  (FM-28), and no database a used binding holds dropped (`database_kept`); no entry named as
  another application's there (`name_taken`), no name past 63 or host past 253 characters, and no
  object `<application>-<environment>` another pair makes (`object_taken`); the manifest kept
  (`Applications.record_version/2`) and put in force (`put_version_in_force/3`); the application's
  own binding made or marked used (`Resources.claim/5`); the deployment recorded `pending`. Once
  committed, `EhosApplication` and `EhosDeployment` are written through `Ehos.Deployments.Cluster`,
  a write that timed out confirmed by reading the spec back, and the deployment is `activating`,
  or `failed` with the cluster's answer. A refusal is recorded as `deployment.deploy`, and nothing
  reaches the cluster. The preview says every refusal the decision would make.
- **An image** is `Ehos.Cluster.image_by_digest/0`, OCI's reference grammar in ASCII, at most 255
  characters: the decision, the table's constraint, `EhosDeployment`'s definition and the
  operator read it alike.
- **`POST /api/deployments?environment=&image=`**, the manifest as its body, read as a submission's
  is; its statuses are in `docs/manifest.md`.
- The rule naming an entry, `<application>` or `<application>-<entry>`, is `Ehos.Cluster.entry_name/2`,
  which the operator's `Workload` now calls.
- Not in 6b1: the pages, which 6b2 builds; a cluster test of the decision, which 6c's is.

**The pre-PR review of 6b1**, first round (both reviews), found, and the branch fixed:

- the cluster was written inside the decision, so a failure after it rolled the record back and
  left the objects, with no audit row, and the environment's row was held while the cluster was
  asked: the decision now commits the deployment `pending`, and the objects are written after;
- deploy and activation took the environment's and the application's rows in opposite orders;
- an image the decision took, with a Unicode space, was refused by the table only after the
  cluster had been written: one ASCII OCI pattern now serves the decision, the table, the
  definition and the operator;
- names the cluster would refuse (an entry's past 63, an object another pair makes, a database
  dropped after use) reached it as a 503: they are refused and recorded, and the preview says so.

**The second round** (both reviews, of those fixes) found, and the branch fixed, each with a test
seen to fail before where the old code still compiled: an image ending in a newline passed
Elixir's `$` and not PostgreSQL's; the object's name spans environments and is now locked too;
writes after the commit could land out of order, and an earlier deployment is now superseded; a
failed latest deployment freed names its objects still hold; a failure was cut by graphemes.

**Left to step 7**, from that review: a deployment whose writer dies after the commit stays
`pending`, with its version in force; and a write that timed out may still land after a later one,
which only the operator's status can show. Step 7's reconciliation owns both. Also answered without
a change: the preview names the application that holds a name, which only a deployer of an
application sharing its prefix learns; the decision's host check reads the issuer's host and the
operator its `domain`, which the chart sets from one value.

**6a, as merged** (PR #83, `affb0a5`), each piece with its tests:

- **The spec.** `EhosDeployment` requires `health` and gains `serves` (name, port, `public`, what
  EHOS exposes) and `migrate`; its CEL rules refuse an entry on the health port, two on one port,
  `migrate` without `data`, and an entry whose `<application>-<entry>` passes 63 characters.
- **The operator** (`Ehos.Operator.Workload`, `DeploymentController`): once `DataReady`, so no
  migration runs before the grants, `SECRET_KEY_BASE`'s Secret (made once), a `Service` per entry,
  an `Ingress` per public one, `ehos-ingress-<application>` admitting the ingress controller to
  those ports, and the `Deployment`: the image by digest, user 65534, readiness, liveness and
  startup probes on the health port, `maxUnavailable: 0`, `progressDeadlineSeconds: 180`,
  `enableServiceLinks: false`, and the migrate init container. It reports `Ready`; entries the
  spec drops lose their `Service` and `Ingress`; a deleted deployment takes all of it. D-56's
  confirmation is `workload_test.exs`: exactly the table's variables, the secret ones from Secrets,
  the owner's `DATABASE_URL` in the migration and the runtime role's in the workload. The
  password's copy now holds the role's connection as `uri`, and a copy made before gets it.
- **The pull credential**: `environments.imagePullSecret` names a Secret in `ehos-system`, which the
  kubelet mounts into the operator; the operator copies it into every environment as `ehos-pull`,
  and removes the copy once the installation has none.
- **The chart**: the settings carry the domain, the issuer (from `governance.url`), `ingress` and
  whether EHOS's CA is the installation's own. `environments.ingress` defaults to Traefik's class:
  k3s's `DefaultIngressClass` gives an `Ingress` without one `traefik`, which the pinned policy
  would then refuse. The operator's policy pins an `Ingress`'s class, annotations and backend, and
  refuses annotations on a namespace it creates (#64's first two points; its events and extra
  labels stay open).
- **D-62, accepted by the user on 1 October 2026**: the local CA in cert-manager's namespace behind the `ClusterIssuer`
  `ehos-local-ca` and the policy confining it; CoreDNS's pattern, tried on the live cluster first;
  `mix ehos.cluster up` removes a cluster's old namespaced CA.
- **Cluster tests**: `local_ca_test.exs` (D-62) and the new cases of `operator_access_test.exs`,
  each seen to fail with its policy's binding deleted from the live cluster and to pass restored;
  `workload_test.exs` (what the operator makes, the certificate verifying from this machine, a pod
  resolving the name to Traefik, and the removal); `deployment_definition_test.exs`'s new CEL
  cases. Full cluster run before the review's fixes: 81 of 82, the one failure Traefik serving its
  own certificate for a moment after the Secret appears, which the test now waits out.

**The pre-PR review of 6a**, first round (both reviews), found, and the branch fixed, each with a
test seen to fail before:

- an entry is `<application>-<entry>`, so `ledger`'s `api` and `ledger-api`'s `web` shared a
  Service, an Ingress and a host, each pass taking them over: the operator refuses such a name
  (`NameTaken`), removes by name only what another application's labels are not on, and keeps the
  certificate in `ehos-tls-<name>`, a prefix no name reaches;
- a failed workload step lost `DataReady` and `grantsJob`, so the grants ran again every pass;
- removing a deployment written before `health` was required removed nothing and let it go;
- the issuer took `https:ehos.localhost`; the `ehos-pull` copy was deleted whoever made it;
- anyone who may edit a namespace could have cert-manager sign a `CertificateRequest` for
  `ehos.localhost`, and `literalSubject` slipped past the name check: only cert-manager's
  controller makes a request now, in a namespace named `ehos-env-<its environment>`;
- `mix ehos.cluster deploy` on a cluster older than D-62 said nothing useful.

**The second round** (both reviews, of those fixes) found, and the branch fixed:

- a list's items carry no `kind`, so `NameTaken` crashed the pass: the fake cluster now lists as
  the API server does;
- two passes that both found a name free could still each take it: the operator's policy refuses
  an update that changes a Service's or an Ingress's application;
- a route's certificate outlived its Ingress when removed by labels or after a failed delete:
  it goes first, and cert-manager now gives each Secret to its Certificate;
- the local CA's policy refused the garbage collector's update of a request, and let through a
  subject or a usage beyond serving TLS;
- a stale entry waited behind the rest of its application's pass.

**On the pull request** (#83), on 1 October 2026: CI's Image job started the operator with settings
written by hand, which lacked 6a's keys, so it refused for want of them rather than of a cluster;
they are added. CodeRabbit commented twice, both fixed, each with a test seen to fail before: the
pull credential's name rendered as a number when it read as one (`123`, also under `--set`), and
the operator took over an `ehos-pull` Secret it had not made. Both reviews of those commits found
nothing wrong in them; what they found beyond, a foreign `ehos-pull` still named by the workloads
and the gap between the check and the write, is follow-up #84.

Left: #76's cost per pass, which 6a raises (a list of every application's Services and Ingresses
per deployment pass); a race between two first deployments, which 6b's refusal closes. The full
cluster run after the fixes: 84 of 85, the one failure step 4's environment removal outlasting its
90 s under the suite's load; it passed alone, 5 of 5.

**#73, as merged** (PR #80):

- `owned/2` reads both roles' `DatabaseRole`s. With neither there, a schema listed in the
  resource's `apps` `Database` is refused: `SchemaLeft` when its owner is this binding's role,
  data kept from a binding whose objects are gone, or `SchemaTaken` otherwise. CloudNativePG
  reports only roles it has objects for, and the operator cannot read PostgreSQL, so the schema
  is what it can see.
- A deployment's objects in its environment are removed by the binding's labels (`Kube.list/5`),
  so a Job an earlier image named goes too, and by the names the operator knows, so a relabelled
  password copy does not outlive it. Removal no longer needs the operator's settings; a list with
  no labels is refused.
- Filed as follow-up #79: a kept role whose `apps` entry was deleted as well, the removal of a
  deployment whose environment is gone, and the label the operator trusts inside environments.
- Not done: removal of a deployment whose binding `Binding.from_deployment/1` refuses. After #77 the
  definition refuses such a spec, and the operator makes nothing for one, so only clusters that
  ran an earlier version of the unmerged 5b branch can hold one.

Step 5b started on 30 September 2026 once 5a was merged (PR #71, `95fa76d`) and the user had
accepted D-59. Step 5 was split that day into two pull requests:

- **5a**, on `stage-5/05-resources`: the namespace `ehos-data` and the managed PostgreSQL
  instances in the chart, with their network rules; the register of resources, filled at start
  from the chart's list, and `/resources` with the capability `ehos.resource.manage`; bindings per
  environment and per application × environment, refusing D-57's line, a taken name and one too
  long; resource bindings among what refuses an environment's removal (D-58); the section of
  `/environments/:name` that shows them; `Ehos.Deployments`'s `bind/3` answering from the register;
  and the record of how an instance's CA certificate reaches an environment's namespace.
- **5b**: the operator's `Role` in `ehos-data` and the admission rules on `DatabaseRole`,
  `Database` and Secrets there; the two roles, the schema and the passwords; the grants Job; the
  environment's egress to the resources its bindings name; and D-54's cluster tests (P-3, FM-28).
  The operator provisions a binding from the data binding `EhosDeployment`'s spec carries, as D-55
  says, so 5b realises that part of the spec and step 6 the workload.
- **Also 5b, decided by the user on 30 September 2026:** a record, D-60, that EHOS's own database
  is apart from the data resources and never one of them, with its reasons (D-54 says so in one
  sentence, ARCHITECTURE.md in another), and the network rules it needs: `ehos-system` has none,
  so any pod in a namespace without rules of its own reaches `ehos-governance-db` on 5432, with
  only TLS and the roles' passwords in the way. The chart admits there only the governance pods,
  their migrations and CloudNativePG's operator, with a cluster test seen to fail without it.

Also decided by the user on 30 September 2026: D-58 is accepted, and kube-router's window after a
pod starts (below) becomes a gap in `docs/ADR.md`, G-23.

**5b, built** (on `stage-5/05b-provisioning`):

- **D-60, accepted, built**: EHOS's own database is never a data resource, and a NetworkPolicy on its
  pods admits only the governance plane, its own instances and CloudNativePG's operator. Written
  first, as the user asked, with a cluster test seen to fail without the rule.
- **D-59, accepted, built**: cert-manager's data CA in its own namespace (`rotationPolicy:
  Never`), the `ClusterIssuer` `ehos-data`, each instance's server certificate for all twelve
  forms of its Services' names, trust-manager `Bundle`s giving every environment `ehos-data-ca`
  and `ehos-ca`, and a policy refusing the issuer outside `ehos-data`, through `Certificate`,
  `CertificateRequest` and `CertificateSigningRequest`. `mix ehos.cluster up` installs
  trust-manager v0.25.0 by digest.
- **D-61, accepted**: Postgrex 0.22.4 has no channel binding, so D-59's `channel_binding=require`
  cannot hold; the user accepted the relay risk until it does.
- **The operator in `ehos-data`**: a `Role` for `DatabaseRole`, `Database` and Secrets (create and
  delete only), and rules in `ehos-operator-writes` holding each to D-55. CloudNativePG's own
  validation already refuses reserved role names and `ensure: absent` on a role.
- **Provisioning** (`Ehos.Operator.DeploymentController`, `Binding`, `Grants`): from
  `EhosDeployment.spec.data`, the passwords, the two roles, the schema in `<resource>-apps`, the
  application's egress rule, and the grants Job once CloudNativePG reports them applied; the
  condition `DataReady`; a finalizer that removes what it made in the environment and keeps the
  data.
- **Tests**: unit tests of each piece, the grants' SQL against PostgreSQL, and the cluster tests
  `governance_database_test.exs` (D-60), `operator_data_access_test.exs` (D-55),
  `data_ca_test.exs` (D-59) and `binding_test.exs` (D-54's confirmation, P-3), each seen to fail
  with its mechanism removed on the live cluster.

**The pre-PR review of 5b**, first round (both reviews), found, and the branch fixed, each with a
test seen to fail before:

- a deployment could name another binding's schema, and the operator would replace its password
  and copy it into its own environment: the definition and the operator now hold the schema to
  `<application>_<environment>`, the object to `<application>-<environment>`, the binding to
  never move, and the operator leaves roles labelled for another binding alone;
- `application` and `environment` were free strings reaching API paths;
- an empty `issuerRef.group` got a certificate from the data CA anywhere;
- the operator could add the schema `public` or `information_schema`, a tablespace, a connection
  limit or an expiry, and delete roles and databases;
- two passes could leave the passwords apart for good, and a failed grants Job was never retried:
  the copy is written first, and a failed Job goes with the copies so the next pass starts over;
- grants Jobs piled up, their pods were orphaned, and a long application's Job name was refused;
- a stale role status could start the grants early, and every pass wrote the passwords again.

The first version of the generation check also counted the `Database`'s, which CloudNativePG holds
while any one schema fails: the cluster test's cleanup, which drops its roles and left their
entries, then held every later binding back. The binding's own entry counts now, and the test
removes its entries.

**The second round** (both reviews, of the first round's fixes) found defects in them, which the
branch fixed, each with a test seen to fail before:

- a failed grants Job rotated both passwords whatever the cause, so a Job failing after an upgrade
  of EHOS's image would have rotated every working binding's passwords every ten minutes: only a
  binding never granted rotates now, and a granted one keeps its Job and its logs until the TTL;
- once granted, a pass stopped putting back a password's Secret gone from `ehos-data`;
- the pair `a-b` in `c` and `a` in `b-c` could swap on an update: the application and the
  environment no longer change;
- the chart's image check tested a prefix: it matches the image against the policy's pattern;
- the definition's CEL rules had no test: `deployment_definition_test.exs`, seen to fail with the
  rules removed from the live CRD.

Filed as follow-ups: #73 (check both roles, and clean up by label), #74 (`cnpg_` names in the
governance plane), #75 (one derivation of a schema's name), #76 (API calls per deployment, Jobs
after an upgrade, the reload after a rotation).

**CodeRabbit** reviewed the pull request (#77) on 30 September 2026 with three comments, all
settled, each fix with a test seen to fail before:

- each instance's server certificate went to a Secret without `cnpg.io/reload`, so CloudNativePG
  would have served a renewal only after a restart, and `verify-full` would have failed once the
  old certificate expired: cert-manager labels it through `secretTemplate`, seen on the live
  cluster;
- when replacing a password's Secret in `ehos-data` failed after its new copy was written, the
  copy stayed, the next pass took it for the password `ehos-data` holds, and a granted binding
  kept a role and a copy that differ;
- D-60 was proposed: the user accepted it that day.

The first fix took the copy back on a failure. Both pre-PR reviews of it found that this could
rotate a granted binding's working role each pass, when a create timed out but landed, and that the
root was wider: the operator took any copy it found for the password in `ehos-data`, which it
cannot read, so a pass stopped between the two, or a failed undo, left them apart for good. A new
copy now carries `ehos.empowered.house/pending` until `ehos-data` is written from it: a pass that
finds it pending writes the copy's password there again, never a new one, then removes the mark.

The second round found, and the branch fixed:

- a pass that read back a copy another pass had made since wrote its own password into
  `ehos-data`, not the copy's: `ehos-data` is written only from the copy now;
- `Ehos.Cluster.describe/1` inspected a `K8s.Middleware.Error` whole, request included, with the
  operator's bearer token and a password in its body: a copy holding invalid UTF-8 put them in the
  condition, an Event and the log. It says only the middleware's error, names other structs, and
  gives only an exit's exception message; and a copy's password is taken only in the form the
  operator makes.

Filed as a follow-up: #78, anyone who writes Secrets in an environment can set the pending mark
and choose that binding's password. The check that each second-round test fails without its fix
was not run: auto mode refused running the tests with the fixes removed.

**D-54's confirmation, as 5b covers it:** the runtime role's and the owner's refusals, `postgres`
and temporary tables refused, and a first migration's table the runtime role's, are
`binding_test.exs`. A deployment refused for a need with no binding, or `postgres >= 99`, is
refused by the preview (`deployments_test.exs`, FM-28); step 6's deployment decision records it,
and the closing test proves nothing reaches the cluster. The line between production and the rest
is refused by the bindings (`resources_test.exs`). An override's schema on its own resource is the
binding's resource in `spec.data`, tested in `resources_test.exs` and `binding_test.exs`'s
provisioning; the local cluster runs one instance, so the cluster tests do not put a second one
up.

**5a, built:**

- **The chart** (`templates/data.yaml`): `ehos-data`, labelled as Helm's and Pod Security
  `restricted`, and one CloudNativePG `Cluster` per entry of `dataResources.postgres` (`shared` by
  default, PostgreSQL 18 by digest), with `enableSuperuserAccess: false`, `apps` owned by
  `apps_owner`, `CONNECT` on `postgres` and `TEMPORARY` on `apps` revoked from `PUBLIC`, and a
  `pg_hba` that rejects `apps_owner` and everything but `hostssl apps`, ahead of the catch-all
  CloudNativePG appends. Network rules: deny all; the namespace itself; 5432 from namespaces
  labelled managed-by `ehos-operator`; CloudNativePG's operator on 8000 and 5432; DNS and the API
  server (`dataResources.apiServer`, `0.0.0.0/0` on 6443 by default, since kube-router matches the
  API server's own address after the Service's translation).
- **The register** (`Ehos.Resources`, tables `resources` and `resource_bindings`): `bin/migrate`
  registers the chart's list from `EHOS_DATA_RESOURCES`, recorded as the installation's
  `resource.register`; `/resources` shows it, and a holder of `ehos.resource.manage` sets a
  resource's class once (`resource.classify`). `mix ehos.resources.register` does the same for the
  console run from source.
- **Bindings**: a default per environment and kind, chosen on the creation form or the
  environment's page, and an application's own, with its schema, on the environment's page for
  now; step 6 moves it to the application's environment tab when the tab exists. Refused and
  recorded: across D-57's line, to a resource with no class, a schema's name taken or longer than
  57, and a binding with `used_at` (set by step 6's first deployment). A resource binding refuses
  an environment's removal. `Ehos.Deployments`'s `bind/3` answers from `Ehos.Resources.resolve/4`.
- **The CA's way to an environment**: [D-59](../adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md),
  accepted by the user on 30 September 2026: cert-manager issues each instance's server certificate from a CA kept in its own
  namespace, and trust-manager copies that CA's certificate. Its first version made `ehos-data`
  trust-manager's trust namespace, until the security review found that the client CA's key there
  lets its reader replicate every instance. 5b builds it.
- **Tests**: `test/ehos/resources_test.exs` (D-54, D-57, FM-28), the LiveView tests in
  `resources_live_test.exs`, the chart's `data_test.yaml`, and `test/cluster/data_test.exs`, whose
  network and `pg_hba` cases were seen to fail with the ingress rule deleted and the reject lines
  removed on the live cluster, and pass restored.

**Left to 5b, found while building 5a:**

- An environment's pods cannot reach `ehos-data` yet: its default-deny egress needs the rule to
  the resources its bindings name.
- The grants Job runs in the environment's namespace, where the image policy admits only images
  from `environments.allowedImagePrefixes`: CloudNativePG's PostgreSQL image is not among them, so
  the Job runs EHOS's own image (Postgrex is in it) or the policy names one more image.
- Which role the `Database` object connects as: CloudNativePG's instance manager applies it over
  its local socket, so `apps_owner` logs in from nowhere, as `pg_hba` now says.
- `ehos-data` admits every environment namespace on 5432, production's resources included: D-57's
  line holds by credentials there. The environment's egress rule, one per resource its bindings
  name, is what keeps a non-production environment's pods from production's instances on the
  network too; its cluster test proves it.
- Step 6's first deployment inserts the application's own binding, with its schema, before
  anything is provisioned: the unique index on the schema's name is what keeps two applications on
  a default from sharing a derived name (`a-b` in `c`, `a` in `b-c`). A binding that fails there is
  refused and recorded.

**The pre-PR review of 5a** (both reviews, first round) found, and the branch fixed, each with a
test seen to fail before:

- the data instances were deleted with an entry removed from the chart's list, or on
  `helm uninstall`: they are kept (`helm.sh/resource-policy: keep`);
- D-59's first choice gave trust-manager the client CA's key, with which it could replicate every
  instance: D-59 was rewritten;
- anyone who may label namespaces could make one an environment's, which `ehos-data` admits: an
  admission policy lets only the operator;
- an environment with a default resource could not be removed from the console;
- a used default could move, a schema could start with `pg_`, and a rebinding was recorded as a
  move;
- the environment page showed application names to anyone signed in;
- the chart refused a version given with `--set` and took one above 999, which stopped the
  governance role;
- refusals the pages made themselves were not recorded; a plain index on the environment was
  missing; the creation form queried on every keystroke.

**The second round** (both reviews, of the first round's fixes) found defects in them, which the
branch fixed:

- the kept instances lost their network rules on `helm uninstall`: the rules are kept too;
- the label policy let others remove the environment's labels or change its Pod Security labels,
  and a label written through `namespaces/status` passed it: it now matches the subresources and
  keeps all of them as they were, while `managed-by`'s other values (Helm's) stay anyone's;
- a crafted form value crashed the pages; `information_schema` was not reserved;
- D-59 missed that cert-manager signs `CertificateRequest`s and reads Secrets everywhere, renews
  a CA with a new key by default, and that a server certificate can relay a login without
  channel binding: D-59 was corrected.

Filed as follow-ups: #69, `ehos-data`'s egress to the API server is open to any address on 6443
by default; #70, the older operator policy's `oldLabels` has no guard on a CREATE. Answered
without a change: a crafted refusal writes one audit row, as every refused decision does.

**CodeRabbit** reviewed the pull request (#71) on 30 September 2026 with two comments, both
fixed: a malformed `classify` event crashed `/resources`, and G-23 pointed at the test file the
probe's wait had left. Both reviews of that fix found that its fallback skipped the decision, so
a crafted classification was not recorded and was refused for the wrong reason, and that the
binding events and the creation form's resource crashed the same way; fixed, each with a test seen
to fail before. The older handlers with the same crash are follow-up #72.

For 5b, from the second round: after `helm uninstall` and a reinstall with a new governance
database, the kept instances still hold the schemas and roles of bindings the new database does
not know, so provisioning refuses a schema or role that exists without the binding that made it. Answered without a change: the default resource's select on the creation form is
named by hand, since it is not a field of the environment's changeset, and a virtual field there
would mix a binding into the environment.

**Step 3, as done** (30 September 2026), in two repositories and none of this one.

- **The template**, `ehos_app` 0.2.1 in `ehos-tools`
  ([#3](https://github.com/EmpoweredHouse/ehos-tools/pull/3),
  [#5](https://github.com/EmpoweredHouse/ehos-tools/pull/5) with #6,
  [#7](https://github.com/EmpoweredHouse/ehos-tools/pull/7); tag `ehos_app-v0.2.1` at `2db1904`),
  writes:
  - `eh_os_contract` and `eh_os_contract_auth` from one commit, `50eb771`, with
    `EhOsContract.Auth` as the authorizer;
  - a v2 example: domain `ledger`, `clerk` and `auditor`, `record_entry` and `flag_entry`, at
    `POST /api/commands/<capability>` behind `EhOsContract.Auth.Plug`;
  - `/health/live` and `/health/ready` on 4001, ready once EHOS's keys are held, and the endpoint on
    4000, with no `PORT`;
  - D-51's `ehos.yaml`, with the schema copied into `.ehos/` and tests that validate it and compare
    its ports with the configuration;
  - production configuration from D-56's variables only, `DATABASE_SCHEMA` as the connection's
    `search_path` and as Oban's prefix, its migration included;
  - a Dockerfile that reads `eh-os-contract` through the BuildKit secret `github_token`;
  - a CI workflow that runs the gates, builds the image natively for amd64 and arm64, pushes one
    index to `ghcr.io` by digest, and publishes it beside the manifest of the same commit as the
    artifact `ehos-deployment`.
- **Where `ehosctl` finds it** (the user's choice, 30 September 2026): `packages/ehos_app` of
  `ehos-tools` itself, at an `ehos_app-v*` tag, installed in the new project through
  `Igniter.Util.Install.install/2` with a `sparse:` dependency
  ([#4](https://github.com/EmpoweredHouse/ehos-tools/pull/4)). A mirror repository was chosen
  first and dropped the same day.
- **`ehos-ledger`**: `ehosctl init ledger`, built from `ehos-tools` `main`, took 68 s and made one
  commit, `d63a27b`. Then:
  - [#1](https://github.com/EmpoweredHouse/ehos-ledger/pull/1) and
    [#3](https://github.com/EmpoweredHouse/ehos-ledger/pull/3) carry the two CI fixes that 0.2.1
    brought to the template;
  - [#2](https://github.com/EmpoweredHouse/ehos-ledger/pull/2) ports what the Stage 4 closing test
    asserts of `ledger`, 16 tests in all: `missing_capability` with a `refused` row, `allowed` for
    the clerk, `expired`, `unknown_key`, `bad_signature` and `wrong_audience` with no row, and no
    health path on 4000.
- **Verified:**
  - CI on `341fc19` (run 36776955125) green, from a clean checkout.
  - The image, pulled by digest and run natively on arm64 against PostgreSQL 17.11 over TLS with
    its own authority, with `--read-only --tmpfs /tmp --user 65534:65534` and only D-56's
    variables set:
    - `/app/bin/migrate` ran the three migrations as the schema's owner;
    - all 14 tables are in `ledger_production`, owned by the owner, and none are in `public`;
    - the runtime role was refused `CREATE TABLE` in both schemas;
    - the application was ready in about 2 s, with EHOS's key fetched from
      `https://ehos.localhost` through `EHOS_CA_FILE`;
    - `/health/live` and `/health/ready` answered 200 on 4001, and 404 on 4000;
    - `/api` answered 401 `no_credential`.
  - `POST https://ehos.localhost/api/ehos-yaml/check`, with a credential from the local cluster:
    - the manifest is valid, `ehos.manifest/v1`, `application: ledger`, digest
      `sha256:4a3edef7eb28f2d32d60c7af8a917ab1f260c0885a75a4d2e2d04262c7044c6d`, authority digest
      `sha256:2fe74184f3c507b45a30efd9c39ddd972e0ee24d67a1c7c7fca840695a875e59` (under D-52's
      authority form; since D-76 it is
      `sha256:a9458b8cb83a4b2e2a89bba8027290639fa8a9965771b51829d32e57375054dc`). It equals
      `test/support/fixtures/manifests/ledger.json` in meaning;
    - `ehos.yaml` is valid as `ehos.yaml/v1`.
  - CI in `ehos-tools` on its last two merges, `00d57d0` (#5) and `2db1904` (#7), was still
    running when this was recorded.

Deviations from the step as planned, and why:

- **The manifest is `ehos.manifest/v1`**, since `mix eh_os_contract.manifest` does not yet read
  `ehos.yaml` or write v2 (D-52). The workflow's command stays the same when it does.
- **The schema's copy in `.ehos/` is from `main` here** (`eeb732a`), not from a release: `ehos.yaml/v1`
  is frozen with 0.3.0. Replace the copy with the release's then.
- **`eh-os-contract` is pinned to a commit** (`50eb771`), since it has tagged no release with
  contracts v2.
- **The image is one index over two architectures**, which the step did not ask for. An amd64
  image alone does not start on Apple silicon, where Erlang/OTP 28 fails under emulation, so the
  local cluster could not have run it.
- **`ehosctl` was built from source**, since it has published no release yet.
- **An application's name has no underscore in EHOS.** `ehosctl init my_shop` names it `my-shop`,
  and such a domain cannot publish until
  [eh-os-contract#50](https://github.com/EmpoweredHouse/eh-os-contract/issues/50) is fixed.
  `ledger` is not affected.
- **Not ported:** the closing test's assertions on the log of refusals, since the application's
  tests log at `:warning` and the plug logs at `:info`.

**Step 4, as merged** (PR #67, `572d113`), started on 29 September 2026 by the default the handoff
named, since the user had not chosen between steps 3 and 4. Built:

- **The operator** (`Ehos.Operator.EnvironmentController`, `Ehos.Operator.Environment`) makes
  `ehos-env-<name>` labelled as its own and the environment's, with every Pod Security label
  `restricted`, then its `RoleBinding` to `ehos-operator-namespace`, then a `ResourceQuota`, a
  `LimitRange` and four `NetworkPolicy`s (deny all; the namespace itself; DNS; the ingress
  controller's pods on 8443), and reports `Ready`. It holds the `EhosEnvironment` with the finalizer
  `ehos.empowered.house/environment` and lets it go once the namespace is gone, never deleting a
  namespace without its labels. Its calls to the API go through `Ehos.Operator.Kube`, each bounded
  by `Ehos.Cluster.run/3`.
- **The governance plane** writes the object inside the decision (`Ehos.Environments.create/2`,
  `remove/2`, through `Ehos.Environments.Cluster`), and its server's container, only it, carries
  the account's token. `/environments` and `/environments/:name` are open to anyone signed in;
  creating and removing need `ehos.environment.manage`. They read the operator's `Ready` on opening
  and every five seconds; the governance plane's poller comes with step 7, which records a deployment's moves in its row,
  not in the audit record ([D-65](../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)).
- **The chart**: the `ClusterRole`s `ehos-operator` and `ehos-operator-namespace`, `patch` on EHOS
  objects for the finalizer, the admission policies `ehos-operator-writes` and
  `ehos-environment-images`, and the values under `environments`.
- **Tests**: `test/cluster/environment_test.exs` and `operator_access_test.exs`; each policy's
  refusals were seen to fail with its binding deleted from the live cluster (7 of 12) and pass
  restored. The Kubernetes clients of both roles are tested over HTTPS against
  `Ehos.FakeKubernetes`, a Bandit server, since `k8s` sets no timeout and a crash inside it took
  its caller down; `run/3` now returns it.

Settled inside D-55, and what goes beyond it:

- **D-58**: a removed environment keeps its row, since the audit record references it; removal is
  refused while a role binding or a version in force names it; the name is free again once the
  object is gone. Merged while proposed, and accepted by the user on 30 September 2026.
- **Left to the steps that bring their data**: the page's sections for what is deployed, the
  resources an environment binds, and the secrets generated there (steps 5 and 6); the network rule
  admitting the ingress controller to a deployment's ports (step 6) and egress to data resources
  (step 5); the operator's `Role` in `ehos-data` with the policies on `DatabaseRole`, `Database`
  and Secrets there, installed with the role they confine (step 5).
- **kube-router applies a new pod's rules a moment after the pod starts.** Measured on k3s 1.36.4:
  a connection at once from a new pod in an environment reached the governance pod in another
  namespace; every one from two seconds on was refused. The cluster test waits five seconds. A
  network layer that programs a pod before it runs (Calico, Cilium) closes the window. The user
  decided on 30 September 2026 that it is a gap: [G-23](../ADR.md#g-23).
- **An environment made before 0.3.0 has no object.** Its row exists and the console shows it "not
  in the cluster" until `Ehos.Release.write_environment_objects/0` writes the objects of every
  environment, which CodeRabbit's review asked for (#65). Reconciling rows and objects whenever the
  governance plane starts is FM-12's work, deferred with G-20.
- The test database is shared with sessions on `main`, and this branch's migration adds a
  constraint `main`'s tests do not know. Run this branch's tests with `MIX_TEST_PARTITION=_s5env`,
  which gives them `ehos_test_s5env`.

**The pre-PR review, in two rounds** (both reviews each round):

- Round one found, and the branch fixed, each with a test seen to fail before its fix:
  - the operator could bind itself `ehos-operator-namespace` in `ehos-system`, and so read the
    signing keys: in its own namespace it now writes only EHOS objects, its own lease and its
    events;
  - a Service could be `NodePort`, `LoadBalancer` or carry external IPs;
  - `Ehos.Release.create_environment/2` exited with `noproc` in the pod, since a release command
    starts no `k8s`;
  - a request crashing inside `k8s` took its caller down;
  - a write that timed out was taken as not made;
  - activating in an environment removed since the review crashed the page;
  - the operator retried admission policies' final refusals;
  - the pages asked the cluster while rendering.
- Round two found defects in those fixes, which the branch fixed:
  - every lease in `ehos-system` was writable, CloudNativePG's among them;
  - a request outlived a caller that died;
  - a late reply could race a timeout;
  - a timed-out creation was confirmed by any object of the name.
- Filed as follow-ups:
  - #63, capability and action names checked at compile time (asked by the user);
  - #64, an Ingress's class and annotations and a namespace's annotations in the operator's policy,
    before step 6 writes Ingresses;
  - #65, the objects of environments created before 0.3.0;
  - #66, polling per tab, decisions that wait for the cluster, and a binding waiting behind a
    removal.
- **CodeRabbit** reviewed the pull request on 29 September 2026 with three comments, all fixed:
  - D-58 said any object of a name refused its creation, where only one being deleted does;
  - creating an environment started a second refresh loop;
  - environments created before 0.3.0 had no object: `Ehos.Release.write_environment_objects/0`,
    and `mix ehos.environment.write_objects`, write them, which closes #65. It was run on the
    local cluster's `staging`, which Stage 4 made, and the operator realised it.
- Both reviews of those commits then found that the command could bring back the object of an
  environment removed while it ran, wrote objects no namespace could hold or that were being
  deleted, and reported a timed-out write that had landed as failed; all fixed, each with a test
  seen to fail before.
- **CI on the pull request** failed where the local cluster could not: its fresh cluster has no
  `staging`, so the closing test's script created it, from `bin/ehos eval`, without the Kubernetes
  client started, and was refused; and the image job's operator refused first for lacking its
  settings. `Ehos.Cluster.connect/1` now starts the client, a cluster test creates an environment
  as that script does, and the image job checks both refusals. Its second run found that
  `config/runtime.exs` raised for an operator without its settings on every command in the role,
  so `bin/migrate` there never reached its own refusal: `runtime.exs` now records the reason as
  `:environment_error`, and `Ehos.Operator.children/1` refuses to start the manager with it. The
  job's checks were run against a local build of the image. Its `Cluster` job also failed to fetch
  `eh-os-contract` with the App's token, "Repository not found", where the run before had fetched
  it: not this branch's code, and the next run shows whether the App's access changed.
- **Stage 4's closing test and a loaded machine.** One full cluster run failed four of the closing
  test's cases with `expired`: at a load average near 25, its `setup_all`, which builds and deploys
  `ledger`, outlasted the credentials' ten minutes. Run alone it passed, 8 of 8, in 33 s. A slow
  machine can make it fail again; its credentials could be issued after the deployment's wait.

**Step 2, as merged.** Built: `Ehos.Applications.Manifest` reads v1
and v2, with v2's fields in `Manifest.V2` and its `offers` in `Manifest.Offers`, which v1's
capabilities and roles share; both digests, the authority form (`Manifest.authority_form/1`), and
`manifest_versions.authority_digest`, filled for Stage 4's rows by a migration that changes no
digest; roles, the difference before an activation and the activation's record read the authority
form, so a v2 in force grants what its `offers` say; `Ehos.Deployments.preview/3`; the fixture
`test/support/fixtures/manifests/ledger.v2.json`, which is also `docs/manifest.md`'s second
example; v2 on the checking page and at `POST /api/ehos-yaml/check`. D-52's confirmation tests are
`test/ehos/applications/manifest_v2_test.exs` and `authority_digest_test.exs`.

The open design points, settled within D-52, so no record was written:

- **Validating v2** extends the Ecto changesets v1 uses, not a JSON Schema of its own. `offers`
  reuses v1's changesets, whose rules are cross-references (a role names a declared capability, a
  name repeats its command) that JSON Schema cannot say. `needs`, `serves` and `health` go through
  `EhosYaml.read/1`, so their structure is the published `ehos.yaml` schema. A published schema of
  the whole manifest can follow if the generator or editors need one; it would be its own record.
- **Which keys of `needs` are authority** is marked in `Manifest.V2`'s `@needs`, a map from each
  key the manifest accepts there to `:authority` or `:runtime`. The authority form takes the
  `:authority` ones, of which there are none yet. A test fails while a key of any `ehos.yaml`
  version's `needs` is unmarked, and `docs/manifest.md` has the table.
- **The preview before step 5** reports every need as refused: `Ehos.Deployments` has one private
  function, `bind/3`, that answers which resource binds a need, and it refuses every one until
  step 5 fills it from the register. That is FM-28's refusal, and the preview says it.
- **Activating a version whose authority digest is in force** still moves the version in force,
  and still needs `ehos.application.register` in the console; the record says `"authority":
  "unchanged"`, the difference is empty, and the page says it changes no one's authority. Step 6
  decides from `Applications.authority_change/2` whether a deployment also needs
  `ehos.application.register`.
- `EhosYaml.read/1` returns every reason, uncounted, since the manifest lists them among its own
  and counts what it leaves out. It first holds decoded data to a file's bounds
  (`EhosYaml.Yaml.within_bounds/1`: 16 levels, 256 entries, 256 keys): the review found a v2
  whose `serves` held 256k wrong entries took 497 s to refuse, since each reason finds its entry
  by index. Declarations in `offers`, and v1's, are still unbounded in number, 340k empty ones
  taking about 6 s as on `main`: follow-up #61.
- **Marking the first key of `needs` as authority** must also give it to the migration
  `20260929120000`, whose v2 rule has none; `Manifest.V2` says so beside the marks.

**Step 1, as merged.** Built: the schema `priv/schemas/ehos.yaml/v1.json`,
served at `/schemas/ehos.yaml/v1.json`; `Ehos.Applications.EhosYaml` with its parser `V1` and the
rules beside the schema; `docs/ehos-yaml.md`, whose table `mix ehos.gen.ehos_yaml_doc --check`
keeps equal to the schema in `mix check`; the page `/ehos-yaml` and `POST /api/ehos-yaml/check`;
and the corpus `test/support/fixtures/ehos_yaml/refused/`, one refusal per file, each naming on its
first line the path, line and reason it must be refused with.

- **Libraries.** YAML is read with yamerl, already locked through `yaml_elixir`: its parser's token
  function sees anchors, aliases, tags and directives, and its detailed tree with
  `keep_duplicate_keys` gives every key with its line, so nothing else was added for YAML. The
  schema is validated with JSV 0.25, the one library on hex.pm that implements draft 2020-12 in
  full (`ex_json_schema` and `xema` stop at draft 7). Its messages are replaced by EHOS's own,
  chosen by the kind of failure and the schema's values there.
- **Choices inside D-51 that v1 freezes when 0.3.0 is released**, confirmed by the user on
  29 September 2026: a serve's `name` is a Kubernetes port name (at most 15 characters, lowercase letters,
  digits and single dashes, starting with a letter); `version` is a PostgreSQL major version,
  `16` or `>= 16`; at most 16 entries in `serves` and 32 in `migrate`; health paths are printable
  ASCII from a slash, at most 256 characters; plain values are read by YAML 1.2's core schema, so
  `yes` is a string; a file is at most 64 KiB; `4000.0` is the integer 4000, as JSON Schema says.
- v1 has no `dependentRequired` or `if`/`then`: every dependency it has is "required when what
  holds it is given", which `required` inside that object says, and the generated table shows so.
- The checking page also takes an `ehos.manifest/v1`, and shows its application, digest and roles;
  step 2 added v2.
- **yamerl's cost.** The review measured yamerl's work growing with the square of a flow
  collection's depth and width: 64 KiB took it up to 84 s. The reader now refuses more than 256 of
  `[` and `{`, nesting past 16, a second document and a list of more than 256 entries as the parser
  reaches them, and runs the parse in a process killed after a second or 4M words of heap. A
  parser that is linear on such input would let the budget go; none on hex.pm was checked for it.

**Decided by the user on 29 September 2026:**

- The first client application is created with `ehosctl init` from `ehos-tools`, after the template
  is corrected, in a repository of its own. It gets `ledger`'s functionality on a v2 contract.
- `ehos.yaml` has one definition, EHOS's, written down in a record. The console has a page that
  checks a file, and checks a deployment before it is confirmed. The developer edits `ehos.yaml`;
  at deploy `eh-os-contract` extends it with what the contracts offer into one manifest, and the
  deployment records the image's digest and that manifest (D-51, D-52).
- One `ehos.yaml` per image, however many OTP applications the project holds. Each endpoint that
  listens is one entry in `serves`. It names no application: the name is the contract domain's.
  Only a project with several domains says which one, in an optional `application` (D-51).
- The schema says which keys are required, which are optional, and which are required when another
  is present. Defaults are applied when EHOS reads a file, never written into it (D-51).
- `ehos.yaml` will evolve. `schema` is required; a released version is frozen; each version has a
  parser into one internal model, and newer versions are reached by conversions that change no
  meaning. The console gives an old file converted to the newest. The manifest records the
  `ehos.yaml` version it came from, as `ehos_yaml` (D-51, D-52).
- There is one checker, in EHOS behind its API. The console, CI and, from Stage 7, `ehosctl` call
  it. Offline, the published schema checks structure, required keys and dependencies (D-51).
- Each public endpoint gets its own host: `web` gets `<application>.<environment>`, any other
  `<application>-<entry>.<environment>`; a private one gets only its `Service` (D-55).
- While the governance plane is down, EHOS's address shows a page saying so (step 8).
- The console gets `/environments` and an environment's tab on each application (steps 4 and 6).
- Stage 4's follow-ups in #55 ship with 0.3.0.
- An application's database is a schema `ehos_<application>_<environment>` (D-63), with an owner role that
  migrates and a runtime role that reads and writes, on the resource its environment binds it to.
  Resources are registered in the console in Stage 5. Each environment has a default one, and an
  application can be given another, for example one of its own (D-54).
- An installation may have several production environments, one per region. A resource serves
  production or non-production, never both (D-57, amending D-08). Environments in other clusters are
  a gap (G-22); in Stage 5 every environment is in the one cluster.
- Environment templates, which give an ephemeral environment its resources, seed profile and
  secrets' defaults, are Stage 8's.
- EHOS is not a proxy to the applications. The operator writes the cluster's routing, and traffic
  goes from the ingress controller straight to the workload (D-55, P-7).
- Production only. The link for a client to try a change, with data from the application's seeds,
  is Stage 8's ephemeral environment.
- A person does not sign in to an application in a browser in Stage 5. They take a credential from
  the console and call the application at the address EHOS gave it. Browser sign-in through EHOS is
  a stage of its own, with a record amending D-24, before the first link is handed to a client.
  So the "done when" reads "signs in to it" as "is accepted by it with a credential EHOS issued",
  and the evidence record lists that reading under Deviations.

**Next:**

1. Step 5a, then 5b.
2. Step 3 can start beside them. Its template work in `ehos-tools` can start from the schema on
   `main`, and its last check, the manifest validated at step 2's endpoint, is possible now that
   `main` accepts v2. Its application lives in `EmpoweredHouse/ehos-ledger`, which the user
   created. Step 4's environments get their default
   binding once step 5's register exists; until then an environment binds nothing, and a
   deployment that needs a database is refused (FM-28).
3. The user sends `eh-os-contract` the context of D-51 and D-52, so its generator can be built to
   them.

## Context

ROADMAP Stage 5 runs a real application somewhere real, started by EHOS rather than by hand:

> **Done when** someone creates the production environment in the console, deploys the application
> by digest, signs in to it at the address EHOS gave it, and the application keeps serving when the
> governance plane is stopped. A pod that is killed comes back, and a manual change made with
> `kubectl` is undone.

It closes on [P-7 for one application, FM-11, FM-28 and "the deployed workload runs the recorded
digest"](../TESTING.md#what-closes-each-stage).

Where it starts:

- The operator watches `EhosEnvironment` objects and reports `Ready: False, NotImplemented`
  (`lib/ehos/operator/environment_controller.ex`). It uses bonny, and makes nothing yet.
- The governance plane's pods carry no service account token. Its `Role` already allows EHOS
  objects in `ehos-system`.
- Environments are rows created by a release command (`Ehos.Environments`), and the capabilities
  `ehos.environment.manage` and `ehos.application.deploy` are in the catalogue, marked Stage 5.
- `test/apps/ledger/deploy/ledger.yaml` does by hand what the operator will do: a namespace, a
  CloudNativePG cluster, a `Deployment` with a `migrate` init container, and `EHOS_ISSUER`,
  `EHOS_AUDIENCE`, `EHOS_CA_FILE`, `DATABASE_URL` and `DATABASE_CA_CERT_FILE`. D-56 turns that list
  into the interface.
- The local cluster runs k3s 1.36.4 with Traefik, the kube-router network policy controller, and
  CloudNativePG 1.30.1, which manages roles (`DatabaseRole`) and schemas (`Database.spec.schemas`)
  declaratively.

Decisions it builds on: [D-26](../adr/0026-one-image-two-roles.md) (one image, two roles),
[D-28](../adr/0028-cluster-api.md) (the cluster API), [D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)
(the chart), [D-32](../adr/0032-application-manifest.md) and [D-38](../adr/0038-manifest-schema-and-digest.md)
(the manifest), [D-33](../adr/0033-credential-format-and-keys.md) and
[D-34](../adr/0034-verifier-in-ehos-contract.md) (credentials verified locally),
[D-45](../adr/0045-local-cluster-serves-ehos-over-tls.md) (TLS on the local cluster), and
[D-08](../ADR.md#d-08) (production's data apart from the rest).

Decisions it takes, all accepted by the user on 29 September 2026:

| # | Decision |
| --- | --- |
| [D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md) | `ehos.yaml` is EHOS's: the JSON Schema `ehos.yaml/v1`, a checking page, the check before a deployment |
| [D-52](../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md) | `ehos.manifest/v2` is `ehos.yaml` extended by `eh-os-contract`; an authority digest; a deployment records the image and the manifest |
| [D-53](../adr/0053-stage-5-deploys-to-production-without-a-trial.md) | Until Stage 8, production is deployed to directly, a deviation from D-16 |
| [D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md) | A register of resources, bindings per environment and per application; a schema and two roles; FM-28 |
| [D-57](../adr/0057-several-production-environments-and-resources-apart.md) | Several production environments; a resource serves production or non-production, never both; amends D-08 |
| [D-55](../adr/0055-operator-realises-environments-and-deployments.md) | What the operator makes, what it may touch, how status returns; not a proxy |
| [D-56](../adr/0056-what-a-workload-is-given-at-start.md) | What a workload is given at start |

## Work in other repositories

Stage 5 depends on two sibling repositories. Each has its own pull requests, and this plan records
where they stand.

- **`eh-os-contract`**:
  - E10, [EmpoweredHouse/eh-os-contract#43](https://github.com/EmpoweredHouse/eh-os-contract/pull/43),
    merged at `91c6fbc`. It adds `mix eh_os_contract.manifest`, which writes `ehos.manifest/v1`
    from v2 contracts. It does not read `ehos.yaml` yet. E11a
    ([#44](https://github.com/EmpoweredHouse/eh-os-contract/pull/44)), which removes v1 contracts,
    is merged at `9dc47c6`. On 29 September 2026 its code held no `ehos.manifest/v2`, so step 2's
    fixture still stands in for the generator;
  - then the same task reads `ehos.yaml` and writes `ehos.manifest/v2` as D-52 says: it validates
    `ehos.yaml` against the schema EHOS publishes, keeps every key but `schema` at its path, records
    `ehos_yaml`, takes the application's name from the domain or from `application` when there are
    several, and refuses when there are several and none is named;
  - its tables and migrations work in a schema other than `public`: fixed in
    [#53](https://github.com/EmpoweredHouse/eh-os-contract/pull/53), merged as `50eb771`, which
    closed [#51](https://github.com/EmpoweredHouse/eh-os-contract/issues/51) and is what the
    template pins. Open: [#50](https://github.com/EmpoweredHouse/eh-os-contract/issues/50), no dash
    in a publication's name;
  - the `connect_options` fix `test/apps/ledger/lib/ledger/application.ex` works around is merged
    there (#35, #38), and E9, which the TaxVision check below also needs, is merged. Moving
    `ledger`'s pin and removing the workaround is a small change here, in step 3's time;
  - after E10: the TaxVision manifest it generates should equal
    `test/support/fixtures/manifests/taxvision.json`, the rest of D-43's confirmation. The fixture
    is known to be older than the model.
- **`ehos-tools`**: the template follows D-51, D-55 and D-56 since `ehos_app` 0.2.1 (step 3, as
  done). `ehosctl` installs it from `packages/ehos_app` at the tag `ehos_app-v0.2.1`. `ehosctl`
  itself has no release yet.

## Steps

Each step is a branch `stage-5/NN-short-name`, merged by pull request with a merge commit.

### 1 · `ehos.yaml` v1 in EHOS: schema, validator, checking page — D-51

- The JSON Schema `ehos.yaml/v1` in `priv/schemas/`, served at `/schemas/ehos.yaml/v1.json` and
  carried by each release as a file, with D-51's required keys and dependencies (`required`,
  `dependentRequired`, `if`/`then`) and the optional `application` in the schema itself, and
  `docs/ehos-yaml.md`, which explains it field by field, with the table of what is required
  generated from the schema.
- A YAML parser that can refuse duplicate keys, anchors and aliases, and a JSON Schema validator
  for draft 2020-12, both chosen from what hex.pm maintains, each with its version checked when it
  is added. The rules JSON Schema cannot express are checked beside it (D-51).
- `Ehos.Applications.EhosYaml.validate/1`, which returns every error with its path, dispatching on
  `schema` to that version's schema and parser into one internal model. Only `v1` exists, but the
  shape is there from the start, so `v2` adds a schema and a conversion, not a rewrite (D-51).
- Defaults are applied when the file is read into the internal model, never into the file.
- A console page, open to anyone signed in, that checks a pasted or uploaded file, or a generated
  manifest, and shows the keys the generator will add. For a bare `ehos.yaml` it shows the
  application's name as coming from the contract. For a file in an older version it gives the file
  converted to the newest, once there is one. `POST /api/ehos-yaml/check` does the same with an
  `ehos` credential, and is what `ehosctl` will call. Neither records anything: they decide
  nothing.
- **Verify:** the documentation's example validates, a unit test enforced in CI; a corpus of
  refused files, one refusal each, a missing `schema` and a `database` without `engine` among them;
  LiveView tests by element ID.

### 2 · `ehos.manifest/v2` in EHOS: two digests, the check before a deployment — D-52

- Accept v2 beside v1. `needs`, `serves` and `health` are validated as step 1's `ehos.yaml`, of the
  version `ehos_yaml` names, and `offers` as v1's capabilities and roles. The canonical form sorts
  what D-38 sorts, `principals` included, and `serves` by name, and keeps `migrate`'s order.
- Compute the manifest digest and the authority digest from the authority form. Store the
  authority digest beside each version, computing it for Stage 4's versions in a migration that
  changes no stored digest. Activating a version with the authority digest in force needs no review.
- `Ehos.Deployments.preview/3` (principal, environment, manifest): what the authority adds or loses
  there, and which need binds to what or is refused. Step 6's page shows it.
- A hand-written `test/support/fixtures/manifests/ledger.v2.json` until the generator writes one.
- **Verify:** the confirmation tests in D-52.

### 3 · The first client application, created with `ehosctl init` — D-51, D-52, D-56

In `ehos-tools`, then in the new repository.

- Correct the template:
  - a v2 example contract, `ledger`'s entries with `clerk` and `auditor`;
  - `eh_os_contract_auth` in front of the engine;
  - health on port 4001 (`/health/ready` once the keys are held);
  - `ehos.yaml` as D-51's example, with the schema's copy from the release in `.ehos/`, validated in
    the template's tests against the published schema, and endpoints configured on the same ports
    as its `serves`;
  - configuration read from D-56's variables (`PHX_SERVER` among them), `DATABASE_SCHEMA` as the
    `search_path` and as Oban's prefix;
  - a Dockerfile that reads the private dependency through a BuildKit secret;
  - a CI workflow that builds the image by digest, pushes it to `ghcr.io`, runs
    `mix eh_os_contract.manifest` and publishes the manifest beside the digest.
- Publish the template where `ehosctl` pins it, or point `ehosctl` at the path it lives in.
- Run `ehosctl init` for the new application in `EmpoweredHouse/ehos-ledger`, port `ledger`'s
  behaviour and tests, and see its CI build and publish an image and a manifest. The application's
  name in EHOS is its domain's, `ledger` (D-43); the repository's name does not enter EHOS.
- **Verify:** from a clean checkout of the new repository, CI green; the image runs locally against
  PostgreSQL with only D-56's variables set; the manifest validates at step 2's endpoint.

### 4 · Environments in the console, realised by the operator — D-55

- `/environments` and `/environments/:name` (the user's choice, 29 September 2026): every
  environment with its type and the operator's `Ready`, what is deployed in it, which kinds of need
  it can bind and with what, each application's bindings (the schema and its roles), and the
  secrets the platform generated there, shown as existing and when they were made, never their
  values (as [FM-24](../TESTING.md#environments-and-promotion) requires of every secret).
  Creating an environment (`ehos.environment.manage`) is recorded as every decision is, and so is
  removing one no deployment names. An environment's name has at most 54 characters from now on.
  An environment of type `production` may be created more than once (D-57).
- The governance plane writes `EhosEnvironment` objects. Its pods get a projected service account
  token again, and its `Role` gains nothing. A module on the governance side writes and watches the
  objects; the boundary library keeps it off the operator's modules.
- The operator makes the namespace `ehos-env-<name>`, labelled, with Pod Security `restricted`, its
  own `RoleBinding`, a `ResourceQuota` sized for a rollout's extra copy, a `LimitRange` and the
  default-deny `NetworkPolicy` set, then reports `Ready`. `EhosEnvironment` gets the operator's
  finalizer, and removing an environment that a deployment names is refused.
- The chart: the operator's two `ClusterRole`s and the admission policies of D-55. Each policy
  matches every request and tests the namespace's labels in its expression, since a
  `namespaceSelector` would skip the namespaces it should refuse.
- **Verify:** cluster tests: the operator is refused reading a Secret in `ehos-system`, a write
  outside its namespaces and in `default`, labelling `kube-system`, changing a namespace's Pod
  Security label, a `RoleBinding` to another role, a pod image by tag or from another registry, and
  an `Ingress` for `ehos.localhost`; the governance plane is still refused a pod, a secret, a network
  policy and a status;
  a pod in the new namespace cannot reach a pod in another; the console shows the environment
  `Ready`.

### 5 · Resources, bindings, and a schema with two roles — D-54, D-57

- The chart installs the namespace `ehos-data` and each managed PostgreSQL instance its values
  list, one by default, as a CloudNativePG `Cluster` (PostgreSQL by digest, TLS, superuser access
  off, `pg_hba` admitting application roles to `apps` only), with network rules that admit EHOS's
  environment namespaces on 5432, CloudNativePG's operator from `cnpg-system`, and the instances'
  egress to the API server. Each bootstrap creates `apps`, owned by `apps_owner`, and revokes
  `CONNECT` on `postgres` and `TEMPORARY` on `apps` from `PUBLIC`. The operator's `Database` object
  then manages each `apps`'s schemas.
- The register of resources, as a table in the governance database, filled at start from the
  chart's list, and `/resources` in the console: each resource's kind, version, and whether it
  serves production or non-production, which `ehos.resource.manage` (a new platform capability, held
  by `ehos.administrator` and `ehos.platform_operator`) sets once. Every change is recorded.
- Bindings: a default per environment and kind, chosen on `/environments` when an environment is
  created, and an override per application × environment on the application's environment tab.
  A binding across D-57's line is refused and recorded; a binding a deployment has used does not
  move.
- The operator writes the two roles as `DatabaseRole` objects with a connection limit, on the
  resource the binding names, their passwords as Secrets in `ehos-data` and in the environment's
  namespace, and the schema into that resource's `apps` `schemas`, and runs the grants Job as the
  owner before every rollout.
- The instance's CA certificate reaches the environment's namespace without the operator reading
  the Secret that holds the CA's key: choose how here (for example trust-manager), and use the same
  for `EHOS_CA_FILE`.
- **Verify:** D-54's confirmation tests, in `test/cluster`, tagged P-3 and FM-28.

### 6 · Deploying by digest — D-52, D-53, D-55, D-56

- An environment's tab on `/applications/:name` (the user's choice, 29 September 2026): the
  deployment in force there (image digest, manifest digest, state, address), the deployments before
  it with why each was refused or `failed`, and "Deploy", which opens the page below.
- A console page to deploy (`ehos.application.deploy`): the application, the environment, the image
  by digest and the manifest. It shows step 2's preview before the person confirms.
  `POST /api/deployments` takes the same with an `ehos` credential. The decision records the image
  digest and the manifest digest, activates the version (which also needs
  `ehos.application.register` when its authority digest is not the one in force), binds the needs, and writes
  `EhosApplication` and `EhosDeployment`, or refuses and records why (FM-28, FM-21).
- `EhosDeployment`'s spec gains the served ports, exposure, health, the migrate command and the data
  binding (D-55), with the CRD regenerated by `mix ehos.gen.crds`.
- The operator makes the `Deployment` (digest, numeric `runAsUser`, probes, `maxUnavailable: 0`,
  `progressDeadlineSeconds: 180`, the migrate init container after the grants Job, D-56's variables
  and mounts), a `Service` per port, and an `Ingress` for each public one:
  `<application>.<environment>.ehos.localhost` for the entry `web`, and
  `<application>-<entry>.<environment>.ehos.localhost` for any other (D-55). A deployment whose host
  label would pass 63 characters is refused and recorded. `EhosDeployment` gets the operator's
  finalizer, so deleting it removes what was made.
- Settle, as clarifications of D-45 in this step's pull request (settled in
  [D-62](../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md),
  proposed):
  - how an `Ingress` outside `ehos-system` gets a certificate for `*.<environment>.ehos.localhost`
    (a wildcard covers one label), since D-45 keeps the CA's `Issuer` in `ehos-system`, without the
    CA's key reaching a namespace the operator can read;
  - the CoreDNS rewrite for the new names, which matches `ehos.localhost` exactly today and needs a
    pattern.
- Pulling from a private `ghcr.io`: one pull credential per installation, a chart value mounted
  into the operator as a file (it reads no Secret in `ehos-system`), which it writes into the
  namespaces it makes. The user sets it; the plan gives the command.
- **Verify:** unit tests of what the operator builds from a spec (D-56's confirmation); a cluster
  test deploying the first client application's image by digest and calling it with a credential
  at its address.

Split on 30 September 2026 into three pull requests:

- **6a, the workload** (`stage-5/06-deploy-by-digest`): `EhosDeployment`'s spec gains the image's
  served ports, exposure, health and the migrate command beside `data`; the operator makes the
  `Deployment`, a `Service` per served port, an `Ingress` per public one, the rule admitting the
  ingress controller to those ports, `SECRET_KEY_BASE`'s Secret and the pull credential's copy, and
  removes them with the rest; the chart's `environments.ingress` and pull credential, the operator's
  policy pinning an `Ingress`'s class and annotations (#64); D-62 and `mix ehos.cluster up`'s CA,
  issuer policy and CoreDNS pattern. Its cluster tests run EHOS's own image by digest, which the
  cluster already holds: they test what the operator makes, not what runs, so they need nothing
  from step 3.
- **6b, the decision**: the table `deployments`, `Ehos.Deployments.deploy/4`, which records both
  digests, activates the version, inserts the application's binding and writes `EhosApplication`
  and `EhosDeployment`, or refuses and records why; the deploy page, `POST /api/deployments`, and an
  environment's tab on `/applications/:name`. From 6a's review: the decision refuses, and records,
  an entry whose `<application>-<entry>` is another application's name there, or one of its
  entries' (`ledger`'s `api` and `ledger-api`'s `web`), and a host longer than 253 characters. The
  operator refuses such a name as `NameTaken` and its policy refuses taking one over, but two first
  deployments racing can still split a Service and its Ingress between the two applications.
- **6c, the first client application**: the cluster test deploying step 3's image by digest, with
  its manifest, and calling it at its address with a credential EHOS issued.

### 6x · Schema names that say EHOS's, refused when chosen — D-63

Asked by the user on 1 October 2026, between 6b and 6c, and done before 6c deploys the first client
application, so that no binding is made in the form D-63 replaces.

- `Ehos.Resources.schema_name/2` gives `ehos_<application>_<environment>`; the `EhosDeployment`
  rule (and the CRD generated from it) and `Ehos.Operator.Binding.from_deployment/1` check it.
- Creating an environment is refused when an application that has a database binding would not
  fit in it; an application's first database binding when it would not fit in an environment that
  exists. Both are recorded, with the longest name that would fit or the environments where it
  would not.
- The tests that use literal schema names change; `mix ecto.reset` and a new local cluster clear
  bindings in the old form.

### 7 · Status back, and what the operator undoes — D-53, D-55, D-65

- The operator writes `status.image` from the pod's `imageID`, and the conditions `Available` and
  `Progressing`. The governance plane watches, moves the deployment
  `pending → activating → active`, or `failed`, marks the previous one `superseded`, and the
  console shows the state.
- The operator watches what it made, by label, and reconciles its owner on any change. A rollout
  reported stalled gets the previous `active` spec back, which stops a failing migration from being
  retried against production (D-53).
- **Verify:** a deployment whose readiness never passes ends `failed` with the previous copy
  serving; a `kubectl` edit of the `Deployment`, `Service`, `Ingress` or a `NetworkPolicy` is undone
  within a bound the test states; a killed pod returns.

Planned on 1 October 2026. Two choices D-55 left open are
[D-65](../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md),
accepted by the user on 1 October 2026, with their options: the operator keeps the last available
spec in status and applies it again when a rollout stalls; the governance plane polls the objects
every 5 seconds rather than watching them. Split into two pull requests, the operator's first,
since the governance plane's moves read what it reports:

- **7a, the operator** (`stage-5/07a-operator-status`):
  - `EhosDeployment`'s spec gains `deployment` (the row's id, ignored when building the workload),
    and its status `image`, `deployment`, `lastAvailable` and `stalled`, with the CRD regenerated by
    `mix ehos.gen.crds`;
  - each pass reads the `Deployment` and the pods of its current pod template, and writes `image`,
    `Available` and `Progressing` as D-65 says; on `Available` with the spec's digest it copies the
    spec into `lastAvailable`;
  - on `ProgressDeadlineExceeded` it applies the workload made from `lastAvailable`, records the
    stalled generation and leaves it alone afterwards; with no `lastAvailable` it scales the
    `Deployment` to zero;
  - watches of `Deployment`, `Service`, `Ingress` and `NetworkPolicy` in every namespace, by the
    managed-by label, each event reconciling its owner `<application>-<environment>` in
    `ehos-system`; an edit is undone within one pass;
  - unit tests of each condition and of the rollback with the mocked cluster; cluster tests: an
    image whose readiness never passes, over `ehos-ledger`'s, ends with `Progressing=False` and the
    previous copy answering; a first deployment that stalls ends with no replica; a `kubectl` edit
    of each kind is undone within the bound; a killed pod returns.
- **7b, the governance plane** (`stage-5/07b-status-back`):
  - the deployment's row keeps the spec the decision wrote (a migration), and the decision writes
    `spec.deployment`;
  - `Ehos.Deployments.Poller`, one per governance node: every 5 seconds, a list of the
    `EhosDeployment` objects, then each move D-65 lists, `failed` checked before `active` (a spec
    put back is `Available` under the stalled decision's id), by conditional update, with the earlier
    deployments marked `superseded`; a `pending` one older than 30 seconds written again, or
    superseded; an object overwritten by a late write put right;
  - the moves broadcast on `Ehos.PubSub`; the application's tab and `/environments/:name` reload;
  - with `superseded` marked, the in-force queries (`history/3`, `deployed/2`, `taken/3`,
    `object/2`) read only the states that can be in force, which an index serves;
  - unit tests of every move and of two nodes moving one row; cluster tests: a deployment of
    `ehos-ledger` reaches `active`, its predecessor `superseded`; a stalled one `failed`; a
    deployment whose writer is killed after the decision reaches the cluster within the bound.
- Not in step 7: FM-12's orphaned objects (G-20, #68); the operator's calls per pass (#76), which
  the watches make more frequent and which 7a measures; environments' status through the poller
  (#66).

### 8 · The closing test — P-7, FM-11, FM-28, the recorded digest

`test/cluster/first_deployment_test.exs`, `async: false`, as Stage 4's is:

- through the functions the console calls, in the governance pod: create `production`, deploy the
  first client application by digest, bind a person, issue their credential;
- wait for `active`; the pod's `imageID` equals the recorded digest;
- scale the governance plane to zero. The application answers at its address: a clerk's
  credential records an entry, an auditor's is refused. A killed pod returns and answers. A
  `kubectl` change is undone. Deploying, granting and creating environments cannot be done: EHOS's
  address answers 503 with the page below (P-7, FM-11);
- a deployment asking for a need its environment has no binding for is refused and recorded, and
  nothing appears in the cluster (FM-28).
- **A page for when EHOS is unavailable** (the user's choice, 29 September 2026). While the
  governance plane has no ready pod, `https://ehos.localhost` answers 503 with a page, styled from
  the design system's tokens ([D-42](../adr/0042-console-design-system-vendored-copy.md)), saying
  that EHOS is unavailable, that running applications keep serving, and that deploying, granting
  and creating environments wait until it returns. It has to be served by something that is not
  the governance plane: a Traefik `errors` middleware on the console's `Ingress`, pointing at a
  small static workload in `ehos-system` (an unprivileged web server pulled by digest, the page
  from a ConfigMap), which the chart installs. The API answers 503 with a JSON body saying the
  same, through a route of its own. The step's pull request says why this needs no record: it is a
  page and one chart component, reversible in a day. What the review of this plan found:
  - k3s runs Traefik with `allowEmptyServices`, so a Service with no ready pod answers 503, which
    the middleware can catch. A test proves it;
  - a middleware whose error Service has no endpoints may make the whole route invalid
    ([traefik/traefik#11078](https://github.com/traefik/traefik/issues/11078)), which would take the
    console down with the page. The step first tests it on k3s's Traefik: stop the page's workload
    and see whether the console still answers. If it does not, this design is replaced before the
    step is merged, since two replicas would not cover a crash or a bad rollout of the page;
  - the middleware is Traefik's, so it is optional in the chart, on by default where Traefik is the
    ingress controller.
- CI's `Cluster` job pulls the application's image from `ghcr.io` with the job's own
  `GITHUB_TOKEN`, which the package grants (6c, run 36855374016); the
  `ehos-tools-ci` App's installation token was refused.
- **Verify:** seen to fail with each mechanism removed (the operator's reconciliation, the network
  rules, the digest check), and pass restored.

Planned on 1 October 2026, on `stage-5/08-closing-test`, from `4c7dbc2` (#113's last commit, so
that the closing test grows from the fixed scripts), with `main` merged in once #113 is. One pull
request: the page is one chart component, and the closing test is what shows it.

- **traefik#11078 on k3s's Traefik, tested first.** On the local cluster's Traefik 3.7.8, which
  k3s runs with `allowEmptyServices` for both providers, a throwaway namespace held a backend, a
  page workload (`nginx-unprivileged`, by digest, run as the chart runs its pods) and an `errors`
  middleware on the backend's `Ingress`, for `503`:
  - both running: the backend's 200;
  - the backend at zero replicas: 503, with the page's body and `Content-Type`, for `GET`, `POST`
    and `DELETE` alike, since Traefik fetches the page with its own `GET`;
  - **the page at zero, the backend running: the backend's 200.** The route stays valid with an
    error Service that has no endpoints, so #11078 does not take the console down here, and the
    design stands;
  - both at zero: Traefik's own `503 no available server`.
  A cluster test keeps the third case, since a later Traefik could bring the issue back.
- **What catches what.** The middleware catches 503 only: what Traefik answers when the console's
  Service has no ready endpoint. EHOS itself answered 503 in one place, `POST /api/deployments`
  when the cluster did not take a decided deployment's objects. Behind the middleware, that body,
  with the failed deployment's id, would be replaced by "EHOS is unavailable", and a client could
  retry and decide a second deployment. So that answer becomes **502**: EHOS, between the caller
  and the Kubernetes API, had a failure from the API. The API is unreleased (0.3.0 is not tagged),
  so nothing outside depends on the 503; `docs/manifest.md` and the controller say 502, and a 503
  at EHOS's address is the edge's alone. A 502 or 504 from Traefik itself, a pod that died
  mid-request, is not caught: the page is for a governance plane with no ready pod, not for every
  error.
- **The chart component `unavailablePage`**, on by default, Traefik only, so `false` for another
  ingress controller:
  - a `Deployment` and `Service` `ehos-unavailable` in `ehos-system`: `nginx-unprivileged`'s stable
    Alpine image by digest, run as the chart's other pods are (user 65534, read-only root, no
    capabilities, no token), with its own `nginx.conf` (no access log, no server tokens,
    `Cache-Control: no-store`) and the page from a `ConfigMap`, whose checksum restarts it;
  - a `NetworkPolicy`: only the ingress controller's pods reach it, on its port, and it reaches
    nothing;
  - two `errors` middlewares: one serving `unavailable.html` on the console's `Ingress`, one serving
    `unavailable.json` on a second `Ingress` for `/api`, `/.well-known` and `/schemas`, whose
    callers are programs; a router's longer path wins in Traefik, so those paths take the second;
  - the page is self-contained, since its own stylesheet would be fetched from EHOS's address and
    answered with the page: the design system's `colors_and_type.css` inline, copied into the chart
    (a chart is packaged alone, without `assets/`), and the design system test checks the copy is
    the vendored file byte for byte; the console's fonts are not inlined, so the page falls back to
    the system's sans serif;
  - the JSON body is the API's own error shape, `{"errors": {"detail": …}}`.
- **The closing test**, in `first_deployment_test.exs`:
  - **the outage in a module of its own**, `governance_stopped_test.exs`, as Stage 4's closing
    test is: ExUnit runs a module's tests in random order and the others need EHOS answering, and
    an evidence tag holds one record, so its `setup_all` deploys ledger again (a new decision,
    nothing rolls out) with two fresh credentials, scales the governance plane to zero, and puts
    it back on exit. While it is stopped: `/` and `/environments` answer 503 with the page, `POST
    /api/deployments` and `/.well-known/jwks.json` 503 with the JSON body (P-7); the clerk's
    credential records an entry and the auditor's is refused at ledger's address (FM-11); a
    deleted ledger pod is replaced and decides; the `Deployment`'s replicas changed and its
    `Ingress` deleted with `kubectl` are put back by the operator within 7a's 25 s (P-7, for one
    application, as TESTING.md's stage table says). What the two modules share, deploying ledger
    and calling it, is `Ehos.FirstDeployment` in `test/support`;
  - **FM-28**: in an environment `unbound`, ephemeral, created by the script with no binding
    and kept for the next run, ledger's deployment is refused for its database, the refusal is in
    the audit record with the need and why, no deployment row is written, and no
    `EhosDeployment` `ledger-unbound` nor any workload appears; a new action of `deployments.exs`;
  - `unavailable_page_test.exs`, not async: the page's workload scaled to zero, the console still
    answers 200 for ten seconds at `/` and `/.well-known/jwks.json` (#11078), then restored; and a
    probe from another namespace and from beside it in `ehos-system` cannot reach the page's
    workload.
- **Not checked by removing each mechanism.** Auto mode refuses running tests on code with a
  protection taken out (the notes below); the pull request says so.

### 9 · Close the stage

- `docs/evidence/stage-5.md`, citing builds.
- Version 0.3.0 in `mix.exs`, the chart and the CHANGELOG; ROADMAP's and README's status lines.
- The tag after the user's yes.

## Deliberately later

Ephemeral environments, seeds and promotion (Stage 8) · environment templates, joining resources,
seeds and secrets' defaults (Stage 8) · secrets held by name (Stage 8) · browser sign-in to an
application through EHOS (its own stage, before the first link for a client) · a deployment identity
for CI (FM-17) · exposure outside the local cluster (G-19 beyond one installation) · environments in
another cluster (G-22) · creating a resource from the console, a client's own database as a
resource, and moving an application's data between resources (D-54) · a checker shared with
`ehosctl` for the rules beyond the schema, offline (D-51) · one image carrying several applications
of EHOS · grants between applications as network rules (the second application) · reconciliation
after the governance plane returns (FM-12, G-20).

## Secrets, thought through for Stage 8

Not built in Stage 5, and recorded here because the user asked on 29 September 2026 whether a
secret belongs to an environment, a deployment or neither, and whether ephemeral environments make
that confusing. A record comes with Stage 8.

- **A deployment chooses a version, never a value.** `ehos.yaml` names a secret and may pin its
  version (ARCHITECTURE §5.1). The value belongs to where the workload runs.
- **Two kinds of secret.** Those the platform generates (Stage 5 has them: database roles'
  passwords, `SECRET_KEY_BASE`) are made per application × environment, automatically, and nobody
  types or reads them. Those a person supplies are credentials for systems outside: an SMTP
  password, a payment provider's key.
- **A supplied secret is resolved in layers**, for application A, environment E and name N:
  a value set for E if there is one; otherwise the default of the template E was created from
  (Stage 8's environment templates), set once per application, typically a provider's sandbox key,
  which every environment made from that template inherits; otherwise nothing. A production
  environment has only its own value, and no template for a non-production environment may take a
  production environment's value, which is [FM-23](../TESTING.md#environments-and-promotion) enforced by
  how names resolve, not by convention. So creating an ephemeral environment needs no one to type a
  secret, and cannot reach production's.
- **A secret that does not resolve refuses the deployment**, recorded, as a need that cannot be
  bound does (FM-28), rather than being found missing at boot.
- **Setting, rotating and resolving are decisions**, audited without the value. Rotation makes a
  new version, so a workload pinned to the old one keeps running
  ([FM-25](../TESTING.md#environments-and-promotion)).
- **A mock can be the better answer** for a dependency that a test environment should not reach
  at all (ARCHITECTURE §5.3). A template's default may be "no value; this environment uses the
  mock".
- **Templates join resources and secrets.** An environment template gives an ephemeral environment
  its resources' bindings (D-54), its seed profile and its secrets' defaults: one mechanism,
  inherited, and overridden per application (`ehos-knowledge/environments/environment-templates.md`).

## Open questions, the user's

- Carried from Stage 4: D-40, D-41 and D-44 are proposed; whether TESTING.md takes the evidence
  record's reading of FM-21; D-47's trade-off on mailed links.

## Verification, end to end

From a fresh clone:

1. `mix setup`, then `mix check` green.
2. `mix ehos.cluster up`.
3. Invite yourself, sign in at `https://ehos.localhost`, set the class of the chart's resource on
   `/resources`, and create `production` bound to it.
4. Check the first client application's `ehos.yaml` on the checking page.
5. Deploy its image by digest with its manifest, and wait for `active`.
6. Take a credential for it and call it at `https://<application>.production.ehos.localhost`.
7. `mix test --only cluster` green, the closing test included.
8. `mix ehos.cluster down`.

CI's Check, Docs, Workflows, Image and Cluster jobs are green on the final pull request, and the
evidence record cites that build.

## Notes for the next session

Carried from Stage 4's plan. The traps of the local environment are in
[DEVELOPMENT.md, "Known traps"](../DEVELOPMENT.md#known-traps).

- Branch per step, named `stage-5/NN-short-name`, merged to `main` by pull request with a merge
  commit, never a rebase: evidence cites SHAs.
- Once the pre-PR review is recorded, push the branch and open the pull request without asking
  (the user's standing permission). Ask before every merge, tag, auto-merge and throwaway branch.
  The user allows creating and deleting the local k3d cluster `ehos`. Never set repository secrets
  or other security settings: give the user the `gh secret set` command.
- Gate every commit on `mix check`, and check a command's own exit code:
  `out=$(mix check 2>&1); rc=$?; echo "$out" | tail; echo $rc`.
- Before a pull request, run the `pre-pr-review` skill, then `mix ehos.review record` as a command
  of its own. The `gh pr create` hook matches those words anywhere in a command, so keep the two
  apart, and write PR bodies to a file with the Write tool. At most two rounds of review
  (CONTRIBUTING.md).
- Stage files by name. `git rm` stages the removal at once.
- The worktree session's guard refuses a command that contains the word `eval`, or a long inline
  script. Put a release command (`bin/ehos eval …`) or an edit script in a file in the scratchpad
  and run the file.
- `mix test --only evidence:ID` also runs the cluster tests carrying that tag, against the local
  cluster: for FM-16, FM-19, FM-21, P-6 or D-34 that is Stage 4's closing test, which rebuilds
  `ledger` and scales EHOS to zero for a minute. Count unit tests by passing paths:
  `mix test test/ehos test/ehos_web --only evidence:ID`.
- The session's in-app browser does not trust the cluster's CA, so walking the console at
  `https://ehos.localhost` needs the user's browser. Port 4000 on this machine may be held by
  another Phoenix program; the desktop preview then runs EHOS on a free port, and a link from
  `mix ehos.invite` must have its port swapped.
- The shared development database (compose PostgreSQL on 5434) holds two platform
  administrators: `design-check@example.com`, a test account, and the user's own.
- Added on 30 September 2026:
  - `git push` over SSH fails in the session (`Permission denied (publickey)`). Push over HTTPS
    with gh's credential, for that one command:
    `git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push https://github.com/EmpoweredHouse/eh-os.git <branch>`.
  - The `gh pr create` hook runs `mix ehos.review gate` in the directory the session was started
    in, not the worktree it works in. It checks the right tree, but fails if that directory's
    `deps/` is stale: run `mix deps.get` there.
  - Auto mode refuses running the tests on code with a protection taken out, the check that a
    test fails without its fix. Say so in the pull request rather than working around it.
- Added on 1 October 2026, in step 7b:
  - `docker build` can hang at "load metadata" while `docker-credential-desktop get` waits on a
    locked macOS keychain. `echo https://index.docker.io/v1/ | docker-credential-desktop get`
    should answer at once, even if only "credentials not found"; the user unlocks the keychain with
    `security unlock-keychain ~/Library/Keychains/login.keychain-db`.
  - A `bin/ehos eval` script that decides a deployment must first run
    `Application.ensure_all_started(:phoenix_pubsub)` and start
    `{Phoenix.PubSub, name: Ehos.PubSub}`, since the decision broadcasts once it has moved (D-65).
    The release is not started there.
  - Mox: a stub and an exhausted `expect` for the same function raised "expected … once but it
    has been called 2 times". Use one stub that matches its argument instead.
- Added on 1 October 2026, in step 8:
  - The in-app browser cannot screenshot a `file://` page, and does not trust the cluster's CA. To
    look at a static page, serve the scratchpad with `python3 -m http.server` on a free port and
    open that.
  - ExUnit matches `--only evidence:ID` against one tag value, never a list: a test proving two
    records needs two tests, or a module whose `setup_all` holds the state for both, as
    `governance_stopped_test.exs` and Stage 4's `closing_test.exs` do.
- Carried over from Stage 3, and still the user's: the SSH agent key, the Renovate GitHub App (D-30
  relies on it for the image's trust store), and the licence.
