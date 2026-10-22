# The versions API

An application's manifest is kept as a version, and a version is in force in no environment until
someone activates it there ([D-32](adr/0032-application-manifest.md),
[D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). These calls do what the
console's application page does: list the versions, review what activating one would change, and
activate it, through the same functions, with the same checks and the same audit record. Submitting
a manifest is `POST /api/v1/applications/manifests` ([manifest.md](manifest.md)).
`ehosctl apps register | review | activate` is built on them. Set by Stage 7's step 9
([#340](https://github.com/EmpoweredHouse/eh-os/issues/340)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal, counted with the environments' and the role bindings'. A refusal is
`{"error": "<code>", "message": "<sentence>"}`, with the code of [refusals.md](refusals.md) and the
page's own sentence.

An application and an environment are named by their names, and a version by its digest,
`sha256:` and 64 hexadecimal digits, which the submission and the listing give.

## Who may do what

Each call needs `ehos.application.register`. Listing needs it for the application or in any of its
environments, and lists only the environments where it is held. Reviewing and activating need it
for the application in that environment.

A refused listing is recorded as `manifest.read`, an allowed one is not. A refused review is
recorded as `manifest.review`, an allowed one changes nothing and is not. Every activation is
recorded, allowed or refused, with what it changed: capabilities and roles added and removed, roles
that grew or shrank, and descriptions changed under the same name. The record says it came through
the API, `via: api`, as the console's says `via: console`. A review and an activation ask for the
capability before they look up the version, in the environment named or, when no environment has
that name, for the whole application, so someone who may not is answered 403 whether or not the
version exists, and the record keeps what they gave.

An unknown application is answered 404 only to someone who holds `ehos.application.register` at the
whole platform, and so could see every application, as the application page tells it. Anyone else
is answered 403.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/versions` | 200 `{"application", "versions": [...], "environments": [...]}` |
| `GET /api/v1/applications/:name/versions/:digest/review?environment=E` | 200 `{"review": {...}}` |
| `POST /api/v1/applications/:name/versions/:digest/activate` `{"environment", "replacing"}` | 200 `{"in_force": {"application", "environment", "version", "activated_at"}}` |

A version is `{"digest", "authority_digest", "submitted_at", "roles", "egress"}`, newest first,
each role with its `name`, `label`, `capabilities` and `may_grant`, the roles it may grant (empty
when it has no rule, D-112), each capability with its `name`, `label`, `kind` (`command`, `query`
or `record`) and `principals`, and `egress` the hosts outside the installation the version lets
the workload reach, each `host:port`, empty when none (D-135). An environment is `{"name", "in_force"}`, `in_force` the
digest of the version in force there, or null.

A review is what the console shows before it activates:

```json
{"review": {
  "application": "ledger", "environment": "staging",
  "version": "sha256:…", "in_force": "sha256:…", "authority": "changed",
  "diff": {"capabilities_added": [], "capabilities_removed": [], "roles_added": [],
           "roles_removed": [], "roles_grown": {"ledger.auditor": ["ledger.close_month"]},
           "roles_shrunk": {}, "grants_widened": {"ledger.clerk": ["ledger.reader"]},
           "grants_narrowed": {}, "egress_added": ["registry.example.org:443"],
           "egress_removed": []},
  "described": {"capabilities": {…}, "roles_added": [], "redescribed": [], "grants_changed": [],
                "grantable_grown": [{"role": "ledger.auditor", "granted_by": ["ledger.clerk"],
                                     "gains": ["ledger.close_month"], "may_grant": []}]},
  "hosts_kept": true
}}
```

- `authority` is `unchanged` when the version's authority digest is the one in force: it changes
  no one's authority, such as a new port or health path.
- A role in `roles_grown` gives everyone bound to it more than they had.
- A role in `grants_widened` lets everyone bound to it grant roles it could not grant before, a
  new role with a rule included; `grants_narrowed` names the roles a rule no longer names
  ([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
- `egress_added` and `egress_removed` name the hosts outside the installation the workload reaches,
  each `host:port`, that the version adds or no longer names: a host added is somewhere the
  application may then send data
  ([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
- `described` says each capability the diff names as a person reads it, each role added with what
  binding it grants, and each capability or role whose label, kind or principals changed under the
  same name; `grants_changed` are those whose kind or principals did, which change what a binding
  lets someone do.
- `grantable_grown` names each role that grows, or whose grant rule widens, under a rule that named
  it before and still does, with the roles whose rule that is, `granted_by`: everyone bound to one
  of them may give more than before, though their own rule did not change. Above, the clerk's rule
  named the auditor in force and still does, and the auditor gains `ledger.close_month`. `gains`
  are the capabilities it gains and `may_grant` the roles its rule adds. A rule that starts naming
  a role is in `grants_widened` instead, and only the rules that name the role itself are said, one
  step: a role whose rule names one of `granted_by` is not, though whoever holds it may also give
  more, through them. A capability whose kind or
  principals change is in `grants_changed`, for every role that holds it (#722).
- `hosts_kept` is false when the version names other hosts outside the installation than the
  deployment in force there: only a deployment changes those, so its activation is refused,
  `hosts_not_deployed`, and the version is deployed instead (D-135, as amended for #902). With
  nothing deployed there it is true.

An activation names in `replacing` the digest of the version it expects in force there, as its
review showed it, or null when none was. It is required: an activation where another version is
in force by then is refused, `changed`, as the console's is after its review. The API does not
require a review first, as a deployment does not: it is the caller's to show what changes before
they activate, as `ehosctl apps activate` does, and the record keeps the difference either way.

## Refusals

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.application.register` is not held where the call needs it |
| 404 | `not_found` | No application of that name, to someone who could see every application; no version of that digest, or no environment of that name, to someone allowed there |
| 409 | `changed` | The version in force there is not the one `replacing` names: review again |
| 409 | `not_its_environment` | The environment is an ephemeral one that belongs to another application, which alone is put in force there ([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)) |
| 409 | `hosts_not_deployed` | The version names other hosts outside the installation than the deployment in force there, which only a deployment changes: deploy the version instead ([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)) |
| 422 | `invalid` | `environment` missing or not text; `replacing` missing, or neither null nor the digest of one of the application's versions |
