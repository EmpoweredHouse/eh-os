---
status: proposed
date: 2026-11-27
decision-makers: []
consulted: [D-03, D-04, D-26, D-41, D-56, D-94, D-98, D-99, D-135, "#201", "ehos_contract's EhosContract.Bus"]
---

# D-205 · Events between applications travel over NATS JetStream, which the chart installs, through a bus proxy of each application's own that holds its credential and checks what it publishes

Chooses the transport [D-41](0041-integration-events-publish-consumes-and-inbox.md) left open, and
where its bus adapter runs. Amends [D-26](0026-one-image-two-roles.md), whose image gains a role,
and [D-56](0056-what-a-workload-is-given-at-start.md), whose workload is given its bus proxy's
address. Answers the transport half of [G-16](../ADR.md#g-16), and for the bus the identity
[#201](https://github.com/EmpoweredHouse/eh-os/issues/201) asks for.

## Context and problem statement

D-41 decided what may travel between two applications: a publication approved for its publisher,
with approved field names, delivered only along a subscription granted in that environment. It
put the check in a bus adapter that is EHOS's code, runs in the data plane, outside each
application and on the path of every message, so that no workload holds a transport credential of
its own. It left two things to this record: what carries a message between two containers, and how
the adapter is placed so that an application cannot pass around it.

What the application side expects is built, in `ehos_contract`'s `EhosContract.Bus`:

- `publish/2` returns when the transport holds each message of a batch, within a few seconds,
  because the relay calls it inside a database transaction;
- `consumer/2` runs a named durable consumer, which gets what was published while it was down, and
  acknowledges a message only after the inbox commits;
- the transport delivers at least once and promises no order; the inbox drops a repeat by its key.

An adapter for a real transport is not in the library: "the transport adapters are EHOS's". The
library ships `EhosContract.Bus.Local` and `EhosContract.Bus.Suite`, the tests every adapter must
pass.

EHOS already runs things of this shape. The chart installs stateful servers it depends on, OpenBao
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md))
and a single-node VictoriaLogs ([D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)).
The operator runs, for each application that names a host outside, an egress proxy of its own in
`ehos-egress` ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)):
EHOS's image, a network rule that admits only that application's pods, and no service account
token. A workload mounts no service account token at all (`Ehos.Operator.Workload`), so nothing in
a workload today can prove which application it is to a shared service.

## Decision drivers

1. Nothing a workload holds lets it publish or consume past D-41's check (D-41, FM-22).
2. Events keep moving while the governance plane is down (P-7), and EHOS is never on the path.
3. One installation is often one server. What the chart adds has to fit there, and grow to three
   servers without a change of design.
4. The publisher's log is the record of every event (D-03, D-41). The transport only carries; its
   loss must cost a delay, never a fact.
5. A standard, community-proven server and client, not a broker written by hand.
6. The fewest new kinds of thing to operate: EHOS already runs Postgres, OpenBao, VictoriaLogs and
   per-application proxies.

## Considered options

For what carries a message:

1. **NATS JetStream**, one server per installation, installed by the chart.
2. **RabbitMQ**, with quorum queues or streams.
3. **Kafka or Redpanda.**
4. **A database of the bus**: a Postgres instance per installation, run by CloudNativePG, with a
   table of messages and a position per consumer, written by EHOS's code.
5. **No broker: each publisher's log is read over HTTP**, a feed of each publication after a
   position, which each subscriber's side pulls and keeps its own position in.
6. **HTTP from the publisher's relay to each subscriber**, with retries.

For where the adapter runs:

1. **A bus proxy of each application's own**, run by the operator in `ehos-bus`, as the egress proxy
   is: it holds that application's transport credential, admits only that application's pods, and
   checks every message.
2. **One bus gateway per environment**, which tells applications apart by a workload identity.
3. **A module in the application**, with a transport credential of the application's own.

## Decision outcome

Chosen: **NATS JetStream**, reached only through **a bus proxy of each application's own**.

**JetStream** wins because it already does what `EhosContract.Bus` asks: durable consumers that get
what was published while they were down, explicit acknowledgement with redelivery, and a store on
disk. Its accounts keep environments apart, and its subject permissions can hold each proxy's
credential to its own names. It is one Go program with a small footprint at our scale, and it runs
as one server or as a cluster of three with the same configuration. RabbitMQ would carry the events
as well, but it is a heavier server whose durable replay (streams) came later than its queues, and
nothing else in EHOS needs it. Kafka is far too much to run on one server. A database of the bus,
and HTTP between relays, each write a broker's work by hand: positions, redelivery, retention. A
feed read from each publisher's log needs no broker, but a subscriber then receives nothing while
its publisher is down, each subscriber polls the publisher's database, and it replaces the relay
and the `Bus` behaviour that `ehos_contract` already built and tested.

