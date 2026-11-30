# Reaching applications from an AI assistant

<!-- generated: concept assistants -->

**Maturity:** [Decided](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)

<!-- /generated -->

A person can work with the company's applications from an AI assistant, such as claude.ai, with
the rights they have by hand and no more
([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)).
The [glossary](../glossary.md) defines the words of this page.

## The parts

- **The MCP server** is a role of EHOS's image, `mcp`. It has no connection to EHOS's database,
  no access to OpenBao, no signing key and no access to the cluster's API. It reaches only the
  governance plane's internal listener and the applications' addresses.
- **The assistant** is an OAuth client of EHOS. The installation lists each one it allows. The
  person signs in to it with their own account and consents to read, or to read and write.
- **The assistant document** comes with each deployment, from the same commit as the image. It
  names the capabilities the application opens to assistants. A contract opens them in its code,
  and a capability stays hidden unless a contract or its domain opens it.
- **The application's engine** decides every call, as it decides a call from the application's
  own pages or from `ehosctl`.

## How a call reaches an application

1. The assistant calls the MCP server with the assistant token, whose audience is the server alone.
2. The server checks the call against the assistant document in force.
3. The server exchanges the token at the internal listener for the person's credential of that
   application and environment. EHOS narrows the credential to the capabilities the application
   opens, and to queries under read-only consent.
4. The server sends the call to the application's own route. The engine decides it and records
   it, with the client the call came through.

The model always sees the same few tools: it searches, describes, queries, explains and issues
commands by name, with at most 20 capabilities of its own. The number of applications does not
change that.

## What holds

- **No more than by hand.** A credential through an assistant carries a part of what the person
  holds, never more ([who can act](principals.md)).
- **Nothing on the way decides.** The MCP server checks arguments and confirmation, but the engine
  refuses a capability the credential does not carry
  ([where a permission stops something](enforcement-points.md)).
- **The channel is recorded.** The application's record names the client of every call: its own
  pages, `ehosctl`, the console or an assistant.
- **Production opens only by promotion.** A version that opens more to assistants is a widening,
  which reaches production only through a promotion and its review
  ([roles, capabilities and role bindings](roles-and-capabilities.md)).

## What it does not protect against

- **Data leaving to the model's provider.** What a query returns reaches the company that runs the
  model. The application decides what it opens; EHOS does not record whether the company allows it.
- **An assistant that answers for the person.** The engine does not enforce confirmation: an
  assistant that answers its own question, or a compromised MCP server, skips it.
- **Text that steers the model.** A model can be led by what it reads to act in another
  application, within what the person holds and consented to.

What runs today: nothing of this is built. No MCP server runs, EHOS lists no assistant client, and
the application template writes no assistant document.

## Where the detail is

The tools, the tokens, the bounds and the tests: the record,
[D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md).

Part of [Authority](../authority.md).
