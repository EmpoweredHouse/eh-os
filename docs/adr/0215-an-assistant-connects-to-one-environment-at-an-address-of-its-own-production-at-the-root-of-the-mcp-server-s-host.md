---
status: accepted
date: 2026-12-04
decision-makers: [Emil]
consulted: [D-214, "MCP specification 2026-07-28", "RFC 8707", "RFC 9728"]
---

# D-215 · An assistant connects to one environment at an address of its own, production at the root of the MCP server's host

*Accepted by Emil on 4 December 2026.*

Amends [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md),
which is not rewritten.

## Context and problem statement

D-214 gives an installation one MCP server at `https://mcp.<host>/`. A person adds that address to
an assistant once, and every tool takes an optional `environment` argument, production when none is
named. The person's consent therefore names no environment. The model fills in the argument, from
what the person writes or from what it guesses, and one conversation can move between production and
any other environment the person holds a role in.

Most people who add the connector work with production alone. A developer adds one to test an
application in an ephemeral environment, which EHOS removes when the lifetime the installation sets
ends. With one address, a person who did not notice the argument can read data that is not
production's and take it for production's, or the other way round. Nothing on the consent page or
in the token says which environment the assistant was given.

Steps 1 to 5 of [the plan](../plans/assistants-through-mcp.md) are merged: the assistant token and
its audience `https://mcp.<host>/` ([#2031](https://github.com/EmpoweredHouse/eh-os/issues/2031)),
the exchange and the person's view ([#2082](https://github.com/EmpoweredHouse/eh-os/issues/2082)).
Step 6 builds the server and its tools, so the address is decided now, before anything serves it.

## Decision drivers

- A person's consent names the one environment the assistant reaches, and neither the model nor
  the assistant can change it afterwards.
- Production, which nearly every person wants, has the shortest address.
- No DNS record, certificate or setting beyond what an installation already has.
- The MCP server, which faces the internet and holds nothing of value, receives no cookie of the
  console.
- An environment that ends takes its connector with it, with no step by anyone.

## Considered options

1. One address for the installation, with an `environment` argument (D-214 as accepted)
2. One address for each environment, as a path on the MCP server's host: production at
   `https://mcp.<host>/`, another environment at `https://mcp.<host>/<environment>`
3. One address for each environment, as a host: `https://mcp.<environment>.<host>/`
4. One address for each environment, as a path on the console's host: `https://<host>/mcp` and
   `https://<host>/mcp/<environment>`

## Decision outcome

Chosen option: **2, a path on the MCP server's host**, because it puts the environment into the
consent and the token, keeps production's address as short as D-214's, and needs nothing new from
the installation's DNS or certificates.

- **The addresses.** `https://mcp.<host>/` is the environment named `production`, while its type is
  production; otherwise the root names no environment. `https://mcp.<host>/<environment>` is the
  environment of that name, such as `https://mcp.ehos.client.example/billing-7768903`. The
  installation's wildcard record `*.<host>` already sends `mcp.<host>` to the server, and its CAA
  record already lets the addresses' account get a certificate for it. An application's address
  always has two labels before `<host>` (`<application>.<environment>.<host>`), so `mcp.<host>` is
  no application's.
- **One form of each address.** EHOS and the server compare the scheme and the host without regard
  to case, take the root with or without its trailing slash, and take an environment's address as
  one path segment that is an environment's name, with no trailing slash. An address with a port,
  a query, a fragment, user information, percent-encoding or another path names no environment.
  The token's audience and the protected resource metadata use the form written above. The server
  serves nothing at a path of one segment but an environment, apart from `/.well-known/`.
- **The address is the resource, and the consent keeps it.** An assistant names the connector's
  address as its OAuth `resource` ([RFC 8707](https://www.rfc-editor.org/rfc/rfc8707)), as the MCP
  specification asks a client to do; an authorization request without one is for production. The
  consent page names the environment. The sign-in keeps the address it was consented for: the code
  and every refresh issue an assistant token for that address alone, a request that names none gets
  that one, and EHOS refuses another with `invalid_target` and records it. A sign-in made before
  this keeps `https://mcp.<host>/`.
- **The token holds one environment.** The assistant token carries the environment's id beside its
  audience. The exchange refuses an application's address in another environment, and the person's
  view reads the environment from the token, not from the request. EHOS refuses an exchange, a view
  and a refresh when no environment of that name exists, or when the one that exists has another
  id, so an environment created again under a removed one's name gets none of its sign-ins. The
  server keys what it caches by the environment's id.
- **`mcp-inspector` reaches no production environment**, by the environment's type: EHOS refuses
  its authorization request, its token request, its exchanges and its views there. A developer
  points the Inspector at `https://mcp.<host>/<environment>`, not at the root.
- **The tools lose the `environment` argument.** `find`, `describe`, `query`, `explain` and
  `command` work in the connector's environment. A featured tool is listed to a person who holds its
  capability in that environment, not in production alone, so a sign-in of `mcp-inspector` can see
  one. The cap of 25 tools stays.
- **Each address is a protected resource of its own.** The server answers its protected resource
  metadata ([RFC 9728](https://www.rfc-editor.org/rfc/rfc9728)) for each, at
  `/.well-known/oauth-protected-resource/<environment>` and at the root's, naming EHOS as the
  authorization server and the address as the resource.
- **An environment that ends** ends its connector: its exchanges, views and refreshes are refused
  from then on, and an assistant token, ten minutes long, outlives it by no more than that.

### Consequences

- Good, because a person sees on the consent page, once, which environment the assistant gets, and
  neither a model nor a stolen refresh token can reach another.
- Good, because production keeps D-214's address, so the 99 people of 100 who add only production
  type the same thing.
- Good, because the tools are simpler: one argument fewer in each, and `find` searches one
  environment, as it did by default.
- Good, because a developer's connector to an ephemeral environment stops working when the
  environment ends, with nothing to clean up.
- Good, because a compromised MCP server that holds a person's assistant token reaches that
  token's environment alone, not every environment the person holds a role in.
- Bad, because a person who works in two environments adds two connectors and signs in twice. A
  conversation cannot compare production with another environment. Mitigation: none in EHOS; an
  assistant that holds both connectors can.
- Bad, because production is a special case: the root is the environment named `production` of the
  production type. An installation that names its production environment otherwise reaches it at
  its path, and its root names no environment. Mitigation: the installation guide creates
  `production`; a setting for the root's environment can follow if an installation needs one.
- Bad, because steps 4 and 5, merged, change: the authorization request and the consent page, the
  code and the refresh, the assistant token, the exchange and the view. The change only adds
  refusals; nothing issued before it reaches more than after.
- Neutral: the threat model's rows for the assistant and for the MCP server change with the step
  that builds this, in the same pull request.

### Confirmation

Tests to be written by the step that builds this:

- An authorization request for `https://mcp.<host>/<environment>` shows that environment on the
  consent page, and its code gets that audience; a code or a refresh that names another address,
  the root included, is refused with `invalid_target` and recorded, and one that names none gets
  the consented address.
- A request for an address that names no environment, in any of the refused forms, is refused; the
  root with and without its trailing slash, and the scheme and host in capitals, are the same
  address.
- The root names no environment when the environment named `production` is not of the production
  type.
- `mcp-inspector` is refused for a production environment at authorization, token, exchange and
  view.
- The exchange refuses an application's address in another environment than the token's; the view
  returns the token's environment whatever the request names.
- After an environment is removed, the exchange, the view and a refresh are refused, and they stay
  refused after an environment of the same name is created again.
- `tools/list` and each tool's schema have no `environment` argument; a featured tool is listed for
  the connector's environment.
- The protected resource metadata of `https://mcp.<host>/<environment>` names that address as its
  resource.

## Pros and cons of the options

### One address for the installation, with an `environment` argument

- Good, because one connector reaches every environment, and one conversation can compare them.
- Good, because it is built: steps 4 and 5 implement it.
- Bad, because the consent and the token name no environment, and the model chooses it in each
  call. A person can get another environment's data without noticing.

### One address for each environment, as a path on the MCP server's host

- Good, because the environment is in the consent, in the token and in the address the person
  typed.
- Good, because production keeps the root, and no DNS record or certificate is new.
- Bad, because two environments need two connectors, and the root makes production a special case.

### One address for each environment, as a host

- Good, because each environment has an origin of its own.
- Bad, because `mcp.<environment>.<host>` has the shape of an application's address: an
  application named `mcp` would take it.
- Bad, because production's address is longer than D-214's, unless production is a special case
  here too.

### One address for each environment, as a path on the console's host

- Good, because it needs no name beside the console's.
- Bad, because a browser sends the console's session cookie, which is the console host's alone, to
  every path of that host. The MCP server, which faces the internet and holds no key, would receive
  the console sessions of the people who use it. Stripping the cookie at the ingress for one path
  would be a rule of its own, and a mistake in it would not show.
- Bad, because the console and the MCP server, two roles with different exposure, would share one
  origin and one ingress rule.

## More information

Decided in conversation with the user on 4 December 2026, after step 5 of
[reaching applications from an AI assistant](../plans/assistants-through-mcp.md) was merged
([#2089](https://github.com/EmpoweredHouse/eh-os/pull/2089)), and before step 6 builds the server.

Revisit when an assistant can hold one sign-in across several resources and show the person which
one each call reaches, or when MCP gives a server a standard way to ask the person to choose.
