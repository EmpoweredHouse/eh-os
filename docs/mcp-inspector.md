# Test what an application opens to AI assistants with the MCP Inspector

This page tells a developer how to call EHOS's MCP server with the MCP Inspector, as an AI
assistant does, on the local cluster. It is for a developer who changes what an application opens
to AI assistants and wants to see the result. The [glossary of eh-os](architecture/glossary.md)
defines the words of this page, and the
[glossary of ehos_contract](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/glossary.md)
defines the words of a contract, such as query.

The MCP Inspector is a program from the Model Context Protocol project. It runs on your computer
and shows a page at `http://127.0.0.1:6274`. EHOS knows it as the client `mcp-inspector`. You sign
in to it as yourself, and it calls the MCP server with your authority in one environment.

## Before you start

- The local cluster, made with `mix ehos.cluster deploy`, which turns the client `mcp-inspector`
  on. An installation turns it on with `governance.assistants.mcpInspector: true`
  ([Installing EHOS](INSTALLING.md)).
- Node.js 22.23.4 or a later 22, 24.22.1 or a later 24, or 26.12.1 or later, for `npx`. Version
  2.17.0 of the Inspector does not start on other versions.
- An application deployed to an environment that is not production, with the assistant document
  that its build writes (`mix ehos_contract.assistant`). A candidate in an ephemeral environment
  is such a deployment. EHOS refuses `mcp-inspector` for every production environment.
- A role binding in that environment that grants you the capabilities that you want to call.
- A password for your EHOS account. EHOS asks for it at each sign-in of the Inspector. A link from
  an email does not sign the Inspector in.

Use version 2.17.0 of the Inspector, and no other version. Version 2.16.0 and earlier have
security advisories, and the 1.x versions do not have the options below. `npx` fixes the version
of the Inspector alone: it gets the newest versions of the packages that the Inspector uses at each
start.

## Start the Inspector

1. Start the Inspector, with the address of the environment on the MCP server, from the root of
   your eh-os checkout. Replace `<environment>` with the name of the environment, for example
   `billing-candidate`. `NODE_EXTRA_CA_CERTS` gives this command alone the certificate of the
   local cluster's CA:

   ```bash
   NODE_EXTRA_CA_CERTS="$PWD/_build/k3d/ca.crt" npx @modelcontextprotocol/inspector@2.17.0 --server-url https://mcp.ehos.localhost/<environment> --transport http --protocol-era modern
   ```

   The result: the Inspector prints the address of its page, with a session token.

2. Open the page at `http://127.0.0.1:6274`, with the session token that the Inspector printed.
   Do not use `localhost`. The Inspector makes the address of its sign-in from the address of the
   page, and EHOS refuses an address at `localhost`.
3. In the OAuth settings of the server, enter `mcp-inspector` as the client ID.
4. Select **Connect**.

   The result: the browser opens EHOS's log-in page.

## Sign in and allow the Inspector

1. Type the email address and the password of your EHOS account.
2. On the consent page, read the environment that it names. Select **Allow read access**. To also
   send commands, select **Allow read and change access**.

   The result: EHOS returns the browser to the Inspector, and the Inspector shows that it is
   connected.

The sign-in lasts at most 1 day. Each call uses your role bindings in the environment at the time
of the call. If an administrator removes a role binding, the MCP server stops the capabilities of
that role within 10 minutes.

## Call the tools

The MCP server has four tools, and a fifth, `command`, if you allowed change access. None of them
takes an environment: the address of the server names it.

| Tool | What it does |
| --- | --- |
| `find` | Finds the capabilities and the processes that the applications open to you, by a text. |
| `describe` | Gives the label, the guidance and the input of one capability. |
| `query` | Runs one query of an application, with its arguments, and gives the answer of the application. |
| `explain` | Gives the description of one process. |
| `command` | Sends one command or recording to an application, with its arguments, and gives the answer of the application. |

The list can also show a tool for each capability that an application features, such as
`billing__billing.issue_invoice`. It runs the capability as `query` or `command` does. You see at
most 20 such tools.

1. Open the tab **Tools**, and select **List tools**.
2. Select `find`, enter a word from the label of a capability, and run it.

   The result: the capabilities that the application opens to you, with their names.

3. Select `describe` with the application and the capability that `find` gave.
4. Select `query` with the same application and capability, and the arguments that `describe`
   gave.

   The result: the rows that the application answers, as JSON.

5. Select `command` with an application, a command, and its arguments. If `describe` says that the
   command creates something, also enter an `idempotency_key`. Send the same key again when you
   retry the command. To send the same arguments again on purpose, enter a new key.

   If the command asks for confirmation, the Inspector shows its question. Select **Send it** and
   submit. The application gets the command only after you confirm it.

   The result: the answer of the application, as JSON.

You can also call one tool from the command line. The Inspector opens the browser for the sign-in:

```bash
NODE_EXTRA_CA_CERTS="$PWD/_build/k3d/ca.crt" npx @modelcontextprotocol/inspector@2.17.0 --cli https://mcp.ehos.localhost/<environment> --transport http --protocol-era modern --client-id mcp-inspector --method tools/list
```

## What can go wrong

| What you see | Why | What to do |
| --- | --- | --- |
| EHOS refuses the sign-in for a production environment. | EHOS never lets `mcp-inspector` reach production. | Deploy a candidate to an ephemeral environment, and use its address. |
| EHOS asks for your password again after a link from an email. | Only a password typed for this sign-in signs the Inspector in. | Set a password in your settings in the console, then sign in again. |
| The Inspector cannot connect: the certificate is not trusted. | Node.js does not know the local cluster's CA. | Start the Inspector with `NODE_EXTRA_CA_CERTS`, as the first step says. |
| The Inspector cannot connect: `mcp.ehos.localhost` does not answer. | Node.js can resolve `mcp.ehos.localhost` to `::1`, where the cluster may not listen. | Start Node.js with `NODE_OPTIONS=--dns-result-order=ipv4first`. |
| `find` gives nothing. | The deployment in force carries no assistant document, or your role bindings grant none of its capabilities. | Deploy again with the assistant document, or ask for a role binding. |
| A capability says that it is not open to you. | The deployment in force does not open it, or your role bindings do not grant it. | Read what `find` gives. |
| The server answers `429`. | The installation limits the requests from one address. | Wait a few seconds. |
| A tool says that you sent more than 120 calls, or more than 30 commands and recordings, in 1 minute. | The MCP server limits the calls of each person through each client. Each replica of the MCP server counts apart. | Wait for the time that the message gives. |
| A tool says that your view of this environment is larger than the MCP server reads. | The applications that you hold roles in open more than 256 KiB to an assistant together. | Ask the owner of the installation to remove the roles that you do not need here. |
| A tool says that the application answered with more than 256 KiB. | The MCP server reads at most 256 KiB of an answer. | For a query, send narrower arguments. For a command, do not send it again: the application took it. |
| `command` says that the client cannot ask for a confirmation. | The command asks for confirmation, and the client did not say that it can ask you. | Use a client that supports elicitation, such as the Inspector. |

## Next steps

- [Installing EHOS](INSTALLING.md): the values of the chart that turn `mcp-inspector` on and off.
- [Developing EHOS](DEVELOPMENT.md): the local cluster, its CA and its addresses.

## Background

- [D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md):
  how a person reaches applications from an AI assistant, and why the version of the Inspector is
  exact.
- [D-215](adr/0215-an-assistant-connects-to-one-environment-at-an-address-of-its-own-production-at-the-root-of-the-mcp-server-s-host.md):
  one address for each environment.
