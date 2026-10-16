---
status: superseded by D-30
date: 2026-09-23
decision-makers: [Emil]
---

# D-29 · The distribution chart installs CRDs as templates, expects CloudNativePG, and migrates in an init container

Superseded by [D-30](0030-distribution-chart-waits-and-encrypts.md).

## Context and problem statement

[ARCHITECTURE.md §5.8](../architecture/ARCHITECTURE-legacy.md#58-where-it-physically-runs) makes the EHOS distribution
one versioned package: the definitions of EHOS's cluster objects, the governance plane, the operator
and the data services, installed once and upgraded by EHOS version. Stage 3 builds that package as
a Helm chart (`deploy/charts/ehos`). Three choices in it are costly to reverse once an installation
exists, and Helm's documentation does not settle any of them:

1. Where the custom resource definitions of [D-28](0028-cluster-api.md) go. Helm installs what is in
   a chart's `crds/` directory once and then never upgrades or deletes it, and a `v1alpha1` schema
   will change.
2. Where the governance database comes from. The governance plane keeps its data in PostgreSQL
   (`Ehos.Repo`); in a cluster, CloudNativePG is the standard operator for it. The question is
   whether the chart ships CloudNativePG or expects it.
3. When migrations run. The governance plane cannot serve before its schema exists, and later
   stages run more than one replica.

## Decision drivers

1. `helm upgrade` to a new EHOS version must bring its object definitions with it; a schema change
   that silently does not arrive is worse than a failure.
2. Uninstalling the release must never delete EHOS objects, which deleting their definitions does.
3. One installation per cluster must not collide with what the cluster already runs: a client may
   already operate CloudNativePG.
4. `helm install --wait` and GitOps tools (Argo CD, Flux) must both install the chart unchanged.
5. Standard, documented mechanisms rather than anything EHOS-specific.

## Considered options

- **Definitions:** in `crds/`; in `templates/` behind a switch, kept on uninstall; a separate chart.
- **Database:** CloudNativePG as a subchart; CloudNativePG as a prerequisite release, with the chart
  creating only a `Cluster`; an external database only.
- **Migrations:** a Helm hook Job; an init container in the governance pod; at application start.

## Decision outcome

- **Definitions in `templates/`, behind `crds.enabled`, each annotated
  `helm.sh/resource-policy: keep`**, as cert-manager and CloudNativePG's own chart do. An upgrade
  applies the new schema; an uninstall leaves the definitions, and so every EHOS object, in place.
  The manifests are generated from `Ehos.Cluster` (`mix ehos.gen.crds`) into `files/crds/` and
  rendered from there.
- **CloudNativePG is a prerequisite release, not a subchart.** The chart creates a CloudNativePG
  `Cluster` for the governance database (on by default) and reads its generated `-app` secret for
  the connection URL; with it off, the chart takes the name of any secret holding a URL. A subchart
  does not work: Helm resolves every kind in a release against the API server before creating
  anything, so a `Cluster` in the same release as the operator that defines `Cluster` fails on first
  install. It would also install a second cluster-wide CloudNativePG operator where a client runs
  one already.
- **Migrations run in an init container** (`bin/migrate`) of the governance pod, with the same
  image and settings as the container that serves. Until the database accepts connections the init
  container fails, and the kubelet restarts it with back-off, so no hand-written wait is needed.
  Migrations take a PostgreSQL advisory lock (`migration_lock: :pg_advisory_lock`), so several
  replicas starting together migrate once and the others wait.

### Consequences

- Good, because a new EHOS version's schema reaches the cluster on `helm upgrade`, like everything
  else in the release.
- Good, because the chart needs nothing beyond `helm install --wait`, and GitOps tools apply it as
  plain resources: no hooks to translate.
- Good, because the database is managed by the operator the Kubernetes world uses for PostgreSQL,
  with its failover and backups available as later stages need them.
- Bad, because the definitions are cluster-wide objects owned by a namespaced release: two releases
  of the chart in one cluster would contend for them. Mitigated: Helm refuses to take over an object
  another release owns, so a second release fails at install rather than changing the first one's
  definitions; and the chart installs only into `ehos-system`.
- Bad, because installing EHOS takes two steps: CloudNativePG first, then EHOS. `mix ehos.cluster up`
  does both locally; an installation guide has to say so.
- Bad, because a pod whose migration fails keeps restarting its init container rather than failing
  a release. The failure is visible (`kubectl get pods`, the init container's log) but nothing
  rolls back; the previous replica set keeps serving during a rolling update.
- Neutral: a `keep`-annotated definition outlives the release, so removing EHOS completely means
  deleting its definitions by hand, deliberately.

### Confirmation

- helm-unittest (`mix ehos.chart.check`): the definitions carry `helm.sh/resource-policy: keep` and
  disappear with `crds.enabled=false`; the governance pod's init container runs `bin/migrate` with
  the same `DATABASE_URL` as the server; with CloudNativePG on, `DATABASE_URL` comes from the
  `Cluster`'s `-app` secret.
- In CI's cluster job (Stage 3, steps 8 and 9): `mix ehos.cluster up` installs CloudNativePG and
  then EHOS with `--wait` into a fresh k3s cluster, and the page answers through the Ingress, which
  it cannot do unless migrations ran.

## Pros and cons of the options

### Definitions

- **`crds/`** — Good: Helm installs them before anything else. Bad: never upgraded, never deleted;
  every schema change needs a manual `kubectl apply`.
- **`templates/`, kept** — Good: upgraded with the release; survive uninstall. Bad: cluster-wide
  objects tied to one release.
- **A separate chart** — Good: the definitions' lifecycle is explicit. Bad: two charts to version
  and install for what is one product, before anyone needs that split.

### Database

- **Subchart** — Good: one command. Bad: fails on first install for the reason above; a second
  operator in clusters that have one.
- **Prerequisite release** — Good: works with `--wait`; coexists with an existing CloudNativePG.
  Bad: two install steps.
- **External database only** — Good: nothing to operate in the cluster. Bad: every installation,
  including the local one, has to bring its own PostgreSQL.

### Migrations

- **Helm hook Job** — Good: runs once per release. Bad: a `pre-install` hook runs before the
  release's `Cluster` exists, so it cannot reach the database; a `post-install` hook waits for pods
  that are not ready until migrations ran, which deadlocks `--wait`; GitOps tools each translate
  hooks differently.
- **Init container** — Good: ordered by the kubelet, retried for free, identical everywhere. Bad:
  runs on every pod start, not once; harmless because migrating an up-to-date database does nothing
  and the advisory lock serialises concurrent starts.
- **At application start** — Good: no extra container. Bad: a serving process that also changes
  the schema, and a readiness probe that has to know about migrations.

## More information

Revisit when EHOS installs its platform components through its own operator
([D-14](../ADR.md#d-14), ARCHITECTURE.md §5.8: "only a minimal bootstrap need be installed that
way"), or when a migration becomes long enough that running it in every pod start matters.
