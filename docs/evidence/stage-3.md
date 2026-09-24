# Evidence · Stage 3 · EHOS skeleton

The record that closes Stage 3, per [TESTING.md](../TESTING.md#evidence). It is filled in while the
stage runs, not at the end. Every result cites a build, never a date.

**Status: closed** on `d9413ab`, the merge of PR #17, as EHOS 0.1.0. It is `1fc43e2`, the merge
of PR #15, plus PR #18 (the governance pod keeps serving through a rollout) and step 10's
documentation. The later pull request that points this record at `d9413ab` changed documentation,
comments and one test, nothing that ships.

## Build identity

| Item | Value |
| --- | --- |
| Commit | `d9413ab` (merge of PR #17 into `main`) |
| Image digest | `ghcr.io/empoweredhouse/ehos@sha256:abfd370fb53f58a4a767b8416c86318ff6be5ecf744a6910e932fc94d641441d` (tags `main`, `sha-d9413ab…`), built and published by [run 35956375887](https://github.com/EmpoweredHouse/eh-os/actions/runs/35956375887) |
| Toolchain | See `.tool-versions` at that commit |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage).

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| CI green from a clean checkout, building the image by digest | pass | `d9413ab` | [Run 35956375887](https://github.com/EmpoweredHouse/eh-os/actions/runs/35956375887) on `main`: Check, Docs, Workflows, Image and Cluster; it built, tested, scanned and published the image by the digest above, and the Cluster job installed EHOS on k3s and passed the 14 cluster tests. First seen on `14070b3` (run 35901325846); also green on `1fc43e2` ([run 35931484340](https://github.com/EmpoweredHouse/eh-os/actions/runs/35931484340), image `sha256:1f2569d1…0f5`) |
| D-26: each role starts alone from the real image | pass | `3e0e3cf` | Local run of the image (`ehos:local`, read-only root, tmpfs /tmp): migrate ok; governance ready/live/page 200, health 404 on the public port, listens on 4000 and 4001 only; operator runs and listens on nothing (the one socket seen was Docker's DNS on 127.0.0.11); no role in production refuses to start. The CI `image` job asserts the same, green on PR #6 and on `main` at `14070b3` |
| D-26: the governance plane's service account is refused a pod, a secret and a network policy | pass (local and CI) | `50af932` | `mix test --only cluster` against `mix ehos.cluster up` on k3s v1.36.4: 14 tests pass (`test/cluster`). Real requests made as `system:serviceaccount:ehos-system:ehos-governance` with `--dry-run=server` are refused a pod, a secret, a network policy, a namespace and an `EhosEnvironment` in `default`, and only an RBAC refusal counts, not an admission rejection; it may create one in `ehos-system`; it may not patch or update the status of any EHOS kind; no service account token reaches any of its containers, init containers included. First green on `12fa561`, before the review's fixes. CI's `Cluster` job ran the same 14 tests on `50af932` after `mix ehos.cluster up`: all passed ([run 35930038648](https://github.com/EmpoweredHouse/eh-os/actions/runs/35930038648), PR #15), and failed on a Role mutation (below) |
| One command brings up a local cluster with EHOS reachable in a browser | pass (local and CI) | `7258833` | `mix ehos.cluster up` from no cluster, on Docker Desktop (arm64): 1 min 56 s; image `sha256:f02f1226…68ce`; the page at `http://ehos.localhost:8080` answered 200 (it loaded in a browser on the pre-rebase build `eefc187`, since rewritten to `ea68dce`); `/health/ready` answered 404 through the Ingress. The governance plane's connections to the CloudNativePG database are TLS 1.3, verified against the CA CloudNativePG issued; `migrate` waited for the database without a restart. `mix ehos.cluster down` left no container, volume, network or kubeconfig context. CI's `Cluster` job runs the same command (run 35921446449, green, on the pre-rebase `2c63d31`) |

## Tests by ID

Tests carry `@tag evidence: "<ID>"`. Each list below is what `mix test --only evidence:<ID>`
selects, and `test/cluster` with the same filter for the cluster tests. All of them passed on
`d9413ab`: the unit tests in the Check job and the cluster tests in the Cluster job of run
35956375887, and again locally, with the same counts.

| ID | Unit tests | Cluster tests | Files |
| --- | --- | --- | --- |
| D-26 | 31 | 10 | `test/ehos/role_test.exs`, `application_test.exs`, `application_health_test.exs`, `release_test.exs`, `operator_test.exs`; `test/cluster/governance_access_test.exs`, and "nothing listens" and "no Service selects the operator" in `test/cluster/operator_test.exs` |
| D-28 | 12 | 2 | `test/ehos/cluster_test.exs`, `test/ehos/operator/environment_controller_test.exs`; "the operator may write the status" and "receives its observed generation" in `test/cluster/operator_test.exs` |
| P-2 | 4 | — | `test/mix/tasks/ehos.gen.crds_test.exs` (the generated CRDs match the committed ones) |

The ingress tests (`test/cluster/ingress_test.exs`) check ARCHITECTURE.md §2.5, which has no ID.

## Gates seen to fail

Every quality gate has to have been seen to fail once on a deliberate violation
([TESTING.md A.3](../TESTING.md#a3-testing-the-checkers)).

| Gate | Violation used | Failing run | Result |
| --- | --- | --- | --- |
| `mix ehos.doctor` | Docker daemon unreachable (`DOCKER_HOST` pointed at a missing socket, so other projects' containers kept running) | by hand, on the commit that adds this row | pass: exits 1 with "Docker is installed but not running". The first attempt, on `fe7e37d` (rewritten from `6b04966`), passed wrongly because `docker info --format` exits 0 without a daemon; fixed by asking `docker version` |
| `mix format --check-formatted` | a badly formatted function | local, on `2c8241d` | pass: exit 1 |
| `mix compile --warnings-as-errors` | an unused variable | local, on `2c8241d` | pass: exit 1 |
| boundary (as a compiler) | `Ehos.Dev` calling `Ehos.Repo` | local, on `2c8241d` | pass: exit 1, "forbidden reference to Ehos.Repo" |
| `mix credo --strict` | `IO.inspect/1` left in code | local, on `2c8241d` | pass: exit 16 |
| `mix sobelow --config` | a controller reading a file named by a request parameter | local, on `2c8241d` | pass: exit 1 |
| `mix dialyzer` | a function whose `@spec` says atom and which returns a string | local, on `2c8241d` | pass: exit 2 |
| coverage floor (`mix test --cover`) | a 400-function module with no tests | local, on `2c8241d` | pass: exit 3 |
| lychee | a link to a missing file and to a missing anchor | local, on `2c8241d` | pass: exit 2, both reported |
| markdownlint-cli2 | a heading without surrounding blank lines | local, on `2c8241d` | pass: both findings reported |
| boundary: operator isolated | `Ehos.Operator` calling `Ehos.Repo` | local, on `d3a9867` | pass: exit 1, "references from Ehos.Operator to Ehos are not allowed" |
| API-server validation of EHOS objects | an `EhosDeployment` image referenced by tag; an `EhosEnvironment` of type `staging` | k3s v1.36.4 in k3d, on `89d44be` | pass: both rejected with the schema's message |
| `mix ehos.gen.crds --check` | a hand-edited manifest; a manifest no kind produces | `test/mix/tasks/ehos.gen.crds_test.exs`, on `89d44be` | pass: both reported |
| helm-unittest (chart tests) | `secrets` added to the governance Role; the health port added to the governance Service; a `pods` rule and a container port added to the operator | local, on `fdcaf0a` | pass: 4 of 25 tests failed, one per violation, each naming what it found |
| kubeconform | an unknown field in the operator's pod spec | `mix ehos.chart.check`, local, on `fdcaf0a` | pass: "additional properties 'bogusField' not allowed" against the Kubernetes 1.36.4 schema; `helm lint` passed the same chart, which is why both run |
| helm-docs drift check | a changed value description in `values.yaml` | `mix ehos.chart.check`, local, on `fdcaf0a` | pass: "README.md is out of date" |
| Cluster tests (RBAC) | on the live cluster, the operator's status rule removed and `secrets` added to the governance Role | local, on `12fa561` | pass: 3 of 14 failed (the operator may write status; the governance plane is refused a secret; an `EhosEnvironment` receives its observed generation); all 14 passed again once the Roles were restored |
| Cluster tests (RBAC), in CI | the operator's status rule removed from its Role (`deploy/charts/ehos/templates/operator.yaml`), throwaway draft PR #16 | GitHub Actions, `cfe3853` on `50af932` ([run 35930091609](https://github.com/EmpoweredHouse/eh-os/actions/runs/35930091609)) | pass: the `Cluster` job failed 2 of 14 (the operator may write the status of EHOS objects; an `EhosEnvironment` receives its observed generation), and `Check` failed in helm-unittest (`operator_test.yaml`); the PR was closed unmerged |
| Cluster tests (review's mutations) | on the live cluster, one at a time: `pods` added to the governance Role with PodSecurity `restricted` on `ehos-system`; `ehosdeployments/status` added to the governance Role; a service account token projected into the governance plane's `migrate` init container; a UDP socket bound in the operator's pod; the Ingress deleted, so Traefik answers its own 404 | local, on `7be9f4e` and the commit after it | pass: each turned its test red (the pod refusal, the status refusal, the token check, "nothing listens", "health endpoints are not reachable"). On `12fa561` the first, third, fourth and fifth passed unnoticed, which is what the review fixed. All 14 passed again once the cluster was restored, including right after a rollout of both deployments on the image rebuilt from the rebased tree (`sha256:7d888b24…d112`) |

## CI runs

Pull request #2 was merged by rebase, which rewrote its commits; the builds below are cited by the
equivalent commits on `main` (same trees). Later pull requests are merged with a merge commit.

| Build | Where | Result |
| --- | --- | --- |
| `9d44886` | GitHub Actions, PR #2 | not started: GitHub refused to run the job because of the organization's billing ("recent account payments have failed or your spending limit needs to be increased") |
| `9d44886` | The same steps on a fresh local clone (`MIX_ENV=test`: `mix deps.get`, `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix test`) | pass: 19 passed (1 doctest, 18 tests) |
| `9d44886` | actionlint over `.github/workflows` | pass |
| `7649d71` | GitHub Actions, PR #2, after billing was fixed ([run 35873083748](https://github.com/EmpoweredHouse/eh-os/actions/runs/35873083748)) | pass. Its `xref: [exclude: ...]` deprecation annotations come from dependencies' `mix.exs` files, not from EHOS |
| `33c17fe` | GitHub Actions, PR #3 ([run 35876988541](https://github.com/EmpoweredHouse/eh-os/actions/runs/35876988541)) | pass: Check, Docs and Workflows jobs |
| throwaway | GitHub Actions, draft PR #4 with an unformatted file ([run 35877008268](https://github.com/EmpoweredHouse/eh-os/actions/runs/35877008268)) | pass: the Check job failed in `mix check` on "not formatted"; the PR was closed unmerged |
| `3e0e3cf` | Trivy over the local image | pass: 0 high or critical (Debian 13.7) |
| `3e0e3cf` | hadolint | pass, with DL3008 and DL3059 ignored for the reasons in `.hadolint.yaml` |
| `14070b3` (merge of PR #6) | GitHub Actions on `main` ([run 35901325846](https://github.com/EmpoweredHouse/eh-os/actions/runs/35901325846)) | pass: all jobs, including the image smoke test of both roles; published `ghcr.io/empoweredhouse/ehos@sha256:1b8c2c92ca234852ffdb0ae01b0939bdd177d134d83456a61bc76203cb239d44` (tags `main`, `sha-14070b3…`) |
| `89d44be` | The operator role run locally against k3s v1.36.4 (k3d) | pass: CRDs applied server-side; an `EhosEnvironment` got `observedGeneration` 1 and `Ready=False/NotImplemented`; one `Observed` event; lease `ehos-operator` in `ehos-system` (it was in `default` before the fix in this commit) |
| `882afc5` | GitHub Actions, PR #7 ([run 35904265315](https://github.com/EmpoweredHouse/eh-os/actions/runs/35904265315)) | pass: Check, Docs, Workflows and Image jobs; the image smoke test asserts the operator refuses to start without a cluster |
| `749750c`…`85595b8` (PRs #7–#9) | GitHub Actions: runs [35916515548](https://github.com/EmpoweredHouse/eh-os/actions/runs/35916515548), [35918582035](https://github.com/EmpoweredHouse/eh-os/actions/runs/35918582035), [35919624042](https://github.com/EmpoweredHouse/eh-os/actions/runs/35919624042) | pass: Check (with the chart checks from PR #8 on), Docs, Workflows and Image jobs on each PR's head |
| `85595b8` (tree of step 7) | The chart installed by hand on k3s v1.36.4 (k3d), CloudNativePG 0.29.1 | pass: the `migrate` init container failed three times while the database started, then completed; all pods ready; the operator held its lease with the chart's Role and set `observedGeneration` 1 on an `EhosEnvironment` |
| `50af932` | GitHub Actions, PR #15 ([run 35930038648](https://github.com/EmpoweredHouse/eh-os/actions/runs/35930038648)) | pass: Check, Docs, Workflows, Image and Cluster; the `Cluster` job ran `mix test --only cluster` (14 passed, 122 excluded) against `mix ehos.cluster up` |
| `08cd725` | GitHub Actions, PR #18 | pass: Check, Docs, Workflows, Image and Cluster |
| `d9413ab` (merge of PR #17) | GitHub Actions on `main` ([run 35956375887](https://github.com/EmpoweredHouse/eh-os/actions/runs/35956375887)) | pass: all five jobs; the `Cluster` job ran 14 passed, 123 excluded; published the image in Build identity |
| `d9413ab` | `mix ehos.cluster deploy` on k3s v1.36.4 (k3d), then `kubectl rollout restart deploy/ehos-governance` while `curl` requested `http://ehos.localhost:8080/` in a loop | pass: the pod spec has `preStop` `sleep` 5 and `terminationGracePeriodSeconds` 30. Three rollouts, 13,806 requests, none answered other than 200; the last kept the loop going until 30 s after `rollout status` returned. A fourth, whose `rollout status` returned only after the 90-second loop had stopped, is not counted (it also saw only 200s). Before PR #18, the same kind of loop saw 43 failures (502s and a timeout) right after a rollout (PR #18's description). `mix test --only cluster`: 14 passed |

## Deviations

Any threshold changed, any check skipped, and who decided, goes here.

- **D-29 no longer matches `bin/migrate`.** D-29 (accepted) says the kubelet's back-off is the only
  wait for the database. Since PR #11, `bin/migrate` waits with a bounded retry of its own. Only
  the user may amend an accepted record. Carried to Stage 4, and closed there by
  [D-30](../adr/0030-distribution-chart-waits-and-encrypts.md), which supersedes D-29.
- **An external database without `governance.database.caSecretName` is reached unencrypted.** PR
  #11 documented this as intended. Whether to fail closed instead is the user's decision, and
  possibly a line in D-29. Carried to Stage 4, where the user decided to fail closed:
  [D-30](../adr/0030-distribution-chart-waits-and-encrypts.md) verifies against the image's trust
  store without a CA, and only `governance.database.tls=false` connects unencrypted.
- **Rollouts dropped requests, fixed in PR #18.** Just after a rollout of the governance plane,
  Traefik still routed some requests to the pod that was stopping (a 502 and a timeout, seen while
  testing step 9). PR #18 added a 5-second `preStop` pause and an explicit 30-second grace period,
  covering the endpoint's 15-second drain; the rollout check on `d9413ab` (CI runs, above) lost no
  request. The cluster tests still retry gateway errors, now only against Traefik's lag after an
  install or an Ingress change.

- **`mix ehos.doctor` does not check ports** (the plan said 5433 and 8080). The compose port is
  already reported clearly by `docker compose up` when taken, and 8080 matters only to
  `mix ehos.cluster`, which checks it itself (step 8). Fewer checks, nothing lost. Decided while
  implementing step 1.
- **Compose PostgreSQL is on host port 5434, not 5433**, because ehos-contract's database uses
  5433 and both projects should run side by side.
- **Health probes are served on a separate internal port (4001)**, not on the public endpoint:
  ARCHITECTURE.md §2.5 says health endpoints are never reachable from outside, which the plan's
  step 9 check ("`/health/ready` 200 through the Ingress") contradicted. Step 9 asserts the
  opposite: health is not reachable through the Ingress. Decided while implementing step 4.
- **`RELEASE_DISTRIBUTION=none` landed in step 4, not step 3**, because the release files are
  generated in step 4.
- **CRD manifests are not validated by kubeconform**: its schema repository has schemas for
  Kubernetes 1.36.4 but none for the `CustomResourceDefinition` object itself, so
  `mix ehos.chart.check` skips that one kind. The manifests are validated by a real k3s API server
  instead, which is stronger; kubeconform validates every other object the chart renders. The chart
  renders no EHOS object instances yet, so no schemas are generated from our CRDs for it; that
  waits for the first chart or test that ships one.
- **The image smoke test no longer checks that the operator listens on nothing.** From step 5 the
  operator connects to Kubernetes and, in a plain container, refuses to start (asserted instead,
  with its message). The check moves to the cluster tests in step 9. The earlier result stands for
  the build it was taken on (`14070b3`).
- **The CI `Cluster` job installs k3d with asdf**, from `.tool-versions`, not "from its pinned
  release with a checksum" as the plan said: the same version and the same installer developers
  use, and one pin instead of two. Whether the asdf plugin verifies a checksum is the plugin's
  business, not ours; recorded here so it is a known trust point.
