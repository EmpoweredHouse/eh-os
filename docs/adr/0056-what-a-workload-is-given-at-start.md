---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [test/apps/ledger/deploy/ledger.yaml; ehos-tools docs/spike.md]
---

# D-56 · A workload is given, at start, its environment variables, a mounted CA and the database role for its purpose, and nothing that needs the governance plane afterwards

*Amended by [D-240](0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md) (accepted, 16 December 2026, not built yet):* a workload with a database is also given `DATABASE_CHANNEL_BINDING`, `require` for a data instance and the entry's value for a database outside the installation.

*Amended by [D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md) (accepted, 27 November 2026, not built yet):* a workload of an application that
publishes or subscribes is given its bus proxy's address, as `EHOS_BUS_URL`.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* a workload bound to a resource outside the installation is given that database's address and the CA bundle the chart names for it.

*Amended by [D-155](0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)
(accepted, 4 November 2026, not built yet):* once a mapping of the entry `PHX_HOST` names is
switched, `PHX_HOST` is the mapped domain.

*Amended by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md) (accepted, 22 October 2026, not built yet):* the serving container of an application that names a host outside the installation is also given `EHOS_EGRESS_PROXY`, `HTTPS_PROXY` and `NO_PROXY`, naming its proxy and what does not go through it.

*Amended by [D-118](0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md) (accepted, 19 October
2026):* the `migrate` and `seed` init containers are given no declared secret, a fixed stand-in
in place of `SECRET_KEY_BASE`, no `PHX_SERVER`, and a `/tmp` of their own; the serving container
is given everything as before (#576).

*Amended by [D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md) (accepted, 13 October
2026):* a workload is also given each secret its `ehos.yaml` declares, as an environment variable
named after the secret in upper case (`smtp_password` becomes `SMTP_PASSWORD`), from a Secret the
operator writes in its namespace with the versions the deployment resolved, read from OpenBao
(Stage 8's step 3, #469). The governance plane passes a value through once, to OpenBao, and never
holds it.

*Amended by [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md) (accepted, 12 October
2026):* when the installation collects logs, every container of a workload is also given
`OTEL_EXPORTER_OTLP_ENDPOINT`, the log collector's address, which its environment's rules let it
reach, `OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf`, the one protocol it speaks, and
`OTEL_METRICS_EXPORTER=none`, with `OTEL_TRACES_EXPORTER=none` unless the installation sends traces
on (Stage 15's step 3, #454).

*Amended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) (accepted, 1 October
2026):* a workload that serves pages is also given `EHOS_CLIENT_ID`, its OpenID Connect client
identifier, and `EHOS_CLIENT_KEY_FILE`, the path of a private key the operator generated for it in
its own namespace, whose public half the operator reports in the deployment's status.

*Amended by [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) (accepted, 2 October
2026):* the key file is a private Ed25519 JWK whose `kid` is its RFC 7638 thumbprint, and a workload
that serves pages is also given `EHOS_SIGN_IN_APPLICATIONS`, the address of each application its
pages call, by name.

Part of [G-20](../ADR.md#g-20): what a workload must be given at deployment to survive without the
governance plane.

## Context and problem statement

Every application EHOS deploys has to find, without knowing it runs on Kubernetes, the few things
it needs from the platform: who issues its credentials and for which audience, how to trust EHOS's
address, and its database. Stage 4's `ledger` receives them from a manifest written by hand
(`test/apps/ledger/deploy/ledger.yaml`): `EHOS_ISSUER`, `EHOS_AUDIENCE`, `EHOS_CA_FILE`,
`DATABASE_URL` and `DATABASE_CA_CERT_FILE`. In Stage 5 the operator gives them, and the template in
`ehos-tools` reads them. That makes their names a public interface between EHOS and every client
application. Changing them later means changing every application.

G-20 says the list has never been enumerated. [ARCHITECTURE.md §6.4](../architecture/evidence/when-something-breaks.md)
names the two properties a workload needs to survive an outage: credentials verified locally
against a held key, and grants carried in the credential.

## Decision drivers

1. The application never knows it runs on Kubernetes, and needs no EHOS library to start
   ([§5.4](../architecture/application/given-at-start.md)).
2. Nothing it is given needs the governance plane while it runs (P-7, FM-11).
3. The serving code holds the runtime role, never the owner
   ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)).
4. The names are what a Phoenix release generated by `mix phx.gen.release` already reads, where one
   exists.

## Considered options

1. **Environment variables and mounted files**, with fixed names.
2. **A file EHOS mounts**, one JSON or YAML document with everything, read by an EHOS library.
3. **Fetched at start from the governance plane** by the application.

## Decision outcome

Chosen option: **"Environment variables and mounted files, with fixed names"**, because they are the
twelve-factor convention every framework reads, need no library, and are all in the cluster before
the workload starts.

**Given to every workload:**

| Name | Value |
| --- | --- |
| `EHOS_APPLICATION`, `EHOS_ENVIRONMENT` | Its name in EHOS and its environment's |
| `EHOS_ISSUER` | The issuer credentials carry, EHOS's public address (`https://ehos.localhost` locally) |
| `EHOS_AUDIENCE` | `<application>/<environment>`, the audience of the credentials it accepts ([D-33](0033-credential-format-and-keys.md)) |
| `EHOS_CA_FILE` | The path of the mounted certificate that certifies EHOS's address, when the installation's CA is its own ([D-45](0045-local-cluster-serves-ehos-over-tls.md)) |
| `PHX_HOST` | The host of its public address, when it has one ([D-55](0055-operator-realises-environments-and-deployments.md)) |
| `PHX_SERVER` | `true`, which a release generated by `mix phx.gen.release` needs to start its endpoint |
| `SECRET_KEY_BASE` | A key the operator generates once per application × environment and keeps in the namespace |
| `EHOS_SIGN_IN_ABSOLUTE`, `EHOS_SIGN_IN_IDLE` | How long a sign-in to an application lasts on this installation, in seconds: from the person's sign-in at EHOS, and unused. Added by [D-113](0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md) |

**Given when it needs a database** ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)):

