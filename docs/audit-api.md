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
