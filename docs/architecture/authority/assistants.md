# Reaching applications from an AI assistant

<!-- generated: concept assistants -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.39.0) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), [D-215](../../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md), [D-217](../../adr/0217-ehos-keeps-the-redirect-uris-of-an-ai-assistant-s-client-document-that-it-allows-and-refuses-a-document-with-none-left.md), [D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md), [D-227](../../adr/0227-the-ingress-controller-holds-at-most-64-requests-to-the-mcp-server-open-from-all-clients-together-so-many-addresses-can-refuse-the-mcp-server-but-not-take-the-ingress-out-of-memory.md), [D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)

<!-- /generated -->

A person can work with the company's applications from an AI assistant, such as claude.ai, with
at most the rights they have by hand
([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)). The [glossary](../glossary.md)
defines the words of this page.

## The parts

- **The MCP server** is a role of EHOS's image, `mcp`. It has no connection to EHOS's database,
  no access to OpenBao, no signing key and no access to the cluster's API. Its network rule
  admits the governance plane's internal listener, the cluster's DNS and the ingress controller
  ([`mcp.yaml`](../../../deploy/charts/ehos/templates/mcp.yaml)). Through the ingress controller, it
  reaches the applications' addresses, and also the console's, EHOS's API and the data gateway's.
- **The assistant** is an OAuth client of EHOS. The installation lists each one it allows by the
  URL of the client's metadata document, which is its client id, on a host the chart names. EHOS
  knows the clients of claude.ai, Claude Code and ChatGPT, whose hosts the chart names by default,
  and an administrator lists each by its name ([D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md)). Apart
  from these, a built-in client for testing, `mcp-inspector`, that the chart turns on, reaches no
  production environment. A listed client is public, or proves itself with a key when its
  document says so: the key is at an address on the document's own host, which EHOS fetches as
  it fetches the document
  ([D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md)).
  The person signs in with their own account and consents to read, or to
  read and write. The person adds the MCP server's address of one
  environment, and the consent and the assistant token name that environment alone: production
  at `https://mcp.<host>/`, another at `https://mcp.<host>/<environment>`
  ([D-215](../../adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md)).
  When that environment is removed, its sign-ins end, and an environment created again under its
  name gets none of them.
  The person finds the address of production and of each environment their role bindings reach,
  and the steps for each listed assistant, on a page of their own, which needs no capability. The
  person sees each of their sign-ins, with its client, scopes and environment, and ends any of
  them.
- **The assistant document** comes with each deployment, from the same commit as the image. It
  names the capabilities the application opens to assistants. EHOS keeps it with the deployment,
  and the one in force is the one the deployment in force carried; a deployment without one opens
  nothing. A contract opens them in its code,
  and a capability stays hidden unless a contract or its domain opens it.
- **The application's engine** decides every call, as it decides a call from the application's
  own pages or from `ehosctl`.

## How a call reaches an application

1. The assistant calls the MCP server with an assistant token, a credential whose audience is the
   MCP server alone.
2. The MCP server checks the call against the assistant document in force.
3. The MCP server exchanges the token at the internal listener for the person's credential of that
   application and environment. EHOS narrows the credential, when it issues it, to the
   capabilities the application opens, and to queries under read-only consent.
4. The MCP server sends the call to the application's own route. The engine decides the call and
   records it, with the client the call came through. The MCP server reaches the application at its public
   address, through the ingress controller's bounds of [D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md) like any pod, so each call closes its
   connection, and a pod holds at most the connections of its 8 calls under way
   ([`lib/ehos/mcp/applications.ex`](../../../lib/ehos/mcp/applications.ex), [`impl_test.exs`](../../../test/ehos/mcp/impl_test.exs)).

The model sees at most 25 tools: 5 tools that search, describe, query, explain and issue commands
by name, and at most 20 capabilities as tools of their own. The number of applications does not
change that.

## What holds

- **No more than by hand.** A credential through an assistant carries a part of what the person
  holds, never more ([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)).
- **Nothing on the way widens a call.** The MCP server can refuse more than the engine does: a
  capability hidden a moment ago, arguments that fail the schema, a call that waits for
  confirmation, a rate limit. Only the engine allows a call, and it refuses a capability the
  credential does not carry.
- **The channel is recorded.** The application's record names the client of every call: its own
  pages, `ehosctl`, the console or an assistant. For a program on the person's computer, the record
  names the client that the program claims to be, and EHOS marks its sign-in as a loopback one.
