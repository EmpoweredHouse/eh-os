---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-30 · The distribution chart installs CRDs as templates, expects CloudNativePG, migrates once the database answers, and reaches it encrypted unless told otherwise

Supersedes [D-29](0029-distribution-chart.md). The definitions and the database carry over
unchanged. Two things change: how migrations wait for a database that is not ready yet, and
whether an external database may be reached unencrypted without anyone asking for it.

## Context and problem statement

[D-29](0029-distribution-chart.md) settled three choices in the distribution chart
(`deploy/charts/ehos`): the custom resource definitions go in `templates/`, kept on uninstall;
CloudNativePG is a prerequisite release; migrations run in an init container (`bin/migrate`). Two
gaps in it were carried out of Stage 3 as open deviations in
[the evidence](../evidence/stage-3.md#deviations).

**The wait.** D-29 said that until the database accepts connections the init container fails and
the kubelet restarts it with back-off, "so no hand-written wait is needed". That turned out wrong in
practice. A new CloudNativePG cluster takes a minute or two to accept connections, and the kubelet's
back-off doubles from 10 seconds to a ceiling of five minutes. By the time the database answered,
the init container was often waiting out a long back-off, and the governance plane came up minutes
after it could have. PR #11 made `bin/migrate` wait on its own (`Ehos.Release.migrate/0`), and the
code has not matched the accepted record since.

**Encryption.** With CloudNativePG, the chart mounts the CA CloudNativePG creates and the governance
plane verifies the server against it. With an external database, D-29 was silent, and the code
encrypted only when the installer named a secret with a CA certificate
(`governance.database.caSecretName`). Leaving that key out, by mistake or by not knowing about it,
sent the database's password and every governance record in the clear, and nothing said so.

## Decision drivers

1. The governance plane holds who may do what (D-24): its database connection is encrypted and
   authenticated unless someone decides, visibly, that it need not be.
2. The governance plane serves as soon as its database can be migrated, not a back-off interval
   later.
3. A database that never comes up still fails visibly, and the kubelet stays the mechanism that
   retries a failed pod: no process waits forever.
4. `helm install --wait` and GitOps tools install the chart unchanged, as under D-29.
5. Standard mechanisms, and no second image or tool in the pod.

## Considered options

**Waiting for the database:**

1. The kubelet's back-off only (D-29 as written).
2. A bounded wait in `bin/migrate`, then fail and leave the rest to the kubelet.
3. An unbounded wait in `bin/migrate`.
4. A separate init container that waits (`pg_isready` in a loop, from a PostgreSQL image) before
   the one that migrates.

**Encrypting an external database's connection:**

1. Encrypt only with a named CA; otherwise unencrypted (as built in Stage 3).
2. Require a named CA for every external database.
3. Encrypt and verify by default, against the named CA or the image's trust store, with an explicit
   opt-out.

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

Chosen for encryption: **"Encrypt and verify by default, with an explicit opt-out"**. The
connection is always TLS with the server's certificate and host name verified (Postgrex's
`verify: :verify_peer` and host name check):

- with CloudNativePG, against the CA CloudNativePG creates, as before;
- with an external database and `governance.database.caSecretName`, against that CA, as before;
- with an external database and no CA, against the trust store of public CAs in the image
  (`ca-certificates`), which covers a managed database whose certificate chains to one;
- only `governance.database.tls: false` connects unencrypted, and only for an external database
  with no CA named: the chart refuses it with CloudNativePG, and together with `caSecretName`,
  because each pair asks for two contradictory things.

The chart passes the choice to the release as `DATABASE_TLS=disable` and `DATABASE_CA_CERT_FILE`;
`Ehos.Repo.TLS` turns them into the repository's `:ssl` option and refuses any other value of
`DATABASE_TLS`.

### Consequences

- Good, because a missing setting can no longer send the governance data in the clear: a server
  without TLS is refused ("ssl not available" in the log, the pod never ready), and the only way to
  reach it is a value that says what it does.
- Good, because a managed database with a publicly trusted certificate needs no CA secret at all.
- Good, because on a fresh install the governance plane starts within about two seconds of its
  database accepting connections, instead of after a back-off of up to five minutes, and the init
  container's log says what it is waiting for.