| Name | Value |
| --- | --- |
| `DATABASE_URL` | The runtime role's connection. In the migrate init container, the owner role's |
| `DATABASE_SCHEMA` | Its schema. The application sets it as the connection's `search_path` and as the prefix of any library that assumes `public`, such as Oban |
| `DATABASE_CA_CERT_FILE` | The path of the mounted CA of the data resource it is bound to, which the connection verifies ([D-30](0030-distribution-chart-waits-and-encrypts.md)) |
| `POOL_SIZE` | Its pool, sized to its role's connection limit: for the serving container half the runtime role's, less two (8 with the default 20), so two copies fit during a rollout; for the migration and the seed the owner's, less two (3 with the default 5); at least 1. A secret `pool_size` the application declares replaces the serving container's, not the owner's. Added by [D-120](0120-ehos-gives-a-workload-pool-size-so-that-two-copies-of-it-fit-the-connections-its-runtime-role-may-hold.md) |

- The ports are not given, `PORT` included. The workload listens on the ports its `ehos.yaml`
  declares, because the developer chose them. The template configures its endpoints with the same
  ports as its `ehos.yaml`, and its tests compare the two ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)).
- Values that are secret (`DATABASE_URL`, `SECRET_KEY_BASE`) come from Secrets in the environment's
  namespace, never from the `EhosDeployment` spec. EHOS's governance plane never holds them.
- Anything else is not given. Secrets held by name are Stage 8's.

### Consequences

- Good, because the list is short and complete for Stage 5, which answers part of G-20: a workload
  holds its keys (D-34), its database role and its session key, and none of them needs the
  governance plane afterwards.
- Good, because the template and the operator agree on one table, and a test on each side can check
  it.
- Bad, because environment variables are visible to anything that can read the pod's spec in its
  namespace. The secret ones are references to Secrets, and no principal but the operator reads
  Secrets there.
- Bad, because `SECRET_KEY_BASE` is a secret EHOS generates before Stage 8's secrets exist.
  It is generated, never typed in by a person, and scoped to one application × environment.
- Neutral: renaming any of these is a breaking change for every application, recorded as a new
  decision.

### Confirmation

- A unit test in the operator: the workload it builds for a deployment with a database has exactly
  these variables, the secret ones from Secrets, and the migrate init container has the owner's
  `DATABASE_URL` while the serving container has the runtime role's.
- The first client application, created with `ehosctl init`, starts in the cluster with nothing else
  set (the Stage 5 closing test).

## Pros and cons of the options

### Environment variables and mounted files

- Good, because every framework reads them and the template needs no EHOS library to start.
- Bad, because they are fixed at start. A changed value needs a restart, which the operator does by
  rolling the workload.

### One mounted document

- Good, because it is one versioned thing.
- Bad, because every application needs a library to read it before it can configure anything.

### Fetched from the governance plane at start

- Good, because nothing is written into the namespace.
- Bad, because a workload restarted while the governance plane is down could not start, which breaks
  P-7.

## More information

Revisit when a workload needs a runtime identity of its own ([G-2](../ADR.md#g-2)), the address of
another application, or a secret held by name (Stage 8).
