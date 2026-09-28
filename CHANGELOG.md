# Changelog

All notable changes to EHOS are recorded here, in the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format. EHOS follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html); before 1.0.0, any minor version may
break what the one before it offered.

## [Unreleased]

### Added

- Sign-in to the console with a one-time link mailed to the person, or with an optional password,
  from `phx.gen.auth` (D-24). People join only by invitation: there is no public registration
  (D-35).
- `Ehos.Release.invite/1`, run as `bin/ehos eval 'Ehos.Release.invite("ada@example.com")'` in the
  governance plane, invites a person and prints a link that signs them in once, within 15 minutes.
  This is how the first person gets into a new installation, with or without a mail server.
  `mix ehos.invite EMAIL` does the same for the console run from source.
- Chart values `governance.url.scheme` and `governance.url.port`: the console's public address in
  the links EHOS sends. A missing value means `https` and 443. The local cluster sets `http` and
  8080.
- Chart values `governance.mail.*`: mail over SMTP, with TLS verified against the image's trust
  store and the server's name unless `governance.mail.smtp.tls=false` (D-36). Without
  `governance.mail.smtp.host`, EHOS sends no mail, and the console says so where it would have
  mailed.
- A migration that creates the `people` and `people_tokens` tables and the PostgreSQL `citext`
  extension. `bin/migrate` runs it before the governance plane starts.
- Principals, role bindings and the platform's own capabilities and roles (D-31, D-37). Every
  person is a principal that shares their id; a migration gives one to everyone invited before it.
  The capabilities under `ehos.` and the roles `ehos.administrator`,
  `ehos.application_administrator` and `ehos.platform_operator` are code, and every console page
  names the capability it needs.
- The first person the release command invites becomes `ehos.administrator` of the whole platform,
  and the command says so. Once someone is, it only invites (D-37).
- Environments, `production` or `ephemeral`, created with
  `bin/ehos eval 'Ehos.Release.create_environment("production", "production")'`, or
  `mix ehos.environment.create NAME --type TYPE` from source. They are rows in the governance
  database; writing them to the cluster comes in Stage 5.
- `/people` in the console: everyone invited, for those who hold `ehos.people.manage`.
- Application manifests, `ehos.manifest/v1` (D-32, D-38), with the schema in
  `docs/manifest.md`. A manifest uploaded at `/applications` creates its application or adds a
  version; the same authority uploaded again, in any order or formatting, changes nothing.
  Every reason a document is refused is listed, each naming its field.
- A version's digest is `sha256:` over the RFC 8785 form of the validated manifest, with its lists
  of declarations sorted (D-38). EHOS computes it and never takes one from the document.
- `/applications/NAME` activates a version in an environment, showing first what changes: the
  capabilities and roles added and removed, and who gains what when a role grows.
- Role bindings have a scope: the whole platform, one application, or one application in one
  environment, and a binding holds only inside its scope. An application's role is bound only in
  one environment (P-6).
- `/people` invites by email, and disables and re-enables people, for those who hold
  `ehos.people.manage` (D-31). The invitation is mailed; an installation without mail shows its
  link once instead, to pass on. A disabled person's sessions end at once and they cannot sign in;
  they keep their bindings, which grant nothing until they are re-enabled. Nobody can disable
  themselves, or the last person who administers the whole platform.
- A navigation in the console's header, showing only the pages the signed-in person may open, with
  who is signed in and a link to sign out.
- `/bindings` binds and unbinds roles, for those who hold `ehos.role_binding.manage`, inside the
  scopes where they hold it (D-31):
  - a platform role is refused to a binder who does not hold every capability it grants there;
  - an application role is bound in one environment of its own application, only if the version
    in force there has it;
  - an agent is never bound more than its owner holds, and holds only what its owner holds when
    asked: a binding its owner no longer covers stays, grants nothing, and is marked (FM-18, D-47);
  - the last administrator of the whole platform keeps their binding;
  - a binding whose role the version in force no longer has is marked, and grants nothing (D-32).
- `/me` shows a person the roles bound to them and to their agents, and creates agents. Agents are
  principals owned by a person, with no credentials yet (D-37).
- The audit record (D-39): every decision the platform makes, allowed or refused, as a row that
  cannot be changed. That covers invitations (the release command's too), disabling, bindings,
  agents, manifests and their activation with what it changed, environments, refused console
  pages and sign-ins. `/audit` shows the rows inside the scopes where the viewer holds
  `ehos.audit.read`.
- The audit record also holds a person's own email and password changes, sign-in links asked for
  and refused (opened in the browser as well as posted), a disabled person's call to the API and a
  review of an activation refused in the console, whether or not the version and environment it
  names exist (D-46). No row keeps an address a person has not been given.
- An application administrator bound in one environment opens their application's page and sees
  and activates in that environment only. Each version on the page lists its roles with their
  capabilities.
- Credentials (D-33): `/credentials` issues the signed-in person a JWT signed with Ed25519 that
  lasts ten minutes, for one application in one environment or for EHOS's API. An application's
  credential carries, as `cap`, what the roles bound to the person there grant; where that is
  nothing, it is refused and recorded (FM-16).
- `GET /.well-known/jwks.json` publishes the public half of every signing key, each with its
  RFC 7638 thumbprint as `kid`.
- `POST /api/applications/manifests` submits a manifest with a credential for EHOS's API, as the
  upload at `/applications` does, and is recorded with `via: api`.
- Chart value `governance.signingKeys.existingSecret`. Without it the chart generates an Ed25519
  key once and keeps every key the secret holds across upgrades, as it keeps the session key. It
  is mounted into the governance plane's server only. The chart's README describes a manual
  rotation, and why `helm template` and Argo CD need all three generated secrets named.

### Changed

- Without mail, inviting again someone who has not joined shows the link only to a caller who could
  have bound each of their roles; otherwise it is refused (D-47). Today only a platform
  administrator can invite, so nobody is refused yet. Binding a role to someone who has not joined
  ends the sign-in links they hold: with mail they ask for a new one, without it they are invited
  again. Every change to role bindings, and disabling or re-enabling a person, now takes one lock
  before its checks, so an actor's own binding removed at that moment is not relied on.
- The API refuses a credential of a person disabled since it was issued as `disabled`, not
  `unknown_principal`, still with 401 (D-46). `unknown_principal` is left for a subject EHOS does
  not hold.
- **Breaking:** the governance plane's server connects to its database as `ehos_app`, a role that
  owns nothing. Only the migrations connect as the owner (D-39). With CloudNativePG the chart
  declares the role and generates its password. With an external database, create `ehos_app` and
  name its URL in `governance.database.runtimeSecretName`; `governance.database.secretName` is now
  the owner's URL, for migrations only. The chart refuses to render without the runtime URL.
  Release commands run in the governance container (`bin/ehos eval`) run as `ehos_app` too, so
  rolling back a migration needs the owner's URL.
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
