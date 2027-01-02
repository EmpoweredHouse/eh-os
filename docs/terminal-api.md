# What a person's terminal reads

After `ehosctl login`
([D-89](adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)),
a terminal holds a credential for EHOS's API and knows nothing else. The calls under `/api/v1/me` tell
it which roles the person holds, and which applications they may use: where each one is, and what
they may do there. They also give what was done in the person's name, list and create their
agents, list the person's terminals and sign any of them out, give the addresses an AI assistant
connects to, and list the person's sign-ins from AI assistants and end any of them. Each answers or does what the console shows or does for the same person, and needs no
capability, because it reaches only what is the caller's. Set by Stage 7's step 5
([#328](https://github.com/EmpoweredHouse/eh-os/issues/328)), and step 10
([#343](https://github.com/EmpoweredHouse/eh-os/issues/343)) for the activity and the agents, and
step 14 ([#375](https://github.com/EmpoweredHouse/eh-os/issues/375)) for the terminals; the sign-ins from AI
assistants by [#2134](https://github.com/EmpoweredHouse/eh-os/issues/2134).

## Calling it

Every call carries a credential for the audience `ehos` as `Authorization: Bearer <credential>`:
the one `ehosctl` keeps, or one from the console's Credentials page. An allowed read is not
recorded. A refusal is answered as `{"error": "<code>", "message": "<sentence>"}`, in the words of
[refusals.md](refusals.md):

| Status | `error` | When | Recorded |
| --- | --- | --- | --- |
| 401 | `missing` | No credential, with `WWW-Authenticate: Bearer realm="ehos"` | No |
| 401 | `expired`, `wrong_audience`, `wrong_issuer`, `unknown_key`, `bad_signature`, `malformed` | A credential this installation does not accept for its API, with `error="invalid_token"` in the challenge | No |
| 401 | `unknown_principal` | The credential names nobody this installation knows | No |
| 401 | `disabled` | The person was disabled after the credential was issued | Yes, a refused `api.call` |
| 401 | `revoked` | A pipeline's credential whose trust was removed, or whose person was disabled, unlinked from the GitHub account or lost `ehos.application.deploy` ([deployment-identity-api.md](deployment-identity-api.md)) | Yes, a refused `api.call`, at most 60 a minute of one credential and 60 of its identity's |
| 403 | `deployment_identity` | A pipeline's credential on any route but those of [deployment-identity-api.md](deployment-identity-api.md), "What the credential may call" | Yes, a refused `api.call`, at most 60 a minute of one credential and 60 of its identity's |
| 403 | `presented` | A credential an application's workload exchanged for a person, on any route but those of [grants-api.md](grants-api.md), "What the credential may call" | Yes, a refused `api.call`, naming the person and the workload, at most 60 a minute of one credential and 60 of all the workload's presented ones |
| 403 | `workload` | An application's credential, which may only read the people, check what they may do in the application ([people-api.md](people-api.md)) and send mail ([mail-api.md](mail-api.md)): every route but `GET /api/v1/people`, `GET /api/v1/people/:id`, `POST /api/v1/people/capability-checks`, `POST /api/v1/mail` and `GET /api/v1`, and, through 0.5, `GET /api/people` and `GET /api/people/:id` | Yes, a refused `api.call`, at most 60 a minute of one credential and 60 of all its workload's, counted apart from those of a person's credential it presented |
| 429 | `too_many_calls` | More than 600 calls in a minute from one principal, or 60 to the two routes that check or register a document, with `Retry-After` in seconds; counted on each node of the governance plane, in fixed windows that start at its first call | No |
| 429 | `too_many_calls` | A body past 64 KiB while a node reads two others, or another sent with the same credential, with `Retry-After: 15`; the connection closes | No |

Every route of `/api/v1` answers the first five so, and `/api/v1/people`, `/api/v1/me`, the environments
and the resources ([environments-api.md](environments-api.md)), the audit record
([audit-api.md](audit-api.md)), the role bindings
([role-bindings-api.md](role-bindings-api.md)), an application's versions
([versions-api.md](versions-api.md)) and its deployments in an environment
([deployments-api.md](deployments-api.md)), its secrets ([secrets-api.md](secrets-api.md)), its trusts of GitHub repositories ([deployment-identity-api.md](deployment-identity-api.md)), its promotions ([promotions-api.md](promotions-api.md)), the installation ([installation-api.md](installation-api.md))
and `GET /api/v1` ([releases.md](releases.md)) the last as well. Every route answers its own refusals so too,
and every route that reads a document its 413 (`too_large`) (#335): the submission at
`/api/v1/applications/manifests` since Stage 7's step 9 (#340). Errors Phoenix renders itself, such as
a 400 for text EHOS cannot store, still answer `{"errors": {"detail": …}}`.

A body is read up to 64 KiB. Past it, a route reads on only for a credential that EHOS accepts,
with the body's length in `Content-Length`, up to 1 MiB for JSON or the document's own limit, and
within 60 seconds. Without such a credential the call is answered 401 as above, before the rest of
the body is read. A JSON body past 1 MiB, or past 64 KiB without `Content-Length`, is answered 413
by Phoenix. A call whose body is past 64 KiB, or sent in chunks, closes its connection after the
answer.
While the governance plane is stopped, a connection to EHOS's address fails, since it ends its
own TLS ([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)); a client reads it as Unavailable.

## `GET /api/v1/me/roles`

The roles bound to the caller and to their agents, as My roles lists them:

```json
{"roles": [
  {"role": "ledger.clerk", "held_by": {"kind": "person", "name": "ada@example.com"},
   "application": "ledger", "environment": "staging", "gone": false, "beyond_owner": false,
   "grant": {"by": "grace@example.com", "rule": "ledger.manager", "through": "ledger"},
   "from_template": null, "expires_at": null},
  {"role": "ehos.people_reader", "held_by": {"kind": "person", "name": "ada@example.com"},
   "application": null, "environment": null, "gone": false, "beyond_owner": false, "grant": null,
   "from_template": null, "expires_at": null}
]}
```

- `held_by.kind` is `person` or `agent`; an agent's `name` says whose agent it is.
- `application` and `environment` are null where a role holds across them. A platform role
  (`ehos.…`) may be held across the platform, at one application, or at one application in one
  environment; an application's own role is always bound in one environment (P-6). Tell the two
  apart by the role's name.
- `gone`: the version in force no longer has the role, so the binding grants nothing.
- `beyond_owner`: an agent's role grants something its owner does not hold there, which the agent
  then does not hold either.
- `grant`: for a role someone gave the caller through their application, under their own role's
  rule ([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)),
  who gave it, the role of theirs whose rule named it, and the application; null for a role bound
  in the console or with `ehosctl`, whose binder is not named here.
- `from_template`: for a role an ephemeral environment got from an environment template's role
  entry ([D-161](adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)),
  `{"template", "by"}`: the template's name, marked `(removed)` when it is removed, and who set the
  entry, or null for someone EHOS no longer names; null otherwise. Such a role gives no right to grant roles through the application.
- `expires_at`: when the role binding ends, in ISO 8601 UTC, or null if it has no end. Only a
  role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment has an end.
  Such a role binding with no end opens no data. A role binding past its end grants nothing, and
  EHOS removes it within a minute. The response does not give the reason for the role binding: the
  role bindings page shows it to a person who manages role bindings there
  ([D-203](adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)).

## `GET /api/v1/me/applications`

Each application × environment where a role of the application is bound to the caller, in
environments not removed: what the terminal may renew a credential for, in the same order. The
Credentials page offers the same, and a removed environment as well, which it then refuses.

```json
{"applications": [
  {"application": "ledger", "environment": "staging", "audience": "ledger/staging",
   "address": "https://ledger.staging.example.com", "roles": ["ledger.clerk"],
   "capabilities": [
     {"name": "ledger.record_entry", "label": "Record an entry", "kind": "command"}
   ]}
]}
```

- `address` is the application's own address there. The terminal names it as `resource` to renew
  a credential for it (D-89), and calls its capabilities under it, at
  `/api/commands|records|queries/<capability>`.
- `capabilities` are those the caller's roles grant in the version in force, each with its `kind`,
  `command`, `query` or `record`
  ([D-73](adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)): a command or a
  recording is sent as `POST`, a query as `GET`. They are what a credential for it carries.
- An entry with no capabilities is listed: its role is gone, or no version is in force. A
  credential for it is refused, `no_capability`, and recorded.

There is no call that issues a credential: the terminal gets one for an application by renewal
(D-89), which decides and records it as the Credentials page does.

## `GET /api/v1/me/activity`

What was done in the caller's name or their agents', allowed and refused, as My activity lists it,
in pages: [audit-api.md](audit-api.md) describes its rows and its pages. Set by Stage 7's step 10
([#343](https://github.com/EmpoweredHouse/eh-os/issues/343)).

## `GET /api/v1/me/agents` and `POST /api/v1/me/agents`

The caller's agents, by name, as My roles lists them, and a new one, as My roles creates it:

```json
{"agents": [{"id": "…", "name": "month-closer", "created_at": "2026-10-10T18:00:00Z"}]}
```

`POST` takes `{"name": "…"}` and answers 201 `{"agent": {…}}`. An agent holds nothing until a role
is bound to it, and never more than its owner holds there
([D-47](adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). A creation is
recorded as `agent.create`, allowed or refused. A name that is empty, longer than 80 characters,
or one the caller has used already, is refused so, 422 `invalid`, with the reasons by field in
`fields`; a body without a name as text is answered 422 `invalid` before anything is decided, and
is not recorded. A person has at most 200 agents: one more is refused, 409 `too_many_agents`, and
recorded (#344). An agent cannot be removed yet, by the console or the API, so the cap holds once
reached.

## `GET /api/v1/me/terminals` and `DELETE /api/v1/me/terminals/:id`

The caller's terminals signed in through `ehosctl login`
([D-89](adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)),
newest first, as their settings list them, and one of them signed out, as the settings sign it out:

```json
{"terminals": [{"id": "…", "signed_in_at": "2026-10-11T08:00:00Z",
  "last_used_at": "2026-10-11T17:40:00Z", "ends_at": "2026-10-18T08:00:00Z"}]}
```

- `id` names the sign-in, which every renewal keeps; `last_used_at` is its last renewal, and
  `ends_at` the latest it can last, idle or not.
- `DELETE` answers 200 `{"signed_out": 1}`: that terminal's next renewal is refused, and the
  credentials it holds end within their ten minutes. It is recorded as `sign_in.revoke` with
  `how: "terminals"`, where `ehosctl logout`'s, the terminal signing itself out, says `"logout"`.
- A sign-in that is not the caller's, or has ended, is 404 `not_found`, "That terminal is signed out
  already.", and is not recorded, as by the console: it decides nothing about anyone.

A people manager signs every terminal of another person out through the people API
([people-api.md](people-api.md)).

## `GET /api/v1/me/assistant-sign-ins` and `DELETE /api/v1/me/assistant-sign-ins/:id`

The caller's sign-ins from AI assistants, newest first, as their **AI assistants** page lists
them, and one of them ended, as that page ends it. An AI assistant signs in to the MCP server of one environment,
with the scopes the person consented to
([D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md),
[D-215](adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md)):

```json
{"assistant_sign_ins": [{"id": "…", "client_id": "mcp-inspector",
  "scopes": ["ehos.mcp.read"], "environment": "staging",
  "signed_in_at": "2026-12-04T08:00:00Z", "last_used_at": "2026-12-04T09:40:00Z",
  "ends_at": "2026-12-05T08:00:00Z"}]}
```

- `id` names the sign-in, which every renewal keeps; `client_id` is the AI assistant's client;
  `scopes` holds `ehos.mcp.read`, and `ehos.mcp.write` when the person consented to changes.
- `environment` is the name of the environment the sign-in reaches, or `null` when that
  environment was removed.
- `last_used_at` is the last renewal, and `ends_at` the latest the sign-in can last, idle or not.
- `DELETE` answers 200 `{"ended": 1}`. The AI assistant cannot renew the sign-in, and the MCP
  server gets no new credential for it to any application. The assistant tokens it holds, and a
  credential that an exchange already under way issues, end within their 10 minutes. It is
  recorded as `sign_in.revoke` with `how: "assistant_sign_ins"` and the AI assistant's
  `client_id`.
- A sign-in that is not the caller's, or has ended, is 404 `not_found`, "That sign-in has ended
  already.", and is not recorded, as by the console. If another request ends the sign-in while
  this one runs, this one is also 404, and EHOS records it as refused.

## `GET /api/v1/me/assistants`

What the caller needs to connect an AI assistant to EHOS, as their **AI assistants** page shows it:

```json
{"mcp_server": true,
 "addresses": [{"environment": "production", "address": "https://mcp.ehos.example.com/"},
               {"environment": "staging", "address": "https://mcp.ehos.example.com/staging"}],
 "assistants": [{"name": "claude", "title": "claude.ai",
                 "url": "https://claude.ai/oauth/mcp-oauth-client-metadata", "on_computer": false}]}
```

- `mcp_server` is `false` when the installation does not run the MCP server. Then no AI assistant
  can connect, whatever the addresses say.
- `addresses` starts with production, at the root of the MCP server. Then it gives, by name, each
  other environment that a role binding of the caller reaches. A caller who holds a platform
  capability gets every environment, as the Environments page shows them. A role binding of an
  agent of the caller does not count. A role binding past its end does not count, also before the
  expirer removes it.
- `assistants` holds each AI assistant client that the installation lists, by URL. `name` is the
  name of an AI assistant that EHOS knows (`claude`, `claude-code`, `chatgpt`), or `null`. `title`
  is the name a person knows it by, or the host of its URL. `on_computer` is `true` for a program
  on the person's computer, such as Claude Code.