**A proxy of each application's own** wins because it gives the bus an identity without a workload
identity: the proxy's network rule admits only its application's pods in its environment, as the
egress proxy's does, so a request that reaches it comes from that application. The proxy, not the
application, holds the transport credential. A gateway per environment would need every workload to
prove which application it is (G-2, unbuilt), and a module in the application is the application
checking itself, which D-41 rejected.

### What runs where

```text
application pod ──HTTP──▶ bus proxy (ehos-bus, one per application and environment) ──▶ NATS JetStream
  relay: publish            checks name and field names, publishes, waits for the ack     (ehos-system, chart)
  inbox: fetch, ack         owns the application's durable consumers, pulls, acks
```

- **The server.** The chart installs one NATS server with JetStream on a volume, in `ehos-system`,
  from the official image pinned by digest, as it pins VictoriaLogs. A chart value makes it a
  cluster of three. Its resources are chart values, set from a measurement on k3d before the first
  release that carries it; NATS's own guidance of 2 CPU and 8 GiB is for production clusters, far
  above an installation's first applications.
- **Environments apart.** Each environment is a NATS account of its own, so a subject of one is never
  seen in another (FM-22). An ephemeral environment's account is removed with it.
- **Streams.** In an environment, each publishing application has one stream, of its subjects
  `<application>.>`, with file storage. A message is kept until every consumer interested in it has
  acknowledged it, and at most a maximum age and size, chart values with a default of 7 days and
  1 GiB per stream. A subscriber down longer than that misses what aged out; its publisher's relay,
  reset by a person, publishes the log again under the same ids, and the inbox drops what it took.
- **The bus proxy.** The operator runs, for each application that publishes or subscribes in an
  environment, a proxy in `ehos-bus`: EHOS's image in a new role, `bus-proxy`, beside the governance
  plane, the operator and the egress proxy (D-26). Like the egress proxy it has no service account
  token, a read-only root, and a network rule that admits in only its application's pods in that
  environment and out only the NATS server. It is given, in a configuration the operator writes,
  the application's publications and subscriptions in force there, with their approved field
  names, and the NATS credential of that application in that environment. A change of either is a
  new pod.
- **Publishing.** The application's adapter sends a batch to its proxy. The proxy refuses the whole
  batch, as an error a new try does not correct, when a message carries a name not approved for the
  application there or a field name not approved for that name. Otherwise it publishes each message
  with `Nats-Msg-Id` set to the message's id and answers when JetStream has acknowledged each.
- **Consuming.** The proxy creates and owns the application's durable pull consumers, one per
  consumer the engine names, filtered on the versioned names granted. The application's adapter
  fetches from its proxy with a long poll, and acknowledges each message, or not, after its inbox
  commits. The proxy creates no consumer on a name not granted.
- **The NATS credential.** Each proxy's NATS user may publish only on its application's approved
  subjects and use only the JetStream API of its own consumers. The proxy is the check that sees every
  message; the credential limits what a defect in the proxy could reach. EHOS writes the users and
  their permissions, keeps the credentials in OpenBao, and the operator gives each to its proxy.
- **The application's adapter.** A module that implements `EhosContract.Bus` over HTTP to the proxy,
  in a package of ehos-tools that `ehos_app`'s template configures. A workload is given its proxy's
  address at start, as `EHOS_BUS_URL` (D-56). It passes `EhosContract.Bus.Suite`.
