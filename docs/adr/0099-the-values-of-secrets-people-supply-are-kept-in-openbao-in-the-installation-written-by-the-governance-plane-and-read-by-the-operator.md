---
status: accepted
date: 2026-10-13
decision-makers: [Emil]
consulted: [OpenBao 2.7.1's changelog and documentation; openbao-helm 0.30.3; the measurement on the local cluster (#469)]
---

# D-99 · The values of the secrets people supply are kept in OpenBao in the installation, unsealed with a key the chart keeps; the governance plane only writes them, the operator only reads them and puts the versions a deployment resolved into a Secret in its namespace

*Amended by [D-213](0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md) (accepted, 15 December 2026, not built yet):* OpenBao also holds
signing keys in its transit engine, which an application asks to sign and never reads. A running
workload that declares a signing key reaches OpenBao, against driver 2, through a service account of
its own and a network rule that admits only pods with the signing label. `ehos-admin` mounts the
transit engine, writes one static policy and one Kubernetes auth role for those service accounts,
and imports a key made outside OpenBao. The operator's role gains `create` and `update` on
`transit/keys/+`, for an `ed25519` key that cannot be exported, and nothing on a key's
configuration, export, backup or rotation; it still writes no policy and no role.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* OpenBao holds the values of secrets and nothing else: the `database` and `ehos-operator` mounts, and what D-116 and D-167 added to the three policies, are taken out before they are released.

*Amended by [D-167](0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md) (accepted, 12 November 2026):* OpenBao also mounts `ehos-operator`, a KV version 2 mount of the operator's own, where it creates and reads each instance's managing role's password and never replaces one; the installation administrator may write there and never reads.

*Amended by [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (accepted, 17 October 2026):* OpenBao also mounts its `database` secrets engine. The governance plane may issue, renew and revoke a session's credential (`database/creds/*`, `sys/leases/renew`, `sys/leases/revoke`), and so handles that credential once on its way to the person; it still reads no value a person supplied; the operator writes the engine's connections and roles; and a person gets, through EHOS, a credential OpenBao issued.

*Amended by [D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md) (accepted, 15 October
2026):* driver 4 reads "The part facing the world reads no value, and no interface returns one; the
part that reads opens no port"; the first consequence says the governance plane has no role that
reads a value and no interface that returns one; and a compromised governance plane can deploy a
workload that is given a value, so it reaches values as it reaches a workload's database, and EHOS's
own record does not show it: it is not contained for them (#508).

*Amended by [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md) (accepted, 17 October 2026):* OpenBao's audit lands in the log store, where the governance plane can add lines and push the oldest out, and deleting a value removes every earlier version.

Amends [D-56](0056-what-a-workload-is-given-at-start.md): a workload is also given the secrets it
declares ("How a value reaches a workload").

## Context and problem statement

An application often needs a credential for a system outside the installation: an SMTP password, a
payment provider's key. [ARCHITECTURE §5.1](../architecture/operation/secrets.md) says
how such a secret behaves. `ehos.yaml` names it and may pin a version. It is scoped by organization,
environment, application and name, so production's `smtp_password` and an ephemeral environment's
are two secrets ([FM-23](../TESTING.md#environments-and-promotion)). Rotating it makes a new
version, and a workload pinned to the old one keeps running
([FM-25](../TESTING.md#environments-and-promotion)). Once set, no principal reads it back
([FM-24](../TESTING.md#environments-and-promotion)). EHOS keeps the name, the scope and a
reference; the value lives in a backend. Stage 5's plan worked out how a supplied secret resolves
in layers ("Secrets, thought through for Stage 8"). Nothing of it is built. The only secrets a
workload gets are those the operator generates
([D-56](0056-what-a-workload-is-given-at-start.md)).

On 13 October 2026 the user chose OpenBao, run by the chart, as the backend, with only the
governance plane writing values and only the operator reading them, each authenticated with its
Kubernetes service account. This record says how, and gives step 3 of
[Stage 8](../plans/stage-8-environments-and-promotion.md) the design it builds on. Three earlier
records constrain it:

- [D-55](0055-operator-realises-environments-and-deployments.md): the operator reads Secrets only
  in the namespaces it made, and admission confines its writes.
- [D-56](0056-what-a-workload-is-given-at-start.md): a secret value reaches a workload from a Secret
  in its namespace, never from the `EhosDeployment`, and nothing a workload is given needs the
  governance plane afterwards (P-7).
- [D-26](0026-one-image-two-roles.md) and ARCHITECTURE's "One image, two roles": the governance
  plane, the most exposed component, writes EHOS objects and nothing else.

OpenBao is the Linux Foundation's fork of HashiCorp Vault, an OpenSSF sandbox project, licensed
MPL-2.0. Its 2.7 line (2.7.0 on 23 September 2026, 2.7.1 on 1 October 2026) changed three things
this record depends on:

- the `file` storage backend is removed;
- the cloud seals (AWS, GCP, Azure, OCI KMS, PKCS#11) are no longer built in, only as plugins;
- audit devices can no longer be created through the API by default (since 2.3.2), only in the
  configuration file.

Since 2.4 it has a `static` seal, which unseals from a key the server reads, and declarative
self-initialisation, which creates mounts, policies and auth methods on first start and revokes its
root token.

## Decision drivers

1. **No value outside the backend and the workload's namespace.** Never in EHOS's database, its
   logs, an EHOS object or the audit record, and never readable back through EHOS (FM-24).
2. **A running workload never needs the backend.** Whatever it was given is in its namespace before
   it starts, as with the governance plane (P-7). A restarted pod still starts with OpenBao down.
3. **It starts on one server without a person**, after a reboot at night.
4. **The part facing the world cannot read a value**, and the part that reads opens no port.
5. **It fits a 6 GB server** beside the governance plane, the database and Stage 15's collector and
   store ([D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)).
6. **A standard, maintained component with an open licence**, pinned by digest like every image
   the chart runs.
7. **The seam stays replaceable** (ARCHITECTURE, "What must stay replaceable"): what EHOS stores is
   a reference, and a second backend changes the two clients, not the model.

## Considered options

The backend:

1. **OpenBao in the chart.**
2. **Kubernetes Secrets in `ehos-system` as the store**, written by the governance plane and copied
   by the operator.
3. **Values encrypted in EHOS's database**, with a key from a Secret.
4. **Only a cloud's secret manager**, reached through External Secrets Operator.

Within OpenBao, each choice below was made between the options in "Pros and cons": how it is
installed, its seal, its storage, how a value reaches a workload.

## Decision outcome

Chosen option: **"OpenBao in the chart"** (the user's choice, 13 October 2026). It is the only
option that keeps values out of EHOS's database and the cluster's `ehos-system` (driver 1), gives
versions and per-role policies without code of EHOS's own (drivers 4 and 6), and runs the same on a
laptop, a bare server and a cloud (driver 7).

### What the chart runs

- **OpenBao from its distroless image, pinned by digest**: `openbao-distroless` 2.7.1 when this was
  written. The digest is in `values.yaml` as for every image the chart runs. One replica in
  `ehos-system`, Pod Security `restricted`, read-only root filesystem and no capabilities; OpenBao
  has not locked memory since it forked, so it needs no `IPC_LOCK`. The UI is off.
- **The chart's own templates**, as for VictoriaLogs (D-94), not OpenBao's Helm chart as a
  dependency (see "Pros and cons").
- **Integrated storage (Raft), one node**, on a volume annotated `helm.sh/resource-policy: keep`, so
  an uninstall keeps the data. A reinstall finds it, and the seal key, which is kept too.
- **TLS on its listener**, with a certificate from a CA of its own that cert-manager issues, the way
  [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md) certifies the data
  resources. The governance plane and the operator verify it. A value never crosses the pod network
  in clear.
- **A network rule**: only the governance plane's server and the operator reach its port; it
  reaches only the API server, for token reviews, and DNS.
- **Its audit device in the configuration**, to standard output, where the collector takes it into
  EHOS's own tenant (D-94). OpenBao writes a hash of each value, never the value.
- **Memory**: a request of 64 MiB and a limit of 256 MiB, with Go's soft limit below it, as for
  the collector. Measured on the local cluster (#469), OpenBao 2.7.1 held 22 MiB idle, at most
  35 MiB under 2,000 writes and 2,000 reads in parallel, and 45 MiB just after a restart, settling
  at 38 MiB. Beside it the collector held 108 to 127 MiB and the store 29 MiB, and everything the
  installation runs before any application about 1 GiB, which leaves a 6 GB server most of its
  memory for applications.
- **A writable `/tmp`**, an `emptyDir`, since a snapshot is restored through a temporary file and the
  root filesystem is read-only.

### The seal, and what it protects

- **A static seal**: a 32-byte key, generated once by the chart into the Secret
  `<release>-openbao-seal`, kept on uninstall and read back on upgrade, as the store's password is.
  An installation may name its own Secret instead. OpenBao reads the key at start and unseals
  itself; no person is needed after a reboot. The key has an id, and a key rotation keeps the
  previous one beside the new one until OpenBao has rewrapped its root key.
- **It protects** OpenBao's data wherever the key is not: a snapshot in a backup, a copy of the
  volume alone.
- **It does not protect** against whoever holds the server's disk, root on the node, or the right to
  read Secrets in `ehos-system`. On k3s, Secrets are encrypted at rest
  ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)),
  but with a key on the same disk. That is the same protection EHOS's signing keys
  ([D-33](0033-credential-format-and-keys.md)) and the database's passwords have today. On one
  server, OpenBao adds scope, versions, policies and an audit trail; it is not a hardware root of
  trust.
- **A cloud's KMS** moves the root of trust to the cloud's identity of the machine, and makes a
  copy of the disk useless without it. Since 2.7 it is an OpenBao plugin, a binary beside the server
  that the chart would have to ship and admission would have to allow. It is not built in this
  stage; an installation that needs it gets its own record.
- **Backups keep the snapshot and the key apart.** A snapshot alone cannot be read; the key alone
  holds nothing.

### Set up once, by OpenBao itself

On its first start OpenBao initialises itself from the `initialize` stanzas in its configuration,
then revokes the root token it used. No person ever holds a root token, and no recovery keys exist.
It creates:

- the KV version 2 mount `ehos`, which keeps up to 1000 versions of a secret, so OpenBao drops no
  version a deployment still pins; step 3 decides when EHOS removes versions nothing uses;
- the Kubernetes auth method, which asks the API server to review the token it is shown. OpenBao's
  service account is bound a ClusterRole of the chart's that may only create TokenReviews, a new
  cluster-wide binding that lets it ask whether a token is valid and nothing else; Kubernetes'
  `system:auth-delegator` would also let it ask what any user may do;
- three roles, each bound to one service account in the release's namespace and to the audience
  `<release>-openbao`, with tokens that live 15 minutes:

| Role | Service account | May |
| --- | --- | --- |
| `ehos-governance` | the governance plane's | create and update values under `ehos/data/*`; delete a secret with all its versions under `ehos/metadata/*`. Never read |
| `ehos-operator` | the operator's | read values, any version, under `ehos/data/*`. Never write |
| `ehos-admin` | `<release>-openbao-admin`, which no pod runs as | take and restore snapshots; repair OpenBao's own configuration |

The governance plane's server and the operator each mount a second projected token for that
audience, so a token shown to OpenBao is not one the API server accepts, and the reverse. The
migrations' container gets none.

`ehos-admin` is the way in for backups and repairs. It may change OpenBao's policies, so it can give
itself any right, a value's reading included: it is as strong as a root token. A person who may
create a token for that account (`serviceaccounts/token` in `ehos-system`) can use it. A cluster's
administrator may also read the seal key and the volume, so it gives them nothing new; an account
granted that one right and nothing else would gain all of OpenBao, so no other account is given it.
Each use is in OpenBao's audit. No person reaches OpenBao through EHOS: the
console, the API and `ehosctl` have no operation that touches it.

Self-initialisation runs once. A later version of EHOS that changes a policy, a role or the mount
does it through `ehos-admin` in a step of its upgrade, decided in that version's record.

### Where a value lives

One installation is one organization, so the path starts below it:

- `ehos/data/environments/<environment>/<application>/<name>`: an environment's value;
- `ehos/data/templates/<template>/<application>/<name>`: a template's default
  ([Stage 8, step 1](../plans/stage-8-environments-and-promotion.md)).

A production environment has no template, so it only ever resolves its own value (FM-23). EHOS's
database keeps, per secret, its scope, its name, its versions with when each was set and by whom,
and the path. It never holds a value.

### How a value reaches a workload

- **The governance plane passes a value through once.** A person sets or rotates it in the console,
  `/api/v1` or `ehosctl` (step 3). The governance plane writes it to OpenBao and records the action
  without it. It keeps the value in no assign, log or row, and the request parameter is filtered
  from Phoenix's logs. This is the one write the governance plane makes outside EHOS objects; it
  cannot read what it wrote.
- **A deployment carries references, never values.** At deployment the governance plane resolves
  each name the workload declares: the environment's value, then its template's default, then
  nothing, which refuses the deployment and is recorded (as FM-28 refuses a need that cannot be
  bound). The `EhosDeployment` gets each name with the path and version it resolved to.
- **The operator reads the values and writes one Secret per resolution**, in the environment's
  namespace, immutable, named by a hash of the references. The workload gets each as an
  environment variable, the name in upper case (`smtp_password` becomes `SMTP_PASSWORD`), from that
  Secret. `ehos.yaml` v4 (step 3) refuses names that would collide with D-56's variables (`EHOS_`,
  `DATABASE_`, `PHX_`, `OTEL_`, `SECRET_KEY_BASE`). Once the workload has rolled, the operator
  removes the Secrets no workload refers to.
- **Pinning.** A secret pinned in `ehos.yaml` resolves to that version and keeps it through any
  rotation (FM-25). A rotation of an unpinned secret moves every active deployment that uses it to
  the new version, which rolls their workloads; the rotation records which.
- **D-56 is amended**, once this is accepted: a workload is also given the secrets it declares, as
  above.

### Consequences

- Good, because no value is in EHOS's database, an EHOS object or a log, and the governance plane,
  which faces the world, cannot read one (drivers 1 and 4).
- Good, because a running workload holds everything it needs in its namespace; with OpenBao down,
  it keeps serving and restarts (driver 2). Setting, rotating and deploying wait until it is back.
- Good, because OpenBao unseals and configures itself, so a reboot needs nobody (driver 3), and the
  root token never exists outside its first start.
- Good, because versions, policies and audit are OpenBao's, used as designed, not written by EHOS
  (driver 6).
- Bad, because the governance plane may now write somewhere other than EHOS objects. A compromised
  console could overwrite or delete a value, never read one. Mitigated by OpenBao's audit, EHOS's
  record of each action, and the versions: an overwritten value is a new version, the previous one
  still there. Deleting a secret removes every version, those deployments pin included, so FM-25
  holds against a console that is not compromised.
- Bad, because OpenBao's audit lines, in EHOS's own tenant of the log store, name each path read or
  written, and so each secret's application, environment and name, to whoever may read EHOS's own
  logs. The values are hashed with one key, so two equal values have equal hashes there.
- Bad, because the static seal protects backups, not the server (see above). Mitigated where a
  cloud's KMS exists, by a later record.
- Bad, because OpenBao's service account may create TokenReviews cluster-wide.
- Bad, because a third component with a volume on a small server, and one more backup to take.
- Bad, because the values sit in a Secret in the workload's namespace, as D-56's do: anything that
  may read Secrets there reads them. Only the operator may (D-55).
- Bad, because self-initialisation runs once: a change to OpenBao's configuration in a later EHOS
  version needs a step of its own.
- Neutral: OpenBao down is a failure mode no test names yet. This record proposes **FM-29** for
  `docs/TESTING.md`, under "Environments and promotion": *the secret backend is down; running
  workloads serve and restart; setting, rotating and deploying a workload that declares a secret
  wait or are refused with a clear message; nothing reads a value from anywhere else*.

### Confirmation

- The chart's tests: the image by digest; the keep policy on the volume and the seal key; the seal
  key read back on upgrade; the network rule; the three roles and their policies in the
  configuration; the audit device; the projected tokens' audience; the memory limit; a value that
  would break any of these refused.
- A cluster test: the governance plane's token writes a value and is refused reading it; the
  operator's reads it and is refused writing; neither may log in as the other's role.
- A cluster test: OpenBao's pod deleted comes back unsealed, holding what it held.
- FM-29, once added: OpenBao stopped, a running workload keeps serving and restarts.
- Step 3: FM-23, FM-24, FM-25, and a deployment refused for a name that does not resolve.
- The memory limit from the measurement on #469; Stage 8's closing test on a server confirms it.

## Pros and cons of the options

### OpenBao in the chart

- Good, because it has versioned values (KV version 2), policies per role, Kubernetes
  authentication and an audit device, all as used elsewhere.
- Good, because it is MPL-2.0, released every few weeks, and governed in the open (OpenSSF).
- Bad, because it is one more stateful component, with a seal key and a backup.

### Kubernetes Secrets in `ehos-system` as the store

- Good, because nothing new runs.
- Bad, because the governance plane would need the right to write Secrets in `ehos-system`, where
  the signing keys and the database's passwords are, against D-26's boundary.
- Bad, because versions, pinning and audit would be EHOS's own code, and anyone who may read
  Secrets there reads every value of every environment.

### Values encrypted in EHOS's database

- Good, because the database is already backed up with everything else (#249, when it is).
- Bad, because the governance plane holds the key, so it can read every value, against FM-24 and
  ARCHITECTURE §5.1 ("Neither EHOS nor the image holds the value").
- Bad, because the encryption, versions and rotation would be EHOS's own code.

### Only a cloud's secret manager

- Good, because the cloud keeps the values, their versions and the root of trust.
- Bad, because a bare server or a laptop has none, and each cloud's differs. It stays open for
  EHOS's own secrets (#255), and as a second backend behind the same references.

### Installing it: the chart's own templates, against OpenBao's Helm chart as a dependency

- The chart's own templates: good, because they follow the chart's conventions (images by digest,
  security contexts, network rules, keep policies, tests) as VictoriaLogs does, and hold exactly
  what EHOS uses. Bad, because EHOS maintains about a hundred lines of templates.
- OpenBao's Helm chart (0.30.3): good, because it is maintained upstream. Bad, because it would be
  the chart's first dependency; its update strategy is `OnDelete`, so an upgrade waits for a person
  to delete the pod; its injector still ships HashiCorp's `vault-k8s` image; and its configuration
  is raw HCL in values, so the chart's tests could not hold it.

### The seal: static, against Shamir and a cloud's KMS

- Static: good, because it unseals without a person and lets OpenBao initialise itself. Bad, because
  the key is a Secret on the same server (see above).
- Shamir, the default: good, because the key is never on the server. Bad, because every restart
  needs a person with key shares before anything can be set, rotated or deployed, and
  self-initialisation needs an auto-unseal seal, so the first setup would be a person's too.
- A cloud's KMS: good, because a copy of the disk is useless without the machine's cloud identity.
  Bad, because since 2.7 it is a plugin binary the chart must ship, and a bare server has none.
  Left to a record of its own.

### The storage: Raft, against PebbleDB and PostgreSQL

- Raft on one node: good, because it is OpenBao's integrated storage, mature, with an online
  snapshot (`bao operator raft snapshot save`) that is encrypted by the seal, and a path to more
  nodes. Bad, because its snapshot is one more thing to back up.
- PebbleDB: good, because it is the new single-node backend that replaces `file`. Bad, because it
  shipped in 2.7.0, three weeks before this record, and has no snapshot API.
- PostgreSQL: good, because the governance database already runs on CloudNativePG, and one backup
  would cover both. Bad, because OpenBao would then fail with the governance database, needs a
  database and a role of its own on it, and an installation with an external governance database
  would need one more.

### How a value reaches a workload: the operator writes a Secret, against an injector, the CSI provider and External Secrets Operator

- The operator writes a Secret: good, because the workload needs nothing at start but its namespace
  (driver 2), only the operator talks to OpenBao (driver 4), and D-56's shape stays. Bad, because
  the value is in a Secret in the namespace, as D-56's are.
- The agent injector or the CSI provider: good, because the value never sits in a Secret. Bad,
  because every workload would authenticate to OpenBao and reach it on the network, and a pod could
  not start with OpenBao down, against driver 2 and P-7.
- External Secrets Operator: good, because it is the common way to fill Secrets from a backend.
  Bad, because its OpenBao provider is alpha, and it is one more cluster-wide controller that reads
  every value, beside the operator that already writes the namespace.

## More information

Decided under [#469](https://github.com/EmpoweredHouse/eh-os/issues/469), Stage 8's step 2; the
design of resolution, versions and pinning is built in step 3.

- OpenBao: [releases](https://github.com/openbao/openbao/releases),
  [static seal](https://openbao.org/docs/configuration/seal/static/),
  [self-initialisation](https://openbao.org/docs/configuration/self-init/),
  [Kubernetes auth](https://openbao.org/docs/auth/kubernetes/),
  [KV version 2](https://openbao.org/docs/api/secret/kv/kv-v2/),
  [audit in the configuration](https://openbao.org/docs/configuration/audit/).
- ARCHITECTURE's "What must stay replaceable" row for the secret backend, "Where the state lives"
  and "One image, two roles" change with this record, in the same pull request.
- Revisit when an installation needs a cloud's KMS, when OpenBao runs on more than one node, when
  EHOS's own secrets move to a backend (#255), or when a second secret backend is added.
