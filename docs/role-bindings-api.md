# The role bindings API

A person or an agent holds what a role grants where the role is bound to them
([D-31](adr/0031-roles-and-the-union-credential.md)). These calls do what the console's Role bindings
page does, through the same functions, with the same checks and the same audit record.
`ehosctl role-bindings` is built on them. Set by Stage 7's step 9
([#340](https://github.com/EmpoweredHouse/eh-os/issues/340)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal, counted with the environments' and the versions'. A refusal is
`{"error": "<code>", "message": "<sentence>"}`, with the code of [refusals.md](refusals.md) and the
page's own sentence.

A principal and a binding are named by their `id`, which the listings below give; an application
and an environment by their names.

## Who may do what

Each call but the list of platform roles needs `ehos.role_binding.manage`. The platform roles are
the same in each installation, so each person or agent with a credential can read them. Listing
role bindings needs `ehos.role_binding.manage` anywhere, and lists the bindings inside
every scope where it is held. Binding and unbinding need it over the binding's own scope, and
beyond that:

- **a platform role** (`ehos.…`) is refused, `escalation`, unless the binder also holds, in that
  scope, every capability the role grants;
- **an application's role** is bound in one application × environment, and must be a role of the
  version in force there;
- **an agent** is never bound a role that grants something its owner does not hold there,
  `beyond_owner`.

A refused read is recorded as `role_binding.read`, an allowed one is not. Every binding and
unbinding is recorded, allowed or refused, as on the page. A change asks for
`ehos.role_binding.manage` before it looks up any name or id it was given, so someone who manages
no binding is answered 403 whether or not they exist, and the record keeps what they gave.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/role-bindings` | 200 `{"role_bindings": [...]}`, by role and then by when each was made |
| `GET /api/v1/role-bindings/roles` | 200 `{"roles": [...]}`: the platform roles, by name, as the page describes them |
| `GET /api/v1/role-bindings/principals` | 200 `{"principals": [...]}`: whom a binding may name, as the page's form offers them |
| `POST /api/v1/role-bindings` `{"principal", "role", "application"?, "environment"?, "duration"?, "reason"?}` | 201 `{"role_binding": {"id", "role", "principal", "sign_in_links_ended", "expires_at", "reason"}}` |
| `DELETE /api/v1/role-bindings/:id` | 200 `{"role_binding": {"id", "role"}}` |

A listed binding is:

```json
{"id": "…", "role": "ledger.clerk",
 "held_by": {"id": "…", "kind": "person", "name": "ada@example.com"},
 "application": "ledger", "environment": "staging", "gone": false, "beyond_owner": false,
 "included_by": null, "granted_by": "grace@example.com", "rule": null, "through": null,
 "from_template": null, "expires_at": null, "reason": null}
```

- `held_by.kind` is `person` or `agent`; an agent's `name` says whose agent it is.
- `application` and `environment` are null where the binding holds across them: a platform role
  at the whole platform, or at one application.
- `gone`: the version in force no longer has the role, so the binding grants nothing.
- `beyond_owner`: an agent's role grants something its owner does not hold there, which the agent
  then does not hold either.
- `included_by`: another role binding of the same principal in this listing,
  `{"id", "role", "application", "environment"}`, whose platform role includes this role at this
  place, or that holds the same role at a place that contains this one. The binding then adds
  nothing, and the page says that you can remove it. The nearest place wins: the same place, then
  the application, then the whole platform. An agent's role binding that is `beyond_owner` still
  grants what its owner holds there, so it can include another. `included_by` is null when
  the listing has no such role binding, and for each role of an application. The listing has only
  the role bindings in the places where you manage them, so a role binding elsewhere can include
  this role without `included_by` naming it.
- `granted_by`: the email of the person who made the binding, an agent's name as `held_by` gives
  one, or null for a binding EHOS's release command made.
- `rule` and `through`: for a binding a person made through their application under their role's
  rule ([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md),
  [grants-api.md](grants-api.md)), the role of theirs whose `may_grant` named it and that
  application's name. Both are null for a binding made here or in the console.
- `from_template`: the name of the environment template whose role entry made the binding in an
  ephemeral environment, or null; the name is marked `(removed)` when that template is removed,
  since a later template can take its name
  ([D-161](adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)).
  `granted_by` is then the person who set the role entry. Such a binding gives no rule to grant
  by. When a person who manages role bindings binds the same role there, the binding is theirs,
  and `from_template` is null.

A platform role is:

```json
{"name": "ehos.application_administrator",
 "description": "Runs an application: deploys it, manages its secrets and role bindings, and reads its logs. It cannot approve a promotion to production.",
 "includes": ["ehos.log_reader", "ehos.registrar"], "platform_only": false, "production_only": false,
 "capabilities": [{"name": "ehos.application.deploy", "description": "…"}]}
```

- `description`: what the role is for, as the page says it.
- `includes`: the other platform roles that this role includes. This role grants each capability
  that they grant. Where it holds, a role binding of one of them adds nothing. `ehos.member` is
  never in the list: it keeps the console open when a person loses each other role.
- `platform_only`: the role can be bound only at the whole platform.
- `production_only`: in an environment, the role can be bound only in a production environment.
- `capabilities`: each capability that the role grants, with its description from the catalogue.

A principal is a person who is not disabled, `{"id", "kind": "person", "email"}`, or an agent
whose owner is not disabled, `{"id", "kind": "agent", "name", "owner"}` with its owner's email:
people first, by email, then agents, by owner and name, as the page's form shows them. A disabled person is not bound: the
call is answered `not_found`, as for an id no one has, with no refusal of its own.
A role bound while they were disabled would come into force when someone enabled them again
(#714). The bindings they held before they were disabled stay, and grant nothing until then.
An agent of a disabled owner, which holds only what its owner holds, is answered `not_found` too
(#726).

A binding names no `application` for the whole platform, an `application` alone for all of it, and
an `application` with an `environment` for one of its environments. `sign_in_links_ended` counts the
sign-in links of someone who had not joined yet that the binding ended
([D-47](adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)): they ask the login page for a
new one, or are invited again.

### A role binding to a production environment's data

A role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment opens the
data of that environment. It ends, and its binder gives a reason for it:

- `reason` is required. It is one line of 10 to 500 characters, with no control or invisible
  characters. EHOS removes the spaces at its start and end.
- `duration` is the time until the role binding ends, in seconds. It is a whole number from 3600
  (1 hour) to the longest time that the installation allows. If you do not give it, the default
  time of the installation applies. The chart sets both times in `dataAccess.productionBinding`.
  By default, they are 24 hours and 7 days.
- EHOS counts the end from the time that it makes the role binding. The answer and the listing give
  it as `expires_at`, in ISO 8601.

Other role bindings have no end and no reason. Their `expires_at` and `reason` are `null`.

To keep the access, bind the same role to the same person in the same environment again before it
ends. EHOS does not refuse this as `already_bound`. It changes the same role binding: the end, the
reason and the binder become the new ones. The audit record keeps the old ones. To end the access
earlier, bind it again with a shorter `duration`, or remove the role binding.

## Refusals

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.role_binding.manage` is not held where the call needs it |
| 403 | `escalation`, `beyond_owner` | A platform role grants something the binder does not hold there; an agent's role, something its owner does not |
| 404 | `not_found` | No binding of that id, or no person who is not disabled, and no agent whose owner is not disabled, of that id |
| 404 | `unknown_scope` | No application or environment of that name, or an ephemeral environment of another application, which holds nothing of this one (D-98, #654); told only to someone who manages bindings at the whole platform, anyone else is answered `forbidden` |
| 409 | `already_bound` | The role is bound to them there already |
| 409 | `not_in_force` | The role is not one of the version in force there |
| 409 | `last_administrator` | The last `ehos.administrator` of the whole platform, held by someone not disabled, is kept |
| 422 | `invalid` | A field: `principal` or `role` missing, a field that is not text, an `environment` without its `application` |
| 422 | `reason_required` | A role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment has no `reason` |
| 422 | `invalid_reason` | The `reason` is not one line of 10 to 500 characters, or it holds a control or invisible character |
| 422 | `invalid_duration` | The `duration` is not a whole number of seconds from 1 hour to the longest time the installation allows |
| 422 | `not_expiring` | A `reason` or a `duration` is given for another role binding, which has no end |
| 422 | `unknown_role`, `platform_only`, `production_only`, `needs_environment`, `wrong_application` | Not a role; a role that holds only at the whole platform; a role that approves only in production (`ehos.process_owner`, D-105) bound in an environment that is not production; an application's role bound outside one environment; a role of another application than the one named |