- Good, because the wait uses the readiness check the governance plane already has
  (`Ehos.Health.Database`), so it tests the same thing the pod's readiness does, including TLS.
- Bad, because it changes 0.1.0's behaviour: an installation with an external database, no CA and
  no TLS stops connecting on upgrade. Mitigated: the failure names its cause, the fix is one value,
  and the changelog says so. No such installation is known to exist.
- Bad, because a provider whose certificates come from its own CA (Amazon RDS, Cloud SQL, Supabase)
  still needs that CA in `caSecretName`; without it, the pod fails verification rather than
  connecting. That is the intended failure, but it is a step the installer must know about; the
  chart's README names these cases.
- Bad, because the image's trust store is only as current as the image: a CA added after it was
  built is unknown until the next image. `.github/renovate.json5` proposes base image updates,
  and so trust store updates, once the Renovate GitHub App is installed, which is still open.
- Bad, because the three minutes of the wait are a guess about CloudNativePG, not a contract. A
  slower cluster exceeds it; then the init container fails once and the kubelet retries it, as
  under D-29, so the cost is a delay, not a failed install.
- Bad, because there is now a timing loop to maintain. Its bound was wrong once (PR #11: queue time
  before the query's timeout made "three minutes" about nine) and is now bounded as a whole and
  tested.
- Neutral: everything D-29 recorded about the definitions and the database, good and bad, still
  holds: definitions tied to one release, two install steps, a failed migration that restarts
  rather than rolls back.

### Confirmation

- `test/ehos/repo/tls_test.exs`: no settings means the trust store, a CA file means that CA,
  `disable` means unencrypted, and `disable` with a CA file or an unknown value is refused.
- `test/ehos/release_test.exs`: the wait returns as soon as the check succeeds, and gives up with
  the check's last reason after its attempts.
- helm-unittest (`mix ehos.chart.check`): an external database without a CA gets neither a CA file
  nor the opt-out; `tls: false` sets `DATABASE_TLS=disable` for migrations and server alike; the
  chart refuses `tls: false` with CloudNativePG and with `caSecretName`; and, as under D-29, the
  definitions carry `helm.sh/resource-policy: keep`, the init container runs `bin/migrate` with the
  server's `DATABASE_URL`, and with CloudNativePG that URL and the CA come from its secrets.
- CI's Image job: the image started against the compose PostgreSQL, which offers no TLS, logs
  "ssl not available" without the opt-out, and migrates and serves with it.
- CI's Cluster job: `mix ehos.cluster up` installs CloudNativePG and then EHOS with `--wait` into a
  fresh cluster, where the init container starts before the database accepts connections, and the
  page answers through the Ingress over the verified connection.
- Not yet confirmed by a test: verification against the image's trust store with a real managed
  database. Nothing in CI has a publicly trusted PostgreSQL to connect to; the path is Postgrex's
  own `ssl: true` default.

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

### Encrypt only with a named CA

- Good, because it connects to anything, including a PostgreSQL with TLS switched off.
- Bad, because the unsafe outcome is the one a forgotten key produces, and nothing reports it.

### Require a named CA for every external database

- Good, because every connection is verified against a CA someone chose on purpose.
- Bad, because managed databases with publicly trusted certificates need a secret holding a CA the
  image already trusts.
- Bad, because a PostgreSQL without TLS, on a private network by the installer's decision, cannot
  be used at all.

### Encrypt and verify by default, with an explicit opt-out

- Good, because the safe outcome needs no setting and the unsafe one needs a setting that says so.
- Good, because public-CA databases work without a secret, and private CAs work as before.
- Bad, because it is a breaking change to 0.1.0 for anyone relying on the old silent fallback.

## More information

Revisit the wait under the same conditions as D-29: when EHOS installs its platform components
through its own operator ([D-14](../ADR.md#d-14)), or when a migration becomes long enough that
running it on every pod start matters. Revisit encryption if EHOS starts authenticating to its
database with client certificates, which would make the CA and the client identity one setting.
