# Where a permission stops something

<!-- generated: concept enforcement-points -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-31](../../adr/0031-roles-and-the-union-credential.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-46](../../adr/0046-audit-records-own-account-links-and-api-refusals.md), [D-49](../../adr/0049-unstorable-text-is-refused-where-a-request-enters.md), [D-50](../../adr/0050-a-submission-is-refused-before-its-document-is-read.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-131](../../adr/0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-145](../../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-169](../../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [D-179](../../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md), [D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md), [D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-20](../../ADR.md#g-20), [G-21](../../ADR.md#g-21), [G-23](../../ADR.md#g-23)

<!-- /generated -->

A grant means something only where a refusal happens. EHOS decides some of it from its database,
an application decides the rest from the credential, and the secret store and the cluster confine
what each of EHOS's roles may read and write itself, though not what a compromised governance plane
has the operator make (below). Each place checks something different, at a different moment,
and records it, or not, somewhere different.

## The places

| Where | What it decides | Against what | When |
| --- | --- | --- | --- |
| **EHOS's console and API** | Whether a person may use them at all, and every action on EHOS: deploying, binding a role, reading the audit record | The role bindings in EHOS's database: for using them at all, `ehos.console.use` ([D-131](../../adr/0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md)); for granting through an application, the granting person's own bindings and the grant rule in the version in force (not a role binding made from an environment template: [#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359)) | At each call; a page is checked when it opens and at each action on it |
| **Issuing a credential** | Whether a person may use an application in an environment, and with which capabilities; or may grant and revoke through it, for a minute | The role bindings in force; for granting, also the grant rules of the version in force. A role binding made from an environment template gives its role's capabilities, but no grant rests on it, and the exchange for one is refused ([#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359)) | At sign-in, at each renewal, and when an application exchanges a signed-in person's credential to grant or revoke ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)) |
| **Inside each application** | Whether a call may run a command, a query or a recording | The capabilities in the caller's credential. The application's own code is held to the contract instead. Its seed is held to the domain's declaration and, once built, to the mark of the seed run ([how a command runs](../application/how-a-command-runs.md#what-the-applications-own-code-may-do)) | At each call, in the application's engine, before the command runs ([D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md)) |
| **Reading logs** | Which application's and environment's logs a person reads | Their role bindings; EHOS then sends the log store a filter for that scope, which the store applies to every part of the query | At each query, and again every fifteen seconds while logs are followed ([D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)) |
| **Secrets' values** | Who writes a value and who reads one | The secret store's own policy: the governance plane writes and cannot read; the operator reads | At each write and each read ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) |
| **The cluster** | Which kinds of object the operator may create and where, which images run, and what the governance plane may write of a data session | Admission policies. They do not hold every choice the operator makes ([the operator](../operation/operator-and-cluster-objects.md)) | At each write to the cluster ([D-55](../../adr/0055-operator-realises-environments-and-deployments.md)) |
| **An application's bus proxy, and NATS** | Which events an application publishes, with which fields, and which it receives | The deployments in force, which the operator writes into the proxy's configuration and signs into its NATS user | At each publish and each fetch; a change holds from the operator's next pass ([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md); [`Ehos.BusProxy`](../../../lib/ehos/bus_proxy.ex), [`Ehos.Operator.Nats.Users`](../../../lib/ehos/operator/nats/users.ex)) |
| **The network, for a utility service** | Which applications reach the service | A rule the operator writes from the service agreements that hold | At each new connection ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md); `test/cluster/utility_service_test.exs`) |
| **The MCP server and its exchange** | Whether an assistant's call goes on, and what its credential carries. The application's engine still decides the call | The assistant document in force and the consent; at the exchange, also the person's role bindings | At each call and each exchange ([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md); [`Ehos.SignIn.AssistantExchange`](../../../lib/ehos/sign_in/assistant_exchange.ex)) |
| **The role `ei` and the governance plane's decision**, planned | Whether a recipient's read goes on, which view, and what leaves of it. The application's engine still decides the export query | At the governance plane: the recipient's live key, and the export documents of the deployments in force in production. At the role: the schema that the export document gives each field, and its marks of a person's identifiers | At each request, and at each page the role sends on ([D-260](../../adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md), proposed; [what leaves to a recipient](recipients.md)) |
| **The data gateway** | Whether a client's connection goes on to a database, and to which instance | The client's certificate for the session's key, the governance plane's answer, and bounds for each source address and each pod | At each tunnel, and every 15 seconds while one is open ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-179](../../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md); [`Ehos.Gateway.Router`](../../../lib/ehos/gateway/router.ex), `Ehos.DataAccess.resolve_tunnel/2`, `test/cluster/data_gateway_test.exs`) |
| **A data instance** | Whether a data session's role signs in | The role's password and end, and the address the connection comes from: the data relay's pods alone | At each sign-in ([D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md); `test/cluster/data_gateway_test.exs`) |
| **The keeper** | When a data session's open connections end | The end that the session's role has on the instance | At the session's end ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md); [`Ehos.Keeper`](../../../lib/ehos/keeper.ex), `test/cluster/keeper_test.exs`) |

