# Reaching applications from an AI assistant

This plan builds
[D-214](../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md),
accepted by the user on 30 November 2026. A person adds one MCP server that EHOS runs to an AI
assistant, such as claude.ai, signs in as themselves, and works with the applications they reach,
with at most the rights they have by hand. The concept is
[Reaching applications from an AI assistant](../architecture/authority/assistants.md).

## Outcome

A person adds EHOS's MCP server, at `https://mcp.<host>/` for production or
`https://mcp.<host>/<environment>` for another environment ([D-215](../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md)), as a connector
in claude.ai or in the MCP Inspector, and signs in as themselves. They use `find`, `describe`, `query`, `explain` and
`command`, and the featured tools, on what their applications open to assistants. They can do no
more than by hand. The application records each call with the client it came through, and EHOS
records each sign-in and exchange.

## Judge

1. **A closing test in CI's Cluster job**, which the assistant starts with
   `mix test --only cluster` or through CI. An application made by `ehosctl init` opens a listed
   query and a featured command that asks for confirmation. The test signs in as `mcp-inspector`
   with PKCE through EHOS's real sign-in and consent pages, then calls the `mcp` role over
   Streamable HTTP.
2. **Every item of D-214's Confirmation list is a test**, in ExUnit, or in the Cluster job where
   the item needs a cluster. Each step below lists the items it turns into tests.
3. **The user's check**, after a release: on the user's own installation, the user adds the
   connector in claude.ai, signs in, and runs one query and one command.
4. **Connecting is simple** (steps 13 to 15, added on 7 December 2026 after the user's first check
   on demo-kestrow found the setup hard to discover): tests in ExUnit, the chart's unit tests and
   `ehosctl`'s tests for each step, and after a release the user's check on demo-kestrow: an
   administrator allows claude.ai and ChatGPT in the console without typing a URL or upgrading the
   chart; a person who is no administrator opens **AI assistants** in the console, copies an
   address, adds it in claude.ai, ChatGPT and Claude Code, signs in and sees EHOS's tools.

## Expected

- The Cluster job is green.
- `tools/list` returns the 5 tools and the 1 featured tool.
- The query returns rows.
- A command under read-only consent is refused by the application's engine.
- A command under the write scope is in the application's record and events with `client_id`
  `mcp-inspector` and `act` `{"sub": "mcp"}`.
- In the same application, one command sent from its pages, through `ehosctl`, with a credential
  from the console and through the assistant names 4 different clients.