- **While EHOS is down.** NATS, the proxies and their configuration do not need the governance plane
  (P-7). A publication or grant dropped while EHOS is down takes effect when the operator writes the
  proxy again ([G-20](../ADR.md#g-20)).
- **The Elixir client.** The proxy talks to NATS with `gnat`, the Elixir client that carries the
  JetStream API. Its version is the newest when the proxy is built, checked then.

**When it is built.** With the roadmap's second application, after D-41's manifest keys and grants.

### Consequences

- Good, because no workload holds a transport credential, and every message passes a check outside
  its application (D-41).
- Good, because the bus needs no workload identity: the network rule to an application's own proxy
  is the identity, as it already is for egress.
- Good, because the broker is not the record: losing its volume loses in-flight messages, which the
  relays publish again from the logs, and the inboxes drop what they took.
- Good, because the application's side is the same code with `Bus.Local` in tests and the proxy in an
  installation.
- Bad, because the chart gains a stateful server to upgrade and watch. Mitigation: it is one program,
  its state is a cache of the logs, and the installation's backups need not hold it.
- Bad, because each application that publishes or subscribes costs a proxy pod per environment, a
  preview included. Mitigation: none runs for an application with neither, and a proxy is small;
  its limits are measured with the server's.
- Bad, because every message makes one more hop, through the proxy. Mitigation: the proxy and NATS
  are in the same installation, and the relay already batches.
- Bad, because a subscriber away longer than a stream's maximum age misses messages until its
  publisher's relay is reset. Mitigation: the age and size are chart values, and the subscription's
  lag is reported.
- Bad, because `ehos_contract`'s promise of no order now has a real transport: a redelivered message
  arrives after later ones. That was always the contract; this is where it shows.
- Neutral: the seam stays `EhosContract.Bus`; another transport is another proxy and another server
  ([the replaceable seams](../architecture/cross-cutting/replaceable-seams.md)).

### Confirmation

- `EhosContract.Bus.Suite` runs against the application's adapter, through a proxy, against a NATS
  server, in CI's Cluster job.
- [FM-22](../TESTING.md#environments-and-promotion): a workload of an ephemeral environment
  publishes nothing to production's account and consumes nothing from it.
- A test of the network rule: a pod of application B cannot reach A's proxy.
- A test of the proxy: a batch with a name not approved for its application, or a field name not
  approved for that name, is refused whole; a consumer is never created on a name not granted.
- A test of the NATS user: A's credential cannot publish on B's subjects or create a consumer on a
  name A is not granted.
- [P-7](../TESTING.md#a1-the-nine-properties): with the governance plane stopped, a message
  published by A reaches B's inbox.
- A test of loss: with the NATS volume emptied, a reset relay publishes again, and B's inbox takes
  each event once ([FM-04](../TESTING.md#between-applications)).
- The server's and a proxy's resources, measured on k3d with two applications, are the chart's
  defaults.

## Pros and cons of the options

### NATS JetStream

- Good, because durable consumers, acknowledgement, redelivery and deduplication by id are built in.
- Good, because accounts and subject permissions fit environments and per-application credentials.
- Bad, because it is a new server for the chart, and JetStream's permissions for filtered consumers
  need care, which the proxy's ownership of consumers reduces.

### RabbitMQ

- Good, because it is mature, with per-vhost permissions and a long record in operations.
- Bad, because it is heavier, and a durable consumer that catches up on what it missed is its
  streams' feature, newer than its queues.

### Kafka or Redpanda

- Good, because of throughput and replay.
- Bad, because it is far too much to run on one server, for a load of hundreds of events a minute.

### A database of the bus

- Good, because CloudNativePG and its backups already exist.
- Bad, because positions, redelivery, retention and wake-ups are a broker written by hand.

### A feed read from each publisher's log

- Good, because no broker is needed, and the log is already ordered and durable.
- Bad, because a subscriber gets nothing while its publisher is down, every subscriber polls the
  publisher's database, and it replaces the relay and `EhosContract.Bus`, already built.

### HTTP from the publisher's relay to each subscriber

- Good, because there is no new server.
- Bad, because the relay would keep a position per subscriber and retry each, a broker's work, and
  each call needs to know who calls (G-2).

### A bus proxy of each application's own

- Good, because the identity is a network rule EHOS already uses, and the credential stays out of the
  application.
- Bad, because it is a pod per application and environment.

### One bus gateway per environment

- Good, because it is one pod per environment.
- Bad, because it must tell applications apart, which needs a workload identity EHOS does not have.

### A module in the application

- Good, because it needs no pod.
- Bad, because it is the application checking itself, with a credential that could reach the
  transport past the check (D-41).

## More information

No issue holds the decision. It answers, for the bus, the identity
[#201](https://github.com/EmpoweredHouse/eh-os/issues/201) asks for.

- `EmpoweredHouse/ehos_contract`: `packages/ehos_contract/lib/ehos_contract/bus.ex` (what an adapter
  promises), `bus/suite.ex`, `relay.ex`, `inbox.ex`.
- NATS: [sizing and resources](https://docs.nats.io/learn/deployment/sizing-and-resources),
  [the Helm chart](https://github.com/nats-io/k8s), [creating a consumer](https://docs.nats.io/reference/jetstream/api/consumer/create).
- `gnat` on Hex: [hex.pm/packages/gnat](https://hex.pm/packages/gnat).
- Revisit when an installation needs more than one NATS server's throughput, when a client asks for
  a managed broker of its cloud, or when workloads get an identity of their own (G-2), which would
  allow one gateway per environment.
