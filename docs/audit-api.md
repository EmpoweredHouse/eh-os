# The audit record API

EHOS records every decision it makes, allowed and refused
([D-39](adr/0039-audit-record-of-platform-decisions.md)). These calls read it as the console's Audit page
and My activity page do, through the same functions: the record inside the scopes where the caller
may read it, and what was done in the caller's own name
([D-82](adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)).
`ehosctl audit` and `ehosctl activity` are built on them. Set by Stage 7's step 10
([#343](https://github.com/EmpoweredHouse/eh-os/issues/343)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)). At
most 600 calls a minute reach `/api/v1/audit` from one principal, counted with the environments', the
role bindings' and the versions', and as many reach `/api/v1/me`. A refusal is
`{"error": "<code>", "message": "<sentence>"}`, with the code of [refusals.md](refusals.md).

| Call | Needs | Answer |
| --- | --- | --- |
| `GET /api/v1/audit?limit=&after=&where=&outcome=` | `ehos.audit.read`, held anywhere | 200 `{"events": [...]}`: the rows inside every scope where it is held, newest first |
| `GET /api/v1/me/activity?limit=&after=` | nothing | 200 `{"events": [...]}`: the rows whose actor is the caller or one of their agents, newest first |

`ehos.audit.read` held at the whole platform reads every row; held for one application, that
application's. A row without an application, such as a person's or a sign-in's, belongs to the
whole platform. A person's activity never holds a row where someone else acted on them.

Two parameters narrow the record, as the selects of the Audit page do:

- `where=application:<name>` gives the rows of one application, and `where=environment:<name>`
  the rows of one environment, of each application in it.
- `outcome=refused` gives the refusals, and `outcome=allowed` the decisions that EHOS allowed.

A page holds the newest rows that match, up to `limit`. A name that no application or environment
has today gives no rows. A place outside the scopes where the caller reads the record also gives
no rows.

A refused read of the record is recorded as `audit.read`; an allowed read is not, and reading
one's own activity is never refused.

## A row

```json
{"id": "…", "occurred_at": "2026-10-10T18:32:31.004211Z",
 "actor": "ada@example.com", "via": "api", "action": "role_binding.bind",
 "capability": "ehos.role_binding.manage", "outcome": "refused", "reason": "not_in_force",
 "application": "ledger", "environment": "staging", "subject": "bob@example.com",
 "details": {"role": "ledger.nope"}}
```

- `actor` is who acted, an agent's name saying whose agent it is, or null: a release command
  (`via: release`), EHOS itself (`via: governance`), or nobody signed in.
- `via` is the surface the decision came through: `console`, `api`, `release`, or `governance` for
  what EHOS decided on its own, such as an expiry, a withdrawal or a secret's rotation. It is `ei`
  for a read through the role `ei`, and for a token request that names a recipient EHOS has, whoever
  sent it. A token request whose `recipient:` id EHOS does not have is `api`, with no `actor`.
- `reason` is the code of a refusal, as [refusals.md](refusals.md) names it, or null for one
  allowed.
- `application` and `environment` say where it was decided; null for the whole platform.
- `subject` is the person or agent it was about, when there is one.
- `details` holds what the decision recorded beside, each string bounded as
  [D-46](adr/0046-audit-records-own-account-links-and-api-refusals.md) bounds it.

## A right changed outside EHOS

A row with the action `rights.change_outside` is a report. Someone changed who may do what straight
in EHOS's database, and no decision of EHOS explains the change
([D-266](adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)).
The database adds the row itself. EHOS also writes a warning to its own logs, within a minute.

The row has no `actor`, since the database does not know the person. Its `details` hold what the
database knows:

- `table`, `row` and `operation` say what changed: `insert`, `update` or `delete`.
- `columns` names the columns that changed. A password, a secret or an email address is only named.
- `values` holds the ids, roles, scopes and ends of the row, and `was` what an update replaced, the row's id included.
- `database_role` and `address` say which role signed in to the database, and from where.
- `change` is the number of the change in the table `state_changes`.

Someone who has the password of EHOS's database role can also add a row with this action by hand. If the
database transaction that added the row changed no right, EHOS writes a different warning to its logs, with
the number of such rows.

EHOS does not undo the change. If nobody on your team made it, do these steps:

1. In EHOS's database, find the change that the report is about. Put the `id` of the report in this query:

   ```sql
   SELECT change.*
   FROM audit_events AS report
   JOIN state_changes AS change
     ON change.transaction = report.transaction
    AND change.id::text = report.details ->> 'change'
   WHERE report.id = '<the id of the report>';
   ```

   The running server cannot write the table `state_changes`, and cannot choose the `transaction` of a report.
2. Compare the row with the report. If the query gives no row, or the two differ, someone added the report by
   hand. Then do not act on what the report says. Read the newest rows of `state_changes` instead.
3. In the console, find the right that the row names. Compare its person, role and scope with `kept` in the row.
   The right can have changed since the report. If the row is a `delete` in `workloads`, look for a new row with
   the same `id` in `workloads`. The database does not trace a new row there, which can name another application.
4. Remove the right in the console, for example the role binding. The console does not show the recipients of
   the role `ei`: remove a recipient or its key [through EHOS's API](installation-api.md#the-recipients-of-the-role-ei).
   If the `table` is `ei_export_documents`, the row says what an application lets out to those recipients.
   Neither the console nor the API changes it. Do these steps:
   - Remove each key of each recipient, so that nothing more leaves. Do not remove the recipients. You cannot
     undo that, and a recipient that you add again gets other pseudonyms.
   - If no deployment and no build names the row, the owner of the database deletes it. If one does, the owner
     puts back in `document` the file `ei_export.json` of the [bundle](bundle.md) that this deployment or build came
     with. Do not use the file of a newer bundle: nobody approved it for production. The database reports this change
     too.
   - Do not add new keys yet. Step 8 says when.
5. If you removed a role binding, read the newest row of `state_changes` for the same `row_id`. Its `operation` is
   `delete`, and its `kept` says what EHOS removed. If that is not the right you compared, someone changed it meanwhile. Start again from step 3.
6. Change the password of the database role that `database_role` in the row names. A connection that is open stays
   open after that. So end each connection of that role with `pg_terminate_backend`, as a role with the right to do so.
   If the role is `ehos_app`, EHOS's own server signs in as it, with the password in a Secret. EHOS cannot read its
   database until that Secret has the new password and the pods of the server restart. The values of
   [the chart](../deploy/charts/ehos/README.md) name the Secret:
   `governance.database.cloudnativepg.runtimeRoleSecret` or `governance.database.runtimeSecretName`. If neither is
   set, the chart made the Secret, and its name ends with `-runtime`.
7. Find out who had the old password, or who could run code in EHOS. Take that access away. If they could also read
   the new password, do step 6 again.
8. If you removed the keys of the recipients, read each row of `state_changes` that is newer than the row of step 1.
   It has also the changes that gave no report. If your team did not make one of them, do the steps from step 3
   for that row. If your team made them all, add a new key to each recipient. Do not add a key before that:
   whoever made the change could change again what leaves.

If someone rolled back the migrations of EHOS's database after the report, the old rows of `state_changes` are
gone. The query then gives no row for a true report too. Restore a backup from before the rollback to compare them.

An upgrade of EHOS that changes rights records a decision of its own, so it gives no report.

## Pages

`limit` is a whole number from 1 to 500, 100 when left out. When a page is full, the answer names
the next one in a `Link` header, `<…?after=<cursor>&limit=…>; rel="next"`, with the same
`where` and `outcome`. The cursor is opaque:
give it back as it is. A page that is not full is the last, and has no `Link`; the page after a
full last page is empty.

A walk through the pages reads the record as each page finds it. A decision is written when it is
made and seen when its transaction ends, so one whose transaction ends after the walk has passed
its time is seen by the next walk, not this one.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `GET /api/v1/audit` by someone who holds `ehos.audit.read` nowhere |
| 422 | `invalid` | `limit` is not a whole number from 1 to 500, or `after` is not a cursor this API gave, or `where` or `outcome` is not one of the values above |
