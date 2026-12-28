---
status: accepted
date: 2026-09-25
decision-makers: [Emil]
---

# D-39 · Every platform decision is one row in an append-only `audit_events` table, and the governance plane runs as a database role that cannot change it

*Amended by [D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md) (accepted, 13 December 2026):* when the
installation names a receiver for evidence, each row also leaves the server as a numbered, chained
log line, to that receiver, which the company holds.

*Amended by [D-262](0262-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md) (accepted, 28 December 2026):* the database itself writes down each change
of who may do what, and adds a row to `audit_events` as the change commits when no decision of the
same transaction explains it.

*Amended by [D-46](0046-audit-records-own-account-links-and-api-refusals.md) (accepted, 29 September 2026):*
a person's own email and password changes, sign-in links asked for and refused, a disabled
person's API call and a refused review of an activation are recorded too, and those rows keep no
address a person has not been given.

*Amended by [D-49](0049-unstorable-text-is-refused-where-a-request-enters.md) (accepted, 29 September
2026):* a request holding text PostgreSQL cannot hold is refused where it enters, before anything
decides, and is not recorded, as a request `Plug.Parsers` cannot decode is not.

*Amended by [D-50](0050-a-submission-is-refused-before-its-document-is-read.md) (accepted, 29 September
2026):* a manifest submission from a caller who may register no application is refused before its
document is read, and its row keeps nothing from it.

*Amended by [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md) (accepted, 16 October 2026):* an exchange of a GitHub Actions token refused before its repository is known to be trusted, which anyone can send, is counted rather than recorded row by row: each governance node inserts one row a minute per reason, with the count and a bounded sample.

*Amended by [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md) (accepted, 26 October 2026):* a credential EHOS's API refuses before any route decides, and a workload's refused read of the people, are rows up to 60 a minute of the credential and of the principal's refusals of that kind, and past that are refused unrecorded; a refusal a route decides, and a person's own with a credential that may open the console, stay a row each.

## Context and problem statement

