---
status: accepted
date: 2026-09-23
decision-makers: [Emil]
---

# D-27 · Tools are pinned with asdf, the local cluster is k3d, and Mix is the only entry point

*Amended by [D-268](0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md) (accepted, 29 December 2026, not built yet):* the
code of the local cluster moves to `ehos_platform` in ehos-tools, and Mix is the entry point for the
cluster of EHOS's developers only. A person who does not develop EHOS starts it with `ehosctl local`.

*Amended by [D-45](0045-local-cluster-serves-ehos-over-tls.md) (accepted, 27 September 2026):* the
local cluster serves EHOS at `https://ehos.localhost`, with a certificate from cert-manager, and
under that name from inside the cluster.

## Context and problem statement

Stage 3 of the [roadmap](../ROADMAP.md) needs every developer, every agent and CI to build and run
EHOS the same way, including on the kind of cluster it runs on in production: k3s
([D-23](../ADR.md#d-23)). EHOS will be open source and worked on by many people, so "it works on my
machine" has to be designed out rather than debugged later.

Four things have to be chosen together: how tool versions are pinned, which local Kubernetes is
used, where the database for day-to-day development comes from, and what a developer types.

## Decision drivers

1. The same versions on every laptop and in CI, from one file.
2. The local cluster behaves like production k3s, including its bundled ingress and registry
   handling, and can run in CI.
3. The inner loop (edit, test, reload) stays fast and needs no cluster.
4. One idiomatic entry point for an Elixir project; nothing a contributor has to learn twice.

## Considered options

For versions: **asdf `.tool-versions`**, Homebrew, mise, a devcontainer.
For the local cluster: **k3d**, kind, minikube, Kubernetes in Docker Desktop.
For the entry point: **Mix aliases and tasks**, a Makefile, shell scripts in `bin/`.

## Decision outcome

- **asdf pins every versioned tool** in `.tool-versions`: Erlang, Elixir, kubectl, k3d and Helm.
  CI reads the same file (`erlef/setup-beam` with `version-file`). Docker is the one prerequisite
  installed by hand.
- **k3d is the local cluster.** It runs real k3s in containers, with the k3s image pinned in a k3d
  config file, a local registry, and load-balancer port mapping, and it runs in GitHub Actions.
- **The fast loop and the test suite use PostgreSQL from `docker-compose.yml`**, as in
  `ehos-contract`. The cluster is for proving the distribution, not for every test run.
- **Mix is the only entry point.** Workflows are aliases (`mix setup`, `mix check`,
  `mix precommit`) and tasks under the `ehos.` prefix (`mix ehos.doctor`, `mix ehos.cluster`),
  written in Elixir and tested with ExUnit.

### Consequences

- Good, because a version bump is a one-line change to `.tool-versions` that CI picks up, and
  Renovate can propose it.
- Good, because what runs locally is the k3s that runs on a client's server: the same Traefik, the
  same defaults, the same surprises.
- Good, because `mix help` lists every workflow, and tasks are tested like the rest of the code.
- Bad, because asdf compiles Erlang from source on first install, which takes several minutes.
- Bad, because cluster tasks shell out to `docker`, `k3d`, `helm` and `kubectl`. That is wrapped in
  one command-runner behaviour so the logic is testable without them.
- Bad, because k3d needs Docker, and Docker Desktop's licence terms apply to larger companies;
  alternatives such as OrbStack or Colima work because k3d only needs a Docker API.
- Neutral: a devcontainer can be added later on top of the same `.tool-versions`; it is not needed
  to get consistency.

### Confirmation

- CI installs its toolchain from `.tool-versions` and nothing else.
- `mix ehos.doctor` fails, with the fix printed, when an installed version differs from the file or
  Docker is not running.
- Stage 3 closes only when `mix ehos.cluster up` brings up EHOS on k3d in CI
  ([evidence](../evidence/stage-3.md)).

## Pros and cons of the options

### Versions

- **asdf** — Good: one file for every tool, read by setup-beam, already used by the team. Bad:
  compiles Erlang.
- **Homebrew** — Good: familiar on macOS. Bad: no version pinning, macOS only.
- **mise** — Good: faster, reads `.tool-versions` too. Neutral: a valid swap later with no file
  change; not chosen because the team already uses asdf.
- **devcontainer** — Good: fully reproducible. Bad: k3d inside a container means Docker in Docker,
  and it slows the inner loop.

### Local cluster

- **k3d** — Good: real k3s, registry and port mapping built in, config file, CI-friendly.
- **kind** — Good: widely used for testing controllers. Bad: upstream Kubernetes, not k3s, so
  ingress, storage and defaults differ from production.
- **minikube** — Bad: heavier, VM-oriented, not the production distribution.
- **Docker Desktop Kubernetes** — Bad: version not pinnable, not available in CI.

### Entry point

- **Mix aliases and tasks** — Good: the Elixir convention (`mix setup` is generated by Phoenix),
  testable, discoverable with `mix help`.
- **Makefile** — Good: common in polyglot repositories. Bad: a second language for a Mix project,
  untested, shell quirks differ between macOS and Linux.
- **Shell scripts** — Bad: the same problems, plus no discovery.

## More information

Revisit if the team moves to mise or Nix, or if CI needs a cluster k3d cannot provide.
