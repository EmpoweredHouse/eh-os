---
status: accepted
date: 2026-12-28
decision-makers: [Emil]
consulted: [D-39, D-104, D-225, "the measurement on #2442"]
---

# D-266 · The database traces every change of rights in a table the server cannot write, and reports at commit each one with no audit row of its transaction

## In short

A person who has the password of EHOS's database can make themselves administrator with one line of
SQL. The audit record then shows nothing, because EHOS writes that record and the person did not go
through EHOS. With this decision, the database itself writes down each change of a person's or an
application's rights. The running server cannot change or delete those notes. If the audit record
does not explain a change, the database adds a report to that record at once. EHOS then says so in
its own logs. The company sees which right changed, and when. EHOS does not stop the change. A
person who also forges an audit row avoids the report, but not the note.

## Context and problem statement

[D-39](0039-audit-record-of-platform-decisions.md) writes the audit row beside the change, from the
application, in one transaction, and gives the running server a database role, `ehos_app`, that
cannot change or delete a row of `audit_events`. The same role may insert, update and delete in every
other table. So whoever holds its password changes `role_bindings` with raw SQL, and the record and
the state it explains disagree with nothing to show it
([#2442](https://github.com/EmpoweredHouse/eh-os/issues/2442)).

The database's network rule admits only the governance plane's pods, so this needs the password and
a way in: code that runs in the governance plane, root on the node, or a pod made with its labels.
[D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md) says
that a compromised governance plane is not contained. This record does not change that. It answers a
smaller question: after such a break-in, does anything show that someone changed who may do what?

What holds today was measured on 25 December 2026 at `3a44a4bc1`: a handler on the Repo's telemetry
noted, for each write that changed a row, which audit rows its transaction wrote, over 5,405 tests.
Every write that EHOS's own code makes to the tables listed below, with the columns listed there,
had an allowed audit row in its transaction. The writes without one came from test fixtures, or from
functions that a test called without the decision around them. So "a change with no audit row in its
transaction" already separates EHOS from everything else, with no change to EHOS's writes.

## Decision drivers

1. A change of rights by raw SQL, as `ehos_app`, leaves a trace that `ehos_app` cannot change,
   delete or switch off.
2. A person learns of it without looking for it.
3. A change through EHOS raises no report. A report that is often false is not read.
4. An upgrade of a running installation needs no downtime, and a pod of the release before still
   works while the new one rolls out.
5. The trace holds no password hash, no secret of a second factor and no email address: it is kept as
   long as the audit record.
6. A table that a later change adds is not forgotten in silence.

## Which tables hold rights

A table is one of these when a row in it, changed by hand, gives or takes a right that lasts: what a
principal may do, what an application may reach, or how a person proves who they are.

| What it decides | Tables | What is traced |
| --- | --- | --- |
| Who holds which role | `role_bindings` | every change |
| What a role means | `versions_in_force`, `manifest_versions` | every change |
| What a workload may reach | `deployments` | a new one, one that ended brought back in force, and every other change but what the governance plane sets as it writes and watches one: `state`, `failure`, `client_key` |
| Which rules an environment follows | `environments` | every change of one but of its quota, its limits, its seed profile and when its template's role bindings were given |
| What a right names | `principals`, `workloads`, `applications`, `environment_templates` | every change of one: whoever holds a right of one row must not become another by an `UPDATE`. A deleted workload too. A new row holds no right until another table names it, and a new workload with the id of another kind of principal is refused |
| Who acts for whom | `agents`, `deployment_identities`, `github_accounts` | every change |
| What an application may reach | `people_agreements`, `service_agreements`, `mail_agreements`, `sign_in_agreements`, `assistant_clients` | every change |
| What an ephemeral environment gets | `environment_template_role_entries`, `environment_template_people_agreements`, `environment_template_service_entries` | every change |
| Who a person is, and how they sign in | `people` | a new one, a delete, and every change, of the id too, but of the name and of what a sign-in sets |
| How a person signs in | `second_factors`, `second_factor_recovery_codes` | a factor or a code added, a factor removed, a used code made unused, and every other change but a factor's name and what each use of it sets |
| How a person signs in | `person_email_changes` | a new one, or a change: EHOS turns it into a new email address |
| How everyone signs in | `second_factor_requirement` | every change: its one row is the day from which everyone needs a second factor |
| How everyone signs in | `second_factor_cover`, `second_factor_renewals` | every change but when a renewal was mailed: they say whom the requirement covers after an Enterprise license ends. EHOS records each write of the end of the cover that no person makes as the governance plane's own decision. A new cover that keeps a day is refused |
| How everyone signs in | `licenses`, `license_revocations`, `licensing_feature_ends` | every change: the end of the Enterprise license that names the required second factor decides whom the requirement covers. EHOS records each write of them that no person makes as the governance plane's own decision |

These are left out, each for its reason:

- **Sessions, codes and tokens** (`people_tokens`, `sign_in_codes`, `sign_in_refresh_tokens`,
  `person_mailbox_codes`, `data_sessions`). A forged one is a forged sign-in. What the person then
  does through EHOS is recorded, under the wrong name, as with a forged audit row
  ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)). EHOS writes these rows all the time,
  and renews a session with no audit row.
