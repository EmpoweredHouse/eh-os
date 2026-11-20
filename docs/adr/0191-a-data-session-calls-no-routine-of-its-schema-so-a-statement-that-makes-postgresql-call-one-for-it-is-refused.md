---
status: accepted
date: 2026-11-20
decision-makers: [Emil]
consulted: [D-54, D-116, D-171, "#1075", PostgreSQL 18's CREATE VIEW, ALTER DEFAULT PRIVILEGES, ALTER FUNCTION and generated columns, CloudNativePG 1.30.1's DatabaseRole]
---

# D-191 · A data session calls no routine of its schema, so a statement that makes PostgreSQL call one for it is refused

*Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
"Capabilities" and "Consequences": what "no capability calls the application's functions" refuses;
and [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md),
"Two group roles per schema": the write group gets no `EXECUTE`.*

## Context and problem statement

[D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
says that no capability calls the application's functions. The grants Job takes `EXECUTE` on the
schema's routines from `PUBLIC`, on what exists and through the owner's default privileges, and
gives it to the runtime role only.
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
makes a session's role a member of `<schema>_read` or `<schema>_write`, which hold table and
sequence privileges and no `EXECUTE`, and left what the write group may execute to
[#1075](https://github.com/EmpoweredHouse/eh-os/issues/1075).

D-116 read the rule as one about what a person calls. PostgreSQL also calls a routine for the
person, and checks `EXECUTE` as the person's role when it does. Run on PostgreSQL 18.6 with the
grants Job's statements, a migration made after them and a role in each group, these are refused
with `permission denied for function`:

| A statement of a session | Write group | Read group |
| --- | --- | --- |
| `INSERT` that leaves a column to a default that calls a schema routine, such as `id uuid DEFAULT ehos_x.uuid_v7()` | refused | — |
| `INSERT` or `UPDATE` where a check constraint, a domain's check, a stored generated column or an index expression calls one | refused | — |
| `INSERT`, `UPDATE` or `DELETE` that fires a trigger whose `SECURITY INVOKER` function calls another schema routine | refused | — |
| `SELECT` from a view that calls one | refused | refused |
| `SELECT` from a table whose row-level security policy calls one | refused | refused |

The same `INSERT` with the column given works. A virtual generated column cannot call a
user-defined function in PostgreSQL 18. The table in #1075, which was written before D-171, missed
views and row-level security, so a read session is affected too.

Triggers and rules are the exception to the grants. PostgreSQL checks `EXECUTE` on a trigger
function at `CREATE TRIGGER`, not when the trigger fires, so a session's write fires the
application's triggers whatever the grants say:

- a `SECURITY INVOKER` trigger function runs as the session, and is refused only where it calls
  another routine of the schema;
- a `SECURITY DEFINER` trigger function runs as the owner, and calls what the owner may;
- a foreign key's `ON DELETE` or `ON UPDATE` action runs as the owner of the table it changes, and
  so do the triggers that action fires;
- a rule (`CREATE RULE`) on a table runs its actions with the privileges of the table's owner.

So a session runs the application's trigger functions and rules, some as the owner. A write
session is as safe as those are: the grants do not limit them.

## Decision drivers

- A session calls no routine of the schema itself, and no grant lets it call one that runs as the
  owner.
- What a session holds is the same at every moment, with no gap between a migration and the next
  grants.
- The applications EHOS knows today do not meet the limit: `eh_os_contract`'s triggers call only
  `pg_catalog`, and Ecto makes keys in the application.

## Considered options

1. A session calls no routine of its schema, and the limit is written down where a person meets it.
2. Both groups get `EXECUTE` on the schema's routines that are not `SECURITY DEFINER`.
3. Both groups get `EXECUTE` on every routine of the schema, by default privileges and on what exists.

## Decision outcome

Chosen option: **"A session calls no routine of its schema"**, because it keeps D-116's rule with
no new mechanism, and the second option needs one that the limit does not yet justify.

- The grants stay as they are: neither group gets `EXECUTE` on a routine of the schema.
- A statement for which PostgreSQL calls a routine of the schema, as the table above lists, is
  refused with PostgreSQL's own `permission denied for function`. EHOS adds no refusal of its own:
  the error goes from the instance to the person's client through the tunnel.
- The architecture's page and `ehosctl`'s page for data sessions say what is refused and what to
  do: give the column a value, or read the tables under the view.

### Consequences

- Good, because a session calls no routine of the schema itself, as the owner or as itself.
- Bad, because a session's write still fires the application's triggers and rules, some as the
  owner, as the context says. The grants cannot stop it. The application's team keeps a
  `SECURITY DEFINER` trigger function and a rule to what its table needs, as for the runtime
  role's writes.
- Good, because nothing changes in the grants, the Job or the operator.
- Bad, because a write session cannot insert into a table whose key comes from the application's
  own function, unless the person gives the key, and a session cannot read a view that calls one.
  The person then asks the application's team, or the team gives the column a default that
  PostgreSQL provides, such as `gen_random_uuid()` or `uuidv7()`.
- Bad, because the refusal is PostgreSQL's, and names the routine but not the reason. The pages
  give the reason.
- Neutral: the second option stays open. It is the next step if an application meets the limit.

### Confirmation

- `test/ehos/operator/grants_test.exs` holds that neither group may execute a routine made before or
  after the grants, and that a member of the write group is refused an `INSERT` through a default
  that calls one, and a member of the read group a `SELECT` from a view that calls one. It also
  holds that a write fires a `SECURITY DEFINER` trigger function, which runs as the owner.
- `test/cluster/binding_test.exs` holds that a session's role at each level is refused a direct
  call (P-3).

## Pros and cons of the options

### A session calls no routine of its schema

- Good, because it is D-116's rule, and the grants already make it true.
- Bad, because of the refusals in the table above.

### `EXECUTE` on the routines that are not `SECURITY DEFINER`

The grants Job gives both groups `EXECUTE` on the schema's invoker routines, and takes it from them
on every `SECURITY DEFINER` routine. A routine marked `SECURITY INVOKER` runs with the session's
privileges, so a session could call it, directly too, and do nothing it could not do by hand.

- Good, because every statement in the table works.
- Bad, because default privileges cannot tell a `SECURITY DEFINER` routine from an invoker one,
  and `ALTER FUNCTION … SECURITY DEFINER` keeps the grants a routine has. So the Job must check
  each routine, on what exists.
- Bad, because the grants Job runs before a deployment's migration, and again only when the
  binding, the instance, EHOS's image or the pull credential changes (`Ehos.Operator.Binding.job_name/3`).
  A grant on what exists misses every routine that a migration makes. The operator would need to
  run the grants again after each migration, which it does not see today: a migration runs in the
  application's own pods.
- Bad, because a grant by default privileges, revoked later on the definer routines, leaves a
  session able to run a new definer routine as the owner until the Job runs again.

### `EXECUTE` on every routine

- Good, because it is one statement, by default privileges and on what exists.
- Bad, because a session runs each `SECURITY DEFINER` routine as the owner, which may change the
  schema's structure. That is what D-116 refuses.

## More information

Decided under [#1075](https://github.com/EmpoweredHouse/eh-os/issues/1075), by the user on
20 November 2026, among the first two options.

Revisit when an application that EHOS deploys meets the limit: the second option, with a grants
pass that the operator runs after each migration.

Sources, checked on 19 November 2026: PostgreSQL 18's
[`CREATE VIEW`](https://www.postgresql.org/docs/18/sql-createview.html) ("the user of a view must
have permissions to call all functions used by the view"),
[`ALTER DEFAULT PRIVILEGES`](https://www.postgresql.org/docs/18/sql-alterdefaultprivileges.html),
[`ALTER FUNCTION`](https://www.postgresql.org/docs/18/sql-alterfunction.html) and
[generated columns](https://www.postgresql.org/docs/18/ddl-generated-columns.html); CloudNativePG
1.30.1's `RoleConfiguration`, whose `inherit` defaults to `true`, in `api/v1/cluster_types.go`.
