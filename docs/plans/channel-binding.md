# Channel binding on a database login

Status: planned · 2026-12-16 · target branch `main`

## In short

EHOS and its applications sign in to their databases with a password over an encrypted
connection. A person who holds the key that signs the database certificates can sit between an
application and its database. Today that person can ask the application for its password and get
it, or pass the sign-in on to the real database. This work ties each sign-in to the encrypted
connection. A database that EHOS runs then refuses a sign-in that is not tied, and EHOS refuses a
database that does not tie it. A company database outside the installation can lower the rule.
EHOS then shows the lower value and warns the administrator. Applications made from the template
get the same rule.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the phase it is on.

A phase's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the phase's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Channel binding milestone](https://github.com/EmpoweredHouse/eh-os/milestone/38). The plan
runs beside the stages. It builds
[D-240](../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md),
accepted on 16 December 2026 under [#2597](https://github.com/EmpoweredHouse/eh-os/issues/2597).
A phase with no issue yet gets one from the "Stage step" template when it starts. Each phase runs
in a session of its own, started from this plan; the session that wrote the plan briefs it and
checks its result.

| Phase | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The record on `main` | ☑ | [#2597](https://github.com/EmpoweredHouse/eh-os/issues/2597), [#2608](https://github.com/EmpoweredHouse/eh-os/pull/2608) |
| 1 · The impostor in the tests, and one reader of the value | ☑ | [#2615](https://github.com/EmpoweredHouse/eh-os/issues/2615), [#2619](https://github.com/EmpoweredHouse/eh-os/pull/2619) |
| 2 · EHOS's own database | ☑ | [#2621](https://github.com/EmpoweredHouse/eh-os/issues/2621), [#2623](https://github.com/EmpoweredHouse/eh-os/pull/2623), [ehos-tools#1669](https://github.com/EmpoweredHouse/ehos-tools/pull/1669) |
| 3 · The operator and the databases outside the installation | ☑ | [#2625](https://github.com/EmpoweredHouse/eh-os/issues/2625), [#2633](https://github.com/EmpoweredHouse/eh-os/pull/2633), [ehos-tools#1673](https://github.com/EmpoweredHouse/ehos-tools/pull/1673) |
| 4 · Applications made by `ehos_app` | ☑ | [#2645](https://github.com/EmpoweredHouse/eh-os/issues/2645), [ehos-tools#1689](https://github.com/EmpoweredHouse/ehos-tools/pull/1689), [ehos-tools#1690](https://github.com/EmpoweredHouse/ehos-tools/pull/1690) |
| 5 · Closing | ◐ | [#2648](https://github.com/EmpoweredHouse/eh-os/issues/2648) |

**Current:** phase 4 is released (`ehos_app` 0.50.0, 17 December 2026, ehos-tools#1689): an
application made by `ehos_app` reads `DATABASE_CHANNEL_BINDING` into its Repo's `channel_binding`,
requires binding when the variable is unset, refuses any other value at boot, and requires
Postgrex 0.23.1 or later. An application an earlier `ehos_app` made gets both on its next upgrade.

**Next:** phase 5 is under way (#2648): the certificates page, the notes on D-56, D-59 and D-61,
the concept's badge, Cluster on `main`, and the retro over the milestone.

Phase 1 comes first: every other phase tests against what it builds. Phases 2 and 3 run one after
the other, since both change the chart's values and its tests. Phase 4 is in ehos-tools and runs
beside phase 2 or 3. Phase 5 needs all the others.

## Outcome

Every password login that EHOS makes to a database, and every login of an application that
`ehos_app` generates, is bound to the TLS channel (SCRAM-SHA-256-PLUS) unless the installer lowered
it for a database outside the installation or for EHOS's own database that the installer named.
A lowered value is seen: the check of an outside database warns, and the governance plane warns at
start and on the console's installation page, in the API and in `ehosctl status`.

## Judge

1. **The impostor test**, which phase 1 builds: a database server in the tests that holds a
   certificate from a test CA, asks for the password in clear, and offers no SCRAM-SHA-256-PLUS. Each
   connection of EHOS is pointed at it: the governance plane's Repo, the grants, reclaim, provision
   and check Jobs, and the configuration `ehos_app` writes. `mix test` runs it in eh-os, and
   `ehos_app`'s tests run it in ehos-tools.
2. **D-240's Confirmation tests**, in `mix test` and in the chart's tests.
3. **The Cluster job on `main`**, where every connection runs at `require` against the data
   instances, and a role whose password is stored as md5 is refused.

`docs/TESTING.md`, "What closes each stage", has no row for this work: it is outside the roadmap.

## Expected

- At `require`, the impostor test shows no password sent and the connection refused, for each
  connection in the list. The same test at `prefer` shows the password sent: the test fails if
  the value stops reaching the driver.
- `mix test`, the chart's tests and `mix precommit` are green on `main`.
- Cluster is green on `main` after phase 3, with the negative test in it.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | What EHOS requires | Require binding on every database EHOS runs; a value `require`, `prefer` or `disable` for an outside database and for EHOS's own database that the installer names; `require` on upgrade, announced as breaking ([D-240](../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md), the user, 16 December 2026) | `prefer` everywhere: an impostor still gets the password. Two values only: `prefer` does not save a proxy that ends TLS. The record has the rest |
| 2 | When the record reaches `main` | In its own pull request, before the code (the user, 16 December 2026) | With phase 1's code: the record would wait days for code, and the architecture pages would wait with it |
| 3 | How the tests show an impostor | A small TLS server in `test/support/`, written for these tests | A real PostgreSQL behind a proxy: it does not ask for a password in clear, so it cannot show the leak. No Elixir library plays a PostgreSQL server |

## Red team

Skipped for the plan: its only decision of its own, the order of pull requests, is undone in one
commit. D-240 itself had a red team before the user accepted it; the report is on
[#2597](https://github.com/EmpoweredHouse/eh-os/issues/2597).

## Current state

- `mix.lock` has Postgrex 0.23.1 (#2599), whose `channel_binding` option defaults to `:prefer`.
- The governance plane's Repo: `config/runtime.exs`, with TLS from `Ehos.Repo.TLS`
  (`lib/ehos/repo/tls.ex`) and the URL checked by `Ehos.Repo.URL` (`lib/ehos/repo/url.ex`).
- A workload's database variables: `lib/ehos/operator/workload.ex` (`DATABASE_URL`,
  `DATABASE_SCHEMA`, `DATABASE_CA_CERT_FILE`).
- The Jobs' variables (`PGHOST` … `PGSSLROOTCERT`): `lib/ehos/operator/binding.ex` (grants and
  reclaim), `lib/ehos/operator/provision_job.ex`, `lib/ehos/operator/resource_check_job.ex`. The
  Jobs read them in `grants.ex`, `reclaim.ex`, `provision.ex` and `resource_check.ex`.
- The admission policy that holds each Job's variables to one value:
  `deploy/charts/ehos/templates/operator-admission.yaml`.
- The chart's values: `governance.database.*` and `dataResources.external` in
  `deploy/charts/ehos/values.yaml`.
- `ehos_app`'s Repo configuration: `packages/ehos_app/priv/templates/ehos_app.install/runtime_prod.exs.eex`
  in ehos-tools, with no Postgrex floor.

## Out of scope

- Postgrex's `ssl_negotiation: :direct`, which D-170 waits for: a separate change.
- A proxy of EHOS's own that would let a database behind a TLS-ending proxy keep `require`:
  D-240's "Revisit when".
- Showing which deployed applications still run an older Postgrex: PostgreSQL does not record
  whether a login was bound (D-240, Consequences).

## Phase 0: the record on `main`

D-240, D-61 superseded, the notes on D-56 and D-59, and the certificates page, in #2608.

Done when: #2608 is merged. Stop after: no.

## Phase 1: the impostor in the tests, and one reader of the value

Done when: the impostor test passes for a Postgrex connection at `require` (refused, no password
sent) and at `prefer` (password sent), and the reader's tests pass. No connection of EHOS changes
yet. Stop after: yes.

- `test/support/fake_postgres.ex` (new): a TLS server on a free port, with a certificate from a
  test CA made in the test. It can ask for a password in clear, offer SCRAM-SHA-256 without PLUS,
  or close. It records what the client sent.
- `lib/ehos/repo/channel_binding.ex` (new): reads `require`, `prefer` or `disable` into Postgrex's
  atom; refuses any other value with a message that names the variable; no value means `require`.
- Tests first:
  - `test/ehos/repo/channel_binding_test.exs` (new): each value, an unset value, a refused value;
  - `test/ehos/repo/fake_postgres_test.exs` (new): a Postgrex connection at `require` and at
    `prefer` against each mode of the server.
- [ ] `mix test test/ehos/repo/channel_binding_test.exs test/ehos/repo/fake_postgres_test.exs`
- [ ] `mix precommit`

## Phase 2: EHOS's own database

Done when: the governance plane's Repo, built from `config/runtime.exs`'s path, is refused by the
impostor at `require`; the chart's tests show each rule; the installation page, the API and
`ehosctl status` show a lowered value; the ehos-tools pull request is merged. Stop after: yes.

- `config/runtime.exs` (modified): the Repo's `channel_binding` from `DATABASE_CHANNEL_BINDING`,
  through phase 1's reader.
- `lib/ehos/repo/url.ex` (modified): refuses `ssl`, `sslmode` and `channel_binding` in the URL's
  query, since Ecto would let them win over the configuration.
- `deploy/charts/ehos/values.yaml` and the governance templates (modified): a new value
  `governance.database.channelBinding`, default `require`; `require` alone with
  `governance.database.cloudnativepg.enabled`; default `disable` with `governance.database.tls:
  false`, which refuses the other values.
- The governance plane logs a warning at start when the value is not `require`, and
  `Ehos.Installation.read/1` gives it to the installation page and `GET /api/v1/installation`.
- ehos-tools: `ehosctl status` shows the value when it is not `require`, in a pull request there;
  its row in `docs/ehosctl.md`.
- Tests first:
  - `test/ehos/repo/url_test.exs` (modified): each refused query parameter;
  - a test that builds the Repo's options as `config/runtime.exs` does and connects to the
    impostor;
  - `deploy/charts/ehos/tests/governance_db_test.yaml` and `governance_test.yaml` (modified);
  - `test/ehos_web/live/installation_live_test.exs` and the installation controller's test
    (modified): the warning.
- [ ] the focused tests
- [ ] `helm unittest deploy/charts/ehos`
- [ ] `mix precommit`
- [ ] a changelog fragment, marked breaking

## Phase 3: the operator and the databases outside the installation

Done when: each Job's connection (grants, reclaim, provision, check) is refused by the impostor at
`require`; a workload on a data instance gets `DATABASE_CHANNEL_BINDING=require`; the check of an
outside database gives its own line for a refused binding and warns at `prefer` and `disable`;
admission refuses a Job whose `PGCHANNELBINDING` differs from its entry; the ehos-tools pull request
is merged; Cluster is green with the md5 role refused. Stop after: yes.

- `lib/ehos/operator/workload.ex` (modified): `DATABASE_CHANNEL_BINDING`, `require` for a data
  instance, the entry's value for an outside database.
- `lib/ehos/operator/binding.ex`, `provision_job.ex`, `resource_check_job.ex` (modified):
  `PGCHANNELBINDING` in each Job; `grants.ex`, `reclaim.ex`, `provision.ex`, `resource_check.ex`
  (modified): read it through phase 1's reader. `grants.ex`'s comment about Postgrex having no
  binding is corrected.
- `lib/ehos/repo/channel_binding.ex` (moved or modified): phase 1's reader becomes a top-level
  boundary of its own, so that `Ehos.Operator`, whose only dependency is `Ehos.Cluster`, can call
  it.
- `lib/ehos/operator/resource_check.ex` (modified): tries `require` first; a refused binding gets a
  line that names the value that would work; `prefer` and `disable` get a warning to rotate the
  managing role's password; the probe without TLS stays at `disable`.
- `deploy/charts/ehos/values.yaml`, `templates/operator-admission.yaml` (modified): a new key
  `channelBinding` in a `dataResources.external` entry, default `require`; admission holds each
  Job's variable to it.
- ehos-tools: `ehosctl resources add-database` asks for the value, in a pull request there.
- Cluster: a role whose password is stored as md5 on a data instance is refused.
- `docs/architecture/cross-cutting/threat-model.md` (modified): the rows for a workload and a Job of
  EHOS to a database outside the installation.
- Tests first: `workload_test.exs`, `binding_test.exs`, `provision_job_test.exs`,
  `resource_check_job_test.exs`, `grants_test.exs`, `provision_test.exs`, `reclaim_test.exs`,
  `resource_check_test.exs` (modified); `deploy/charts/ehos/tests/operator_admission_test.yaml`,
  `data_external_test.yaml`, `data_external_settings_test.yaml` (modified); the Cluster test
  (modified or new under `test/cluster/`).
- [ ] the focused tests
- [ ] `helm unittest deploy/charts/ehos`
- [ ] `mix precommit` with `MIX_TEST_PARTITION=_postgrex`
- [ ] Cluster on the pull request
- [ ] a changelog fragment, marked breaking

## Phase 4: applications made by `ehos_app` (ehos-tools)

Done when: the configuration that `ehos_app` writes passes `DATABASE_CHANNEL_BINDING` to the Repo
and requires Postgrex 0.23.1 or later; the impostor test in `ehos_app`'s tests is refused at
`require`; a release of `ehos_app` carries it. Stop after: yes.

- `packages/ehos_app/priv/templates/ehos_app.install/runtime_prod.exs.eex` (modified): the Repo's
  `channel_binding`, `require` when the variable is unset.
- The installer adds or raises the application's Postgrex requirement to `>= 0.23.1`.
- Tests first: `packages/ehos_app/test/ehos_app_install_test.exs` (modified), and an impostor test
  of its own in ehos-tools' words.
- [ ] ehos-tools' gate
- [ ] a changelog fragment and a release of `ehos_app`

## Phase 5: closing

Done when: the certificates page and the notes on D-56, D-59 and D-61 no longer say "not built
yet"; the concept's badge cites the merged work; the Cluster run on `main` is green; the retro is
done. Stop after: yes.

- `docs/architecture/operation/certificates.md`, `docs/architecture/maturity.yml`, the notes on
  D-56, D-59 and D-61 (modified).
- The retro (`ehos-core:retro`) over this plan's milestone.
- [ ] `mix ehos.gen.diagrams --check`, `mix ehos.docs.check`
- [ ] Cluster on `main`

## Docs

- `docs/INSTALLING.md`: the two new values, and what to set for a database behind a proxy that
  ends TLS (phases 2 and 3).
- `docs/ehosctl.md`: the rows of phases 2 and 3.
- The chart's README and `values.yaml` comments (phases 2 and 3).
- `docs/architecture/`: phases 3 and 5.
