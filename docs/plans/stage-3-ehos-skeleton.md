# Stage 3 · EHOS skeleton — implementation plan

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

| Step | State | Evidence |
| --- | --- | --- |
| 1 · Plan, toolchain, Phoenix skeleton, CI | done (PR #2) | CI run 35873083748; doctor check |
| 2 · Quality gates | done (PR #3) | gates seen to fail locally and in CI |
| 3 · Two roles | done (PR #5) | CI run 35898814635; tests tagged D-26; boundary breach fails |
| 4 · Health, logging, release, image | done (PR #6) | CI run 35901325846; image published by digest |
| 5 · Cluster API and operator | done (PR #7), D-28 accepted | CI run 35904265315; verified on k3s 1.36 |
| 6 · Chart: workloads and access | done (PR #8) | CI run 35918582035; chart checks seen to fail on `fdcaf0a` |
| 7 · Chart: governance database | done (PR #9), D-29 accepted | helm-unittest; end to end in step 8 |
| 8 · One command for a local cluster | done (PR #10) | CI run 35926641087, all five jobs including `Cluster` |
| 9 · Cluster tests | PR #15 open, CI green | CI run 35930038648 (14 cluster tests); red on a Role mutation in run 35930091609 (PR #16) |
| 10 · Close the stage | not started | — |

**Current:** step 9 in PR #15 (`stage-3/09-cluster-tests`, on `959340a`, which merged PR #14:
readiness and `bin/migrate` bounded as a whole). Reviewed with `/code-review high`; its findings
about tests that could stay green on a broken cluster are fixed in `7be9f4e` and `50af932`. CI's
`Cluster` job runs the 14 tests (run 35930038648) and failed on a removed operator Role rule in
the throwaway draft PR #16 (run 35930091609, closed). Delivered in step 9: `Ehos.ClusterCase` and
`test/cluster` (governance refusals as real `--as` requests with `--dry-run=server`, operator
listens on nothing and owns status, ingress serves the page and not health), run in CI's
`Cluster` job with the compose PostgreSQL.

**Next:** merge PR #15 (the user's yes first), then step 10 on a new branch. PR #13 (the user's)
also edits ARCHITECTURE.md and this plan: agree with the user how step 10's §5.8 table and the
plan's removal meet it.

**Notes for the next session:**

- Branch per step, named `stage-3/NN-short-name`, merged to `main` by pull request.
- The user wants frequent commits and verification after each step; record it here.
- Port 5433 is ehos-contract's database; EHOS uses 5434. A foreign Docker volume `ehos_pgdata`
  exists on the author's machine, which is why the compose project is named `eh-os`.
- Run a command and check its own exit code: `out=$(mix test 2>&1); rc=$?`. Gate every commit on
  `mix check` passing (`mix check && git commit …`), never on a command after it.
- If `git push` over SSH fails with "Permission denied (publickey)" (the agent lost its key),
  push over HTTPS for that command: `git -c credential.helper= -c 'credential.helper=!gh auth
  git-credential' push https://github.com/EmpoweredHouse/eh-os.git <branch>`.
- `mix check` runs in the test environment, so it cannot see prod-only warnings (a dev-only
  function once compiled unused in prod). Step 4's image build must compile with
  `--warnings-as-errors`.
- Ask the user before every push, pull request and merge: in this session they withdrew the standing
  permission and asked to be asked each time.
- Before opening a pull request: the `pre-pr-review` skill, then `mix ehos.review record` in its
  own command (the hook checks the mark before the command runs, and matches the words of the
  pull-request command anywhere in a command, even inside a string). `record` refuses with an
  untracked file in the tree; the author keeps an untracked `docs/ARCHITECTURE_EXPLAINED.md` from
  another branch, so move it aside for `record` and put it back. Stage files by name, never
  `git add -A`.
- `kubectl auth can-i verb resource/status` reads `status` as an object's name; use
  `--subresource=status`.
- Chart tools: `helm unittest` needs the plugin from `mix ehos.chart.setup`; `helm` via asdf's shim
  fails outside the repository ("No version is set"), so run it from the repository root.
- Merge pull requests with a merge commit, not a rebase: evidence cites commit SHAs, and a rebase
  rewrites them (step 1's citations were rewritten this way).

## Context

EHOS (the governance platform around the `ehos-contract` library) does not exist yet, and an
application built on the library has nowhere to run. ROADMAP Stage 3 creates EHOS as something that
builds, tests and runs on the kind of cluster it will run on in production, before any feature:

> **Done when** one command brings up a local cluster with EHOS installed from its distribution and
> reachable in a browser, and CI builds the image from a clean checkout.

Accepted decisions this builds on: D-23 (Kubernetes; EHOS is an operator; the governance plane holds
no infrastructure permission), D-25 (Mix project at the repo root, spec in `docs/`), D-26 (one image,
two roles, separated by service accounts). D-24 (identity) is Stage 4.

Constraints from the user: English everywhere · an ADR for every hard decision (`write-adr` skill) ·
tests and docs in the same PR as the code · open source eventually, many contributors · best
practices, no smelly code · **standard libraries and tools, nothing reinvented** · **Mix is the
single entry point** (tasks and aliases, no Makefile, no shell scripts) · toolchain via asdf.

Work runs on short branches off `main`, one pull request per step. The first step commits this
plan to `docs/plans/stage-3-ehos-skeleton.md`; its **Status / handoff** section is updated at the
end of every session, and the file is removed at stage close (the evidence record stays).

Settled with the user while planning: API group `ehos.empowered.house`; `Ehos`-prefixed kinds;
Elixir 1.20.4 on OTP 28; images on GHCR under EmpoweredHouse. The ADRs that record them (D-27–D-29)
are written as `accepted` for these points and `proposed` for anything else they decide.

## Verified versions (hex.pm / GitHub, 2026-09-23)

Elixir 1.20.4 on OTP 28.5.x (Elixir 1.20 supports OTP 27–29) · phx_new / phoenix 1.8.14 ·
phoenix_live_view 1.2.12 · bandit 1.12.5 · ecto_sql 3.14 · postgrex 0.22.4 · bonny 1.5.0 · k8s 2.8.0 ·
credo 1.7.19 · dialyxir 1.4.8 · sobelow 0.15.0 · mix_audit 2.1.5 · boundary 0.11.0 · logger_json 7 ·
k3d 5.9.0 with k3s pinned to `rancher/k3s:v1.36.4-k3s1` (k3d's default is v1.32) · kubectl 1.36.x ·
Helm 4.3.0 · CloudNativePG 1.30.0 (chart 0.29.0) · erlef/setup-beam v1 · docker/build-push-action v7 ·
docker/metadata-action v6. Exact patch versions are re-checked when each is added.

Bonny risk: one release in ~2 years, no conversion webhooks, not documented on Elixir 1.20. Step 6
opens with a smoke build; if it fails, fall back to Elixir 1.19.6 before anything else changes.

## Reused, not written

`mix phx.new` · `mix phx.gen.release --docker` (Dockerfile, release, migrate) · Phoenix 1.8's
generated `AGENTS.md` and `precommit` alias · bonny (`Bonny.Operator`, `Bonny.API.Version`,
`Bonny.ControllerV2`, `Bonny.Axn.Test`) · the `k8s` client (`K8s.Conn.from_file/2` in dev,
`from_service_account/0` in cluster) · CloudNativePG · k3d config files · Traefik bundled with k3s ·
built-in `mix test --cover` thresholds · helm-unittest · kubeconform · helm-docs · lychee ·
markdownlint-cli2 · actionlint · zizmor · hadolint · Trivy · Renovate.
From `ehos-contract`: the `check` alias shape, `compilers: [:boundary] ++ Mix.compilers()` with
`--warnings-as-errors`, compose-driven Postgres in CI, the `:known_defect` tag, the CHANGELOG rule,
skill frontmatter conventions.

## Steps

Each step: what it delivers · how it is verified (automated unless stated) · which docs change.

### 1 · Plan, toolchain and the Phoenix skeleton, with CI from the first commit — D-27

- Commit this plan to `docs/plans/stage-3-ehos-skeleton.md`, and a `docs/evidence/stage-3.md`
  skeleton following TESTING.md "Evidence".
- `.tool-versions` (erlang, elixir, kubectl, k3d, helm); `docker-compose.yml` with Postgres 17 and a
  healthcheck on host port 5433; `.editorconfig`.
- `mix phx.new . --app ehos --module Ehos --binary-id`, generated in the scratchpad and moved in so
  our README and `.gitignore` survive. Generated code stays as generated; the home page becomes a
  minimal EHOS page with a ConnTest. Phoenix's `AGENTS.md` kept, plus a project section (read
  CONTRIBUTING, the current plan, the ADR index); `CLAUDE.md` = `@AGENTS.md`.
- `mix setup` (generated alias) extended to run `mix ehos.doctor` right after `deps.get` (the task
  needs the project compiled). `mix ehos.doctor` checks
  that Docker runs, installed tool versions match `.tool-versions`, and ports 5433/8080 are free;
  each failure prints the fix. Getting started in README: install Docker and asdf,
  `asdf install`, `mix setup`.
- Minimal `.github/workflows/ci.yml`: setup-beam (`version-file: .tool-versions`,
  `version-type: strict`), `docker compose up -d --wait`, deps cache, format check, compile with
  warnings as errors, test. Workflow hygiene from day one: actions pinned by SHA,
  `permissions: contents: read`, `concurrency` cancelling stale runs.
- **ADR D-27:** asdf for every versioned tool; k3d for the local cluster (vs kind, minikube, Docker
  Desktop Kubernetes); compose Postgres for the fast loop and tests; Mix tasks as the only entry point.
- **Verify:** CI green on the PR; `mix ehos.doctor` unit-tested with a stubbed command runner
  (behaviour + Mox); doctor failing with Docker stopped checked by hand and recorded in evidence.

### 2 · Quality gates, each enforced in CI as it lands

- credo (`.credo.exs`, strict), dialyxir (PLTs in `priv/plts`, CI cache keyed on OTP + Elixir +
  `mix.lock`), sobelow, mix_audit, `mix hex.audit`, `mix deps.unlock --check-unused`,
  boundary 0.11 as a compiler, `test_coverage: [summary: [threshold: …]]` (built in, no excoveralls).
- `mix check` (non-mutating, what CI runs) and `mix precommit` (formats, then `check`).
- `test_helper.exs` excludes `:cluster` and `:known_defect`; `@tag evidence: "…"` convention.
- CI `docs` job: lychee (links), markdownlint-cli2 (loose config); actionlint + zizmor on workflows.
- Renovate config covering mix, GitHub Actions, Docker, `.tool-versions`, the k3s image and chart
  pins; PR template (what/why/how tested/`D-xx`, `REQ-xx`, `FM-xx`); `SECURITY.md`; `CODEOWNERS`.
- CONTRIBUTING updated: `mix check` vs `mix precommit`, "use standard libraries and tools; justify
  anything hand-rolled", Mix as the entry point.
- **Verify:** every gate seen to fail once on a deliberate violation (unformatted code, credo issue,
  boundary breach, dialyzer error, coverage below threshold, broken link), on a throwaway branch
  whose red CI runs are linked from the evidence record.

### 3 · Two roles — D-26

- Boundaries: `Ehos.Cluster` (cluster object definitions, shared), `Ehos.Governance` and `EhosWeb`
  (governance plane), `Ehos.Operator`. Governance and operator never depend on each other.
- `EHOS_ROLE` read in `config/runtime.exs` (`governance` | `operator`). `Ehos.Application` builds its
  children from the role; a missing or unknown role in prod stops boot with a clear message. Dev
  defaults to `governance`; `EHOS_ROLE=operator mix run --no-halt` runs the operator locally.
- `RELEASE_DISTRIBUTION=none` for both roles, so neither opens epmd or a distribution port.
- **Verify:** unit tests of the child list per role; a compile failure on a boundary breach.
  The "each role starts alone" check against the real image is in step 5.

### 4 · Health, logging, release and image

- `/health/live` and `/health/ready` (ready pings the Repo, nothing more), with tests.
- Prod logs as JSON via `logger_json` in ECS format (Elixir has no built-in JSON log formatter), so
  trace correlation later is a field, not a migration.
- `mix phx.gen.release --docker`, adapted: versions as build args matching `.tool-versions`, base
  image pinned by digest, non-root user, `bin/migrate`, `RELEASE_TMP` and `ERL_CRASH_DUMP` pointed
  at a writable mount so the root filesystem can be read-only.
- CI `image` job: hadolint; buildx with GHA cache, SBOM and provenance attestations; Trivy
  (`ignore-unfixed`, fail on high/critical); push to `ghcr.io/empoweredhouse/ehos` on `main` only
  (private until the project is opened), authenticated with `GITHUB_TOKEN`; digest as job output.
- **Verify (CI):** the built image started with `EHOS_ROLE=governance` against the compose Postgres
  answers `/health/ready` 200 and runs migrations; started with `EHOS_ROLE=operator` it boots and
  its governance tree is absent. This is D-26's "each role starts alone".

### 5 · Cluster API and the operator — D-28

- Smoke build of bonny and k8s on the pinned toolchain first.
- Three CRDs in API group **`ehos.empowered.house`** (a subdomain of the company's own domain, as
  Kubernetes requires), version `v1alpha1`, kinds prefixed like Cilium's and Traefik's
  (`EhosEnvironment`, `EhosApplication`, `EhosDeployment`, category `ehos`), namespaced, status subresource, printer
  columns, minimal OpenAPI schemas, defined as `Bonny.API.Version` modules in `Ehos.Cluster`.
- `mix ehos.gen.crds` encodes `Ehos.Operator.crds/0` to YAML (bonny's own generator always adds a
  ClusterRole, so it is not used); `mix ehos.gen.crds --check` fails when the committed YAML differs
  from the code (P-2) and runs in `mix check`.
- `Ehos.Operator` (`use Bonny.Operator`) with **one** controller, for `EhosEnvironment`: it records
  `status.observedGeneration` and a `Ready=False, reason=NotImplemented` condition. The loop and its
  permissions are real; realising an environment is Stage 5. Leader election on (Lease in the
  operator's namespace); watch namespace from `BONNY_POD_NAMESPACE`.
- Connection: kubeconfig in dev, service account in cluster, chosen in `runtime.exs`.
- **ADR D-28:** API group and version, kind names, all EHOS objects live in `ehos-system`, the
  operator owns status. It states that "only in `ehos-system`" is enforced by RBAC, not by CRD
  scope, and that Stage 5 will give the operator a ClusterRole for namespaces, so the namespaced
  Role is a Stage 3 state, not a permanent property.
- **Verify:** `Bonny.Axn.Test` tests for the controller; the drift check fails on a hand-edited CRD.

### 6 · Distribution chart: workloads and access — D-29 (part 1)

- `deploy/charts/ehos` (Helm 4). CRDs in `templates/` behind `crds.enabled` with
  `helm.sh/resource-policy: keep`, as cert-manager and CloudNativePG do, because Helm never upgrades
  anything in `crds/` and a `v1alpha1` schema will change.
- Governance: Deployment, Service, Ingress (Traefik), ServiceAccount with
  `automountServiceAccountToken: false` until it calls the API (Stage 5), Role over EHOS objects in
  `ehos-system`.
- Operator: Deployment with no ports and no Service, ServiceAccount, Role: EHOS kinds
  get/list/watch; `*/status` get/patch/update; `leases` get/create/update/patch; `events.k8s.io`
  create/patch. No liveness probe: a supervisor that gives up exits the BEAM and the pod restarts.
- Both: image by digest, non-root, read-only root filesystem with an `emptyDir` at `/tmp`, no
  privilege escalation, capabilities dropped, requests and limits.
- helm-docs generates the values reference, with a drift check.
- **Verify (CI):** `helm lint`; helm-unittest (governance Role has no pods/secrets/networkpolicies/
  namespaces rule; operator declares no ports; images referenced by digest); kubeconform against
  Kubernetes 1.36 with schemas generated from our CRDs and the CRDs catalog, no ignored schemas.

### 7 · Distribution chart: the governance database — D-29 (part 2)

- A CloudNativePG `Cluster` for the governance database; its generated app secret supplies
  `DATABASE_URL`; `bin/migrate` as an init container, with `migration_lock: :pg_advisory_lock` so
  later replicas do not race. The CloudNativePG operator is a documented prerequisite release, not
  a subchart: a subchart's CRDs do not exist yet when the same release renders a `Cluster`.
- **ADR D-29:** CRDs in templates; CloudNativePG as a prerequisite; migrations in an init container
  rather than a Helm hook Job (hooks interact badly with `--wait` and with GitOps tools); the init
  container retries until the database is ready.
- **Verify:** helm-unittest for the secret wiring and the init container; end to end in step 8.

### 8 · One command for a local cluster, tested in CI

- `deploy/k3d/ehos.yaml` (k3d config: pinned k3s image, one server, a k3d registry, `8080:80` on the
  load balancer).
- `mix ehos.cluster up | deploy | down | status`, Elixir over `k3d`, `docker`, `helm` and `kubectl`
  through one command-runner behaviour: create the cluster, install the pinned CloudNativePG chart,
  build and push the image to the k3d registry, resolve its digest, `helm package` the chart and
  install the `.tgz` with that digest, wait for rollout, print `http://ehos.localhost:8080`.
- CI `cluster` job runs `mix ehos.cluster up` itself (k3d installed from its pinned release with a
  checksum), so the one command in "done when" is exactly what CI proves.
- `docs/DEVELOPMENT.md`: the fast loop (compose + `mix phx.server`) and the cluster loop, and
  troubleshooting.
- **Verify:** task logic unit-tested with the stubbed runner; CI job green; `down` leaves nothing.

### 9 · Cluster tests

- ExUnit tests tagged `:cluster`, run by the CI `cluster` job with `mix test --only cluster`:
  - the governance service account is **refused** creating pods, secrets, network policies and
    namespaces, and refused EHOS objects outside `ehos-system` — real requests impersonating the
    account with `--dry-run=server`, so real authorization runs and nothing is created;
  - it is allowed EHOS objects in `ehos-system`;
  - nothing listens in the operator pod, and it has no Service;
  - an applied `EhosEnvironment` receives `status.observedGeneration` from the operator;
  - the page answers 200 through the Ingress and `/health/ready` does not (health is served on
    an internal port only, ARCHITECTURE.md §2.5).
- **Verify:** job green; removing one Role rule turns it red once, with the run linked in evidence.

### 10 · Close the stage

- `docs/evidence/stage-3.md` filled: build, digest, gates and tests by ID (listed from
  `@tag evidence:`), deviations. ARCHITECTURE §5.8 table gets the real names; ROADMAP status moves to
  Stage 4; `CHANGELOG.md` `0.1.0`; the plan file removed; handoff for Stage 4.

## Deliberately later

cosign signing and the admission policy that checks it (promotion stage) · kube-linter/Polaris ·
pre-commit hooks (`mix precommit` is the contract) · labels, OpenSSF Scorecard · OTel collector ·
TLS/cert-manager · namespaces and workloads created by the operator (Stage 5) · licence and DCO
(founder decision; an ADR placeholder, since it blocks outside contributions) · Mox/StreamData/ex_doc
beyond first real use.

## Verification, end to end

From a fresh clone: `asdf install` → `mix setup` → `mix check` green → `mix ehos.cluster up` →
`http://ehos.localhost:8080` loads → `mix test --only cluster` green → `mix ehos.cluster down`.
On the final PR, CI's `check`, `docs`, `image` and `cluster` jobs are green, and the evidence record
cites that build and digest.
