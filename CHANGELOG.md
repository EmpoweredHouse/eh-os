# Changelog

All notable changes to EHOS are recorded here, in the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format. EHOS follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html); before 1.0.0, any minor version may
break what the one before it offered.

## [Unreleased]

### Changed

- **Breaking:** the governance plane reaches an external database only over TLS with the server's
  certificate verified, against the CA in `governance.database.caSecretName` or, without one, the
  public CAs the image trusts (D-30). A database without TLS is refused unless
  `governance.database.tls=false`. In 0.1.0, leaving out `caSecretName` connected unencrypted.
  Outside the chart, `DATABASE_TLS=disable` does the same, and any other value but `verify` is
  refused.
- D-30 supersedes D-29: the same chart, with `bin/migrate`'s bounded wait for the database and the
  encryption above recorded as decided.

## [0.1.0] - 2026-09-24

The skeleton from Stage 3 of the [roadmap](docs/ROADMAP.md). EHOS builds, tests, and runs on the
kind of cluster it will run on in production. It has no features yet. The record of what was proven,
and on which build, is [docs/evidence/stage-3.md](docs/evidence/stage-3.md).

### Added

- One Phoenix application and one image, started either as the governance plane or as the operator
  by `EHOS_ROLE`, and nothing else (D-26). The image is built by digest and published to
  `ghcr.io/empoweredhouse/ehos`.
- The governance plane: a placeholder page, health endpoints on an internal port only
  (`/health/live`, `/health/ready` with a bounded database check), structured JSON logs in
  production, and `bin/migrate`, which waits for the database with a bounded retry.
- The operator, built on bonny. It opens no port, holds a leader-election lease, and writes the
  status of EHOS objects: `observedGeneration` and a `Ready` condition (D-28).
- EHOS's cluster objects `EhosEnvironment`, `EhosApplication` and `EhosDeployment`, version
  `v1alpha1` in API group `ehos.empowered.house`, all in the `ehos-system` namespace (D-28). The
  definitions are generated with `mix ehos.gen.crds`.
- The distribution chart `deploy/charts/ehos`, which installs the CRDs, both roles with their own
  service accounts and Roles, an Ingress for the console only, and a CloudNativePG database for the
  governance plane with TLS verified against its CA (D-29). The governance plane may write EHOS
  objects and nothing else, and carries no service account token.
- The governance plane keeps serving through a rollout: its pod pauses for 5 seconds before it
  stops, so the Ingress stops routing to it first, and then drains open requests for up to 15
  seconds, inside a 30-second grace period.
- `mix ehos.cluster up | deploy | status | down`: one command for a local k3d cluster on k3s 1.36
  with EHOS installed from its chart and reachable at `http://ehos.localhost:8080` (D-27).
- CI on every pull request: formatting, compilation with warnings as errors, credo, dialyzer,
  sobelow, dependency audit, boundary checks, tests with a coverage floor, chart checks
  (helm-unittest, kubeconform, helm-docs), documentation and workflow linters, the image built,
  scanned and smoke-tested in both roles, and cluster tests against a real k3s API server.
- `mix ehos.doctor` for the local toolchain and `mix ehos.review` for the pre-pull-request review
  mark.

[Unreleased]: https://github.com/EmpoweredHouse/eh-os/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.1.0