[D-24](0024-identity-issued-by-ehos.md) says every decision is audited, refusals as carefully as
grants. [FM-21](../TESTING.md#authority) says any refusal leaves a record with principal, command,
contract version and outcome. [Where the state lives](../architecture/cross-cutting/where-state-lives.md)
puts the audit of platform actions in the governance database, with the longest retention in the
system, permitted *and* denied. Stage 4 step 5 builds it. Until now nothing is recorded:

- inviting, disabling and binding happen in the console, and the release command can make a first
  administrator;
- manifests are submitted and activated;
- refusals exist only as return values and flash messages.

Once rows exist, they are evidence. Their shape is read by the audit screen, by step 6's issuance
(FM-16), by later stages' deploy and approval, and eventually by an auditor. Changing it later
means migrating a table that must not be updated. That makes it costly to reverse.

Two facts of the code as it stands shape the options:

- **A refusal can sit inside a transaction.** `Accounts.disable_person/2` and
  `RoleBindings.unbind/2` refuse the last administrator inside `Repo.transact`, which rolls back on
  `{:error, _}`. A row written there disappears with the transaction.
- **The application is the database's owner.** The governance plane connects as `ehos`, the
  owner CloudNativePG creates, which also runs the migrations
  (`deploy/charts/ehos/templates/governance-db.yaml`). Whatever a migration can do, the running
  application can undo, a trigger included. [ADR.md, D-02](../ADR.md#d-02) already says it: for an
  auditor the control is the database role, not a convention.

## Decision drivers

1. No decision leaves without its record: a grant and its row commit together or not at all, and a
   refusal is recorded even though nothing else is written.
2. The record cannot be changed through the application's own code, and the limits of that are
   stated, not implied.
3. One shape serves every decision EHOS makes: console, release command, and later API, issuance,
   deploy and approval.
4. A row answers FM-21's questions without a join to a table that may change: who, what, where,
   outcome, and why it was refused.
5. Nothing that can be avoided is kept: the record is kept longest of all.

## Considered options

For writing:

1. **An `Ehos.Audit` context called by each context function.** The grant's row is inserted in the
   transaction that makes the change. The refusal's row is inserted after the function has decided,
   outside any transaction it opened.
2. **Change capture in PostgreSQL.** For example [Carbonite](https://hex.pm/packages/carbonite),
   triggers that record every row changed.
3. **Telemetry events handled by an audit writer.**

For enforcing append-only:

1. **A trigger that refuses `UPDATE`, `DELETE` and `TRUNCATE`**, created by the migration, with the
   separation of database roles recorded as a gap.
2. **Separate database roles now.** Migrations run as the owner, and the governance plane as a role
   that may only `INSERT` and `SELECT` on the table, with the trigger kept beside it.

## Decision outcome

Chosen: **an `Ehos.Audit` context called by each context function**, and **separate database roles
now**, with the trigger beside them. The user chose the roles over the gap on 2026-09-25: the
control an auditor can be shown is a `GRANT`, not a convention.

The table, `audit_events`:

| Column | What |
| --- | --- |
| `id`, `occurred_at` | A UUID, and the time in microseconds, set by the database |
| `actor_id` | The principal who acted, or null when nobody was signed in or when the release command acted |
| `via` | `console`, `release` and later `api`: how the decision was asked for |
| `action` | From a catalogue in code, for example `role_binding.bind` or `page.open` |
| `capability` | The platform capability checked, when there was one |
| `outcome` | `allowed` or `refused` |
| `reason` | Why it was refused, as the context returned it, for example `escalation` |
| `application_id`, `environment_id` | The scope decided on, when narrower than the platform |
| `subject_id` | The principal the action was about: the person invited, the one bound |
| `details` | JSON for what the columns do not hold, such as the role, a version's digest, or an activation's diff |

- References to principals, applications and environments are foreign keys. None of those rows is
  ever deleted (D-37).
- Grants are inserted in the same transaction as the change: a binding, an invitation, an
  activation, a disabling. A refusal is inserted after the context function has decided, in a
  transaction of its own.
- An action's name comes from a catalogue in `Ehos.Audit`, as a capability comes from
  `Ehos.Authority`'s. A test fails on an action that is recorded but not declared.
- What is recorded:
  - invitations, including the release command's, and the first administrator's binding;
  - disabling and re-enabling a person;
  - binding and unbinding, with every refusal of D-31 and FM-18;
  - agents created;
  - manifest submission and activation, with the activation's diff. This is where D-32's "a role's
    growth is recorded" lands;
  - a console page refused for a missing capability;
  - a sign-in. A refused sign-in records the person when the address belongs to someone who
    exists, and otherwise nothing that identifies the address;
  - from step 6, issuance and its refusals (FM-16).
- Reading is `ehos.audit.read`:
  - someone who holds it at the platform reads every row;
  - someone who holds it at an application or an environment reads the rows of that scope only;
  - rows without an application, such as people and sign-in, are the platform's.

Two database roles:

- **The owner**, `ehos`, is the role CloudNativePG creates with the database. It owns every table
  and runs the migrations: `bin/migrate`, the init container, connects as it. Nothing else does.
- **The runtime role**, `ehos_app`, is the one the governance plane's server connects as, and so
  is every release command run in its container (`bin/ehos eval`).
  - It may `SELECT`, `INSERT`, `UPDATE` and `DELETE` on the application's tables, and only
    `SELECT` and `INSERT` on `audit_events`. It owns nothing.
  - It cannot drop, alter or truncate anything, and cannot write `schema_migrations`.
  - The grants are made by a migration. Default privileges cover the tables later migrations
    create, and a test fails when a table grants the runtime role more than that.
- With CloudNativePG, the chart declares `ehos_app` as a managed role (`spec.managed.roles`).
  Its password is in a Secret the chart generates once and keeps with `lookup`, as it keeps the
  secret key base. CloudNativePG makes no connection URL for a managed role, so the server's
  `DATABASE_URL` is assembled from the Cluster's service and that password.
- With an external database, the installer creates both roles. The chart takes two secrets: the
  owner's URL, for migrations, and the runtime role's URL, for the server. There is no fallback to
  the owner. A chart without the runtime URL fails to render, so a missing value means refusing
  to install, never running as the owner.
- In development and in tests the database user is PostgreSQL's superuser. The migration creates
  `ehos_app` there as a role that cannot log in, so the grants exist and a test can take the role
  with `SET ROLE`.
- The trigger stays. It raises on `UPDATE`, `DELETE` and `TRUNCATE` of `audit_events`, and stops
  even the owner by accident. Dropping it takes a migration.

### Consequences

- Good, because a binding without its row is impossible: they commit together.
- Good, because a refusal leaves a row even when the refusal rolled back everything else.
- Good, because the columns answer FM-21 directly: who (`actor_id`), what (`action`,
  `capability`), where (`application_id`, `environment_id`), outcome, and why (`reason`).
- Good, because issuance, deploy and approval add values of `action`, not columns.
- Bad, because every context function that decides has to call `Ehos.Audit`. Nothing structural
  stops a new function from forgetting.
  - Mitigated by the action catalogue and its test.
  - Mitigated by a test per decision that its refusal leaves a row, which FM-21 needs anyway.
- Good, because the credentials in the running container cannot change the record. Someone who
  can exec into the governance pod gets the runtime role's password, which cannot rewrite history
  or drop the trigger. This narrows what D-37 accepted about the release command.
- Good, because the same grants bound every table, not only the audit. The runtime role cannot
  alter the schema.
- Bad, because the chart, `bin/migrate`, the Repo's configuration and the cluster tests all change.
  An external database needs a second role and a second secret, which is a breaking change for
  such an installation. It is named in the CHANGELOG.
- Bad, because the owner can still rewrite the record: whoever holds the owner's password, or
  CloudNativePG's superuser, can drop the trigger. Mitigated by nothing in the running system
  holding the owner's credentials but the init container.
- Bad, because there is no tamper evidence. A row changed by the owner is not detectable
  afterwards. A hash chain, or rows signed with the platform key of
  [D-33](0033-credential-format-and-keys.md), is deferred and recorded as [G-21](../ADR.md#g-21).
- Bad, because rolling back a migration now needs the owner's credentials, which the governance
  container no longer has. It is run with the migrations' image and the owner's secret.
- Bad, because anyone who can reach the login page can add refused-sign-in rows. Mitigated by not
  recording the address for an unknown person. Rate limiting is not built.
- Neutral: retention is "the longest in the system" and nothing deletes rows. A retention rule
  is not decided here; the trigger would have to allow it when one is.

### Confirmation

- A migration test: `UPDATE`, `DELETE` and `TRUNCATE` on `audit_events` fail. As the runtime role,
  they fail for lack of privilege; `INSERT` and `SELECT` succeed; so do reads and writes of the
  other tables, and `ALTER TABLE` and writing `schema_migrations` fail.
- A cluster test: the governance plane on k3d connects as `ehos_app`, and an `UPDATE` of
  `audit_events` in its container is refused with PostgreSQL's permission error.
- helm-unittest: the managed role, its generated password kept across upgrades with `lookup`, the
  two URLs, and a failure to render without the runtime URL on an external database.
- [FM-21](../TESTING.md#authority): one test per kind of refusal checks that it leaves a row with
  the actor, the action, the outcome `refused` and the reason. This includes a refusal inside a
  rolled-back transaction, the last administrator.
- A grant's row is absent when its transaction fails, and present when it commits.
- Every action recorded is in the catalogue, and every catalogue action is recorded somewhere.
- The screen: someone who holds `ehos.audit.read` for one application reads that application's
  rows and no platform rows.

## Pros and cons of the options

### An `Ehos.Audit` context called by each context function

- Good, because it records decisions, refusals included. A refusal changes no row, so no change
  capture can see it.
- Good, because the context knows the reason, the capability and the scope, which a row's diff does
  not say.
- Bad, because it is called by hand at every decision.

### Change capture in PostgreSQL (Carbonite)

- Good, because it is proven, and cannot miss a change.
- Bad, because it records changes, not decisions. A refusal changes nothing, and FM-21 is about
  refusals. It would still need the context approach beside it.
- Bad, because a row diff does not say which capability was checked, or why.

### Telemetry events handled by an audit writer

- Good, because contexts only emit, and the writer is one place.
- Bad, because a handler runs outside the decision's transaction, so a grant could commit without
  its row. A handler that crashes is detached silently. That fails the first driver.

### A trigger, with role separation as a gap

- Good, because it is one migration, and it stops every accidental `Repo.update` or `delete_all`.
- Bad, because it binds the code, not the credentials. The role that runs the application owns the
  table and can drop the trigger.

### Separate database roles now

- Good, because it is the control an auditor can see: a `GRANT`.
- Good, because the running container stops holding the schema's owner.
- Bad, because it touches the chart (CloudNativePG's managed roles, the external-database case),
  `bin/migrate`, the Repo's configuration and the cluster tests. That is more than a day's work.

## More information

- [ARCHITECTURE.md, §4.4](../architecture/authority/enforcement-points.md) and
  [Where the state lives](../architecture/cross-cutting/where-state-lives.md); [D-02](../ADR.md#d-02) on the
  database role as the control.
- The application's own audit of commands is [D-34](0034-verifier-in-ehos-contract.md)'s, in the
  application's database, and is not this table.
- CloudNativePG's managed roles:
  [Declarative role management](https://cloudnative-pg.io/docs/devel/declarative_role_management).
  It creates roles and their passwords from a `kubernetes.io/basic-auth` Secret. It grants nothing
  on tables, and makes no connection URL for them.
- Revisit when a retention rule is required, or when an audit asks for tamper evidence.