The first two are EHOS's own decisions, from its database, and so is the scope of a log query: the
store keeps a person's query inside the filter EHOS sends, but EHOS chooses the filter. The third is
the application's, from the credential alone, so it keeps deciding while EHOS is down, until those
credentials expire. The secret store and the cluster hold below EHOS: the secret store refuses the
governance plane any value it asks to read, and admission policies hold the operator to the
namespaces, the kinds of object and the shapes they name, whatever the operator asks. The bus proxy
and NATS apply what the operator wrote from the deployments in force, so they keep deciding while
EHOS is down, until the proxy's NATS user expires. The keeper ends a data session at its time with
the governance plane and the operator stopped. While the governance plane does not answer, the data
gateway opens no new tunnel, and keeps an open one to the session's end. Beside them, network rules
deny traffic in each environment by default, though a new pod is open for a moment before they reach
it ([G-23](../../ADR.md#g-23)); and they hold the console's listeners, of the cluster's pods, to
those with the ingress controller's labels in its namespace, whose header naming each client is what
the console's limit per client counts by
([the network](../operation/operator-and-cluster-objects.md#the-network)). A workload reaches a host
outside only through a proxy of its own, below EHOS too, which checks the name in the request and in
the TLS handshake and admits none the deployment in force does not name; only a deployment changes
those names ([reaching a host outside the installation](../operation/hosts-outside.md)).

Which application's secrets a deployment receives is decided by EHOS, by the governance plane that
writes the request and the operator that resolves it, not by the secret store, whose policies
know only EHOS's own roles, never an application.

## How long a removed permission lasts

When a person loses a role binding, or is disabled:

- **EHOS's console and API** refuse the next action, and logs being followed stop within fifteen
  seconds. After a role binding is removed, a page already open keeps showing what it loaded until
  the person acts on it or opens it again; a person disabled is disconnected from every page.
- **An application** goes on accepting the credential the person already holds until it expires,
  ten minutes after EHOS issued it where the clocks agree, longer where the application's clock lags
  ([credentials and keys](credentials-and-keys.md)). The next renewal carries only what is left, or
  is refused.
- **A data session** that the role binding held ends at the next pass of the governance plane's
  watch, in about 10 seconds, and the data gateway closes its tunnels at its next check, within 15
  seconds more. With the governance plane stopped, the session lasts to the end it had
  ([reaching an application's data](../operation/data-sessions.md)).
- **An application reading the people directory**, or asking what people may do in it, is refused at
  its next request once its people agreement is withdrawn ([people directory](people-directory.md)).

When a version drops a subscription or a publication, its bus proxy goes on using it until the
operator's next pass, and while a rollout runs, until no pod of the old version is left. With the
operator stopped, the proxy keeps what it has until its NATS user expires, 10 to 30 days later
([what carries the events](../system/event-bus.md)).

What runs today departs from this for an application's own grants in another application's
contract: nothing delivers them, nothing reconciles them afterwards, and nothing bounds how long a
stale one is honoured ([G-20](../../ADR.md#g-20)).

## What is recorded

Every change EHOS decides is recorded in its audit record, allowed or refused, but for a fault that
answers with an error before its row is written
([#57](https://github.com/EmpoweredHouse/eh-os/issues/57),
[#518](https://github.com/EmpoweredHouse/eh-os/issues/518)). So are the reads it refuses, with who asked, what was asked and why it was refused ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). A manifest submitted by someone who may register no application is refused before it is read,
so nothing of its document reaches the record; one deployed by someone who may deploy there is
read, and its refusal may quote it. What a person holding nothing sends elsewhere, such as a name
they asked for, is recorded cut short
([D-50](../../adr/0050-a-submission-is-refused-before-its-document-is-read.md), in
`Ehos.Applications`). A change of rights made in the database past EHOS is reported there by the
database itself, unless its transaction records an allowed decision, whatever that decides ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)). EHOS's own role can add to that record and never
change it; the database's owner still can, and nothing would show it ([G-21](../../ADR.md#g-21)), and every start
of a governance plane pod runs its migrations, from the same image, as that owner ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569)).

Some refusals are recorded elsewhere, or not at all:

- an application records its own decisions in its own database, not in EHOS's;
- a reading that is allowed, and a page that opens, are not recorded. Reading logs is recorded either
  way, and so is, as planned, each read of a [recipient](recipients.md);
- a credential that does not verify, or that names nobody EHOS knows, is refused without a record
  ([D-46](../../adr/0046-audit-records-own-account-links-and-api-refusals.md)), and so is a call over a rate limit;
- a tunnel to a data session whose id names no session, and one the data gateway refuses before
  it asks the governance plane, are refused without a record
  ([D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md));
- a request carrying text the database cannot hold is refused where it enters, before anything is
  decided and without a record, by a plug on every route and a hook on every page of the console;
  a manifest sent as a document is read from its bytes instead, and a submission's or a
  deployment's refusal of it is recorded
  ([D-49](../../adr/0049-unstorable-text-is-refused-where-a-request-enters.md), in
  `EhosWeb.StorableText`);
- a pipeline's token exchange refused before its trust is known gets no row of its own: each
  governance node counts them and records one row a minute for each reason, with the count and a
  sample, and does the same for a trusted repository's exchanges past its limit;
- four credentials refused before any route decides (a workload's own, a person's a workload
  presented, a pipeline's, and a person's own refused for want of the console), a workload's
  refused read of the people or refused mail, and a person's refused read or change of secrets, of
  an environment template's role entries or people agreement, or of a data session, are a row up to
  60 a minute for each key the refusal is counted against, and past that are refused unrecorded,
  counted only in EHOS's own logs: once a minute on each node, one line for each of the 100 most
  refused keys, and the rest summed; a disabled person's own credential is still a row each time
  ([D-145](../../adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-169](../../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md));
- these refusals have the same bound, each counted against its own key:
  - a caller who may not register, or not read, a build (`Ehos.Builds`);
  - a caller who may not ask what people may do, counted apart from refused reads of the people
    (`Ehos.People`, [D-259](../../adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md));
  - a tunnel to a data session that exists, counted for the session
    ([D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md));
  - an AI assistant's exchange (`Ehos.SignIn.AssistantExchange`);
  - a sign-in asked by an AI assistant's client that is not listed, whose document EHOS refuses,
    that names an address it may not reach, or that asks for production without the right to it
    (`Ehos.SignIn`);
  - a link of a GitHub account (`Ehos.DeploymentIdentities`);
  - a change to the installation's license or its registration (`Ehos.Licensing`);
  - a password, or a mailed link, that a person asks EHOS to accept or send before they sign in
    (`Ehos.Accounts`);
- the cluster's writes, and its refusals of a write, are in the cluster's own audit log, which EHOS's
  log collector keeps with the security logs ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). A change of a Secret is there without its
  outcome. A read that the cluster refuses a workload or a component is there only for a Secret, a
  token or a way into a pod. A server made
  before it has none until its administrator adds it
  ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)). A dropped packet is recorded
  nowhere.

## What no place refuses

- **A call from one business application to another**: the network lets it through within an
  environment, and to any address the installation serves. It is governed only where it arrives, by
  the credential it carries. A utility service checks no credential, and the network rule above is
  its only guard.
- **A name looked up outside**: the cluster's DNS answers every pod by asking outside
  ([G-1](../../ADR.md#g-1)). A call to a host outside is refused once a pod's rules are in place,
  but through the application's own proxy, which lets through only the hosts its deployment names
  in `ehos.yaml`, as authority ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
- **A compromised governance plane**: it signs credentials and writes what the operator realises,
  so it can act in any application as any person, read every application's logs, and deploy a
  workload that is given any secret ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).

Part of [Authority](../authority.md).