- **`subscription_grants`**: a row only says since when a subscription holds. Which subscriptions
  there are comes from the version in force.
- **A deployment's `client_key`**, the public key by which its workload asks for credentials. The governance
  plane takes it from the pod and writes it with no decision, and puts a wrong one right on its next
  pass, seconds later. A key put there by hand is a forged sign-in, as those above are.
- **`promotions`, `resource_bindings`, `secrets`, `domain_mappings`**: a change there can do harm, but
  it changes no one's rights. A promotion reaches production only through a row of `deployments`.

Each trigger names the columns whose change is not traced, never those whose change is, so a column
added later is traced until someone decides otherwise. A test names every table of the schema as one
that holds rights or one that does not, with the reason, the ones this record does not name among them. A new table fails it until someone decides
(driver 6).

## Considered options

1. **Triggers that fill `state_changes`, and a report the database writes at commit.** A trigger on
   each table above writes a row to a table with no foreign keys, with its transaction. As the
   transaction commits, a deferred trigger looks for the audit row, and writes a report if there is
   none. A scheduled check says each report in EHOS's own logs.
2. **The same triggers, and a scheduled comparison.** The server compares `state_changes` with
   `audit_events` each minute, and writes the report itself.
3. **Writes only through `SECURITY DEFINER` functions.** `ehos_app` loses `INSERT`, `UPDATE` and
   `DELETE` on these tables. Each kind of change is a function of the owner's that makes the change
   and writes its audit row.
4. **A refusal at commit.** The database refuses a transaction that changes one of these tables
   and wrote no audit row.
