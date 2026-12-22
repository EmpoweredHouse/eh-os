---
status: accepted
date: 2026-11-30
decision-makers: [Emil]
consulted: [D-12, D-26, D-31, D-33, D-38, D-39, D-43, D-47, D-64, D-73, D-89, D-105, D-110, D-112, D-119, D-128, D-123, D-125, D-145, D-149, D-154, "MCP specification 2026-07-28", "Claude's connector authentication documentation", "phantom_mcp 0.8.0", "attesto's changelog", "MCP Inspector documentation"]
---

# D-214 · A person reaches applications from an AI assistant through one MCP server that EHOS runs, signed in as themselves, with a fixed set of tools over what each application opens to assistants

*Amended by [D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md) (accepted, 22 December 2026, not built yet):* where a person has a
second factor, an assistant's sign-in needs it after the password, and a passkey used on EHOS's page
for that request counts as both. A mailed link still does not count.

*Accepted by Emil on 30 November 2026, under [#2011](https://github.com/EmpoweredHouse/eh-os/pull/2011).*

*Amended on 8 December 2026 ([#2147](https://github.com/EmpoweredHouse/eh-os/issues/2147),
[#2231](https://github.com/EmpoweredHouse/eh-os/issues/2231)):* the role does not pass the model's
`idempotency_key` to the application unchanged. The engine compares a key with the contract and the
command type only, so the model's key used again with another input got the first command's
receipt, and the command was never applied. Where the role sends a key, it is made from the
model's key, the person, the application's address, the capability and the input. A command the
person confirms without a key of the model's gets a key made from the same parts, so the engine
takes it once however often the person is asked; to send it again on purpose, the model sends a
new key. The sentence in the decision's "What the model sees" that says the role passes the
model's key to the application is read so.

Amends [D-12](../ADR.md#d-12), [D-26](0026-one-image-two-roles.md),
[D-31](0031-roles-and-the-union-credential.md), [D-33](0033-credential-format-and-keys.md),
[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) and
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md);
extends what a deployment carries, as
[D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
did, and the keys
[D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)
counts refusals against. None of them is rewritten.

## Context and problem statement

A person wants to work with the company's applications from an AI assistant such as claude.ai:
ask a query, issue a command, and ask how a process works, with the assistant doing only what the
person could do by hand in the application's own pages. The assistants speak the Model Context
Protocol (MCP): a remote MCP server is added to claude.ai as a connector, and the person signs in to
it with OAuth.

[D-12](../ADR.md#d-12) decided that MCP, the CLI and the frontend are three consumers of one client
generated from the contract, and that none is privileged. The client is not built, and
[what is generated](../architecture/agreement/generated-outputs.md) says so; `ehosctl` calls an
application's routes generically. D-12 also does not say where an MCP server runs, how a person
signs in to it from an assistant, or what it shows. Four things make that more than wrapping a
client:

1. **The number of tools.** An assistant puts every tool of a connector into the model's context.
   One tool per capability, across every application a person reaches, is hundreds of tools, and a
   model chooses worse among many. The MCP specification of
   [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog) has no tool
   search, groups or namespaces. It lets `tools/list` vary with the authorization of the request,
   not with the connection, and leaves progressive discovery to clients as advice
   ([client best practices](https://modelcontextprotocol.io/docs/2026-07-28/develop/clients/client-best-practices)).
2. **Signing in from a third party.** D-64 makes EHOS an OpenID Connect provider for the workloads
   it deploys and for `ehosctl`
   ([D-89](0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)),
   and says it is "not a provider for third parties", with clients "never registered by hand or
   dynamically". An assistant is a third party. Claude registers with a Client ID Metadata Document
   when the authorization server advertises support for one, and falls back to dynamic registration
   otherwise ([Claude's connector authentication](https://claude.com/docs/connectors/building/authentication)).
3. **Data leaving to a model provider.** Whatever a query returns to the assistant reaches the
   company that runs the model. Today nothing in a contract says whether a capability may be used
   that way.
4. **Who acts.** An agent is a principal of its own, never beyond its owner
   ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), but no agent is issued
   a credential yet ([principals](../architecture/authority/principals.md)), and acting for another
   principal is [G-3](../ADR.md#g-3), designed nowhere.

EHOS already exchanges one credential for another (RFC 8693): a pipeline's GitHub token for a
deployment identity's credential
([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)),
and a person's credential, presented by a workload, for one naming that workload as `act`
([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).

[REQ-01](../REQUIREMENTS.md#req-01) asks that people and agents use the same governed operations
within their authority, and [REQ-08](../REQUIREMENTS.md#req-08) that every surface keeps the same
meaning, permissions and rules.

## Decision drivers

1. **The application's engine decides every call**, as it decides a call from the application's
   pages or from `ehosctl` ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)). Nothing
   on the way gets a privileged path, and nothing on the way can widen what a credential carries.
2. **No more than by hand.** Through an assistant a person holds at most what they hold, and both
   EHOS's record and the application's say which channel a call came through: the application's
   pages, `ehosctl` or that assistant.
3. **Nothing is opened to an assistant unless the application's code says so**, capability by
   capability, because what it returns leaves the installation.
4. **The tools a model sees do not grow with the number of applications or capabilities.**
5. **One connector per person**, not one per application.
6. **What is offered changes only with a deployment**, as the authority in force does
   ([D-154](0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md));
   what one person sees of it follows their bindings.
7. **An application runs no MCP code and holds no new secret.**
8. **Standard, maintained libraries** for the protocol and for OAuth.

## Considered options

Where the MCP server runs:

1. In each application, an MCP endpoint that ehos_contract serves from the compiled contract.
2. In EHOS, a role of its image, over a description of the tools each deployment carries, calling
   the applications' own routes.
3. An MCP gateway product (agentgateway, IBM ContextForge, Microsoft's MCP Gateway) in front of
   option 1's endpoints.

What the model sees:

1. One tool per capability the person holds, filtered to the environment.
2. A fixed set of tools that search, describe and call capabilities by name.
3. The fixed set, plus a bounded number of capabilities an application marks as featured, as tools
   of their own.

Who acts:

1. The person, through the assistant as an OAuth client of EHOS.
2. An agent the person owns, with a credential of its own.
3. A personal access token the person pastes into the assistant.

How the assistant's client is known:

1. A Client ID Metadata Document, at a URL the installation lists.
2. Dynamic client registration (RFC 7591).
3. A client registered by hand in each installation.

## Decision outcome

Chosen: **the server in EHOS (2), the fixed set with featured tools (3), the person (1), and Client
ID Metadata Documents from listed URLs (1)**, because together they keep the decision in the
engine, show the model the same few tools however large the installation grows, and need no code
in an application beyond what it already generates.

### The `mcp` role

- **A role of EHOS's image** ([D-26](0026-one-image-two-roles.md)), started by the same variable as
  the others, run by the chart as a Deployment of its own with at least two replicas, at
  `https://mcp.<host>/`. It has no connection to EHOS's database, no access to OpenBao, no signing
  key and no access to the cluster's API. A network rule lets it reach only the governance plane's
  internal listener and the applications' addresses. It learns what it needs from the internal
  listener, as the data gateway does
  ([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)).
- **The internal listener gains a second caller.** It admits today one service account, the
  gateway's, to every route. It then admits two, each to its own routes only: the gateway's to
  tunnels and checks, the `mcp` role's to the exchange and to the person's view. The role's calls
  run on a database pool of their own, so an assistant's traffic cannot starve the gateway's tunnel
  resolution, and the listener remembers a refused service account token for a short time and
  limits reviews of them, since a pod that faces the internet now reaches it. Its network rule
  admits the `mcp` role's pods beside the gateway's. This amends D-149.
- **The protocol is [phantom_mcp](https://hex.pm/packages/phantom_mcp)** (MIT, 0.8.0), pinned
  exactly. It serves Streamable HTTP for the stateless protocol of 2026-07-28 and leaves OAuth to
  its host. The role keeps no state that a request depends on: what it keeps in memory, below, is
  a cache, so any replica answers any request.
- **It is an OAuth resource server**, through attesto's `Attesto.Plug.ProtectResource` and its
  protected resource metadata (RFC 9728), which needs attesto 2.22 or later; EHOS pins 2.19.0 and
  moves. It accepts only an assistant token (below), and sends that token nowhere but to EHOS's
  internal listener, as the subject of the calls it makes for the person.
- **A rate limit per person and per client**, taken before the exchange, so a model in a loop is
  stopped at the role, not at the applications. Its counters are in each replica's memory, so with
  N replicas a person gets up to N times the limit, and a restart resets them, as D-145 says of the
  governance plane's. The plan that builds it sets the numbers.
- **What it caches.** Exchanged credentials (below); each application's assistant document, by the
  version in force, which changes only with a deployment; and a person's view, keyed by a hash of
  the assistant token, never longer than that token lives. The cache holds a bounded number of
  entries and drops those past their end.

### What the model sees

Four tools with the read scope, five with the write scope:

| Tool | Does | Scope |
| --- | --- | --- |
| `find` | Searches the capabilities and processes open to the person, in every application they reach, and returns names with one line each | read |
| `describe` | Returns one capability's input schema, its guidance and whether it asks for confirmation | read |
| `query` | Runs a query by name, with arguments | read |
| `explain` | Returns a process's or a contract's description for its process owner | read |
| `command` | Issues a command or enters a recording by name, with arguments | write |

Every tool takes an optional `environment`, production when none is named. `find` searches only
what the person's credential would carry in that environment, so a person's list is narrow before
anything is ranked. The role reads that view in one call of the internal listener, not one exchange
per application, with the assistant token as its subject: EHOS takes the person and the scope from
the token, never from the role's request, so the role reads only the views of people who call it.

Beside them, a capability an application marks `featured` is a tool of its own, named
`<application>__<capability>`, with its schema and the same `environment` argument, listed only to
a person who holds it in production. An application may mark at most five; a person gets at most 20,
cut in the order of application and capability name, and the rest stay reachable through `find`.
`tools/list` therefore never returns more than 25 tools.

The role checks each call against the assistant document in force, not against a credential it
cached, so it refuses a capability that a deployment has just hidden. It checks a call's arguments
against the capability's schema before it sends it, and returns
the schema's error to the model as a tool error. A command or a recording the application marks for
confirmation first returns `input_required`, which the assistant shows the person
([multi round-trip requests](https://modelcontextprotocol.io/specification/2026-07-28/changelog)).
A command that creates something takes an `idempotency_key` argument, which the model keeps across
its retries, and which the role passes to the application as the key the engine already asks for
([how a command runs](../architecture/application/how-a-command-runs.md)).

### What an application opens

- **A behaviour of ehos_contract**, implemented by a contract for the commands, queries and
  recordings it declares, with three optional callbacks: `exposure/1` returns `:hidden`, `:listed`
  or `:featured` for a capability; `guidance/1` returns text for the model beyond the contract's
  own label and description, at most 1,000 characters; `confirm?/1` says whether a command or
  recording asks the person first. The behaviour's name and module are ehos_contract's to settle.
- **A domain may give a default** for its contracts, by implementing the same behaviour. Each
  callback is decided apart: the contract's answer where it implements that callback, else the
  domain's, else `:hidden`, no guidance and no confirmation. Two limits keep a domain from opening
  what a contract's author did not choose: a domain's `exposure/1` may answer `:hidden` or
  `:listed`, never `:featured`; and a command or a recording confirms when either the contract or
  the domain says it does, so `confirm?/1` is the one callback the contract's answer does not
  simply replace. The assistant document says, for each capability, whether the contract or the
  domain opened it.
- **The developer writes it; whoever approves the promotion decides it in production.** The
  behaviour is code, so the developer opens a capability in a commit that a review sees. A version
  that opens more is a widening (below). In production it arrives only through a promotion
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)),
  which a person who may approve it approves: the process owner or the administrator, who for a
  widening must also be able to register the authority
  ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)),
  and who is someone other than the deployer and the requester only where the installation turns
  four eyes on
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  The promotion's review lists each capability whose exposure, confirmation or guidance changes
  against production, with the guidance's change and whether the contract or the domain opened
  it, so the approver sees what an assistant gains. Opening or closing a capability without a
  deployment is not part of this record.
- **An assistant document per application**, written by the pipeline from the same commit as the
  image and the manifest, and submitted with the deployment beside the manifest and the graph
  documents (D-123). For each capability not hidden, it holds its name, its kind, its label and
  description, the guidance, the input schema (JSON Schema 2020-12), a query's output schema, its
  exposure and whether it confirms. For each process, it holds the description the contract gives
  its process owner. A deployment without it opens nothing.
- **EHOS reads it strictly**, within the bounds D-123 sets for a graph document (raw bytes first,
  then depth and lengths), and as it reads a manifest
  ([D-38](0038-manifest-schema-and-digest.md)). It refuses one that names a capability its manifest
  does not offer, or a schema with a `$ref` outside the document. The role checks a schema's
  `pattern` with a time limit. EHOS keeps the document with the manifest's version and puts it in
  force with the deployment. A version that opens a capability the version in force hides is a
  widening, and a deployment of it needs what a change of authority needs
  ([roles and capabilities](../architecture/authority/roles-and-capabilities.md)).

### Who acts, and how they sign in

- **The person.** The assistant is a public OAuth client of EHOS's provider (D-64), with PKCE
  `S256`, a rotated refresh token, and the person's own sign-in and consent in EHOS's pages. This
  amends D-64's "not a provider for third parties": it becomes a provider for the workloads EHOS
  deploys, for `ehosctl`, and for the assistant clients an installation lists. An assistant acting
  for the person who signed in to it is D-64's person through a client, as an application's pages
  are, not [G-3](../ADR.md#g-3)'s one principal acting for another.
- **The client.** EHOS advertises `client_id_metadata_document_supported` and accepts a Client ID
  Metadata Document only from a URL the installation lists. A person who holds a new platform
  capability, `ehos.assistant_client.manage`, lists and removes URLs through the API, the console
  and `ehosctl`. EHOS fetches a listed URL only: over HTTPS, through the governance plane's egress
  proxy ([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)),
  with no redirect, a size and time limit, and a cache of at most one day. The proxy admits only
  the hosts the chart names, which the installer sets, and no address inside the installation, so
  the console cannot widen what the governance plane reaches: a URL whose host the chart does not
  name is refused when it is listed, with that reason. The document's `client_id` must equal its URL,
  and a sign-in's redirect URI must equal one it lists, compared as a string with no normalization
  (RFC 9700 §4.1.3).
- **Which redirect URIs a document may list.** EHOS checks a document on every fetch, before it
  caches it, and refuses the whole document unless each redirect URI it lists is one of:
  - `https`, on any host;
  - `http` on `127.0.0.1` or `[::1]`, only for a URL marked as a program on the person's computer
    (below).

  Every other scheme is refused, private-use schemes included, and so is `http` on any other host
  (RFC 9700 §2.6), `localhost` included, as D-89 refuses it for `ehosctl`. A URI with userinfo or
  a fragment is refused too (RFC 6749 §3.1.2). While a client's document is refused, EHOS refuses
  its new sign-ins and its refreshes, and caches the refusal as long as it caches a document.
- **A program on the person's computer.** The person who lists a URL may mark it as such a
  program, such as Claude Code. For its loopback redirect, everything but the port must equal a URI
  it lists (RFC 8252 §7.3), with the host and the port read by one parser. Any program on a
  computer can present such a client's URL and catch its code (RFC 8252 §8.6), so its `client_id` names what
  the program claims, not what it is: the consent page says that the sign-in goes to a program on
  this computer, and EHOS records the sign-in as a loopback one.
- **A `client_id` that is not a listed URL.** EHOS first matches the built-in ids, `ehosctl` and
  `mcp-inspector`. It refuses any other with `invalid_client`, without a fetch. Dynamic
  registration stays off.
- **Consent for a program on the person's computer** is asked at every sign-in, never remembered,
  because any program there can start one.
- **A built-in client for testing, `mcp-inspector`.** A developer tests what an application opens
  with the [MCP Inspector](https://modelcontextprotocol.io/docs/2026-07-28/tools/inspector/web),
  which signs in with a fixed client id. EHOS builds this client in, as it builds in `ehosctl`
  (D-89), with no metadata document:
  - It is a public client with PKCE `S256` and the two scopes. Its redirect is `http` on
    `127.0.0.1` or `[::1]`, on any port, at the path `/oauth/callback`, which the Inspector uses on
    port 6274 from its web page and on port 6276 from its command line.
  - It is a program on the person's computer, with the same consent page and record as one.
  - It reaches no production environment: EHOS refuses its exchange for one. Each sign-in asks for
    the person's password again (`max_age=0`, as D-89 does), and lasts one day absolute.
  - The chart turns it off unless the installer turns it on, and the install of the local cluster
    turns it on. When it is turned off, EHOS revokes its refresh tokens and refuses its exchanges,
    as for a removed URL.
  - EHOS answers cross-origin requests from `127.0.0.1` and `[::1]`, with no credentials, at its
    token, metadata and revocation endpoints only, since the Inspector's page calls them from the
    browser. The authorization endpoint and every page that reads a cookie stay closed to them.
  - A developer opens the Inspector at `http://127.0.0.1:6274`, not at `localhost`, since its page
    builds the redirect from the address it was opened at. They run the exact version that the plan
    which builds this names. That version takes the options below and has no open security
    advisory, and its session token is on. On 30 November 2026, that is 2.17.0 or later: the 1.x
    line takes neither `--protocol-era` nor `--client-id`, and the Inspector's
    [advisories](https://github.com/modelcontextprotocol/inspector/security/advisories) reach up to
    2.16.0. One of them lets a page read stored tokens through DNS rebinding, up to 2.11.0. On the web page, they
    enter `mcp-inspector` as the OAuth client ID in the Inspector's OAuth settings for that server, since the web client
    takes no `--client-id`:

  ```text
  npx @modelcontextprotocol/inspector@<version> --server-url https://mcp.<host>/ --transport http --protocol-era modern
  ```

  From the command line, the Inspector takes the client ID as an option:

  ```text
  npx @modelcontextprotocol/inspector@<version> --cli https://mcp.<host>/ --transport http --protocol-era modern --client-id mcp-inspector --method tools/list
  ```

- **Removing a URL ends its client's sign-ins**: EHOS revokes every refresh token issued to it and
  refuses its exchanges and views from then on. A person sees and ends their own assistant sign-ins
  through the console, the API and `ehosctl`, with the same effect. Either takes hold within the
  assistant token's ten minutes: the role checks that token without asking EHOS, and serves what
  it cached for it until the token ends.
- **How long a sign-in lasts.** Seven days absolute and one day idle, as the plan that builds it
  may lower. Every refresh is decided again from the person's bindings, as D-64 decides every
  renewal.
- **Two scopes.** `ehos.mcp.read` opens queries; `ehos.mcp.write` opens commands and recordings,
  which record events ([D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md)).
  Write needs read: EHOS refuses `ehos.mcp.write` without `ehos.mcp.read` with `invalid_scope`,
  in an authorization request and in a refresh that narrows the scope. The consent page offers
  read alone first, and write only together with read.

### The tokens

- **The assistant token** is a credential of [D-33](0033-credential-format-and-keys.md)'s format,
  ten minutes long, whose audience is the `mcp` role's address, with an empty `cap`, and the
  assistant's `client_id` and its `scope`. No application and no route of EHOS's API accepts that
  audience. An assistant client may name no other `resource`: EHOS refuses its token request for an
  application's address or for EHOS's own API with `invalid_target`, so the only way from an
  assistant to an application's credential is the role's exchange.
- **The exchange** is a call of the internal listener (D-149), which the role makes with its
  projected service account token, as the data gateway does; EHOS refuses an assistant token as a
  subject token anywhere else. EHOS takes the person, the client and the scope from the subject
  token, never from the role's request, and issues the credential of that application and
  environment, asked for by its address as the `resource` (D-64). It lives ten minutes, and never
  past the subject token, as D-112's exchange never outlives what it exchanged. Its `cap` is what
  the person's bindings grant at that moment, narrowed to capabilities the version in force does
  not hide, and then to its queries under the read scope, or to its queries, commands and
  recordings under read and write. A capability a later deployment hides stays in a credential
  already issued until that credential ends, ten minutes at most, as a removed role binding does
  ([FM-20](../TESTING.md#authority)). It carries the assistant's `client_id`,
  and `act` as `{"sub": "mcp"}` (RFC 8693 §4.1): the role is no principal, so `act` names the role,
  where D-112's names a workload's principal. EHOS refuses an exchange for a sign-in that has ended.
- **This amends D-31 and D-33.** A credential exchanged for an assistant carries a part of the
  union, never more; D-33 gains a third audience, the role's address, and an `act` that names a
  role. A capability hidden when the credential was issued, or a command under the read scope, is
  therefore refused by the engine even if the role were made to call it.
- **The role keeps an exchanged credential** in memory until it ends, keyed by a hash of the
  subject token and the application's address, so a model's run of calls to one application costs
  about one exchange per replica and assistant token, not one per call.

### What is recorded

- **By the application.** Every call reaches the engine with the person's own credential, so the
  verifier records it, allowed or refused, as any other call
  ([how a command runs](../architecture/application/how-a-command-runs.md)), and the events name the
  person who acted. **Every call records the channel it came through**, not only an assistant's.
  A credential from a sign-in already names the client it was issued to (D-64): the application's
  own pages (`<application>/<environment>`), `ehosctl` (D-89) or an assistant. One from the
  console's Credentials page names none today; EHOS gives it the `client_id` `console`. So
  ehos_contract keeps the credential's `client_id`, and `act` where it has one, in its actor, and
  writes them into its record and into the events it appends, for every call. A call made in the
  application's pages, one through `ehosctl` and one through claude.ai are then told apart in the
  application's own record. That is work for ehos_contract: its actor holds neither today, and a
  verifier that does not know a claim ignores it (D-64).
- **By EHOS** ([D-39](0039-audit-record-of-platform-decisions.md)): each listing and removal of a
  client URL; each sign-in and the scopes it was granted; each sign-in a person or a removal ended;
  each exchange it issues, about one per replica, assistant token and application × environment
  with the role's cache; each exchange it refuses. This extends
  [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)
  with two keys, each recorded up to 60 a minute on each governance node: one key for every refused
  sign-in from a URL not listed, whatever the URL, which is recorded cut short; and the person and
  client of a refused exchange.
- **The threat model** gains, with the pull request that builds it, the internet to the `mcp` role,
  the role to the exchange, an assistant client's document fetched from the internet, and an
  application's data leaving to a model's provider.

### What a compromised `mcp` role reaches

It holds the assistant token of each person who calls while it is compromised, for that token's ten
minutes, and no credential it exchanges outlives that token. With them it can read those people's
views and exchange for their credentials, within the scopes they
consented to and the capabilities their applications do not hide, or hid less than ten minutes
before; run those capabilities without
confirmation; read every result; and tell the model and the person anything. It cannot widen a
credential, sign one, renew a sign-in (it never holds a refresh token), read the view of a person
who does not call it, reach the gateway's routes of the internal listener or EHOS's API as anyone,
or reach OpenBao, a database or the cluster's API.

### What this does not decide

- An agent still holds no credential. Nothing tells EHOS whether the person is present when the
  assistant refreshes its sign-in, so an assistant that runs on its own is bounded only by the
  sign-in's lifetime and scopes; acting in a person's absence stays [G-3](../ADR.md#g-3).
- No application data is offered as MCP resources, no subscriptions, and no long-running tasks.
- How `find` ranks beyond filtering: a plain text match is enough to start, and a better one does
  not change this record.
- Whether a company may send a given application's data to a given model's provider is the
  company's own decision; EHOS records which clients are listed, not that decision.

### Consequences

- Good, because every call reaches the application's engine with the person's own credential, and
  a credential through an assistant carries less than one from the application's pages, never more
  (drivers 1, 2).
- Good, because an application opens a capability by writing code that a review sees, and a
  version that opens more is a widening, through promotion in production (drivers 3, 6).
- Good, because the model sees at most 25 tools whatever the installation holds (driver 4).
- Good, because an application gains one generated document and no running code (driver 7).
- Bad, because what a query returns reaches the model's provider. The mitigations are hidden by
  default, read-only consent by default, and the installation's list of clients.
- Bad, because a refresh token is held by the assistant's provider, outside the installation, for up
  to seven days, and Claude refreshes ahead of expiry rather than on demand. The mitigations are the
  idle limit, revocation per sign-in and per client, and every refresh decided again.
- Bad, because the model can be led by text it reads to issue a command in another application,
  and by an application's own guidance, which EHOS hands the model for every application the person
  reaches. The mitigations are the write scope, the bound on guidance, and a credential that
  carries only what the person holds; a person's whole authority under the scopes they gave is
  still reachable within one sign-in.
- Bad, because confirmation is enforced by the role and shown by the assistant, not by the engine:
  a client that answers `input_required` by itself, or a compromised role, skips it.
- Bad, because a capability reached through `find` costs the model two calls more than a tool of its
  own, and the assistant does not validate the arguments itself. The role validates them.
- Bad, because an application that sorts early can take featured places from those after it. The
  cap of five per application bounds it.
- Bad, because an assistant works only while the governance plane does: the role asks it for every
  exchange. Applications keep serving their pages
  ([FM-11](../TESTING.md#outages)).
- Bad, because phantom_mcp is at 0.x. The protocol it serves is small, and the role's tools are
  EHOS's own code, so a replacement changes one module.
- Neutral: D-12's single generated client is still decided and still unbuilt; MCP no longer
  depends on it. `ehosctl` and an application's frontend are unchanged.

### Confirmation

- [FM-16](../TESTING.md#authority) and [FM-21](../TESTING.md#authority) through the `mcp` role: a
  call for a capability the person does not hold is refused by the application and recorded as the
  same call through `ehosctl` is ([P-4](../TESTING.md#a1-the-nine-properties)).
- [FM-20](../TESTING.md#authority): a role binding removed while an assistant is connected stops
  taking effect within the credential's lifetime.
- To be written:
  - a command, and a recording, sent with a credential exchanged under the read scope alone are
    refused by the engine;
  - a capability hidden when the credential was issued, called through a crafted request, is
    refused by the engine, not only by the role;
  - a capability that a deployment hides while an assistant is connected stops being callable
    within the credential's lifetime, as FM-20 asks of a removed role binding;
  - an assistant client's token request naming an application's address or EHOS's API is refused;
  - the write scope without the read scope is refused, in an authorization request and in a
    refresh that narrows the scope;
  - a sign-in from a listed client is admitted on any port only for a URL marked as a program on
    the person's computer, when everything but the port equals a loopback URI its document lists; it
    is refused for a loopback redirect to a URL not so marked, for another path, and for `https`
    where `http` is listed;
  - a client document is refused, on its first fetch and on a later one after it changed, when it
    lists a redirect URI over `http` on `localhost`, `127.0.0.2` or another host that is not
    `127.0.0.1` or `[::1]`, over a scheme that is neither `https` nor `http`, or with userinfo or
    a fragment;
  - the role refuses a capability the version in force hides, even while it holds a credential
    issued before that version that carries it;
  - an assistant token presented to the exchange by anyone but the `mcp` role is refused, the
    gateway's service account included, and the `mcp` role's account is refused at the gateway's
    routes;
  - a credential exchanged a minute before its assistant token ends ends with it;
  - a sign-in from a client URL the installation does not list is refused without a fetch, and
    recorded within D-145's bound;
  - removing a client URL ends its refresh tokens and refuses its next exchange;
  - a sign-in as `mcp-inspector` is refused where the chart has not turned it on, and admitted on
    the local cluster from `http://127.0.0.1:6274/oauth/callback` and from another port, but not
    from another path; its exchange for a production environment is refused; a sign-in without a
    fresh password is refused; and turning it off ends its sign-ins;
  - a `client_id` that is neither a listed URL nor a built-in id is refused;
  - consent for a program on the person's computer is asked at every sign-in;
  - EHOS answers a cross-origin request from `127.0.0.1` at the token endpoint, and not at the
    authorization endpoint;
  - a capability that a contract opens and its domain hides is open; one that its domain lists and
    its contract hides is hidden; one that neither opens is hidden; a domain's `:featured` is
    refused; and a contract's `confirm?` false does not undo its domain's true, for a command and
    for a recording;
  - a promotion's review lists a capability whose exposure, confirmation or guidance differs from
    production's, and says whether the contract or the domain opened it;
  - an assistant document that names a capability its manifest does not offer, a `$ref` outside
    itself, or more than five featured capabilities, is refused;
  - listing a client URL whose host the chart does not name is refused;
  - `tools/list` returns at most 25 tools for a person who holds every capability of an installation
    with more than 25 featured ones;
  - the application's record and events of one command, sent once from its pages, once through
    `ehosctl`, once with a credential from the console and once through an assistant, name four
    different clients, and the last also the `mcp` role.

## Pros and cons of the options

### Where the MCP server runs

**In each application.**

- Good, because the tools come straight from the compiled contract, with no document to carry.
- Bad, because a person adds one connector per application, and no server sees across
  applications to explain a process that spans them (driver 5).
- Bad, because every application becomes an OAuth resource server for a third party and runs MCP
  code of its own (driver 7).

**In EHOS, over a document each deployment carries.** Chosen.

- Good, because one connector reaches every application, and EHOS already knows which version is in
  force where and what a person holds there.
- Bad, because every call takes one more hop, and an exchange depends on the governance plane.

**A gateway product in front of each application's endpoint.**

- Good, because federation and filtering exist already.
- Bad, because it needs option 1's endpoints first, and filters with rules of its own, which is the
  second security model D-12 forbids (driver 1).

### What the model sees

**One tool per capability.**

- Good, because each call is one step and the assistant validates it.
- Bad, because the count grows with every application, past what a model handles well (driver 4).

**A fixed set alone.**

- Good, because the count never grows.
- Bad, because the most frequent capability costs as much as the rarest.

**A fixed set with featured tools.** Chosen: the count is bounded, and an application decides which
few capabilities are worth a tool of their own.

### Who acts

**The person.** Chosen: it is what the person does by hand, through a flow EHOS already runs for
`ehosctl`, and both records name the client.

**An agent.** It would let an assistant run without the person, but needs a credential agents do
not have and a decision on [G-3](../ADR.md#g-3), and is not what a person asks for when they use an
assistant themselves.

**A pasted token.** It needs no OAuth client, but a token pasted into a third party's settings is
not rotated, has no idle end, cannot be ended per sign-in, and carries no client a record could
name.

### How the assistant's client is known

**Listed metadata documents.** Chosen: what Claude uses when it is offered, supported by attesto,
and the list keeps the installation's decision of which assistants its people may use.

**Dynamic registration.** Anyone could register a client, which D-64 refused, and the
specification deprecates it.

**A client registered by hand.** It works with every assistant, but each installation repeats it,
and a redirect URI the assistant may change is kept in many places. One client is the exception:
the MCP Inspector, which EHOS builds in as `mcp-inspector`. Its redirect, the path
`/oauth/callback` on a loopback port, is the same everywhere, so it needs no document, and every
installation would register it the same way.

## More information

No issue yet; the discussion was a session with the user on 30 November 2026.

- The MCP specification of 2026-07-28: [changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog),
  [tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools),
  [authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization).
- Claude's connector authentication: [documentation](https://claude.com/docs/connectors/building/authentication).
- phantom_mcp: [hex.pm](https://hex.pm/packages/phantom_mcp),
  [repository](https://github.com/dbernheisel/phantom_mcp). Also considered for the protocol:
  anubis_mcp (LGPL-3, one main maintainer) and ash_ai (bound to Ash).
- attesto: [changelog](https://hexdocs.pm/attesto/changelog.html), for Client ID Metadata Documents
  and `Attesto.Plug.ProtectResource`.

Revisit when MCP itself offers tool search or grouping, which could replace `find` and the cap on
featured tools; and when agents get credentials, which could let an assistant act without the
person.
