---
status: proposed
date: 2026-09-24
decision-makers: [Emil]
---

# D-30 · The distribution chart installs CRDs as templates, expects CloudNativePG, and migrates in an init container that waits for the database

Supersedes [D-29](0029-distribution-chart.md). The definitions and the database carry over
unchanged; what changes is how the migrations wait for a database that is not ready yet.

## Context and problem statement

[D-29](0029-distribution-chart.md) settled three choices in the distribution chart
(`deploy/charts/ehos`): the custom resource definitions go in `templates/`, kept on uninstall;
CloudNativePG is a prerequisite release; migrations run in an init container (`bin/migrate`). It
said that until the database accepts connections the init container fails and the kubelet restarts
it with back-off, "so no hand-written wait is needed".

That turned out wrong in practice. A new CloudNativePG cluster takes a minute or two to accept
connections, and the kubelet's back-off doubles from 10 seconds to a ceiling of five minutes. By
the time the database answered, the init container was often waiting out a long back-off, and the
governance plane came up minutes after it could have. PR #11 therefore made `bin/migrate` wait on
its own (`Ehos.Release.migrate/0`), and the code has not matched the accepted record since. The
Stage 3 evidence carries this as an open deviation.

## Decision drivers

1. The governance plane serves as soon as its database can be migrated, not a back-off interval
   later.
2. A database that never comes up still fails visibly, and the kubelet stays the mechanism that
   retries a failed pod: no process waits forever.
3. `helm install --wait` and GitOps tools install the chart unchanged, as under D-29.
4. Standard mechanisms, and no second image or tool in the pod.

## Considered options

1. **The kubelet's back-off only** (D-29 as written).
2. **A bounded wait in `bin/migrate`**, then fail and leave the rest to the kubelet.
3. **An unbounded wait in `bin/migrate`.**
4. **A separate init container that waits** (`pg_isready` in a loop, from a PostgreSQL image)
   before the one that migrates.

## Decision outcome

The definitions and the database are decided exactly as in [D-29](0029-distribution-chart.md):

- **Definitions in `templates/`, behind `crds.enabled`, each annotated
  `helm.sh/resource-policy: keep`**, generated from `Ehos.Cluster` (`mix ehos.gen.crds`).
- **CloudNativePG is a prerequisite release, not a subchart**; the chart creates a `Cluster` for
  the governance database by default and reads its `-app` secret, or takes the name of a secret
  holding a URL.

Chosen for the migrations: **"A bounded wait in `bin/migrate`"**. The init container still runs
`bin/migrate` with the governance pod's image and settings, and migrations still take a PostgreSQL
advisory lock (`migration_lock: :pg_advisory_lock`) so that replicas starting together migrate
once. Before migrating, `bin/migrate` checks every two seconds that the database answers
`SELECT 1`, each check bounded as a whole to one second, for at most 60 attempts: three minutes.
It logs why it is still waiting, migrates as soon as the database answers, and when it never does,
exits with the last reason, after which the kubelet's back-off applies as before.

### Consequences

- Good, because on a fresh install the governance plane starts within about two seconds of its
  database accepting connections, instead of after a back-off of up to five minutes.
- Good, because the init container's log says what it is waiting for ("waiting, not ready yet:
  …"), where before it showed only a crash per attempt.
- Good, because the wait uses the readiness check the governance plane already has
  (`Ehos.Health.Database`), so it tests the same thing the pod's readiness does.
- Bad, because the three minutes are a guess about CloudNativePG, not a contract. A slower cluster
  exceeds it; then the init container fails once and the kubelet retries it, as under D-29, so the
  cost is a delay, not a failed install.
- Bad, because there is now a timing loop to maintain. Its bound was wrong once (PR #11: queue time
  before the query's timeout made "three minutes" about nine) and is now bounded as a whole and
  tested.
- Neutral: everything D-29 recorded about the definitions and the database, good and bad, still
  holds: definitions tied to one release, two install steps, a failed migration that restarts
  rather than rolls back.

### Confirmation

- `test/ehos/release_test.exs`: the wait returns as soon as the check succeeds, and gives up with
  the check's last reason after its attempts.
- helm-unittest (`mix ehos.chart.check`), as under D-29: the definitions carry
  `helm.sh/resource-policy: keep` and disappear with `crds.enabled=false`; the init container runs
  `bin/migrate` with the server's `DATABASE_URL`; with CloudNativePG on, that URL comes from the
  `-app` secret.
- CI's Cluster job: `mix ehos.cluster up` installs CloudNativePG and then EHOS with `--wait` into a
  fresh cluster, where the init container starts before the database accepts connections, and the
  page answers through the Ingress.

## Pros and cons of the options

The options for the definitions and the database are in [D-29](0029-distribution-chart.md).

### The kubelet's back-off only

- Good, because there is nothing to write.
- Bad, because the back-off grows while the database comes up, so the pod starts up to five minutes
  late, as seen while building Stage 3 (PR #11).
- Bad, because each attempt is a crash in the logs, which reads as a fault.

### A bounded wait in `bin/migrate`

- Good, because it starts as soon as the database is ready, in the same container and image.
- Good, because it still ends, so the kubelet keeps retrying a database that stays down.
- Bad, because the bound has to be chosen and kept honest.

### An unbounded wait in `bin/migrate`

- Good, because no bound to choose.
- Bad, because a database that never comes up leaves a pod waiting silently in `Init:0/1` forever,
  with no restart count or failure to alert on.

### A separate init container that waits

- Good, because a common Kubernetes pattern.
- Bad, because it needs a second image with `pg_isready`, pinned and scanned, and its own TLS
  settings for the database, only to repeat a check the release already has.
- Bad, because "the server accepts connections" is weaker than "our repository can query it" with
  our credentials and TLS settings, which is what migrating needs.

## More information

Revisit under the same conditions as D-29: when EHOS installs its platform components through its
own operator ([D-14](../ADR.md#d-14)), or when a migration becomes long enough that running it on
every pod start matters.