- **Production opens only by promotion.** A version that opens more to assistants is a widening,
  which reaches production only through a promotion and its review
  ([roles, capabilities and role bindings](roles-and-capabilities.md)).

## What it does not protect against

- **Data that leaves to the model's provider.** What a query returns reaches the company that runs
  the model. The application decides what it opens. EHOS does not record whether the company
  allows it.
- **Ten minutes after a change.** A capability that a deployment hides, a removed role binding, an
  ended sign-in and a removed client stay usable for up to ten minutes, the life of a credential
  already issued.
- **A sign-in blocked by the loss of the console.** EHOS does not end it. It works again if the
  person may open the console again before it passes its idle limit, which counts from its last
  renewal. While they may not, they cannot open the page of their assistants. A change of their
  password, an administrator who removes the client, or the idle limit ends it.
- **A refresh token outside the installation.** The provider of the assistant holds it for up to
  7 days, and the assistant can use it with no person present. Only the sign-in's lifetime and
  scopes bound that ([G-3](../../ADR.md#g-3)).
- **An assistant that answers for the person.** The engine does not enforce confirmation. An
  assistant that answers its own question skips it.
- **A compromised MCP server.** It holds the assistant token of each person who calls it, for
  ten minutes at most, and exchanges it any number of times while the token lasts, until the
  person ends the sign-in, as the list below says; each call a person's assistant makes brings it
  the next token. With those tokens, it can run their
  capabilities without confirmation and read every result. It cannot widen a credential.
- **A client's own host.** EHOS trusts the document that a listed client's host publishes, as
  long as it passes the checks. Whoever controls that host can name other `https` redirect
  addresses, and so receive the codes of new sign-ins from that client. For a client that proves
  itself with a key, whoever controls the host also publishes the key, so the key proves no more
  than the host does. The chart's list of hosts
  and an administrator's listing bound it to hosts the company chose.
- **A program that claims another's name.** Any program on the person's computer can sign in as a
  client marked as such a program, or as `mcp-inspector`. The consent page says so.
- **Text that steers the model.** A model can be led by what it reads to act in another
  application, within what the person holds and consented to.

## What runs today

Each part runs: an application says what it opens, an administrator lists the assistants' clients, a person finds the addresses, EHOS keeps what it opens with each
deployment and lists its changes in the review of a promotion, a person signs in to an assistant
and ends that sign-in, EHOS exchanges the assistant token for the person's credential, and the MCP
server answers reads and sends commands.

- In ehos_contract, a contract says which of its capabilities it opens, and its domain can give a
  default for its contracts
  ([ehos_contract#716](https://github.com/EmpoweredHouse/ehos_contract/pull/716)).
- The engine writes the assistant document from what the contracts and their domains say.
- EHOS takes the assistant document with a deployment and with a build, reads it against the
  manifest, refuses one that opens what the manifest does not offer, refers outside itself, or
  holds in its guidance or a description
  [a character that a person does not see](../../bundle.md#what-ehos-refuses-in-an-assistant-document), and keeps it
  with the deployment
  ([`lib/ehos/assistants.ex`](../../../lib/ehos/assistants.ex),
  [`document_test.exs`](../../../test/ehos/assistants/document_test.exs)).
  A test bounds the work of a read of the worst document within its bounds
  ([`document_bounds_test.exs`](../../../test/ehos/assistants/document_bounds_test.exs)).
- EHOS reads the texts and labels of a kept document again with the rules of today each time it
  gives an assistant a person's view. It serves no description or guidance that holds a character
  a person does not see, and no capability, process or contract whose label is refused. The
  credential of an exchange carries no capability the view leaves out
  ([`document_test.exs`](../../../test/ehos/assistants/document_test.exs),
  [`assistant_exchange_test.exs`](../../../test/ehos/sign_in/assistant_exchange_test.exs),
  [#2241](https://github.com/EmpoweredHouse/eh-os/issues/2241)).
- A deployment or a promotion that opens a capability that the deployment in force hides needs
  `ehos.application.register`, as a change of authority does. EHOS also counts what an earlier
  deployment hides when that deployment is in force again if the newer ones fail
  ([`keeping_test.exs`](../../../test/ehos/assistants/keeping_test.exs),
  [#2052](https://github.com/EmpoweredHouse/eh-os/issues/2052)). The preview of a deployment says
  so, for a build with the assistant document it carries, and through EHOS's API when the body
  carries the document right after the manifest.
- The approval of a promotion is bound to the assistant document that its review compared with.
  When the document in force in production changes after the request, EHOS refuses the approval
  ([`promotions_test.exs`](../../../test/ehos/promotions_test.exs),
  [#2053](https://github.com/EmpoweredHouse/eh-os/issues/2053)). A request reads which waiting
  promotion is still as asked under the lock that a decision and a failed rollout in production
  take, so that document does not move while it decides
  ([`binding_lock_test.exs`](../../../test/ehos/binding_lock_test.exs),
  [#2258](https://github.com/EmpoweredHouse/eh-os/issues/2258)).
- A deployment that a person confirms on the deploy page is bound to the assistant document in
  force that its preview read, as the version in force is. When another document is in force when
  the person confirms, EHOS refuses the deployment and the person previews it again
  ([`keeping_test.exs`](../../../test/ehos/assistants/keeping_test.exs),
  [#2259](https://github.com/EmpoweredHouse/eh-os/issues/2259)). EHOS reads that document before
  it compares what the deployment opens, so a deployment decided between the two reads also
  refuses the confirmation.
- The approval and the confirmation are also bound to each deployment decided since that can be
  in force. If one of them carries another document, EHOS refuses the approval or the
  confirmation, also when the document in force is the shown one again. A deployment that carries
  the same document, such as a secret rotation, does not refuse it
  ([`keeping_test.exs`](../../../test/ehos/assistants/keeping_test.exs),
  [`promotions_test.exs`](../../../test/ehos/promotions_test.exs),
  [#2466](https://github.com/EmpoweredHouse/eh-os/issues/2466)). The review of a promotion, the
  promotions of an application's page and a new request use the same check, so they show a promotion that
  the approval refuses as changed
  ([#2490](https://github.com/EmpoweredHouse/eh-os/issues/2490)).
- The review of a promotion lists each capability whose exposure, confirmation or guidance differs
  from production, with both versions of the guidance and if the contract or the domain opens it.
  The approver reads the list in the console and through EHOS's API
  ([`lib/ehos/promotions/review.ex`](../../../lib/ehos/promotions/review.ex),
  [`promotions_test.exs`](../../../test/ehos/promotions_test.exs)). The list compares with the
  newest deployment in production. The review names apart each capability that the candidate opens
  and that only an earlier deployment, in force again if the newer ones fail, hides
  ([#2246](https://github.com/EmpoweredHouse/eh-os/issues/2246)).
- EHOS signs a person in to `mcp-inspector`, where the installation turns it on. The person enters
  their password and consents, at every sign-in, to read, or to read and write. The client gets an
  assistant token for the environment it named, and EHOS refuses it a credential for an
  application, for EHOS's API or for another environment. The sign-in yields nothing once its
  environment is gone, and `mcp-inspector` reaches no production environment
  ([`lib/ehos/sign_in/token.ex`](../../../lib/ehos/sign_in/token.ex),
  [`assistant_test.exs`](../../../test/ehos_web/sign_in/assistant_test.exs)).
- The person finds the MCP server's addresses, with production's always first and the
  environments their own role bindings reach, and the steps to add one in each listed assistant,
  on their **AI assistants** page and through EHOS's API. A person who holds no platform
  capability learns no environment that no role binding of theirs names. The page says so when
  the chart runs no MCP server
  ([`lib/ehos/sign_in/assistant_connections.ex`](../../../lib/ehos/sign_in/assistant_connections.ex),
  [`assistant_connections_test.exs`](../../../test/ehos/sign_in/assistant_connections_test.exs),
  [`my_assistants_live_test.exs`](../../../test/ehos_web/live/my_assistants_live_test.exs)).
- The person lists their sign-ins from assistants, with the client, the scopes and the
  environment, and ends one, on that page, through EHOS's API and with `ehosctl assistants`.
  Ending one revokes its refresh token, so EHOS refuses its next refresh, exchange and view
  ([`lib/ehos/sign_in/assistant_sign_ins.ex`](../../../lib/ehos/sign_in/assistant_sign_ins.ex),
  [`assistant_sign_ins_test.exs`](../../../test/ehos/sign_in/assistant_sign_ins_test.exs),
  [`assistant_test.exs`](../../../test/ehos_web/sign_in/assistant_test.exs)).
- If the person may no longer open the console, EHOS refuses the next refresh, exchange and view
  of each of their sign-ins from assistants. EHOS does not end the sign-ins. A sign-in works again
  if the person may open the console again before it passes its idle limit, which counts from its
  last renewal and which the chart sets as `assistants.signIn.idle`
  ([`values.yaml`](../../../deploy/charts/ehos/values.yaml),
  [`lib/ehos/sign_in/token.ex`](../../../lib/ehos/sign_in/token.ex),
  [`lib/ehos/sign_in/assistant_exchange.ex`](../../../lib/ehos/sign_in/assistant_exchange.ex),
  [`assistant_exchange_test.exs`](../../../test/ehos/sign_in/assistant_exchange_test.exs),
  [`assistant_test.exs`](../../../test/ehos_web/sign_in/assistant_test.exs)).
- The internal listener admits the MCP server's service account beside the data gateway's, each
  to its own calls only, on a database pool of its own. It keeps a refused token refused for a
  short time, and limits how many tokens it asks the cluster about
  ([`lib/ehos_web/internal/router.ex`](../../../lib/ehos_web/internal/router.ex),
  [`router_test.exs`](../../../test/ehos_web/internal/router_test.exs)).
- There, EHOS exchanges an assistant token for the person's credential of one application in one
  environment, narrowed as step 3 above says, for ten minutes at most and never past the assistant
  token. It refuses an ended sign-in, an application in another environment than the token's, an
  environment that is gone, and `mcp-inspector` in a production environment. It refuses an
  exchange past the number it grants a minute for one person and client on each node, and records
  that refusal within the same bound as its other refusals. It answers, in one
  call, the person's view of the token's environment: what the credential would carry in each
  application, with the assistant document in force
  ([`lib/ehos/sign_in/assistant_exchange.ex`](../../../lib/ehos/sign_in/assistant_exchange.ex),
  [`assistant_exchange_test.exs`](../../../test/ehos/sign_in/assistant_exchange_test.exs)).
- The chart runs the MCP server at `https://mcp.<host>/` for production and
  `https://mcp.<host>/<environment>` for another environment, where the data gateway runs and the
  applications' Ingresses end TLS and serve HTTPS alone: in more than one replica, of which a drain stops one at a time,
  with an account of its own, no key, no database and a memory limit, as
  [`mcp.yaml`](../../../deploy/charts/ehos/templates/mcp.yaml) sets them. Its network rule admits only the
  internal listener, the cluster's DNS and the ingress controller, which serves the applications'
  addresses and also the console, EHOS's API and the data gateway's, and the ingress controller limits each client
  address, or an IPv6 client's whole /64, before the server reads a token. Each replica of it also holds at most 64 requests to the server open from all
  clients together, by a key it sets on each request itself, so many addresses can refuse the server to everyone but cannot take the ingress
  controller, and the console and the applications with it, out of memory ([D-227](../../adr/0227-the-ingress-controller-holds-at-most-64-requests-to-the-mcp-server-open-from-all-clients-together-so-many-addresses-can-refuse-the-mcp-server-but-not-take-the-ingress-out-of-memory.md);
  [`deploy/charts/ehos/templates/mcp.yaml`](../../../deploy/charts/ehos/templates/mcp.yaml),
  [`mcp_test.yaml`](../../../deploy/charts/ehos/tests/mcp_test.yaml)).
- The MCP server takes an assistant token for the address it was sent to, under the read scope,
  and offers `find`, `describe`, `query` and `explain`, and `command` under the write scope too.
  It checks each call against the assistant document in force, the names of the tool's
  arguments and the capability's input schema.
  It sends a query, a command or a recording to the application with the person's credential,
  which the application's engine decides
  ([`lib/ehos/mcp/`](../../../lib/ehos/mcp/), [`endpoint_test.exs`](../../../test/ehos/mcp/endpoint_test.exs),
  [`commands_test.exs`](../../../test/ehos/mcp/commands_test.exs),
  [`mcp_test.exs`](../../../test/cluster/mcp_test.exs)).
- Where the application asks for confirmation, `command` first asks the person through the
  assistant, and sends the call only on their yes. Each pod of the MCP server sends one answer to
  a question once. A pod that restarts forgets the answers it sent. A command that creates
  something needs a key from the model. The MCP server makes the key that the engine gets from the
  model's key, the person, the capability and the input. The model's key used again with another
  input sends a new command. The engine takes a confirmed call without a key of the model's once
  for each person, capability and input. To send it again on purpose, the model sends a new key.
- Each capability that an application features is a tool of its own, up to a bound for each
  person.
- A page in a browser calls the MCP server only from an origin that the role's `origins` setting
  lists. The chart lists the origin of the MCP Inspector's page only while it turns
  `mcp-inspector` on ([`mcp.yaml`](../../../deploy/charts/ehos/templates/mcp.yaml)). The MCP
  server answers the preflight of such a page before it checks a token,
  and lets the page read the 401 challenge and the metadata. No answer allows credentials, and
  the MCP server reads no cookie
  ([`lib/ehos/mcp/endpoint.ex`](../../../lib/ehos/mcp/endpoint.ex),
  [`endpoint_test.exs`](../../../test/ehos/mcp/endpoint_test.exs)).
- The MCP server limits a person's calls through one client, and their commands and recordings
  apart, in each replica. It counts a call once it has checked the token, before it reads the
  person's view again or exchanges a credential. The bounds are in
  [connecting the MCP Inspector](../../mcp-inspector.md).
- An administrator lists and removes the clients of AI assistants by the URL of each client's
  metadata document, in the console, through EHOS's API and with `ehosctl assistant-clients`, on a
  host the chart names; or one of the AI assistants EHOS knows by its name, with one action in the
  console ([`known_assistants.ex`](../../../lib/ehos/sign_in/known_assistants.ex),
  [`known_assistants_test.exs`](../../../test/ehos/sign_in/known_assistants_test.exs)). EHOS
  fetches the document through the egress proxy, with no redirect and
  bounds of size and time. It checks the document at each fetch, and a node keeps that decision
  for at most a day, for the sign-ins and refreshes of the client. It keeps the redirect addresses
  it allows and refuses a document with none left
  ([D-217](../../adr/0217-ehos-keeps-the-redirect-uris-of-an-ai-assistant-s-client-document-that-it-allows-and-refuses-a-document-with-none-left.md)).
  It refuses a URL that is not listed. Removing a client cuts off its codes and revokes its refresh
  tokens, and EHOS refuses its exchanges and views. A client whose document names a key, such as
  ChatGPT's, signs each token request with it; EHOS fetches the keys from the document's host with
  the document, takes `RS256` or Ed25519 as the key says, and takes each signed request once
  ([`lib/ehos/sign_in/assistant_clients.ex`](../../../lib/ehos/sign_in/assistant_clients.ex),
  [`token.ex`](../../../lib/ehos/sign_in/token.ex),
  [`listed_assistant_test.exs`](../../../test/ehos_web/sign_in/listed_assistant_test.exs),
  [`assistant_key_test.exs`](../../../test/ehos_web/sign_in/assistant_key_test.exs),
  [`assistant_clients_test.exs`](../../../test/ehos/sign_in/assistant_clients_test.exs),
  [`egress_test.yaml`](../../../deploy/charts/ehos/tests/egress_test.yaml)).
- A test in the cluster signs a person in to an assistant as `mcp-inspector`, in an ephemeral
  environment, to read and write. The assistant lists
  its tools, records an entry through a featured capability once the person confirms, and reads it
  back. The application records the call with the client it came through, beside the calls from
  its own pages, `ehosctl` and the console. The MCP server refuses a capability the person does not
  hold. The application refuses the same call sent to it directly with the credential the MCP
  server would hold, and records it. It also refuses and records a command sent with a credential under read-only consent.
  A role binding removed while the assistant is connected stops taking effect within the
  credential's life ([`mcp_test.exs`](../../../test/cluster/mcp_test.exs)).
- The [threat model](../cross-cutting/threat-model.md) names the boundaries an assistant adds:
  - from the internet to the MCP server;
  - a program on the person's computer, and a listed client, to EHOS's sign-in;
  - from the MCP server to the governance plane: the exchange and the person's view;
  - a listed client's document, fetched from its host;
  - an application's data that leaves to the provider of the model.
- An application made from the application template opens each capability of its domains to
  assistants by default, and its pipeline sends the assistant document with each build.

What runs falls short of the target only where "What it does not protect against" says.

## Where the detail is

The tools, the tokens, the bounds and the tests are in the record,
[D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md).

Part of [Authority](../authority.md).
