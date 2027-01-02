# When something breaks

<!-- generated: concept when-something-breaks -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-14](../../ADR.md#d-14), [D-34](../../adr/0034-verifier-in-ehos-contract.md), [D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), [D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)

**Known gaps:** [G-20](../../ADR.md#g-20)

<!-- /generated -->

The rule: running applications, their data and the work they have started keep going when a part of
EHOS stops; only changes stop ([D-14](../../ADR.md#d-14)). Each part a running application could depend on is built
so that it does not, or says what stops with it.

## What keeps going, and what stops

| What stops | What keeps going | What stops with it |
| --- | --- | --- |
| **The governance plane** | Every application serves, and checks each call with the keys it already holds ([D-34](../../adr/0034-verifier-in-ehos-contract.md)); the operator keeps what EHOS's objects say running | Signing in, renewing a credential, deploying, promoting, changing role bindings, environments and secrets, reading logs, a pipeline's exchange, an application's reads of the people directory and its questions what people may do, an application's mail, calls from AI assistants; expired ephemeral environments wait. What reads a signed-in person's credential keeps serving them until it expires; a page that checks only their sign-in serves them for as long as it lasts ([EmpoweredHouse/ehos_contract#336](https://github.com/EmpoweredHouse/ehos_contract/issues/336)). A connection to the console's address fails: nothing else can answer for it over TLS ([D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)) |
| **EHOS's own database** | The same as above | The same: the governance plane is not ready without it |
| **The operator** | Every running workload | Nothing new is made in the cluster, and a deployment under way waits. Events stop when the bus proxies' NATS users expire, 10 to 30 days later ([what carries the events](../system/event-bus.md)) |
| **OpenBao** | Every workload, which has its values from when it started, and restarts with them | Deploying, promoting and setting a value that needs it ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) |
| **The log collector or the log store** | Every workload; nothing waits on its logs | Reading logs. Unsent lines wait in a queue on the node's disk; when it is full, lines are lost and counted ([logs and telemetry](../operation/logs-and-telemetry.md)) |
| **The NATS server** | Every application, and what it records | Events between applications wait in the publisher's log. If the server's volume is lost, a person resets each publisher's relay ([what carries the events](../system/event-bus.md)) |
| **An application's bus proxy** | The application, and every other application's events | The application publishes and receives no event until the proxy runs again |
| **The MCP server** | Every application, through its own pages and `ehosctl` | AI assistants reach no application ([reaching applications from an AI assistant](../authority/assistants.md)) |
| **A database instance** | Applications on other instances | Every application whose data is on it |
| **An application's egress proxy** | Every other application and environment, and the application's own work that calls nothing outside | Its calls to the hosts outside it names, in that environment, until the proxy runs again ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)) |
| **The governance plane's egress proxy** | Everything but GitHub's keys, which each governance pod keeps for six hours, and the documents of listed AI assistant clients, which each node keeps for up to a day | A pipeline's exchange, once the kept keys are six hours old, at once after the governance plane restarts, and for a key GitHub has just begun to sign with ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)); a listed client's sign-ins and refreshes, once its node no longer keeps its document ([D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)); linking a GitHub account, and the report to the license server ([`governance-egress.yaml`](../../../deploy/charts/ehos/templates/governance-egress.yaml)) |

**When the governance plane returns**, it reads what the cluster did meanwhile and brings each
deployment's record up to date ([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)). A rollout that stalled has its last available workload put
back by the operator, where there is one and its database binding is unchanged
([#108](https://github.com/EmpoweredHouse/eh-os/issues/108), [a deployment and its lifecycle](../operation/deployment-lifecycle.md)).

**While it is away**, a role binding removed just before stays honoured by an application until the
credential that carries it expires, ten minutes after it was issued where the clocks agree and longer
where the application's clock lags; and a signing key EHOS
dropped stays trusted by an application until it can fetch the keys again
([credentials and keys](../authority/credentials-and-keys.md)).

## What is not covered

- **Backups.** Nothing backs up an application's database that EHOS runs
  ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)); a server lost is its data lost. Of
  EHOS's own database, an installation administrator can write an encrypted copy with
  `ehosctl server backup`; nothing does it on a schedule, and no command restores it yet. A
  [database outside the installation](../operation/resources-and-schemas.md#a-database-outside-the-installation)
  is not on the server, and its provider takes its backups, as the company sets them.
  OpenBao's snapshots are taken by hand ([INSTALLING.md](../../INSTALLING.md)).
- **One of each.** By default EHOS's database and each data instance run as one instance, with no
  standby; OpenBao always does. The NATS server runs as one by default.
- **A workload's own grants in another application.** What an application may do in another, and how
  long a stale grant lasts there, is not delivered or bounded yet ([G-20](../../ADR.md#g-20)).
- **A row left behind.** An environment's object written but not recorded is not reconciled when the
  governance plane starts ([#68](https://github.com/EmpoweredHouse/eh-os/issues/68)), and a
  deployment can stay active while nothing runs
  ([#108](https://github.com/EmpoweredHouse/eh-os/issues/108)).

## Where the detail is

Each failure mode and how it is tested: [TESTING.md](../../TESTING.md). Looking after an
installation: [INSTALLING.md](../../INSTALLING.md).

Part of [Evidence](../evidence.md).