- claude.ai lists the tools and runs the query and the command.
- Steps 13 to 15 are green under `mix precommit` and in `ehosctl`'s CI; on demo-kestrow, claude.ai,
  ChatGPT and Claude Code each sign in from the address the person's page shows, and neither the
  administrator nor the person reads anything outside the console to get there.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Reaching applications from an AI assistant milestone](https://github.com/EmpoweredHouse/eh-os/milestone/32).
The plan runs beside the stages, as the user decided on 30 November 2026. Each step's issue opens
when the step starts. The plan may run on another computer: ask the user before you take a step.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision and this plan | ☑ | D-214 in [#2011](https://github.com/EmpoweredHouse/eh-os/pull/2011); this plan |
| 1 · A contract opens capabilities to assistants | ☑ | [ehos_contract#713](https://github.com/EmpoweredHouse/ehos_contract/issues/713); [ehos_contract#716](https://github.com/EmpoweredHouse/ehos_contract/pull/716) |
| 2 · EHOS takes the assistant document with a deployment | ☑ | [#2041](https://github.com/EmpoweredHouse/eh-os/issues/2041); [#2047](https://github.com/EmpoweredHouse/eh-os/pull/2047), [#2081](https://github.com/EmpoweredHouse/eh-os/pull/2081), [ehos_contract#736](https://github.com/EmpoweredHouse/ehos_contract/pull/736), [ehos_contract#737](https://github.com/EmpoweredHouse/ehos_contract/pull/737), [ehos-tools#1360](https://github.com/EmpoweredHouse/ehos-tools/pull/1360), [ehos-tools#1377](https://github.com/EmpoweredHouse/ehos-tools/pull/1377), [ehos-tools#1380](https://github.com/EmpoweredHouse/ehos-tools/pull/1380), [ehos-tools#1383](https://github.com/EmpoweredHouse/ehos-tools/pull/1383) |
| 3 · attesto moves to the newest 2.x | ☑ | [#2017](https://github.com/EmpoweredHouse/eh-os/issues/2017); [#2019](https://github.com/EmpoweredHouse/eh-os/pull/2019) |
| 4 · The `mcp-inspector` client, the two scopes and the assistant token | ☑ | [#2031](https://github.com/EmpoweredHouse/eh-os/issues/2031); [#2037](https://github.com/EmpoweredHouse/eh-os/pull/2037) |
| 5 · The exchange and the person's view on the internal listener | ☑ | [#2082](https://github.com/EmpoweredHouse/eh-os/issues/2082); [#2089](https://github.com/EmpoweredHouse/eh-os/pull/2089) |
| 6 · The `mcp` role answers reads | ☑ | [#2095](https://github.com/EmpoweredHouse/eh-os/issues/2095); [#2096](https://github.com/EmpoweredHouse/eh-os/pull/2096), [#2102](https://github.com/EmpoweredHouse/eh-os/pull/2102), [#2120](https://github.com/EmpoweredHouse/eh-os/pull/2120), [#2135](https://github.com/EmpoweredHouse/eh-os/pull/2135), [ehos-tools#1428](https://github.com/EmpoweredHouse/ehos-tools/pull/1428), [ehos-tools#1431](https://github.com/EmpoweredHouse/ehos-tools/pull/1431) |
| 7 · Commands through an assistant, featured tools and the rate limit | ☑ | [#2143](https://github.com/EmpoweredHouse/eh-os/issues/2143); [#2145](https://github.com/EmpoweredHouse/eh-os/pull/2145) |
| 8 · The application records the client of every call | ☑ | [#2158](https://github.com/EmpoweredHouse/eh-os/issues/2158); [#2163](https://github.com/EmpoweredHouse/eh-os/pull/2163), [ehos-tools#1470](https://github.com/EmpoweredHouse/ehos-tools/pull/1470), [ehos-tools#1474](https://github.com/EmpoweredHouse/ehos-tools/pull/1474), [ehos-tools#1476](https://github.com/EmpoweredHouse/ehos-tools/pull/1476), [ehos-tools#1477](https://github.com/EmpoweredHouse/ehos-tools/pull/1477) |
| 9 · An installation lists the assistant clients it allows | ☑ | [#2159](https://github.com/EmpoweredHouse/eh-os/issues/2159); [#2162](https://github.com/EmpoweredHouse/eh-os/pull/2162), [ehos-tools#1473](https://github.com/EmpoweredHouse/ehos-tools/pull/1473) |
| 10 · A person ends their own assistant sign-ins | ☑ | [#2134](https://github.com/EmpoweredHouse/eh-os/issues/2134); [#2138](https://github.com/EmpoweredHouse/eh-os/pull/2138), [ehos-tools#1436](https://github.com/EmpoweredHouse/ehos-tools/pull/1436) |
| 11 · A promotion's review lists what an assistant gains | ☑ | [#2152](https://github.com/EmpoweredHouse/eh-os/issues/2152); [#2155](https://github.com/EmpoweredHouse/eh-os/pull/2155), [ehos-tools#1456](https://github.com/EmpoweredHouse/ehos-tools/pull/1456) |
| 12 · The threat model and the closing test | ☑ | [#2166](https://github.com/EmpoweredHouse/eh-os/issues/2166); [#2168](https://github.com/EmpoweredHouse/eh-os/pull/2168), [#2183](https://github.com/EmpoweredHouse/eh-os/pull/2183) |
| 13 · An administrator allows a known assistant with one action | ☑ | [#2193](https://github.com/EmpoweredHouse/eh-os/issues/2193); [#2196](https://github.com/EmpoweredHouse/eh-os/pull/2196) |
| 14 · An assistant's client proves itself with its key | ☑ | [#2194](https://github.com/EmpoweredHouse/eh-os/issues/2194); [#2198](https://github.com/EmpoweredHouse/eh-os/pull/2198) |
| 15 · A person's page shows the addresses and the steps | ☑ | [#2195](https://github.com/EmpoweredHouse/eh-os/issues/2195); [#2200](https://github.com/EmpoweredHouse/eh-os/pull/2200) |

**Current:** steps 1 to 15 are done. ehos_contract v0.21.0 adds the assistant document to
`ehos.bundle/v3`, and `ehosctl` 0.62.0 and later send it with `verify`, `builds register` and
`deploy`. EHOS refuses a document outside its bounds, keeps the one it accepts with the deployment,
and calls a capability it opens a widening
([#2041](https://github.com/EmpoweredHouse/eh-os/issues/2041)). `mcp-inspector` signs a person in
with consent and gets an assistant token, which names its sign-in
([#2037](https://github.com/EmpoweredHouse/eh-os/pull/2037)). The internal listener admits the
`mcp` role's account to its own two calls: it exchanges an assistant token for a credential to one
application, and reads the person's view of an environment
([#2089](https://github.com/EmpoweredHouse/eh-os/pull/2089)). The chart runs the `mcp` role at
`mcp.<host>`, one address for each environment, with `find`, `describe`, `query` and `explain`;
a Cluster test signs in as `mcp-inspector` and reads a query through it
([#2095](https://github.com/EmpoweredHouse/eh-os/issues/2095)). A person sees their assistant
sign-ins and ends one, in the settings, through EHOS's API and with `ehosctl assistants`; the
refresh and the next exchange of an ended sign-in are refused
([#2134](https://github.com/EmpoweredHouse/eh-os/issues/2134)). While a promotion waits, its
review lists each capability whose exposure, confirmation or guidance differs from production, in
the console, through EHOS's API and with `ehosctl promotions show` from its next release
([#2152](https://github.com/EmpoweredHouse/eh-os/issues/2152)). A person who allows change access
sends commands and recordings with the tool `command`, confirms through the assistant each one the
application asks for, and sees each featured capability as a tool of its own; each replica limits a
person and client to 120 calls a minute, 30 of them commands
([#2143](https://github.com/EmpoweredHouse/eh-os/issues/2143)). An application's record names the
client of each command and event: `<application>/<environment>` from its own pages, `ehosctl`, or
`console` for a credential from the console's Credentials page; `ehosctl init` makes applications
on ehos_contract 0.22.0 from `ehosctl` 0.67.0 on
([#2158](https://github.com/EmpoweredHouse/eh-os/issues/2158)). An administrator lists the AI
assistant clients that people may sign in from, by the URL of each client's metadata document, in
the console, through EHOS's API and with `ehosctl assistant-clients` from 0.67.0, on a host the
chart names; EHOS keeps the redirect URIs it allows (D-217), and removing a client ends its
sign-ins ([#2159](https://github.com/EmpoweredHouse/eh-os/issues/2159)). The closing test runs in
the Cluster job, with FM-16, FM-20 and FM-21 through the `mcp` role, and the threat model names the
boundaries an assistant adds ([#2166](https://github.com/EmpoweredHouse/eh-os/issues/2166)). The user's first check, on demo-kestrow after EHOS 0.37.1, found that an
administrator needs a URL from outside documentation and an upgrade of the chart, that no page
tells a person the address, and that ChatGPT's client document is refused, since ChatGPT proves
itself with `private_key_jwt`. Steps 13 to 15, decided on 7 December 2026 with
[D-219](../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md), make connecting simple. Steps 13 to 15 are merged: an administrator allows a known assistant
with one action ([#2193](https://github.com/EmpoweredHouse/eh-os/issues/2193)), ChatGPT's client
proves itself with its key ([#2194](https://github.com/EmpoweredHouse/eh-os/issues/2194)), and a
person's page **AI assistants** shows the addresses and the steps
([#2195](https://github.com/EmpoweredHouse/eh-os/issues/2195)). Next: a release of EHOS, the
user's check on demo-kestrow with claude.ai, ChatGPT and Claude Code, and the retro.

Each step ends in one pull request in eh-os, or in each repository its text names, and stops for
the user's go before the next. The steps run in order, except where a step says it can run beside
another: 3 beside 1 and 2; 8 beside 3 to 7; 10 and 11 once what they need is merged; 14 and 15 beside each
other once 13 is merged.

## Decided with the plan

The user decided these on 30 November 2026, one at a time, in the session that wrote this plan.
The step that builds each records it again on its issue.

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | The order | A read-only slice first: steps 1 to 6 end when the MCP Inspector, signed in as `mcp-inspector` on the local cluster, runs `find`, `describe`, `query` and `explain` against one application. Commands, listed clients, the channel, the promotion's review and the rate limit come after | Layer by layer: nothing a person can use until the last third, and a wrong assumption about phantom_mcp, attesto or the Inspector shows late |
| 2 | The rate limit at the `mcp` role | 120 calls a minute per person and client, of which at most 30 commands and recordings, per replica, in memory; start options of the role | 600 a minute, as EHOS's API: a model in a loop runs 10 calls a second for a minute. 60 a minute with one limit: a model that describes many capabilities reaches it in normal use |
| 3 | The MCP Inspector's version | Exactly 2.17.0, kept in one place that the developer's page and the Cluster test read, moved by hand after its advisories are read again | A range: the version a developer runs is then not the one checked, which D-214 forbids |
| 4 | The caches of the `mcp` role | Cachex, at most 5,000 exchanged credentials, 1,000 views of a person and 64 assistant documents; the role's memory limit is 256 MiB; start options of the role | 10,000, 2,000 and 128 with 512 MiB: more memory than a small installation needs. A cache of EHOS's own over ETS: Cachex already has a limit and a lifetime per entry |
| 5 | The version of phantom_mcp | The step that adds the role pins exactly the newest release on that day, after it reads the changelog, and records why on its issue. 0.9.0 was released on 30 November 2026; D-214 names 0.8.0. attesto follows the same rule in step 3 | Exactly 0.8.0: a version already behind, at 0.x, where a minor version can break |
| 6 | How long an assistant's sign-in lasts | 7 days absolute and 1 day idle, as D-214 says, as values of the chart that an installation may lower | 3 days or 24 hours: the mitigations D-214 names hold either way, and the person signs in more often |
| 7 | Where the work goes in the roadmap | A plan beside the stages, with a milestone of its own | Stage 18 after Stage 17: nothing here needs Stage 17, which waits for the template |
| 8 | How ChatGPT signs in (7 December 2026, [D-219](../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md)) | A listed client may authenticate with `private_key_jwt`, with the keys at the `jwks_uri` on its document's host, fetched as the document is; `RS256` of at least 2048 bits or Ed25519 for assistants' clients, Ed25519 alone for workloads | ChatGPT as a public client: EHOS's metadata advertises `private_key_jwt` for workloads and is one for every client, so ChatGPT would still send an assertion that EHOS would not verify |
| 9 | How a known assistant's host is allowed (D-219) | One catalogue in code (`claude`, `claude-code`, `chatgpt`); the chart's default `governance.assistants.clientHosts` is its hosts, held to it by a test; the console allows a known assistant with one action, still by listing its URL | The proxy admits a host once an assistant is allowed, through the operator: the console would widen the egress D-125 fixes at install time, and fail silently when the operator does not run. No default: the administrator still upgrades the chart first |
| 10 | Where a person finds the address and the steps | A page of the person's own, **AI assistants** at `/me/assistants`, needing no capability: the MCP address of each environment where they hold a binding, the steps for each listed assistant, and their assistant sign-ins, moved from the settings | A section of **My roles**: two places for one subject. The environment's page: it needs a capability most people lack |
| 11 | Where steps 13 to 15 go | In this plan and its milestone; the user's check and the retro move after them | A plan of its own: this plan would close on an outcome its own check did not show |
| 12 | `ehosctl` and the API | The commands that exist take more: `assistant-clients add <name>` as well as a URL (a URL starts with `https://`), `assistant-clients list` shows the known assistants not listed, `ehosctl assistants` shows the person's addresses; the API takes `{"known": "<name>"}` and serves `GET /api/v1/me/assistants` | Commands of their own (`known`, `allow`, `addresses`): two ways to list a client, and more to document |

## Current state

In ehos_contract, step 1 is released in v0.20.0
([ehos_contract#713](https://github.com/EmpoweredHouse/ehos_contract/issues/713)) and the bundle's
assistant document in v0.21.0; in eh-os, step 3 moved attesto, step 4 added `mcp-inspector`, and
step 2 stores each deployment's assistant document in `assistant_documents`. From EHOS 0.37.0 on,
the MCP server serves what each assistant document opens; "Status / handoff" says what is left.
The code the other steps change:

- **Roles.** `lib/ehos/role.ex` names six roles; `lib/ehos/application.ex` starts each role's
  children; `config/runtime.exs` reads `EHOS_ROLE`. The model of a role with pods of its own in
  the chart is `deploy/charts/ehos/templates/gateway.yaml`, tested in
  `deploy/charts/ehos/tests/`.
- **The internal listener.** `lib/ehos_web/internal.ex` and `lib/ehos_web/internal/router.ex`
  admit one service account, the data gateway's, through a TokenReview in
  `lib/ehos/data_access/gateway_tokens.ex`, to `POST /internal/v1/tunnels` and
  `POST /internal/v1/checks`, on the pool `Ehos.DataAccess.GatewayPool`.
- **The provider.** `lib/ehos/sign_in.ex` decides sign-ins, with the scopes fixed to `openid`,
  `email` and `profile` and no consent page. `lib/ehos/sign_in/clients.ex` resolves `<app>/<env>`
  and the built-in `ehosctl`. The token endpoint is `lib/ehos/sign_in/token.ex`; refresh tokens
  are in `lib/ehos/sign_in/refresh_store.ex`; a person's sign-ins are listed and ended in
  `lib/ehos/sign_in/terminals.ex`. attesto is pinned at 2.32.0 in `mix.exs`.
- **Exchanges.** D-110's is `lib/ehos/deployment_identities/exchange.ex`; D-112's is
  `lib/ehos/sign_in/person_exchange.ex`. `lib/ehos/credentials.ex` mints every credential, with
  one audience, `<app>/<env>` or `ehos`.
- **Documents with a deployment.** `lib/ehos_web/plugs/deployment_parts.ex` reads the manifest and
  the graph documents of D-123; `lib/ehos/landscape/document.ex` bounds a document's bytes, depth
  and items; `lib/ehos/landscape/graph_document.ex` stores them.
- **Widening and promotion.** `Ehos.Applications.diff/2` in `lib/ehos/applications.ex` computes
  what a version widens; `lib/ehos/promotions/review.ex` lists what a promotion changes against
  production.
- **Limits and refusals.** `lib/ehos/rate_limit.ex` is a behaviour over Hammer; `lib/ehos/audit.ex`
  records D-145's refusals up to 60 a minute for each key.
- **The console's credentials.** `lib/ehos_web/live/credentials_live.ex` issues a credential with
  no `client_id`.
- **ehos_contract.** The actor, `packages/ehos_contract/lib/ehos_contract/actor.ex`, keeps no
  `client_id` and no `act`; `ehos_contract_auth`'s `verify/2` drops them. The graph documents come
  from the `ehos_contract.graph` task and the bundle from `ehos_contract.bundle`.
- **ehos-tools.** `ehos_app`'s `ci.yml.eex` runs `ehosctl verify`, which writes
  `_build/ehos.bundle/`, then `ehosctl builds register` and `ehosctl deploy`. `ehosctl`'s sign-ins
  are in `packages/ehosctl/lib/ehosctl/terminals.ex`.
- **Tests.** Cluster tests are in `test/cluster/`, run by the Cluster job of
  `.github/workflows/ci.yml`. `docs/TESTING.md` holds FM-16, FM-20, FM-21 and P-4. The threat model
  is `docs/architecture/cross-cutting/threat-model.md`.

## Out of scope

As D-214 says:

- An agent's credential, and an assistant that acts while the person is absent: G-3.
- Application data as MCP resources, subscriptions and long-running tasks.
- Ranking in `find` beyond a plain text match.
- Whether a company may send an application's data to a given model's provider: the company
  decides, and EHOS records only which clients are listed.
- D-12's generated client: still decided and still not built.

## Steps

### 0 · The decision and this plan

D-214, merged in [#2011](https://github.com/EmpoweredHouse/eh-os/pull/2011), this plan, the
milestone and the roadmap's status line. Done.

### 1 · A contract opens capabilities to assistants

In ehos_contract. A behaviour, whose name and module ehos_contract settles, with three optional
callbacks: `exposure/1` (`:hidden`, `:listed`, `:featured`), `guidance/1` (at most 1,000
characters) and `confirm?/1`. A domain may implement it as the default of its contracts: each
callback is decided apart, a domain's `exposure/1` is never `:featured`, and a command or recording
confirms when the contract or the domain says so. A task writes the assistant document into the
bundle: for each capability not hidden, its name, kind, label, description, guidance, input schema
(JSON Schema 2020-12), a query's output schema, its exposure, whether it confirms, and whether the
contract or the domain opened it; for each process, its description for its process owner.

Depends on nothing. Ends when a release of ehos_contract carries it, with the tests of the
Confirmation item on a contract and its domain: a contract opens and its domain hides, the domain
lists and the contract hides, neither opens, a domain's `:featured` is refused, and a contract's
`confirm?` false does not undo its domain's true, for a command and for a recording.

### 2 · EHOS takes the assistant document with a deployment

In eh-os and ehos-tools. A deployment takes an `assistant` part beside the manifest and the graph
documents. EHOS reads it strictly within D-123's bounds, and refuses one that names a capability
its manifest does not offer, a `$ref` outside the document, more than 5 featured capabilities or
guidance longer than 1,000 characters. EHOS keeps it with the manifest's version and puts it in
force with the deployment; a deployment without one opens nothing. A version that opens a
capability the version in force hides is a widening, in `Ehos.Applications.diff/2`. `ehosctl
verify` puts the document in the bundle, and `builds register` and `deploy` send it.

Depends on step 1. Ends with the Confirmation item on the refused document as tests, and a
deployment from an application made by `ehosctl init` that stores its document.

### 3 · attesto moves to the newest 2.x

In eh-os. attesto moves from 2.19.0 to the newest 2.x on that day, at least 2.22 for
`Attesto.Plug.ProtectResource` and Client ID Metadata Documents, pinned exactly. Nothing else
changes; the issue says what the changelog changes for EHOS.

Can run beside steps 1 and 2. Ends when every existing sign-in, exchange and Cluster test passes
on the new version.

### 4 · The `mcp-inspector` client, the two scopes and the assistant token

In eh-os.

- The scopes `ehos.mcp.read` and `ehos.mcp.write`; write without read is refused with
  `invalid_scope`, in an authorization request and in a refresh that narrows the scope.
- A consent page, which EHOS does not have yet: it offers read alone first, and write only with
  read. For a program on the person's computer, it asks at every sign-in and says that the sign-in
  goes to such a program.
- The assistant token: D-33's format, 10 minutes, audience the `mcp` role's address, an empty
  `cap`, the client's `client_id` and `scope`. A token request from an assistant client that names
  an application's address or EHOS's API is refused with `invalid_target`.
- A sign-in lasts 7 days absolute and 1 day idle, as values of the chart. Each refresh is decided
  again from the person's role bindings.
- The built-in `mcp-inspector` client: public, PKCE `S256`, the two scopes, a redirect over `http`
  on `127.0.0.1` or `[::1]` at `/oauth/callback` on any port, `max_age=0`, 1 day absolute,
  recorded as a loopback sign-in. The chart turns it off unless the installer turns it on; the
  install of the local cluster turns it on; turning it off revokes its refresh tokens.
- Cross-origin requests from `127.0.0.1` and `[::1]`, with no credentials, at the token, metadata
  and revocation endpoints only.
- A `client_id` that is neither built in nor, after step 9, a listed URL is refused with
  `invalid_client`, without a fetch.

Depends on step 3. Ends with the Confirmation items on the two scopes, the target, the
`mcp-inspector` sign-in (turned off, the callback on another port and another path, no fresh
password, turning it off), consent at every sign-in, a `client_id` that is not known, and
cross-origin requests, as tests.

### 5 · The exchange and the person's view on the internal listener

In eh-os. The internal listener admits two service accounts, each to its own routes: the
gateway's to tunnels and checks, the `mcp` role's to the exchange and the person's view. The role's
calls run on a pool of their own. The listener remembers a refused service account token for a
short time and limits its reviews. The chart's network rule admits the role's pods.

- **The exchange** takes an assistant token as its subject, only here. EHOS takes the person, the
  client and the scope from the subject, never from the request, and issues the credential of the
  application and environment named as the `resource`. It lives 10 minutes and never past the
  subject. Its `cap` is what the person's role bindings grant, narrowed to what the version in
  force does not hide, then to queries under read, or to queries, commands and recordings under
  read and write. It carries the client's `client_id` and `act` `{"sub": "mcp"}`. EHOS refuses it
  for an ended sign-in, and for `mcp-inspector` in a production environment.
- **The person's view**, in one call, with the assistant token as its subject: what the person's
  credential would carry in an environment, in every application, with the assistant documents in
  force.
- EHOS records each exchange it issues or refuses (D-39), and refused exchanges under D-145's key
  of the person and the client.

Depends on steps 2 and 4. Ends with the Confirmation items on an assistant token presented by
anyone but the role, the role refused at the gateway's routes, a credential that ends with its
assistant token, a command under the read scope refused by the engine, and a hidden capability
refused by the engine, as tests.

### 6 · The `mcp` role answers reads

In eh-os. This step ends the read-only slice.

- `Ehos.Role` gains `mcp`, which starts phantom_mcp's Streamable HTTP for the stateless protocol of
  2026-07-28, behind `Attesto.Plug.ProtectResource` with its protected resource metadata
  (RFC 9728). The version of phantom_mcp is the newest that day, pinned exactly.
- One address for each environment ([D-215](../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md)): production at
  `https://mcp.<host>/`, another at `https://mcp.<host>/<environment>`, each a protected resource
  with metadata of its own, each in one form. The consent page names the environment, and the
  sign-in keeps the address it was consented for: its code and refreshes issue that audience alone.
  The assistant token carries the environment's id. The exchange refuses an application in another
  environment, the view reads the environment from the token, and an exchange, a view or a refresh
  is refused once the environment is gone or its name belongs to another. `mcp-inspector` is
  refused for a production environment at every step. The threat model's rows for the assistant
  and the MCP server change in the same pull request.
- The tools `find`, `describe`, `query` and `explain`, in the connector's environment, with no
  `environment` argument. The role checks each call against the assistant document in
  force and the call's arguments against the capability's schema, with a time limit on `pattern`,
  and returns a schema's error to the model as a tool error.
- The caches with Cachex: 5,000 exchanged credentials, 1,000 views and 64 documents, each entry
  dropped at its end.
- The chart: a Deployment of at least 2 replicas at `https://mcp.<host>/`, with a service account
  of its own, no database, no OpenBao, no signing key, no cluster API, a network rule that admits
  only the internal listener and the applications' addresses, and a memory limit of 256 MiB.
- A developer's page on how to test what an application opens with the MCP Inspector 2.17.0, at
  `http://127.0.0.1:6274`, as `mcp-inspector`. The version is in one place that the page and the
  Cluster test read.

Depends on step 5. Ends with a Cluster test that signs in as `mcp-inspector` and runs `find`,
`describe` and `query` against an application made by `ehosctl init`, and with the Confirmation item
on a capability the version in force hides, refused by the role while it holds a credential that
carries it. The user can then run the Inspector by hand on the local cluster.

### 7 · Commands through an assistant, featured tools and the rate limit

In eh-os.

- The tool `command`, under the write scope, for commands and recordings. A capability that asks
  for confirmation returns `input_required` first. A command that creates something takes an
  `idempotency_key`, passed to the application as the key its engine asks for.
- Featured tools named `<application>__<capability>`, listed only to a person who holds the
  capability in the connector's environment: at most 20 for a person, cut in the order of application and
  capability name, so `tools/list` returns at most 25.
- The rate limit, before the exchange: 120 calls a minute per person and client, of which at most
  30 commands and recordings, per replica.

Depends on step 6. Ends with the Confirmation items on a recording under the read scope, a
capability hidden while an assistant is connected, and `tools/list` with more than 25 featured
capabilities, and a test of each limit of the rate.

### 8 · The application records the client of every call

In ehos_contract, eh-os and ehos-tools. ehos_contract's actor keeps the credential's `client_id`,
and `act` where it has one, and writes them into its record and into the events it appends, for
every call. The console's Credentials page issues its credentials with the `client_id` `console`.
The application template moves to the release of ehos_contract that carries it.

Can run beside steps 3 to 7. Ends with a test in ehos_contract of the actor and the record, and an
application made by `ehosctl init` whose record names its own pages, `ehosctl` and the console for
three calls of one command. The fourth client, the assistant, comes with step 12.

### 9 · An installation lists the assistant clients it allows

In eh-os and ehos-tools.

- EHOS advertises `client_id_metadata_document_supported` and accepts a Client ID Metadata Document
  only from a listed URL.
- A new platform capability, `ehos.assistant_client.manage`, lists and removes URLs through the
  API, the console and `ehosctl`, with the route's row in `docs/ehosctl.md`. A URL can be marked as
  a program on the person's computer. A URL whose host the chart does not name is refused when it
  is listed.
- EHOS fetches a listed URL over HTTPS, through the egress proxy, with no redirect, a size and time
  limit, and a cache of at most 1 day. It checks the document on every fetch: `client_id` equals
  the URL; each redirect URI is `https`, or `http` on `127.0.0.1` or `[::1]` for a program on the
  person's computer; no userinfo or fragment. A refused document refuses new sign-ins and refreshes.
- A redirect URI is compared as a string. For a program on the person's computer, everything but
  the port is compared.
- Removing a URL revokes its client's refresh tokens and refuses its exchanges and views.
- EHOS records each listing and removal, each sign-in with its scopes, and refused sign-ins from
  URLs not listed under one D-145 key, cut short.

Depends on steps 4 and 5. Ends with the Confirmation items on loopback sign-ins from a listed
client, a refused client document, a sign-in from a URL not listed, removing a URL, and listing a
URL whose host the chart does not name, as tests, and `ehosctl`'s commands released.

### 10 · A person ends their own assistant sign-ins

In eh-os and ehos-tools. A person sees their assistant sign-ins, with the client and the scopes,
and the environment it reaches (D-215), and ends one, through the console, the API and `ehosctl`.
Ending one revokes its refresh token, and EHOS refuses its next exchange.

Depends on step 4. Ends with a test that an ended sign-in's refresh and next exchange are refused,
and `ehosctl`'s command released.

### 11 · A promotion's review lists what an assistant gains

In eh-os. The review lists each capability whose exposure, confirmation or guidance differs from
production's, with the change of the guidance and whether the contract or the domain opened it.

Depends on step 2. Ends with the Confirmation item on the review as a test.

### 12 · The threat model and the closing test

In eh-os.

- The threat model gains the internet to the `mcp` role, the role to the exchange, a client's
  document fetched from the internet, and an application's data that leaves to a model's provider.
- Every Confirmation item has its test; FM-16, FM-20 and FM-21 run through the `mcp` role.
- The closing test, the judge above, in the Cluster job.
- `ehos-dev:architecture` moves the assistants concept to what the evidence shows.
- After a release, the user's check in claude.ai on the user's own installation.
- Then `ehos-core:retro`.

Depends on every step before it. Ends when the judge shows what is expected.

### 13 · An administrator allows a known assistant with one action

In eh-os and ehos-tools. [D-219](../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md).

- `Ehos.SignIn.KnownAssistants` (new): the catalogue, each entry a name, a display name, the URL of
  its document, its host and whether it is a program on the person's computer: `claude`
  (`https://claude.ai/oauth/mcp-oauth-client-metadata`), `claude-code`
  (`https://claude.ai/oauth/claude-code-client-metadata`, on the computer) and `chatgpt`
  (`https://chatgpt.com/oauth/client.json`).
- The chart's default `governance.assistants.clientHosts` is `[claude.ai, chatgpt.com]`; an ExUnit
  test reads `deploy/charts/ehos/values.yaml` and holds it to the catalogue's hosts; the chart's
  README row says so.
- `Ehos.SignIn.AssistantClients.add/2` takes `%{"known" => name}`: the entry's URL and its
  `on_computer`, refused `:unknown_assistant` for another name; the rest as for a URL.
- The console's **AI assistant clients** page gains **Known AI assistants**: each entry, whether it
  is listed, and an action that lists it, disabled with the value to add while the chart does not
  name its host. The URL form stays, for any other assistant.
- EHOS's API: `POST /api/v1/assistant-clients` takes `{"known": "<name>"}`; `GET` also returns the
  known assistants with whether each is listed and whether its host is named.
- `ehosctl assistant-clients add <name|url>` and `list` (ehos-tools), the rows in
  `docs/ehosctl.md`.
- `docs/INSTALLING.md` "Allow an AI assistant": the one action first, the URL and the chart's value
  for any other assistant; `docs/installation-api.md`; the threat model's rows on listed clients
  and the egress proxy name the two default hosts.

Ends with D-219's Confirmation items on the default hosts and listing by name as tests, and
`ehosctl`'s commands released.

### 14 · An assistant's client proves itself with its key

In eh-os. [D-219](../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md).

- `check/3` accepts a document whose `token_endpoint_auth_method` is `private_key_jwt` when it
  names a `jwks_uri` on the URL's host; `Ehos.SignIn.Client.listed/3` carries the method and the
  keys' URL.
- EHOS fetches the keys as it fetches the document (`Ehos.SignIn.ClientDocument`): only for a
  listed URL, through the egress proxy, no redirect, a size and time limit, kept at most a day.
- The token endpoint (`Ehos.SignIn.Token.authenticate/1`) verifies such a client's assertion with
  `Attesto.ClientAssertion.verify/5` against those keys, with `RS256` (2048 bits or more) and
  Ed25519 accepted for assistants' clients, and its `jti` used once; it refuses such a client with
  no assertion. Workloads keep Ed25519 alone. The metadata names both algorithms.
- The threat model's rows on listed clients and fetched documents.

Ends with D-219's Confirmation items on `private_key_jwt` as tests, with a document and an RSA key
shaped as ChatGPT's.

### 15 · A person's page shows the addresses and the steps

In eh-os and ehos-tools.

- The chart gives the governance plane whether the MCP server runs (`mcp.enabled`).
- **AI assistants** at `/me/assistants`, in the person's part of the navigation, needing no
  capability: the MCP address of each environment where the person holds a binding
  (`Ehos.Credentials.assistant_address/1`), each with a copy action; for each listed assistant, the
  steps to add the address in it, known assistants by their catalogue entry and any other in
  general words; the choice at consent between reading and reading and changing; the person's
  assistant sign-ins and their end, moved from the settings, which link here. With no listed
  assistant, or no MCP server, the page says so and who can change it.
- EHOS's API: `GET /api/v1/me/assistants`, the addresses and the listed assistants; `ehosctl
  assistants` shows the addresses before the sign-ins (ehos-tools), its row in `docs/ehosctl.md`.

Depends on step 13. Ends with LiveView and controller tests as a person with no administrator's
role, and `ehosctl`'s command released.

## Docs

- `docs/architecture/authority/assistants.md`, its "What runs today", and `maturity.yml`, with each
  step that builds a part.
- `docs/architecture/glossary.md` for the words a step adds: the assistant document, the `mcp`
  role, an assistant client.
- `docs/architecture/cross-cutting/threat-model.md`, in step 12.
- `docs/ehosctl.md` for each new route, in steps 9 and 10.
- `docs/INSTALLING.md` for the chart's values: `mcp-inspector`, the hosts of listed clients and the
  sign-in's lifetime.
- A developer's page on the MCP Inspector, in step 6.
- `CHANGELOG.md` under `## [Unreleased]` in each pull request that a user of EHOS can see.
