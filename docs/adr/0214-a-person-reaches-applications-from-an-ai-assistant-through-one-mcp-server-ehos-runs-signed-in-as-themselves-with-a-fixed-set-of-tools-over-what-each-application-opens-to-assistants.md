---
status: proposed
date: 2026-11-30
decision-makers: []
consulted: [D-12, D-26, D-33, D-43, D-47, D-64, D-89, D-123, "MCP specification 2026-07-28", "Claude's connector authentication documentation", "phantom_mcp 0.8.0", "attesto's changelog"]
---

# D-214 · A person reaches applications from an AI assistant through one MCP server that EHOS runs, signed in as themselves, with a fixed set of tools over what each application opens to assistants

Amends [D-12](../ADR.md#d-12), [D-26](0026-one-image-two-roles.md) and
[D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md); extends what a deployment
carries, as [D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
did. None of them is rewritten.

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
   and leaves progressive discovery to clients as advice
   ([client best practices](https://modelcontextprotocol.io/docs/2026-07-28/develop/clients/client-best-practices)).
   A working group on it is exploratory.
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

[REQ-01](../REQUIREMENTS.md#req-01) asks that people and agents use the same governed operations
within their authority, and [REQ-08](../REQUIREMENTS.md#req-08) that every surface keeps the same
meaning, permissions and rules.

## Decision drivers

1. **The application's engine decides every call**, as it decides a call from the application's
   pages or from `ehosctl` ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)). Nothing
   on the way gets a privileged path, and nothing on the way can widen what a credential carries.
2. **No more than by hand.** Through an assistant a person holds at most what they hold, and the
   application's record says the call came through that assistant.
3. **Nothing is opened to an assistant unless the application's code says so**, capability by
   capability, because what it returns leaves the installation.
4. **The tools a model sees do not grow with the number of applications or capabilities.**
5. **One connector per person**, not one per application.
6. **The tools match the version in force.** What an assistant sees changes with a deployment and
   with nothing else, as the authority in force does
   ([D-154](0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md)).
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
- **The protocol is [phantom_mcp](https://hex.pm/packages/phantom_mcp)** (MIT, 0.8.0 of 5 November
  2026), pinned exactly. It serves Streamable HTTP for the stateless protocol of 2026-07-28 and for
  clients of 2025-11-25, and leaves OAuth to its host. The role keeps no state between requests, so
  any replica answers any request.
- **It is an OAuth resource server**, through attesto's `Attesto.Plug.ProtectResource` and its
  protected resource metadata (RFC 9728), which needs attesto 2.22 or later; EHOS pins 2.19.0 and
  moves. It accepts only a token whose audience is `https://mcp.<host>/`, and never sends that token
  to anyone.

### What the model sees

Five tools, always:

| Tool | Does | Needs |
| --- | --- | --- |
| `find` | Searches the capabilities and processes open to the person, in every application they reach, and returns names with one line each | read |
| `describe` | Returns one capability's input schema, its guidance and whether it asks for confirmation | read |
| `query` | Runs a query or reads a recording by name, with arguments | read |
| `command` | Issues a command or enters a recording by name, with arguments | write |
| `explain` | Returns a process's or a contract's description for its process owner | read |

`find` searches only what the person's credential would carry in the environment asked, production
when none is named, so a person's list is narrow before anything is ranked. Beside the five, a
capability an application marks `featured` is a tool of its own, named `<application>__<capability>`,
with its schema, so the usual case is one call. A person gets at most 20 featured tools; past 20,
they are cut in the order of application and capability name, and the rest stay reachable through
`find`. `tools/list` therefore never returns more than 25 tools.

The role checks a call's arguments against the capability's schema before it sends it, and returns
the schema's error to the model as a tool error. A command the application marks for confirmation
first returns `input_required`, which the assistant shows the person
([multi round-trip requests](https://modelcontextprotocol.io/specification/2026-07-28/changelog)).
A command that creates something takes an `idempotency_key` argument, which the model keeps across
its retries, and which the role passes to the application as the key the engine already asks for
([how a command runs](../architecture/application/how-a-command-runs.md)).

### What an application opens

- **A behaviour of ehos_contract**, implemented per domain, with three optional callbacks:
  `exposure/1` returns `:hidden`, `:listed` or `:featured` for a capability; `guidance/1` returns
  text for the model beyond the contract's own label and description; `confirm?/1` says whether a
  command asks the person first. A capability is `:hidden` unless the callback says otherwise, and a
  domain that does not implement the behaviour opens nothing. The behaviour's name and module are
  ehos_contract's to settle.
- **An assistant document per application**, written by the pipeline from the same commit as the
  image and the manifest, and submitted with the deployment beside the manifest and the graph
  documents ([D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)).
  For each capability not hidden, it holds its name, its kind, its label and description, the
  guidance, the input schema (JSON Schema 2020-12), a query's output schema, its exposure and
  whether it confirms. For each process, it holds the description the contract gives its process
  owner. EHOS reads it strictly, as it reads a manifest
  ([D-38](0038-manifest-schema-and-digest.md)), refuses one that names a capability its manifest
  does not offer, keeps it with the manifest's version, and puts it in force with the deployment. A
  deployment without it opens nothing.

### Who acts, and how they sign in

- **The person.** The assistant is a public OAuth client of EHOS's provider (D-64), with PKCE
  `S256`, a rotated refresh token, and the person's own sign-in and consent in EHOS's pages. This
  amends D-64's "not a provider for third parties": it becomes a provider for the workloads EHOS
  deploys, for `ehosctl`, and for the assistant clients an installation lists.
- **The client.** EHOS advertises `client_id_metadata_document_supported` and accepts a Client ID
  Metadata Document only from a URL the installation lists. A person who holds a new platform
  capability, `ehos.assistant_client.manage`, lists and removes URLs through the API, the console
  and `ehosctl`. A sign-in from a URL not listed is refused with `invalid_client` and recorded
  ([D-39](0039-audit-record-of-platform-decisions.md)). Dynamic registration stays off.
- **Two scopes.** `ehos.mcp.read` opens `find`, `describe`, `query` and `explain`;
  `ehos.mcp.write` opens `command`. The consent page offers read alone first.
- **The credential an application sees.** For each call, the role exchanges the person's token at
  EHOS (RFC 8693) for the ten-minute credential of that application and environment
  ([D-33](0033-credential-format-and-keys.md)), asked for by the application's address as the
  `resource` (D-64). EHOS issues the person's credential narrowed three ways: to capabilities the
  application's assistant document does not hide, to queries and recordings to read unless the
  token has the write scope, and to what the person's bindings grant at that moment. Its
  `client_id` is the assistant's, so the application's record names it (D-64). A hidden capability
  is therefore refused by the engine even if the role were made to call it.

### What this does not decide

- An agent still holds no credential. An assistant that runs without a person present waits for
  that, and for [G-3](../ADR.md#g-3).
- No application data is offered as MCP resources, no subscriptions, and no long-running tasks.
- How `find` ranks beyond filtering: a plain text match is enough to start, and a better one does
  not change this record.

### Consequences

- Good, because every call reaches the application's engine with the person's own credential, and
  a credential through an assistant carries less than one from the application's pages, never more
  (drivers 1, 2).
- Good, because an application opens a capability by writing code that a review sees, and a version
  that opens more is a deployment like any other, through promotion in production (drivers 3, 6).
- Good, because the model sees at most 25 tools whatever the installation holds (driver 4).
- Good, because an application gains one generated document and no running code (driver 7).
- Bad, because what a query returns reaches the model's provider. The mitigations are hidden by
  default, read-only consent by default, and the installation's list of clients. Whether a company
  may send a given application's data to a given provider is its own decision, which EHOS does not
  record yet.
- Bad, because the model can be led by text it reads, from one application, to issue a command in
  another. The mitigations are the write scope, confirmation of marked commands, and a credential
  that carries only what the person holds; a person's whole authority is still reachable within one
  session.
- Bad, because a capability reached through `find` costs the model two calls more than a tool of its
  own, and the assistant does not validate the arguments itself. The role validates them.
- Bad, because an assistant works only while the governance plane does: the role asks it for every
  exchange. Applications keep serving their pages
  ([FM-11](../TESTING.md#outages)).
- Bad, because phantom_mcp is at 0.x. The protocol it serves is small, and the role's tools are
  EHOS's own code, so a replacement changes one module.
- Neutral: D-12's single generated client is still decided and still unbuilt; MCP no longer
  depends on it. `ehosctl` and an application's frontend are unchanged.

### Confirmation

- [FM-16](../TESTING.md#authority) and
  [FM-21](../TESTING.md#authority) through the `mcp` role: a call for a
  capability the person does not hold is refused by the application and recorded as the same call
  through `ehosctl` is ([P-4](../TESTING.md#a1-the-nine-properties)).
- [FM-20](../TESTING.md#authority): a role binding removed while an assistant is
  connected stops taking effect within the credential's lifetime.
- To be written: a command sent to an application with a credential exchanged under the read scope
  alone is refused by its engine; a hidden capability called through a crafted request is refused
  by the engine, not only by the role; a sign-in from a client URL the installation does not list is
  refused and recorded; an assistant document that names a capability its manifest does not offer
  is refused; `tools/list` returns at most 25 tools for a person who holds every capability of an
  installation with more than 25 featured ones.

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
- Bad, because every call takes one more hop, and depends on the governance plane for the exchange.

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
`ehosctl`, and the record names the client.

**An agent.** It would let an assistant run without the person, but needs a credential agents do
not have and a decision on [G-3](../ADR.md#g-3), and is not what a person asks for when they use an
assistant themselves.

**A pasted token.** It needs no OAuth client, but a long-lived secret in a third party's settings is
what D-64's ten-minute credentials avoid, and nothing ends it when the person stops using it.

### How the assistant's client is known

**Listed metadata documents.** Chosen: what Claude uses when it is offered, supported by attesto,
and the list keeps the installation's decision of which assistants its people may use.

**Dynamic registration.** Anyone could register a client, which D-64 refused, and the
specification deprecates it.

**A client registered by hand.** It works with every assistant, but each installation repeats it,
and a redirect URI the assistant may change is kept in many places.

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
