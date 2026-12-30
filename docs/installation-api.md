# The installation API

An installation is one EHOS and everything it runs. This call says where it runs and what it uses,
as the console's Installation page shows it, through the same function: what the installer said it
is, each node's capacity and use now, and each environment's quota, what is requested against it,
and what it and each of its applications use now, and which EHOS runs, from which commit, and
when it was installed
([D-90](adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)).
`ehosctl status` is built on it. Set by Stage 7's step 11
([#349](https://github.com/EmpoweredHouse/eh-os/issues/349)).

## Calling it

The call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)). At most
600 calls a minute reach it from one principal, counted with the environments', the role bindings',
the versions' and the audit record's. A refusal is `{"error": "<code>", "message": "<sentence>"}`,
with the code of [refusals.md](refusals.md).

| Call | Needs | Answer |
| --- | --- | --- |
| `GET /api/v1/installation` | One of the platform capabilities ([D-82](adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)), held anywhere, as for the environments | 200, the reading below |

A refused read is recorded as `installation.read`; an allowed one is not.

## The reading

```json
{
  "installation": {
    "name": "trial",
    "provider": "oci",
    "region": "eu-frankfurt-1",
    "size": "4 OCPUs, 24 GB",
    "console": "https://ehos.152-70-8-238.sslip.io"
  },
  "ehos": {
    "version": "0.13.0",
    "commit": "db57a37e4f1c9a2b8d3e6f7a1b2c3d4e5f6a7b8c",
    "installed_at": "2026-10-20T09:30:00.000000Z"
  },
  "four_eyes": {"on": false, "since": "2026-10-20T11:50:18.000000Z"},
  "database_channel_binding": "require",
  "quotas": "available",
  "usage": "available",
  "nodes": [
    {
      "name": "ehos-trial",
      "capacity": {"cpu_millicores": 4000, "memory_bytes": 25125130240},
      "allocatable": {"cpu_millicores": 4000, "memory_bytes": 25125130240},
      "used": {"cpu_millicores": 640, "memory_bytes": 6442450944}
    }
  ],
  "environments": [
    {
      "name": "production",
      "quota": {
        "cpu_requests_millicores": 2000,
        "memory_requests_bytes": 4294967296,
        "memory_limits_bytes": 8589934592,
        "pods": 20
      },
      "requested": {
        "cpu_requests_millicores": 200,
        "memory_requests_bytes": 536870912,
        "memory_limits_bytes": 1073741824,
        "pods": 2
      },
      "used": {"cpu_millicores": 18, "memory_bytes": 569905152},
      "applications": [
        {"name": "ledger", "pods": 1, "used": {"cpu_millicores": 9, "memory_bytes": 294752256}}
      ]
    }
  ]
}
```

- **`installation`** is what `ehosctl install` or `mix ehos.cluster` gave the chart, and the
  console's address. `name`, `provider`, `region` and `size` are each null when nothing was said:
  an installation made by hand says nothing. `size` is in the provider's own terms; a size left to
  the module's default is not said, and the nodes' capacity shows it.
- **`ehos`** is the EHOS that answers: its `version`, the `commit` its image was built from (null
  when the image did not say), and `installed_at`, when `bin/migrate` first ran that version and
  commit on this installation, on the install or upgrade that brought it (null when it never did,
  as outside a cluster). Each version and commit is recorded once: a pod that restarts records
  nothing, and a version installed again after another keeps when it was first installed.
