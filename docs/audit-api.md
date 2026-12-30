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
   If the `table` is `ei_export_documents`, `deployments`, `environments` or `applications`, the change can let more
   out to those recipients. Then remove each key of each recipient, so that nothing more leaves. Do not remove the
   recipients. You cannot undo that, and a recipient that you add again gets other pseudonyms.
5. If you removed a role binding, read the newest row of `state_changes` for the same `row_id`. Its `operation` is
   `delete`, and its `kept` says what EHOS removed. If that is not the right you compared, someone changed it meanwhile. Start again from step 3.
6. Change the password of the database role that `database_role` in the row names:
   - EHOS's server signs in as `ehos_app`, and its migrations as the owner of the database. Each password is in a
     Secret. With CloudNativePG, the Secret of `ehos_app` is `ehos-governance-db-runtime`, or the one that
     `governance.database.cloudnativepg.runtimeRoleSecret` names. The Secret of the owner is `ehos-governance-db-app`.
     With another database, the values `governance.database.runtimeSecretName` and `governance.database.secretName` of
     [the chart](../deploy/charts/ehos/README.md) name the two.
   - Change the password in the role, and in each key of the Secret that holds it. For `ehos_app` with CloudNativePG,
     change it in the Secret only. CloudNativePG then gives it to the role. Use only letters and digits, because EHOS
     reads the password from a URL.
   - When the database refuses the old password, end each connection of the role with `pg_terminate_backend`. A
     connection that is open stays open after the password changes.
   - If the role is `ehos_app`, restart the pods of the server. EHOS cannot read its database until then.
   - If you removed the keys of the recipients in step 4, list them again. Remove each key that someone added since.
7. Find out who had the old password, or who could run code in EHOS. Take that access away. If they could also read
   the new password, do step 6 again.
8. If you removed the keys of the recipients, do the steps of
   [the next section](#before-you-add-new-keys-for-the-recipients). Do not add a new key before that.

If someone rolled back the migrations of EHOS's database after the report, the old rows of `state_changes` are
gone. The query then gives no row for a true report too. Restore a backup from before the rollback to compare them.

An upgrade of EHOS that changes rights records a decision of its own, so it gives no report.

### Before you add new keys for the recipients

The database of EHOS says what leaves to the recipients of the role `ei`. The trace does not hold each change that can
let more out. So do not look for the changes: compare what leaves now with what your team approved. Do these steps
after you took the access away, with the owner of the database, and while no deployment to production is under way:

1. List the recipients through EHOS's API. Remove each one that nobody on your team added, and each key that is there.
2. List the export document of each application that runs in production:

   ```sql
   SELECT DISTINCT ON (deployment.application_id, deployment.environment_id)
          application.name AS application, environment.name AS environment,
          deployment.id AS deployment, deployment.inserted_at, deployment.image,
          export.id AS export, export.document
   FROM deployments AS deployment
   JOIN applications AS application ON application.id = deployment.application_id
   JOIN environments AS environment ON environment.id = deployment.environment_id
   LEFT JOIN ei_export_documents AS export ON export.id = deployment.ei_export_document_id
   WHERE deployment.state IN ('pending', 'activating', 'active')
     AND environment.type = 'production'
     AND environment.removed_at IS NULL
     AND application.kind = 'application'
   ORDER BY deployment.application_id, deployment.environment_id,
            deployment.inserted_at DESC, deployment.id DESC;
   ```

3. Check each row that has a `document`. If a row has none, no view of that application leaves.
   - Is `deployment` the last one that your team put in production and that did not fail? After a secret changes, EHOS
     makes one itself, with the same `image`.
   - Does `document` say the same as the file `ei_export.json` of the [bundle](bundle.md) that this deployment came
     with? Do not compare it with a newer bundle: nobody approved that one for production.
4. If one answer is no, the owner of the database corrects the row. If they correct a `document`, they set its
   `exported_views` too: how many of its views have `exportable` true. Then do step 2 again.
5. When each answer is yes, the owner of the database deletes each export document that nothing names. EHOS keeps no
   such document. Someone could have added one for a later version to take:

   ```sql
   DELETE FROM ei_export_documents AS export
   WHERE NOT EXISTS (SELECT FROM deployments WHERE ei_export_document_id = export.id)
     AND NOT EXISTS (SELECT FROM application_builds WHERE ei_export_document_id = export.id);
   ```

6. Add a new key to each recipient.

These steps check the views that leave. They do not check the business description of an application or the domain
feed, and the database does not trace the tables that hold them.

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
