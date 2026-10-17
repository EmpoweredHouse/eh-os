---
status: accepted
date: 2026-10-07
decision-makers: [Emil]
consulted: []
---

# D-78 · The EHOS image is published for amd64 and arm64 under one digest, each built natively on its own architecture

## Context and problem statement

CI publishes the EHOS image to GHCR for `linux/amd64` alone: the Image and Publish jobs in
`.github/workflows/ci.yml` build on `ubuntu-24.04` and name no platform. Every component EHOS
installs beside it is already published for both architectures. Checked on 7 October 2026 with
`docker buildx imagetools inspect`, the digests the repository pins are OCI indexes holding
`linux/amd64` and `linux/arm64`: the Elixir builder and the Debian runner images in the
`Dockerfile`, CloudNativePG's PostgreSQL and the unavailable page's nginx in the chart's values,
and `rancher/k3s:v1.36.4-k3s1`.

Two things make the gap matter now. Stage 10's first server is an Ampere A1 machine in Oracle
Cloud's Always Free tier ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)),
which is arm64 only, so the published image cannot run there at all. And developers on Apple
silicon already run an arm64 image: `mix ehos.cluster deploy` builds with plain `docker build`, so
the local cluster gets the host's architecture, which is not the one CI tests and publishes.

The image is identified by digest everywhere ([ARCHITECTURE.md §5.5](../architecture/platform/releases-and-compatibility.md),
[D-28](0028-cluster-api.md), [D-53](0053-stage-5-deploys-to-production-without-a-trial.md)), so how
two architectures share one identity has to be decided, not left to the build tool's defaults.

## Decision drivers

1. **One version, one digest.** An installation records and pins one digest per EHOS version,
   whatever its servers' architecture.
2. **What is published was built, scanned and started.** Each architecture's image is scanned, and
   each role starts alone from it, before it is pushed, as the amd64 image is today (#188).
3. **A native build.** `bcrypt_elixir` compiles C, and Erlang's JIT differs by architecture; a build
   or a start under emulation proves less than one on the real thing.
4. CI's time and cost stay reasonable for a private repository.

## Considered options

1. **Both architectures, each built natively on its own runner, merged into one OCI index.**
2. **Both architectures, built on one amd64 runner, arm64 under QEMU emulation.**
3. **amd64 only**, with arm64 servers ruled out.
4. **Separate images or tags per architecture** (`ehos:…-arm64`), with no index.

## Decision outcome

Chosen option: **"Both, built natively and merged into one index"**, because it gives one digest
per version with every architecture's image built, scanned and started on that architecture.

- **The build.** The Image job runs once per architecture, on `ubuntu-24.04` and on
  `ubuntu-24.04-arm`, GitHub's standard arm64 runner, available to private repositories since
  29 January 2026 (two vCPUs there). Each leg builds, starts each role alone, and scans its image,
  exactly what the job does today.
- **The publication.** On `main`, Publish does the same per architecture and pushes each image by
  digest only, then one more job joins them with `docker buildx imagetools create` into an OCI index
  tagged as today (`sha-…`, `main`). Each platform's image carries its own SBOM and provenance.
- **The digest EHOS records is the index's.** The chart's `image.digest`, an `EhosDeployment`'s
  image and every record that names the EHOS image name the index. An index is content-addressed
  and lists each platform's manifest by digest, so pinning it pins both images; the container
  runtime picks the one matching the node.
- **The Cluster job stays on amd64.** The cluster tests run once, on the amd64 runner; arm64's
  evidence at the level of the cluster is Stage 10's installation, until the arm64 runner has the
  memory the Cluster job needs, when it may be run there as well.
- **Applications EHOS deploys are not bound by this.** The template's CI and `ehos-ledger`'s follow
  the same pattern so that they can run on an arm64 installation, but a client's image for one
  architecture is a client's choice, and the operator does not check it (a pod for the wrong
  architecture fails to start and the deployment fails, as any image that does not start).

### Consequences

- Good, because Stage 10 can run on Oracle's free arm64 server, and later on Hetzner's CAX or AWS's
  Graviton machines, which cost less than their amd64 equivalents.
- Good, because the architecture developers on Apple silicon run locally is built, started and
  scanned in CI.
- Bad, because the arm64 leg builds on two vCPUs, so the Image job's wall-clock time grows to the
  slower leg's. Mitigation: the legs run in parallel and share the GHA cache per architecture.
- Bad, because publishing becomes three jobs (two pushes and a merge) instead of one, and a failure
  between them leaves an image pushed by digest with no tag. Mitigation: only the merge job tags,
  so such an image is reachable by no tag, nothing records its digest, and the next run on `main`
  publishes a complete index. GHCR keeps untagged versions until they are deleted, so removing
  them is a follow-up if they accumulate.
- Bad, because the Cluster job tests one architecture. Mitigation: Stage 10's installation runs the
  arm64 image end to end, and the role checks run natively on both.
- Neutral: a digest someone copies from a single platform's manifest, rather than the index, still
  pins a valid image, for one architecture. The publish summary prints the index's digest only.

### Confirmation

- CI's merge job fails unless the index it creates lists exactly `linux/amd64` and `linux/arm64`
  (read back with `docker buildx imagetools inspect`).
- Each architecture's leg runs "Each role starts alone" and the scan on its own runner, and fails
  the build as the amd64 job does today.
- Stage 10's installation runs the published index on an arm64 node, and its evidence records the
  index digest and the platform the node pulled.

## Pros and cons of the options

### Native per architecture, one index

- Good, because every check runs on the architecture it is about.
- Good, because it is the pattern Docker documents for multi-platform builds across runners
  ("Distribute build across multiple runners").
- Bad, because it is the most CI configuration of the options.

### One runner, arm64 under QEMU

- Good, because it is one job and one `platforms:` line.
- Bad, because compiling Erlang dependencies and C under emulation is many times slower, often tens
  of minutes for an Elixir release.
- Bad, because a role started under emulation does not prove it starts on arm64 hardware with the
  native JIT, which fails driver 3.

### amd64 only

- Good, because nothing changes.
- Bad, because the free server Stage 10 was chosen for cannot run EHOS, and neither can any arm64
  server a client might choose for cost.

### Separate tags per architecture

- Good, because each image is simple to build and reason about.
- Bad, because a version then has two digests, so every record that pins EHOS's image must know the
  node's architecture first. It fails driver 1.

## More information

- Decided with the user in conversation on 7 October 2026, before the stage's issues were opened;
  the stage's step 1 issue cites it.
- GitHub changelog, "arm64 standard runners are now available in private repositories",
  29 January 2026.
- Docker, "Multi-platform builds", the section on distributing a build across multiple runners.
- Revisit if the arm64 leg's time becomes the bottleneck of CI, or if an installation needs a third
  architecture.