5. **[Carbonite](https://hex.pm/packages/carbonite) 0.17.0**, the Elixir library for change capture
   that D-39 weighed for the audit record, in place of our own trigger.

## Decision outcome

Chosen option: **"Triggers that fill `state_changes`, and a report the database writes at commit"**,
because the running server's password can neither touch the evidence nor hold the report back, and it
changes none of EHOS's writes.

**The trace.** `state_changes` has a number, the time, the transaction, the table, the operation, the
row's id, the names of the columns that changed, the values of those that are ids, roles, scopes and
ends, what those and the row's id were before an update, the database role that signed in, and the network address it came from. The names of the columns that
hold a password hash, a factor's secret or key, a code's hash, or an email address are kept, never their
values. It has no foreign keys. `ehos_app` may only read it, and triggers refuse a change or a delete
to the owner too, as on `audit_events`.

**Each table of the list refuses `TRUNCATE`**, to `ehos_app`, which does not hold the right, and to
the owner, by a trigger, as `audit_events` does. A row is named in the trace by its id, or by the
columns of its key where it has no id.

**The trigger's function** runs as the owner (`SECURITY DEFINER`), with a fixed `search_path` and
every name qualified. So it writes where `ehos_app` cannot, and a temporary table that `ehos_app`
makes under the same name catches nothing. Nobody else may execute it, or the one that reports: `ehos_app`
could otherwise hang them on a temporary table and write notes of changes never made.

**The link.** `audit_events` gets the transaction that wrote the row, set by a trigger, whatever the
insert says: an audit row added later cannot name an earlier transaction.

**The report.** A deferred constraint trigger on `state_changes` runs as the transaction commits, as
the owner. It looks for an allowed audit row of the same transaction. The match is by transaction,
not by what the audit row says. If there is none, it adds one row to `audit_events`, with a new
action and the change's number, table, operation, columns and values. The report commits with the
change, or neither does. It needs no list of what was checked, and finds the audit row by an index on
the transaction, never by a time, which a clock can move. A report explains no change, so a forged one hides nothing. Since it is
an audit row, nobody can delete it with the server's password, and it leaves the server with the
record once [D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
is built.

**The scheduled check** runs on each governance node each minute. It logs one warning in EHOS's own
logs for each change reported since its last pass, at most 100, and counts the rest. It reads by what
had committed then, not by time: a transaction can write its report, stay open, and commit an hour
later. It reads the changes from the trace, which the server
cannot write, by the same test as the trigger. A report whose transaction changed no right is forged:
it is counted in a warning of its own, and nothing it holds is read. A pass that the
database refuses is made again a minute later. A node that starts looks back over the
last day, so a restart can log a report twice. The logs miss one only after more than a day with no node, or
when its transaction stayed open for more than a day and committed while no node ran. The report stays
in the audit record.

**A migration that changes these tables** writes its audit row in its own transaction, as EHOS does.
The migration of `github_accounts` already does. It is not exempt because it runs as the owner: then
whoever has the owner's password would be exempt as well.

**The upgrade** has an order, since a decision writes the change first and its audit row last. First,
alone in its transaction, `audit_events` gets its column, empty for old rows, and the trigger that
fills it. Then come the indexes and `state_changes`, and each table gets its trigger in a transaction of its own.
So the migration never holds two of these tables at once, and no change is traced whose audit row
has no transaction. The two indexes on the transaction are built in between, while EHOS writes. Each other step waits at most 5 seconds for its lock, then fails, and runs again as the
pod starts again. No table is rewritten. The triggers work whichever release writes, since both write
the audit row in the transaction of the change. Changes made before the migration are not traced.

### Consequences

- Good, because a role binding written with raw SQL is reported as it commits, with the role,
  the principal, the time and the network address it came from.
- Good, because the report needs no running process: it is written while the governance plane is down.
- Good, because the trace stays when the report is avoided: someone who compares `state_changes`
  with the audit record by hand sees the change that a forged audit row claims to explain.
- Good, because a defect of ours, a new decision that forgets its audit row, is reported too.
- Bad, because the change is found, not stopped. Until a person acts, the right holds.
- Bad, because `ehos_app` may insert audit rows. Someone who adds a false one in the same
  transaction gets no report (#571). So does any allowed decision there, whatever it decides. The trace
  keeps the change.
- Bad, because whoever holds the owner's password, or is the database's superuser, can drop the
  triggers and empty the trace. The migrations of each start hold that password
  ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569)).
- Bad, because someone who controls the governance plane's code can stop the lines in the logs. The
  trace and the report are still written.
- Bad, because the network address is often that of a governance plane's pod, the only ones that the
  network rule admits. It then says little.
- Bad, because the database now writes audit rows too. A change of `audit_events` must keep that
  function working, or a change of rights with no audit row fails to commit.
- Bad, because what sends the audit record off the server must also read the rows that the database
  wrote. Step 3.2 of the plan has to provide for it.
- Bad, because a forged session, code, token or client key is outside it (above).
- Bad, because the logs name 100 changes a minute at most. Someone who makes more than 100 at once can keep one
  of them out of the logs, where it is only counted. The audit record has each.
- Bad, because the link is a transaction's number. A database rebuilt from a logical dump counts from the
  start again, so a change by hand there can meet the number of an old audit row, and is then not
  reported. The trace keeps it.
- Bad, because each allowed audit row now has an entry in one more index.
- Bad, because the migration locks each table for a moment, and up to 5 seconds pass while other
  writes to it wait behind the lock.
- Bad, because a pod of the release before refuses every decision from the first of these migrations until
  the new pod serves, as in each upgrade that brings a migration. A lock that is not given in time makes that longer.
  Until then nobody can remove a right through EHOS. So driver 4 holds for sign-ins and for what is read, not for decisions.
- Bad, because a workload's row deleted by hand and put back under another application is traced as the deletion alone.
  The new row is not, since EHOS makes one with no decision. Who reads the report has to look at the row that is there now.
- Bad, because a rollback of these migrations deletes the trace, while the reports stay in the audit record. Nobody can then
  tell a true report from a forged one, except with a backup from before the rollback.
- Bad, because a migration that changes these tables and forgets its audit row raises a false report
  on every installation. Only the review of migrations catches it, since a test's database is empty
  when it migrates.
- Bad, because a pod of a release that does not trace the license tables writes them with no audit
  row: as it keeps an answer of the license server, writes the end of a license by its time, or
  records the release's revocations or the end of the second factor's cover as it loads. While an upgrade rolls out, each such write raises
  a false report.
- Neutral: `state_changes` grows with changes of rights and with deployments, by less than the audit
  record does. Nothing deletes its rows, as nothing deletes the audit record's.

### Confirmation

In `test/ehos/audit/changes_outside_test.exs`, whose tests commit, outside the suite's sandbox: a
sandboxed test is one transaction, where any audit row would explain any change. What needs no
commit is in `test/ehos/repo/rights_trace_test.exs`, which asks for the report before it rolls back.

- A role binding written by raw SQL as `ehos_app` is reported once, and one written through EHOS is
  not. A change of each table of the list, made by hand, is traced and reported.
- A person given another's id, and a deployment brought back in force, are traced.
- An audit row of another transaction, or of a refusal, explains nothing. A forged report hides none, and
  none stops the process that logs them, whatever it holds.
- Each table of the list refuses `TRUNCATE`, to `ehos_app` and to the owner. A test reads the tables
  from the catalogue, so a table traced later is held to it too.
- `ehos_app` is refused an insert, update, delete and truncate of `state_changes`, the disabling of a
  trigger and `session_replication_role`; a temporary table of the same name catches no row; an
  audit row that names another transaction gets its own.
- No value of a password, a secret, a key, a code or an email address is in a row of the trace.
- Every table of the schema is named as one that holds rights or one that does not.
- The migration runs on a database with audit rows, and an insert that does not know the new column
  still works.

## Pros and cons of the options

### Triggers that fill `state_changes`, and a report at commit

- Good, because a prototype on PostgreSQL 18.6 behaved as "Confirmation" says of `ehos_app`, of a
  forged transaction, of a forged report, and of an audit row written in a savepoint.
- Good, because raw SQL is found whatever its shape, also a delete by a foreign key's cascade.
- Bad, because the evidence is in two tables, and part of the logic is in PL/pgSQL.

### The same triggers, and a scheduled comparison

- Good, because the database holds one function fewer.
- Bad, because `ehos_app` writes the report, so it can also write it first: a forged report for a
  change's number makes the true one a duplicate, and an open transaction makes the check wait.
- Bad, because `ehos_app` cannot mark a change as checked. Each pass compares the whole trace, or keeps
  a mark that a transaction held open passes under.

### Writes only through `SECURITY DEFINER` functions

- Good, because no change is possible without an audit row that says what changed, at once.
- Bad, because it does not say who: `ehos_app` calls the function with any actor, so a person who
  has the password binds the role under another's name. The forged name is #571 again.
- Bad, because every write above moves from Ecto to a function in the database, with its checks,
  refusals and unique-index messages: some 40 places in more than ten contexts.
- Bad, because an upgrade needs care: what a pod of the release before still writes outside a decision
  fails once the rights are revoked.

### A refusal at commit

- Good, because the change does not happen.
- Bad, because the person sees the refusal, adds an audit row, and tries again. Nothing is left to
  report: the refused transaction leaves no trace.
- Bad, because a path of ours that forgets its row then fails for the user. It can be added later, on
  the same column, once the reports have been silent for some releases.

### Carbonite

- Good, because it is a maintained library, with 865,000 downloads.
- Bad, because its trigger reads a session setting, `carbonite.override_mode`, that any database role
  may set, and then records nothing. It is made for tests, and it fails driver 1.
- Bad, because its trigger writes as the role that made the change, so `ehos_app` needs the right to
  write the trace.
- Bad, because it refuses a write whose transaction did not first insert a row of its own, which a
  pod of the release before does not do.

## More information

Decided under [#2442](https://github.com/EmpoweredHouse/eh-os/issues/2442), step 2.4 of
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md), and accepted by the user on
28 December 2026. `second_factor_requirement` came to `main` after the record was written, and was
added to the tables as it was built; so were `second_factor_cover` and `second_factor_renewals`, on
29 December 2026 ([#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961)). On 30 December 2026, the user
decided three more things. Every table of the list refuses `TRUNCATE`. `licenses`, `license_revocations` and
`licensing_feature_ends` are added, since the end of the Enterprise license decides whom the requirement covers.
The end of the cover in `second_factor_cover` is traced too. The writes of these that no person makes are
decisions of the governance plane, recorded as `license.receive`, `license.release_revocation`, `license.end`
and `license.second_factor_cover`.

Revisit when EHOS gets a key outside the governance plane (#571), which would let the check tell a
forged audit row from a true one, or when migrations stop running as the owner on every start (#569).

The red team of this record ran on 25 December 2026, one round, before the user was asked. It moved
the report from a scheduled comparison into the database, added `deployments`, `person_email_changes`
and new rows of `manifest_versions` to the tables, and set the order of the migration.
Its report is on [the issue](https://github.com/EmpoweredHouse/eh-os/issues/2442#issuecomment-8133938468).

The reviews of the code, on 28 December 2026, found that a person could be given an administrator's id, and an
ended deployment brought back in force, with no trace. So each trigger now names what it leaves out, and not
what it traces, and the tables that a right names are traced too. They also found that one forged report
could stop the process that logs them.