- **`four_eyes`** says whether four eyes holds on promotions (`on`), as the chart set it
  ([D-128](adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)),
  and `since` when a starting server found it changed to that, recorded as
  `installation.four_eyes` in the audit record (#749). `since` is null until a change is recorded:
  the first start that records it says what it was then, not since when.
- **`database_channel_binding`** says how the governance plane binds its sign-in to its own
  database to the TLS connection. It is `require`, or `prefer` or `disable`. The chart's
  `governance.database.channelBinding` can lower it for a database of the installer's own. At
  `prefer` or `disable`, if a person on the path to the database holds a certificate that EHOS
  trusts for it, that person can take the password. That person can sometimes also pass the
  sign-in on ([D-240](adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md)).
  An EHOS before this field leaves it out.
- **CPU is in millicores and memory in bytes**, whole numbers, as Kubernetes counts them.
- **A node** has its `capacity`, what it lets pods have of it (`allocatable`), and what it uses now
  (`used`).
- **An environment** is every one EHOS knows, by name.
  - `quota` is what its namespace may request at most.
  - `requested` is what its pods request against that quota now. The quota limits requests, not
    use: a pod may use more than it requested, up to its limit.
  - `used` is what its pods use now, and `applications` each application's share, by the label
    the operator gives its pods.
  - An environment whose namespace the operator has not made yet has `quota` and `requested`
    null.
  - Only the quota and pods in the environment's own namespace, `ehos-env-<name>`, count.
- **`used` is a reading of metrics-server**, over a window of about 15 seconds, not an average
  over time.
- **Each part says whether it was read**, and what was read is shown, the description always:
  - `nodes` is null when the nodes could not be listed;
  - `quotas` is `unavailable` when the quotas could not be listed, and every `quota` and
    `requested` is then null;
  - `usage` is `unavailable` when the cluster's metrics API could not be read, as on a cluster
    without metrics-server, and every `used` is then null.

Each is a 200: the reading says what it could not read, rather than refusing the call.

## Refusals

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | None of the platform capabilities is held |

## The DNS records of the installation's domain

An installation with public certificates needs seven DNS records at the DNS provider of the
company. These calls give each record, its state at the name servers of the company from the last
check, and what to change. They also give each address of an application that has no certificate
yet. The console's page **DNS records of the installation** shows the same, through the same
function. EHOS checks the records each day; the second call checks them now.

| Call | Needs | Answer |
| --- | --- | --- |
| `GET /api/v1/installation/domain` | One of the platform capabilities, held anywhere | 200, the reading below |
| `POST /api/v1/installation/domain/check` | The same | 200, the reading after the check |

A refused read is recorded as `installation.domain_read`, and a refused check as
`installation.domain_check`. An allowed one is not recorded.

```json
{
  "host": "ehos.client.example",
  "public_certificates": true,
  "known": true,
  "zone": "client.example",
  "servers": ["ns1.dns.example"],
  "checked_at": "2026-11-06T10:00:00.000000Z",
  "checked_by": "admin@client.example",
  "error": null,
  "records": [
    {
      "name": "ehos.client.example",
      "type": "A",
      "value": "203.0.113.10",
      "purpose": "Sends the console's host to the server.",
      "without": "Without it, no person and no pipeline reaches the console at this host.",
      "state": "other",
      "found": ["198.51.100.7"],
      "advice": "Your name servers give 198.51.100.7 in place of this value. Change the value."
    }
  ],
  "problems": [
    {
      "kind": "edge",
      "name": "edge.ehos.client.example",
      "found": ["198.51.100.7"],
      "advice": "edge.ehos.client.example has a record of its own. …"
    }
  ],
  "addresses": [
    {
      "name": "ledger.staging.ehos.client.example",
      "reason": "Issuing",
      "message": "Issuing certificate as Secret does not exist"
    }
  ]
}
```

- `public_certificates` is false on an installation whose own CA signs its certificates. It then
  has no records.
- `known` is false when the installer gave EHOS no values. Run `ehosctl install` again with
  `ehosctl` 0.37 or later.
- `purpose` says what a record is for, and `without` what does not work without it.
- `state` is `there`, `missing`, `other` (`found` holds what the name servers give), `cname` (the
  name is a CNAME to `found`), or `unchecked`: no name server answered, or the value changed after
  the last check. `advice` says what to change; it is null for a record that is there or
  `unchecked`.
- `kind` of a problem is `aaaa` (an `AAAA` record at the host or its wildcard), `caa` (another
  `CAA` record beside the records of EHOS), or `edge` (a record at `edge.<host>`).
- `checked_at` is null before the first check, and while `known` is false. `checked_by` is null
  for the daily check of EHOS.
- `error` says why a name server gave no answer, or why EHOS found no name servers.
- `addresses` is `"unavailable"` when EHOS cannot read the certificates.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | None of the platform capabilities is held |
| 409 | `not_public` | A check on an installation without public certificates |
| 409 | `values_unknown` | A check when the installer gave EHOS no values |
| 429 | `too_soon` | A check less than a minute after the last one started, also while it runs. `retry_after` and the `Retry-After` header give the seconds to wait |

## The domains mapped to applications

A domain of the company can show a production application in place of its own address, such as
`ledger.client.example` in place of `ledger.production.ehos.client.example`. These calls list the
mapped domains, map one, show one, and remove a mapping. The console's **Domains** page does the
same, through the same functions. Each call needs `ehos.domain.manage` at the whole platform,
which only `ehos.administrator` grants.

| Call | Answer |
| --- | --- |
| `GET /api/v1/domains` | 200, `{"domains": [mapping]}`, in the order of the domain |
| `POST /api/v1/domains` | 201, the new mapping |
| `GET /api/v1/domains/:name` | 200, the mapping of the domain `name` |
| `DELETE /api/v1/domains/:name` | 200, the mapping: as it was before EHOS removed it, or with `removing` true while EHOS removes it in steps |

The body of `POST` names the domain and what it shows:

```json
{"domain": "ledger.client.example", "application": "ledger", "environment": "production", "entry": "web"}
```

- `domain` is a name under a domain that the installation allows (`environments.domains.allowed`
  of the chart). EHOS keeps it in lowercase, as its IDNA A-label, with no trailing dot.
- `entry` is a public entry of the deployment of the application in that environment. It is `web`
  if the body does not give it.
- The environment must be a production environment.

A mapping:

```json
{
  "name": "ledger.client.example",
  "application": "ledger",
  "environment": "production",
  "entry": "web",
  "state": "waiting_for_dns",
  "removing": false,
  "failure": null,
  "mapped_by": "admin@client.example",
  "mapped_at": "2026-11-08T10:00:00.000000Z",
  "record": {"name": "ledger.client.example", "type": "CNAME", "value": "edge.ehos.client.example."},
  "check": {"outcome": "disagrees", "reason": "other_target", "found": ["old.example"], "error": null},
  "checked_at": "2026-11-08T10:01:00.000000Z",
  "next_check_at": "2026-11-08T10:03:00.000000Z",
  "named_by": ["billing"]
}
```

- `record` is the DNS record that the company makes at its DNS provider.
- `state` is `waiting_for_dns` until the record is correct, then `issuing` while Let's Encrypt
  issues the certificate of the domain. It is `switching` while EHOS moves the application to the
  domain, and `active` when the application answers there. A mapping of another entry than the one
  the application's sign-in uses goes from `issuing` to `active`.
- `failed` means Let's Encrypt issued no certificate, and `failure` gives cert-manager's reason.
- `lost` means two checks in a row found another record at an active domain, or six checks in a row
  did not agree. EHOS then stops sign-ins at the domain until two checks in a row agree.
- `removing` is true while EHOS moves the application back to its own address before the mapping
  goes. A mapping that never moved the application goes at once.
- `check` is the last check of the record at the name servers of the domain, or null before the
  first check. `outcome` is `agrees`, `disagrees` or `unknown`. `reason` says why a check does not
  agree, and `found` gives what the name servers gave.
- EHOS checks a waiting domain 1 minute after the mapping. After each check that does not agree,
  it waits two times longer, at most 1 hour. It checks an active domain every hour.
  `next_check_at` gives the time of the next check.
- `named_by` lists the applications whose deployments in that environment get credentials for this
  application at its own address. While the mapping of the entry `web` is active, that address does
  not answer.

| `reason` | What the name servers give |
| --- | --- |
| `missing` | No record at the domain |
| `other_target` | A CNAME to another name, in `found` |
| `not_cname` | Records of the domain itself in place of the CNAME, in `found` |
| `edge_address` | An address of `edge.<host>` that is not the address of the server, in `found` |
| `aaaa` | An `AAAA` record at `edge.<host>`, in `found` |
| `apex` | The domain is the apex of a zone, which cannot hold a CNAME |
| `no_answer` | No answer from a name server; `error` says why |

Each mapping and removal is recorded as `domain.map` or `domain.remove`, allowed or refused. A
refused read is recorded as `domain.read`.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.domain.manage` is not held at the whole platform |
| 404 | `not_found` | No such application, environment or mapped domain, or the body names none. The message names the application or the environment that EHOS does not know |
| 409 | `not_public` | The installation has no public certificates |
| 409 | `values_unknown` | The installer gave EHOS no values of the DNS records |
| 409 | `taken` | The domain is mapped already |
| 409 | `entry_taken` | The entry has a mapped domain already |
| 422 | `invalid` | The domain is not a domain name of at least two labels and at most 200 characters |
| 422 | `not_allowed` | The domain is under no domain that the installation allows |
| 422 | `public_suffix` | The domain is a public suffix, or is under an allowed domain that is one |
| 422 | `console_host` | The domain is the host of the console or a name under it |
| 422 | `apex` | The domain is the apex of a zone |
| 422 | `not_production` | The environment is ephemeral |
| 422 | `not_public_entry` | The deployment there has no such public entry, or there is no deployment |

## The AI assistant clients

People can sign in to EHOS from an AI assistant, such as claude.ai or Claude Code, only when the
installation lists the client of that AI assistant. A client is named by the URL of its Client ID
Metadata Document, which is also its OAuth `client_id`. These calls list the clients, list a URL,
and remove a client. The console's **AI assistant clients** page does the same, through the same
functions. Each call needs `ehos.assistant_client.manage` at the whole platform, which only
`ehos.administrator` grants.

| Call | Answer |
| --- | --- |
| `GET /api/v1/assistant-clients` | 200, `{"assistant_clients": [client], "known_assistants": [known]}`, the clients in the order of the URL |
| `POST /api/v1/assistant-clients` | 201, the new client |
| `DELETE /api/v1/assistant-clients/:id` | 200, the client as it was before EHOS removed it |

The body of `POST` names the URL, and whether the client is a program on the person's computer:

```json
{"url": "https://claude.ai/oauth/claude-code-client-metadata", "on_computer": true}
```

- `url` is an `https` URL, with the scheme in lowercase, with a path, on port 443, with no user,
  fragment or `.` segment, and at most 2000 characters. Its host must be in
  `governance.assistants.clientHosts` of the chart. The egress proxy lets EHOS reach only these
  hosts.
- `on_computer` is false if the body does not give it. A program on the computer receives the
  sign-in at `http://127.0.0.1` or `http://[::1]`, on any port.

For an AI assistant that EHOS knows, the body can give its name in place of the URL. EHOS then uses
the URL of that assistant, and marks it as a program on the computer when the assistant is one:

```json
{"known": "claude"}
```

EHOS knows these AI assistants:

| `known` | AI assistant | URL | Program on the computer |
| --- | --- | --- | --- |
| `claude` | claude.ai | `https://claude.ai/oauth/mcp-oauth-client-metadata` | no |
| `claude-code` | Claude Code | `https://claude.ai/oauth/claude-code-client-metadata` | yes |
| `chatgpt` | ChatGPT | `https://chatgpt.com/oauth/client.json` | no |

`GET` gives each of them as a `known` object. `host_named` tells if the chart names its host, and
`listed` tells if the installation lists its URL as the same kind of client:

```json
{
  "name": "claude",
  "title": "claude.ai",
  "url": "https://claude.ai/oauth/mcp-oauth-client-metadata",
  "on_computer": false,
  "host_named": true,
  "listed": false
}
```

A client:

```json
{
  "id": "0d6f8a52-5c6e-4b8e-9a51-6c1b0f3e2a10",
  "url": "https://claude.ai/oauth/claude-code-client-metadata",
  "on_computer": true,
  "listed_by": "admin@client.example",
  "listed_at": "2026-12-04T10:00:00.000000Z"
}
```

When a person signs in from a listed client, EHOS fetches the document at its URL through the
egress proxy. EHOS follows no redirect, reads at most 5 KiB, and waits at most 5 seconds to connect
and 10 seconds in all. EHOS keeps a document for what its `Cache-Control: max-age` says,
from 1 minute to 1 day, or 1 hour without one. EHOS keeps a failed fetch for 1 minute. EHOS keeps
only the redirect URIs that it allows: `https`, or `http` on `127.0.0.1` or `[::1]` for a program on
the computer. EHOS refuses the sign-in, and each renewal of a sign-in from the client, when the
document:

- has another `client_id` than the URL;
- has a `token_endpoint_auth_method` other than `none` or `private_key_jwt`;
- has `private_key_jwt` with no `jwks_uri` over `https` on the host of the URL and port 443;
- has a redirect URI with a user or a fragment;
- has no redirect URI that EHOS allows.

A client whose document has `private_key_jwt`, such as ChatGPT, proves itself with a key. A
document with no `token_endpoint_auth_method` has `private_key_jwt` only when its
`token_endpoint_auth_methods_supported` lists `private_key_jwt` and not `none`. EHOS fetches the
keys at its `jwks_uri` as it fetches the document, and keeps them no longer than the document. The
client must send an assertion signed with one of these keys at each token request. EHOS accepts
`RS256` with an RSA key of 2048 bits or more, and Ed25519. The type of the key decides the
algorithm. EHOS accepts each assertion one time. EHOS refuses the sign-in and each renewal when it
cannot fetch the keys, when the set holds a private or symmetric key, or when the set holds no key
for signing with Ed25519, or with `RS256` and 2048 bits or more. EHOS ignores a key that is not
well formed, such as an RSA key with no exponent, and uses the other keys of the set. A sign-in
made with a key is renewed only with a key, also after the document changes to `none`.

EHOS compares the redirect URI of a sign-in with those of the document as strings. For a program on
the computer, EHOS compares a redirect URI over `http` on `127.0.0.1` or `[::1]` without its port.

Removing a client ends each sign-in from it: EHOS refuses its renewals, its exchanges for the
credentials of an application, and its reads of the applications. An exchanged credential stops
working within 10 minutes. A sign-in from a URL that the installation does not list is refused and
recorded, under the code `unlisted_client`, with the URL cut to 64 characters.

Each listing and removal is recorded as `assistant_client.add` or `assistant_client.remove`,
allowed or refused. A refused read is recorded as `assistant_client.read`.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.assistant_client.manage` is not held at the whole platform |
| 404 | `not_found` | No listed client has the id |
| 409 | `taken` | The URL is listed already |
| 409 | `listed_as_web_client` | The URL is listed already as a web client, and the request lists it as a program on the computer |
| 409 | `listed_on_computer` | The URL is listed already as a program on the computer, and the request lists it as a web client |
| 422 | `invalid_url` | The URL is not the URL of a Client ID Metadata Document |
| 422 | `port` | The URL names a port other than 443 |
| 422 | `unknown_assistant` | `known` names no AI assistant that EHOS knows |
| 422 | `host_not_named` | The chart does not name the host of the URL |

## The recipients of the role `ei`

A recipient is a system outside the installation, such as Empowered Intelligence, that reads what
production applications let out. It reads through the role `ei`, at `https://ei.<host>/`, and it
proves itself with a key that EHOS makes. These calls list the recipients, add one, add a key,
and remove either. The last one lists what the applications let out. Each call needs
`ehos.ei_recipient.manage` at the whole platform, which only `ehos.administrator` grants. The console
does the same on Installation › Empowered Intelligence.

| Call | Answer |
| --- | --- |
| `GET /api/v1/ei-recipients` | 200, `{"recipients": [recipient]}`, in the order of the name |
| `POST /api/v1/ei-recipients` | 201, the key file of the first key of the new recipient |
| `DELETE /api/v1/ei-recipients/:id` | 200, the recipient as it was before EHOS removed it |
| `POST /api/v1/ei-recipients/:id/keys` | 201, the key file of the new key |
| `DELETE /api/v1/ei-recipients/:id/keys/:kid` | 200, the key as it was before EHOS removed it |
| `GET /api/v1/ei-exports` | 200, `{"exports": [export]}`, in the order of the application, then of the environment |

The body of a new recipient:

```json
{"name": "Empowered Intelligence", "expiresInDays": 90}
```

- `name` has 1 to 256 characters. Two recipients cannot have the same name.
- `expiresInDays` is a whole number from 1 to 365. If the body does not give it, the key lives 365
  days.

The body of a new key holds `expiresInDays` alone. A recipient has at most 2 live keys, so that it
can change from one to the other.

A recipient:

```json
{
  "id": "0d6f8a52-5c6e-4b8e-9a51-6c1b0f3e2a10",
  "name": "Empowered Intelligence",
  "clientId": "recipient:0d6f8a52-5c6e-4b8e-9a51-6c1b0f3e2a10",
  "address": "https://ei.ehos.client.example/",
  "pseudonymGeneration": 1,
  "lastEnd": "2030-04-15T10:00:00Z",
  "keys": [
    {
      "kid": "nPzL5s0c7n0o2V4m1S8yqkq3vZ0b8uT6w1xR9dHfJkM",
      "notAfter": "2030-04-15T10:00:00Z",
      "addedAt": "2030-01-15T10:00:00Z"
    }
  ]
}
```

- `keys` holds the keys that nobody removed, with the ones that ended.
- `lastEnd` is the latest end of every key that the recipient ever had, removed keys included.
- `pseudonymGeneration` is the number at the start of each pseudonym that the recipient gets, as in
  `p1_…`.

**Keep the key file now.** EHOS gives it one time, in the answer that made the key. It holds the
private key, and EHOS keeps no copy. The answer has `Cache-Control: no-store`. If you lose the file,
remove the key and add another.

```json
{
  "format": "ehos.ei_key/v1",
  "recipient": {"id": "0d6f8a52-5c6e-4b8e-9a51-6c1b0f3e2a10", "name": "Empowered Intelligence"},
  "clientId": "recipient:0d6f8a52-5c6e-4b8e-9a51-6c1b0f3e2a10",
  "tokenEndpoint": "https://ehos.client.example/oauth/token",
  "roleAddress": "https://ei.ehos.client.example/",
  "notAfter": "2030-04-15T10:00:00Z",
  "privateJwk": {"kty": "OKP", "crv": "Ed25519", "x": "…", "d": "…", "kid": "…"}
}
```

A removed key, or a key of a removed recipient, stops at the next read. You cannot undo a removal.

### What applications let out

`GET /api/v1/ei-exports` gives one export for each application that runs in a production
environment, also for one that exports nothing. A view leaves only when a contract of the
application marks it for export. Every recipient reads what leaves. This call needs no license:

```json
{
  "environment": "production",
  "application": "planning",
  "deployment": "3b1f2c4d-8e9a-4b7c-9d0e-1f2a3b4c5d6e",
  "version": "sha256:1a2b3c4d5e6f",
  "state": "exported",
  "reasons": [],
  "views": [
    {"name": "orders", "label": "Orders", "document": false, "fields": ["order_id", "due_on"]}
  ],
  "notExported": [{"name": "operator_notes", "reason": "no_table"}]
}
```

- `state` is `exported`, `paused` when EHOS refused the export document, with its `reasons`, or
  `none` when the deployment has no export document. With `exported`, the business description of
  the application leaves with the views. With `paused`, no view and no business description leaves.
  Recipients see that the export is paused, but not the `reasons`. With `none`, nothing of the
  application leaves.
- `views` has each view that leaves, with the names of its fields that leave. `document` says
  whether recipients also read the view as documents.
- `notExported` has each view that the export document names and that does not leave, with the
  reason. A read model that no contract marks is not here. The reason is one of these:
  - `no_table`: the view has no table;
  - `refused`: the check of the contracts refuses the view;
  - `dropped`: EHOS does not know how a field leaves. The name is then `view.field`.

### The pseudonym key

EHOS remembers the fingerprint of the key that the role makes pseudonyms with, and refuses every
read with another key. A fingerprint tells one key from another. It gives nothing of the key away.

| Call | Answer |
| --- | --- |
| `GET /api/v1/ei-pseudonym-key` | 200, the key that EHOS takes, and another one that the role offers |
| `POST /api/v1/ei-pseudonym-key` | 200, the same, after EHOS took the key that the role offers |

```json
{
  "pinned": "a1b2…",
  "pinnedAt": "2030-01-15T10:00:00.000000Z",
  "offered": "c3d4…",
  "offeredAt": "2030-03-01T02:00:00.000000Z",
  "acceptable": true
}
```

- `pinned` is null before the first read, which takes the key of the role.
- `offered` is null, unless EHOS refused the last read because the role used another key. After you
  put the old key back, it stays until a recipient reads again.
- `acceptable` is true when you can accept the offered key. It is false for a key that EHOS replaced
  before, which EHOS never takes again. There are two causes:
  - A pod of the role still runs with that key. Restart the role.
  - The Secret of the role holds that key again, for example from an old copy. A restart then
    changes nothing. Put the key that EHOS takes now in the Secret, and restart the role. If that
    key is lost, [give the role a new one](INSTALLING.md#back-up-the-pseudonym-key-of-the-role-ei).

Before you accept a key, look for the old one. It can be in the recovery kit, in the Secret that the
role used before, or in an earlier revision of Helm. If the chart's
`ei.pseudonymKey.existingSecret` changed, the old key is still in the earlier Secret. The
[installation guide](INSTALLING.md#back-up-the-pseudonym-key-of-the-role-ei) says how to take the key
from a revision, and how to print the fingerprint of a key. The old key has the fingerprint in
`pinned`. If you find it, restore it instead: then nothing changes for the recipients.

To accept the offered key, send its fingerprint: `{"fingerprint": "c3d4…"}`. EHOS then refuses the
old key, and gives every recipient the next `pseudonymGeneration`. Each recipient gets a new
pseudonym for each person, so it must read every view again from the start. You cannot undo this.
The call needs no license. It is recorded as `ei_pseudonym_key.renew`, with both fingerprints.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.ei_recipient.manage` is not held at the whole platform |
| 409 | `key_not_offered` | The role did not offer a key of this fingerprint at the last read, or EHOS replaced that key before |

### What needs an Enterprise license for a recipient

Two of these calls give access that was not there before. For them, the license in force must turn
on the Enterprise feature `empowered_intelligence_export`:

- a new recipient;
- a new key that ends later than every key that the recipient ever had, removed keys included.

If the feature is off, EHOS refuses as `enterprise_required`, as
[An action that needs an Enterprise feature that is off](#an-action-that-needs-an-enterprise-feature-that-is-off)
says. The list, the removals, and a new key that ends no later need no license. To replace a key
with no license, give an `expiresInDays` that ends no later than the last key. A key lives for at
least 1 day. So in the last 24 hours of the last key, each new key ends later and needs a license.

If the Enterprise license ends, a recipient reads until its last key ends. It then also reads the
applications that came to production after the license ended.

Each change is recorded as `ei_recipient.add`, `ei_recipient.remove`, `ei_recipient_key.add` or
`ei_recipient_key.remove`, allowed or refused. A refused read is recorded as `ei_recipient.read`, or
as `ei_export.read` for what applications let out. If someone changes a recipient or a key straight
in EHOS's database, the database reports it
([A right changed outside EHOS](audit-api.md#a-right-changed-outside-ehos)).

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.ei_recipient.manage` is not held at the whole platform |
| 404 | `not_found` | No recipient has the id, or the recipient has no key with that `kid` |
| 409 | `enterprise_required` | The license in force does not turn on `empowered_intelligence_export`, and the call adds a recipient or a later end |
| 409 | `not_enabled` | The installation does not run the role `ei` |
| 409 | `taken` | A recipient has the name already |
| 409 | `two_keys` | The recipient has 2 live keys |
| 422 | `invalid` | The body has a field that the call does not take, or EHOS did not read it |
| 422 | `invalid_name` | The name is not a text of 1 to 256 characters |
| 422 | `invalid_expiry` | `expiresInDays` is not a whole number from 1 to 365 |

## The license

A license turns on the Enterprise features that it names. EHOS runs in full without one. These
calls read the licenses of the installation and install a license from its file. The console's
**License** page does the same, through the same functions. Each call needs `ehos.license.manage`
at the whole platform, which only `ehos.administrator` grants. EHOS checks a license on the
installation, with no connection to EmpoweredHouse.

| Call | Answer |
| --- | --- |
| `GET /api/v1/license` | 200, the reading below |
| `POST /api/v1/license` | 201, the license that EHOS installed |
| `POST /api/v1/license/register` | 201, the code to enter on the license server |
| `POST /api/v1/license/refresh` | 200, the reading after the poll and the report |
| `PUT /api/v1/license/report` | 200, how the installation reports |
| `POST /api/v1/license/enterprise-page` | 200, the address of the page to ask for Enterprise |

The body of `POST` holds the license as its file holds it:

```json
{"license": "eyJhbGciOiJFZDI1NTE5Ii..."}
```

The reading:

```json
{
  "identifier": "Jm4m0J3rkq9tZr6lJb5u3Xb2bJ1qk0bG6qkQ1vZ0b4E",
  "state": "ee",
  "in_force": {"jti": "...", "edition": "ee", "org": "Kestrow", "features": ["..."],
               "report": 7, "issued_at": "2026-12-16T10:00:00Z",
               "not_before": "2026-12-16T10:00:00Z", "expires_at": "2027-12-16T10:00:00Z",
               "in_force": true},
  "licenses": [],
  "known_features": ["sso"],
  "features": [{"name": "sso", "label": "Sign-in through the company's identity provider",
                "on": false}],
  "server": "https://get-license.empowered.house",
  "registration": null,
  "report": {"full": true, "next_at": "2026-12-23T10:00:00Z",
             "last": {"body": "eyJhbGciOiJFZDI1NTE5Ii...", "sent_at": "2026-12-16T10:00:00Z",
                      "result": "ok"}},
  "enterprise_request": {"id": "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01", "state": "accepted",
                         "asked_at": "2026-12-16T10:00:00Z", "terms_agreed": false,
                         "decide_by": "2026-12-18T10:00:00Z", "license_by": null,
                         "license": null, "reason": null},
  "enterprise": null,
  "warning": null,
  "lapses": []
}
```

- `identifier` is the identifier of the installation. A license names it, so a license works on
  one installation only.
- `state` is `unregistered` with no license, `ce` with a Community license in force, `ee` with an
  Enterprise license in force, and `ee_lapsed` when the last Enterprise license has ended.
- `in_force` is the license in force, or `null`. It is the newest Enterprise license whose period
  includes the current time, or else the newest Community license.
- `licenses` lists each license that the installation holds, the newest first.
- `report` is the number of days between two reports, or `none`.
- `expires_at` is `null` for a Community license, which has no end.
- `known_features` lists the Enterprise features that this version of EHOS knows. A license can
  name a feature that is not in the list; the feature stays off.
- `features` lists the same features, each with its `name`, its `label` as the console shows it,
  and `on`. `on` is `true` while the license in force turns the feature on.
- `server` is the address of the license server, or `null`. If it is `null`, the installation makes
  no call to the license server, and an administrator installs each license from its file.
- `registration` is the last registration that an administrator started, or `null`. If the
  registration brought a license and no license is in force now, it is `null`: the installation
  must register again.
- `report` says how the installation reports. `full` is `false` when the installation sends only
  the minimum of the report. `next_at` is when the next report is due, or `null`. `last` is the
  last report, or `null`.
- `last.body` is the report exactly as EHOS sent it: a JWT that the installation signed.
- `last.result` is `ok` when the license server answered. Otherwise it is the reason, such as
  `timeout`, `unreachable` or a code of the license server, such as `stale_report`.
- `enterprise_request` is the state of the last Enterprise request, as the license server said it
  in its last answer, or `null` if the installation did not ask. It is also `null` while no
  license is in force, and once the Enterprise license of the request is revoked, has ended, or
  is no longer held. The section
  [Ask for Enterprise](#ask-for-enterprise) describes it.
- `enterprise` says when Enterprise ends, or `null` when no Enterprise license is in force and
  none has ended. With an Enterprise license in force, it has these fields:
  - `ends_at` is when the Enterprise licenses end. It counts each Enterprise license that the
    installation holds, that starts before the one before it ends, and that names every feature
    of the license in force.
  - `days_left` is the number of days until `ends_at`, rounded up.
  - `renewal_from` is 60 days before `ends_at`. From that time, an administrator can ask for the
    next period.
  - `renewal_open` is `true` from `renewal_from`.
  - `ended` is `false`.
  - `notice` is `ending` from 60 days before the end, `urgent` from 14 days before it, or `null`.
    Home shows the notice to each person who opens the console.
  - `online` is `true` when a license server is set and the license in force allows a report.
    Then an administrator renews on the License page. If it is `false`, an administrator installs
    the next license from a file.

  After the last Enterprise license ended, and while a Community license is in force, `ended` is
  `true`, `days_left` is `0`, `renewal_open` is `true` and `notice` is `lapsed`.
- `warning` is the warning that EHOS shows to every person in the console, or `null`. It holds
  from 30 days before the end of an Enterprise feature that is on, and for 30 days after an
  Enterprise feature lapsed. It has these fields:
  - `state` is `ending` before the end, and `lapsed` after it.
  - `threshold` is `days_30`, `days_7` or `days_1` from that many days before the end,
    `lapse_day` in the 24 hours after it, and `lapsed` after those.
  - `ends_at` is the end, and `date` is its day in UTC.
  - `days_left` is the number of whole days until the end, rounded up, and `0` after it.
  - `closable` is `true` when a person can close the banner. A person cannot close it in the last
    7 days, and on the day of the lapse.
  - `features` lists the features that end then, each with its `name` and its `label`.
  - `message` is the sentence of the banner, for a person who can install a license.
- `lapses` lists each day on which Enterprise features stopped, the latest first. Each lapse has
  its `date`, its `features` and its `message`, the sentence that the License page shows.

### The warning before the Enterprise license ends

From 30 days before an Enterprise feature that is on ends, each answer to a person's credential
has the header `ehos-enterprise-ends` with the day of the end, as `2030-02-24`. For 30 days after
the feature lapsed, the header is `ehos-enterprise-ended`, with the day it ended. A credential of a
pipeline, a workload or an agent does not get these headers. The header comes from the memory of
the node that answers, so it can show for up to an hour after a new license is installed through
another node. `ehosctl` shows the warning in one line, at most once a day for each installation.

### An action that needs an Enterprise feature that is off

If an action needs an Enterprise feature and the license in force does not turn it on, EHOS
refuses the action with 409. The body names the feature and why it is off:

```json
{
  "error": "enterprise_required",
  "feature": "sso",
  "state": "lapsed",
  "message": "The Enterprise license ended on 18 January 2030, so sign-in through the company's identity provider adds nothing new. What it set up still holds. Install a new Enterprise license on the License page, or with `ehosctl license install <file>`."
}
```

`state` is `not_licensed`, `starts_later` or `lapsed`. EHOS checks the capability of the action
first. The [refusals page](refusals.md#an-enterprise-feature-that-is-off) gives the sentence of
each state.

### Register the installation

`POST /api/v1/license/register` asks the license server for a code. It has no body. The answer:

```json
{
  "user_code": "KQTR-WMZB",
  "verification_uri": "https://get-license.empowered.house/register",
  "verification_uri_complete": "https://get-license.empowered.house/register?code=KQTR-WMZB",
  "expires_at": "2026-12-16T10:15:00Z",
  "state": "pending"
}
```

Open the address, sign in, and enter the code. Compare the identifier of the installation on that
page with `identifier`. EHOS then polls the license server, and keeps the Community license that
it receives. Read `GET /api/v1/license` to see the registration: its `state` changes from
`pending` to `registered`, `denied`, `expired` or `failed`.

If a code waits already, the new code replaces it, and EHOS stops asking about the old code. On
the License page, **Start again with a new code** replaces only the code that the page shows. If
another person started a code after the page showed its own, EHOS keeps that code.

### Send the report now

`POST /api/v1/license/refresh` sends the report now, as **Check now** under **Advanced** on the
License page does. It has no body. EHOS keeps the licenses and the revocations that the answer
brings, and answers the reading. If the license server does not answer within 10 seconds, EHOS
answers `502`. The licenses that the installation holds stay in force.

While a registration waits, the same call first asks the license server for the license of the
registration, as **Check now** beside the code does. EHOS asks only when the interval that the
license server sets has passed. If the license server does not send the license, or does not
answer, the `state` of `registration` stays `pending` until the code ends. Then EHOS sends the
report, if a license in force allows one, as above. If no license in force allows a report, EHOS
sends none, and answers `200` with the reading.

The answer is the reading with one more field, `refreshed`, that says what this call did:

```json
"refreshed": {"registration": "pending", "report": "none"}
```

- `registration` is `null` if no registration waited, or if a new code replaced it during the
  call. Otherwise it is the state of that registration after the call, as `registration.state`
  shows it: `pending`, `registered`, `denied`, `expired` or `failed`.
- `report` is `answered` if EHOS sent the report and the license server answered. It is `none` if
  no license in force allows a report.

### Send the full report or only its minimum

`PUT /api/v1/license/report` with `{"report": "on"}` sends the full report from now on. With
`{"report": "off"}`, EHOS sends only the minimum of the report. The minimum is the identifier of
the installation, the license, the version of EHOS, and the digest and the commit of the image.
The answer to the minimum report still brings licenses and revocations.

### Ask for Enterprise

A person asks EmpoweredHouse for an Enterprise license on a page of the license server. The page
asks for the legal name, the country, the address and an optional tax number. EmpoweredHouse
writes to the email of the registration. Get the address of the page with
`POST /api/v1/license/enterprise-page`. It has no body. The answer:

```json
{"url": "https://get-license.empowered.house/enterprise#eyJhbGciOiJFZDI1NTE5Ii...",
 "expires_at": "2026-12-16T10:10:00Z"}
```

- `url` is the address of the page. Its fragment holds a token that the installation signed, so
  the license server knows which installation asks. Open it in a browser. Do not send it to
  another person: whoever opens it can ask for this installation.
- `expires_at` is when the token ends, 10 minutes after EHOS signed it. The token works once.

EHOS sends nothing to the license server for this call. The installation must be registered, and
the license in force must allow reports: the decision and the license come in the answer to a
report.

After the person sends the request on the page, each answer to a report brings its state, in
`enterprise_request` of `GET /api/v1/license`:

```json
{"id": "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01", "state": "waiting",
 "asked_at": "2026-12-16T10:00:00Z", "terms_agreed": false,
 "decide_by": "2026-12-18T10:00:00Z", "license_by": null, "license": null, "reason": null}
```

- `state` is `waiting` for a decision, `accepted`, `licensed` or `closed`.
- `terms_agreed` is `true` after the company and EmpoweredHouse agree the terms, else `false`.
- `decide_by` and `license_by` are targets of EmpoweredHouse, not promises. They are in the
  answer for earlier versions of `ehosctl`. Do not show them. Each can be `null`.
- `license` is the `jti` of the Enterprise license when the state is `licensed`, or `null`.
- `reason` is the sentence of EmpoweredHouse when the state is `closed`, or `null`. EHOS shows each
  control or format character in it as its code, such as `<U+202E>`. Show it as text.

The Enterprise license comes in the answer to a report. An installation has one open request at
most: while the state is `waiting` or `accepted`, the page refuses another request. While the
installation holds an Enterprise license in force, the request asks for the next period.

Each installation is recorded as `license.install`, allowed or refused. A refused read is recorded
as `license.read`. A registration is recorded as `license.register`, a report now as
`license.refresh`, a change of the report as `license.report`, and the address of the Enterprise
page as `license.open_enterprise_page`.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | `ehos.license.manage` is not held at the whole platform |
| 422 | `malformed`, `typ`, `alg`, `key_in_header`, `claims` | The file is not a license of EHOS |
| 422 | `kid_unknown` | This version of EHOS does not know the key that signed the license |
| 422 | `kid_revoked` | The key that signed the license is revoked |
| 422 | `signature` | The signature does not match the content of the license |
| 422 | `kid_edition` | The key that signed the license does not sign licenses of its edition and report |
| 422 | `iss` | EmpoweredHouse did not issue the license |
| 422 | `sub` | The license is for another installation |
| 422 | `edition`, `features`, `report`, `exp` | A claim of the license is not valid |
| 422 | `iat` | The license was issued after the time of the installation, by more than 60 seconds |
| 422 | `expired` | The Enterprise license has ended |
| 422 | `jti_revoked` | EmpoweredHouse revoked the license |
| 422 | `online_report_none` | The key that signed the license is marked online, and may not sign a license with no reports |
| 422 | `online_lifetime` | The key that signed the license is marked online, and may not sign a license that holds this long |
| 422 | `online_not_from_report` | The key that signed the Enterprise license is marked online, so EHOS takes the license only from the answer to a report |
| 422 | `superseded` | The installation holds a later license that replaces this one, so EHOS did not keep it |
| 409 | `off` | The chart sets no address of the license server |
| 409 | `unregistered` | The installation holds no license, so it sends no report |
| 409 | `no_report` | The license in force allows no report, so EHOS sends no report and gives no Enterprise page |
| 422 | `invalid_report` | `report` is not `on` or `off` |
| 502 | `license_server` | The license server did not answer, or did not answer as the protocol says. The licenses stay in force |
| 503 | `upgrade` | An upgrade of EHOS is in progress |

## The second factor that EHOS requires of everyone

An administrator of EHOS can require a second factor of every person from a day. Before that day,
EHOS mails each person who has no second factor, and asks them at each sign-in to add one. From
that day, a person with no second factor can open only the page that adds one. EHOS also refuses
the sign-in of their terminal or application, and does not renew its credential. The console's tab **Second factor** of
the installation does the same, through the same functions. While the Enterprise license is in
force, the requirement applies to every person, with no groups and no exceptions. After the
license ends, it applies only to the people whose accounts existed then, as
[After the Enterprise license ends](#after-the-enterprise-license-ends) says.

Each call needs `ehos.second_factor_requirement.manage` at the whole platform, which only
`ehos.administrator` grants.

| Call | Answer |
| --- | --- |
| `GET /api/v1/installation/second-factor-requirement` | 200, the reading below |
| `PUT /api/v1/installation/second-factor-requirement` | 200, the reading after the change |
| `DELETE /api/v1/installation/second-factor-requirement` | 200, the reading after the change |

The body of `PUT` holds the first day, as an ISO 8601 date:

```json
{"starts_on": "2030-02-01"}
```

The reading:

```json
{
  "starts_on": "2030-02-01",
  "in_force": false,
  "without_second_factor": 12,
  "lapsed_on": null,
  "started": true,
  "not_covered": 0
}
```

- `starts_on` is the first day on which EHOS requires a second factor, or `null` while it requires
  none. The day starts at 00:00 UTC.
- `in_force` is `true` from that day, for the people whom the requirement covers.
- `without_second_factor` is the number of enabled people whom the requirement covers and who have
  no second factor.
- `lapsed_on` is the day, in UTC, on which the last Enterprise license that turned on
  `required_second_factor` ended. It is `null` while the requirement covers everyone.
- `started` is `false` if the Enterprise license ended before the first day. The requirement then
  covers nobody.
- `not_covered` is the number of enabled people whom the requirement does not cover.

### Set the day, move it, or turn the requirement off

- `PUT` sets the first day, or moves it. The day must be today or later, in UTC.
- The administrator who sets the day must have a second factor. Otherwise the requirement would
  stop them too.
- When the day is set or moves, and the installation sends mail, EHOS mails each enabled person
  whom the requirement covers and who has no second factor. It mails one time for each day that is
  set. A `PUT` of the same day mails nobody.
- `DELETE` turns the requirement off. People keep the second factors that they added.
- While a day is set, a person whom the requirement covers cannot remove their last second factor.

### What needs an Enterprise license

To turn the requirement on, or to bring the day earlier, the license in force must turn on the
Enterprise feature `required_second_factor`. If it does not, EHOS refuses as
`enterprise_required`, as [An action that needs an Enterprise feature that is off](#an-action-that-needs-an-enterprise-feature-that-is-off)
says. An administrator can turn the requirement off, or move the day later, with no license.

### After the Enterprise license ends

The Enterprise license ends at its end date, or when the installation learns that it was revoked.
A gap before a license that you bought ahead is not an end.

- If the first day had come, the requirement stays in force for each person whose account existed
  when the license ended. These people still cannot remove their last second factor.
- A person who joins later is not covered. They can sign in without a second factor, and can add
  one of their own. `not_covered` counts these people.
- If the first day had not come, the requirement does not start, and covers nobody.
- A new Enterprise license that turns on `required_second_factor` covers everyone again. Each person
  that it adds needs a second factor from 7 days after the day, in UTC, on which it is installed,
  or from the first day if that is later. EHOS mails them, and asks them at each sign-in until
  then.
- An administrator can turn the requirement off, or move the day later, with no license. A later
  day moves the day for the people that the requirement covers. It does not cover more people, and
  it does not release anyone.

Each change is recorded as `installation.second_factor_requirement`, allowed or refused, with the
day before and after it. Each renewal is recorded as `installation.second_factor_renewal`, a
decision of EHOS itself, with when the license ended and when the new one started.

| Status | `error` | When |
| --- | --- | --- |
| 403 | `missing_capability` | `ehos.second_factor_requirement.manage` is not held at the whole platform |
| 409 | `no_second_factor` | The administrator who sets the day has no second factor |
| 409 | `enterprise_required` | The license in force does not turn on `required_second_factor`, and the change turns the requirement on or brings the day earlier |
| 422 | `date_passed` | The day is before today, in UTC, or is not a date |
