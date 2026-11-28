# The versions API

An application's manifest is kept as a version, and a version is in force in no environment until
a deployment puts it in force there, in production a promotion's deployment
([D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md),
[D-154](adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md)). These calls list the versions, as the console's application page does, and
compare one with the version in force in an environment, with the same checks and the same audit
record. Nobody puts a version in force with them. A version that a person put in force by hand
before an upgrade stays in force until the next deployment there. Submitting a manifest is
`POST /api/v1/applications/manifests` ([manifest.md](manifest.md)).
`ehosctl apps register | show | review` is built on them. Set by Stage 7's step 9
([#340](https://github.com/EmpoweredHouse/eh-os/issues/340)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal, counted with the environments' and the role bindings'. A refusal is
`{"error": "<code>", "message": "<sentence>"}`, with the code of [refusals.md](refusals.md) and its
sentence.

An application and an environment are named by their names, and a version by its digest,
`sha256:` and 64 hexadecimal digits, which the submission and the listing give.

## Who may do what

Each call needs `ehos.application.register`. Listing needs it for the application or in any of its
environments, and lists only the environments where it is held. Reviewing needs it for the
application in that environment.

A refused listing is recorded as `manifest.read`, an allowed one is not. A refused review is
recorded as `manifest.review`, an allowed one changes nothing and is not. The record says it came
through the API, `via: api`. A review asks for the capability before it looks up the version, in the
environment named or, when no environment has that name, for the whole application, so someone who
may not is answered 403 whether or not the version exists, and the record keeps what they gave.

An unknown application is answered 404 only to someone who holds `ehos.application.register` at the
whole platform, and so could see every application, as the application page tells it. Anyone else
is answered 403.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/versions` | 200 `{"application", "kind", "versions": [...], "environments": [...]}` |
| `GET /api/v1/applications/:name/versions/:digest/review?environment=E` | 200 `{"review": {...}}` |

`kind` is `application`, or `service` for a utility service, whose versions offer no role.
A version is `{"digest", "authority_digest", "submitted_at", "roles", "egress"}`, newest first,
each role with its `name`, `label`, `capabilities` and `may_grant`, the roles it may grant (empty
when it has no rule, D-112), each capability with its `name`, `label`, `kind` (`command`, `query`
or `record`) and `principals`, and `egress` the hosts outside the installation the version lets
the workload reach, each `host:port`, empty when none (D-135). An environment is `{"name", "in_force"}`, `in_force` the
digest of the version in force there, or null.

A review is what the version changes against the version in force in the environment, which a
deployment of it there would put in force:

```json
{"review": {
  "application": "ledger", "environment": "staging",
  "version": "sha256:…", "in_force": "sha256:…", "authority": "changed",
  "diff": {"capabilities_added": [], "capabilities_removed": [], "roles_added": [],
           "roles_removed": [], "roles_grown": {"ledger.auditor": ["ledger.close_month"]},
           "roles_shrunk": {}, "grants_widened": {"ledger.clerk": ["ledger.reader"]},
           "grants_narrowed": {}, "egress_added": ["registry.example.org:443"],
           "egress_removed": [], "publications_added": ["ledger.entry_recorded.v1"],
           "publications_removed": [], "publications_changed": [],
           "subscriptions_added": ["billing.invoice_issued.v1"], "subscriptions_removed": []},
  "described": {"capabilities": {…}, "roles_added": [], "redescribed": [], "grants_changed": [],
                "grantable_grown": [{"role": "ledger.auditor", "granted_by": ["ledger.clerk"],
                                     "gains": ["ledger.close_month"], "may_grant": []}],
                "publications_added": [{"name": "ledger.entry_recorded.v1",
                                        "fields": ["amount: decimal", "entry_id: id"],
                                        "idempotent_on": ["entry_id"]}]}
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
- `publications_added` and `publications_removed` name the integration events the version starts or
  stops publishing. `publications_changed` lists each publication both have whose fields or
  `idempotent_on` changed: `fields_added` and `fields_removed`, each `name: type`, so a field
  retyped is one removed and one added, and `idempotent_on`, `{"from", "to"}` or null.
  `subscriptions_added` and `subscriptions_removed` name the events of other applications it starts
  or stops subscribing to
  ([D-41](adr/0041-integration-events-publish-consumes-and-inbox.md)).
- `described` says each capability the diff names as a person reads it, each role added with what
  binding it grants, and each capability or role whose label, kind or principals changed under the
  same name; `grants_changed` are those whose kind or principals did, which change what a binding
  lets someone do. `publications_added` gives each event the version starts to publish with the
  fields it carries, each `name: type`, and its `idempotent_on`: what would leave the application.
- `grantable_grown` names each role that grows, or whose grant rule widens, under a rule that named
  it before and still does, with the roles whose rule that is, `granted_by`: everyone bound to one
  of them may give more than before, though their own rule did not change. Above, the clerk's rule
  named the auditor in force and still does, and the auditor gains `ledger.close_month`. `gains`
  are the capabilities it gains and `may_grant` the roles its rule adds. A rule that starts naming
  a role is in `grants_widened` instead, and only the rules that name the role itself are said, one
  step: a role whose rule names one of `granted_by` is not, though whoever holds it may also give
  more, through them. A capability whose kind or
  principals change is in `grants_changed`, for every role that holds it (#722).

## Putting a version in force

Nobody puts a version in force by hand: no call here does it. A deployment puts its version in
force: deploy it with `ehosctl deploy`, and in production ask for a promotion of a candidate. To
take a capability away without a deployment, remove the role bindings that grant it. A credential
issued from then on does not grant it, and one issued before keeps it until it expires, within ten
minutes.

## Refusals

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.application.register` is not held where the call needs it |
| 404 | `not_found` | No application of that name, to someone who could see every application; no version of that digest, or no environment of that name, to someone allowed there |
| 409 | `not_its_environment` | The environment is an ephemeral one that belongs to another application, whose versions alone are reviewed there ([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)) |
| 422 | `invalid` | `environment` missing or not text |
