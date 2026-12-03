---
status: accepted
date: 2026-11-27
decision-makers: [Emil]
consulted: [D-03, D-04, D-23, D-26, D-41, D-56, D-64, D-68, D-94, D-98, D-99, D-135, G-23, "#201", "ehos_contract's EhosContract.Bus"]
---

# D-206 · Events between applications travel over NATS JetStream, which the chart installs, through a bus proxy of each application's own that holds its credential and checks what it publishes

*Accepted, 27 November 2026,* by Emil, after
[#1898](https://github.com/EmpoweredHouse/eh-os/pull/1898). Nothing of it is built.

*Note, 28 November 2026 ([#1931](https://github.com/EmpoweredHouse/eh-os/issues/1931)), by Emil:*
connections to the server use TLS under a CA of its own, the NATS CA, not the installation's data
CA as "The server" below says. The chart makes it as it makes the data CA, with an admission policy
that lets it certify only the server. An upgrade from a release enforces that release's policy of
the data CA, which admits a certificate of it only in `ehos-data`, so the server's certificate in
`ehos-system` was refused; and the data CA also certifies every database, whose certificate NATS
and its clients would then trust.

*Note, 3 December 2026 ([#2072](https://github.com/EmpoweredHouse/eh-os/issues/2072)), by Emil:*
a stream holds at most 64 MiB by default, not the 1 GiB that "Streams" below says, and a production
environment's account has 8 streams. Every account's limits must fit the store together, and with
1 GiB a server's 9 GiB held staging, production and one ephemeral environment, so a second preview
waited for room although events between applications are few: a stream of 64 MiB holds about
30,000 events of 2 KB. The chart's `events.enabled` is now on by default, as decided under
[#1931](https://github.com/EmpoweredHouse/eh-os/issues/1931) for when events between applications
are complete.

Chooses the transport [D-41](0041-integration-events-publish-consumes-and-inbox.md) left open, and
where its bus adapter runs. Amends [D-26](0026-one-image-two-roles.md), whose image gains a role,
[D-56](0056-what-a-workload-is-given-at-start.md), whose workload is given its bus proxy's
address, and D-41, whose `needs.subscribes` also names the engine consumers that take each name.
Answers the transport half of [G-16](../ADR.md#g-16), and for the bus the identity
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

The library ships `EhosContract.Bus.Local`, which works inside one program, and
`EhosContract.Bus.Suite`, the tests an adapter must pass; an adapter for a real transport is not in
it, and its inbox expects the durable consumer between nodes to be the transport's, created when
EHOS grants the capability.

EHOS already runs things of this shape. The chart installs stateful servers it depends on, OpenBao
([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md))
and a single-node VictoriaLogs ([D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)).
The operator runs, for each application that names a host outside, an egress proxy of its own in
`ehos-egress` ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)):
EHOS's image, a network rule that admits only that application's pods, and no service account
token. A workload mounts no service account token (`Ehos.Operator.Workload`). Some workloads hold a
client key of their own, a JWK under `EHOS_CLIENT_ID` ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
[D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)), but only those that
sign people in, read the people or send mail.

## Decision drivers

1. Nothing a workload holds lets it publish or consume past D-41's check (D-41, FM-22).
2. Events keep moving while the governance plane is down (P-7), and EHOS is never on the path.
3. One installation is often one server. What the chart adds has to fit there, and grow to three
   servers without a change of design.
4. The publisher's log is the record of every event (D-03, D-41). The transport only carries; its
   loss costs a delay and a person's reset, never a fact.
5. One environment, and one slow subscriber, cannot take delivery away from another.
6. A standard, community-proven server and client, not a broker written by hand.

## Considered options

For what carries a message:

1. **NATS JetStream**, one server per installation, installed by the chart.
2. **RabbitMQ**, with a durable quorum queue per subscriber.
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
2. **One bus gateway per environment**, which tells applications apart by a credential each
   workload presents.
3. **A module in the application**, with a transport credential of the application's own.

## Decision outcome

Chosen: **NATS JetStream**, reached only through **a bus proxy of each application's own**.

**JetStream** wins because it already does what `EhosContract.Bus` asks: durable consumers that get
what was published while they were down, explicit acknowledgement with redelivery, and a store on
disk. Its accounts, each with its own limits, keep environments apart; its users, signed by a key
EHOS holds, carry exact subject permissions. It is one Go program, small at our scale, and runs as
one server or a cluster of three with the same configuration. RabbitMQ would carry the events as
well, with a quorum queue per subscriber; it loses on weight and on being a second messaging stack
with its own clustering, for nothing EHOS needs beyond what JetStream gives. Kafka is far too much
to run on one server. A database of the bus, and HTTP between relays, each write a broker's work by
hand: positions, redelivery, retention. A feed read from each publisher's log needs no broker, but a
subscriber then receives nothing while its publisher is down, each subscriber polls the publisher's
database, and it replaces the relay and the `Bus` behaviour `ehos_contract` already built.

**A proxy of each application's own** wins because it needs no credential in the workload: its
network rule admits only its application's pods, and it alone holds that application's NATS
credential. A gateway per environment would have every workload present a credential, which only
some have today (the client key), would need the clients' keys to verify them, and would be one
pod whose compromise reaches every application's events. A module in the application is the
application checking itself, with a credential that reaches past the check, which D-41 rejected.

### What runs where

```text
application pod ─HTTP─▶ bus proxy ─TLS─▶ NATS JetStream ◀─ the operator: accounts, users, streams,
 relay: publish          (ehos-bus, one    (ehos-system,                consumers, from what is
 inbox: fetch, ack        per application   from the chart)              in force
                          and environment)
```

- **The server.** The chart installs NATS with JetStream on a volume, in `ehos-system`, from the
  official image pinned by digest, as it pins VictoriaLogs. A chart value makes it a cluster of
  three. Its resources and its volume's size are chart values, set from a measurement on k3d before
  the first release that carries it; NATS's guidance of 2 CPU and 8 GiB is for production clusters,
  far above an installation's first applications. Its network rule admits in only the bus proxies,
  the operator and, in a cluster, its peers; its monitoring port is off. Connections to it use TLS
  under the installation's data CA.
- **Who administers it.** NATS runs in operator mode, with accounts and users as signed JWTs. The
  EHOS operator holds the signing keys, in a Secret of `ehos-system`, and is the only part of EHOS
  that changes NATS: it makes an account when it makes an environment, with JetStream limits for
  storage, streams and consumers, and removes the account, its streams and its consumers as a step
  of removing the environment. The limits hold two sums: an account's storage is at least its
  stream limit times a stream's maximum size, so a full account still discards its oldest; and every
  account's storage together fits the server's store, which fits its volume. The operator refuses to
  make an ephemeral environment's account that would break the second sum, and the environment then
  waits, as it waits for other resources it lacks. The governance plane holds no NATS key and never reaches NATS; it
  records what is in force, as it does today, and the operator realises it.
- **Streams.** In an environment, the operator makes one stream per publishing application, of its
  subjects `<application>.>`, with file storage, kept by limits: a maximum age and size, chart
  values with a default of 7 days and 1 GiB, the oldest message discarded first. A subscriber that
  does not acknowledge therefore never stops its publisher or another subscriber; what it misses
  past the limits it gets again only when its publisher's relay is reset.
- **Consumers.** The manifest's `needs.subscribes` names, for each versioned name, the engine
  consumers of the application that take it (`<contract id>:inbox:<name>`), which
  `mix ehos_contract.manifest` writes from the contracts. The operator makes one durable pull
  consumer per subscribing application, versioned name and engine consumer granted there, when the
  grant is in force, delivering what is published from then on, with a bound on unacknowledged
  messages. It deletes the consumer when the grant is dropped. Its NATS name encodes the three
  parts so that two different triples never share a name, as `EhosContract.Bus` asks of a name with
  dots. Each engine consumer therefore has a position of its own, and one that is down or stuck
  holds back no other.
- **The bus proxy.** The operator runs, for each application that publishes or subscribes in an
  environment, a proxy in `ehos-bus`: EHOS's image in a new role, `bus-proxy`, beside the governance
  plane, the operator and the egress proxy (D-26). Like the egress proxy it has no service account
  token, a read-only root, and a network rule that admits in only pods labelled as that
  application's workloads in its environment, and out only NATS. It is given, in a configuration
  the operator writes, the application's publications and subscriptions in force there, with
  approved field names and consumer names, and its NATS credential. A change of either is a new
  proxy pod. During a rollout the proxy holds the union of the old and the new version's
  publications and fields; the operator puts the new configuration in force before the new pods
  start, and narrows it to the new version's only once no old pod runs. So a proxy never refuses
  what a running pod of either version publishes lawfully.
- **Publishing.** The application's adapter sends its relay's batch, at most 100 messages, to its
  proxy. The proxy refuses the whole batch, as an error a new try does not correct, when a message
  carries a name not approved for the application there, a field name not approved for that name,
  or more than 256 KiB, well under NATS's 1 MiB payload with its headers; it reads no body larger
  than 100 such messages, and its memory is sized for that. A stream that is missing, or a server
  that does not answer, is an error a new try corrects. Otherwise the proxy publishes each message
  with `Nats-Msg-Id` set to the message's id and answers when JetStream has acknowledged each.
- **Consuming.** The application's adapter asks its proxy for the next messages of an engine
  consumer, with a long poll of at most 30 seconds, one at a time per consumer. The proxy fetches
  from that engine consumer's durable consumers only, and refuses an engine consumer or a name its
  configuration does not hold, so the number of polls and the messages held are bounded by what the
  operator made. The adapter acknowledges each message, or not, after its inbox commits, and the
  proxy passes that to NATS.
- **Each proxy's NATS user** may publish only on its application's approved subjects, may request
  the next messages and send acknowledgements only for its own durable consumers, each by its exact
  name, and receives replies only on an inbox prefix of its own. It may not create, change, list or
  delete a stream or a consumer, nor get a message by its sequence. A defect in a proxy reaches no
  more than its application's own grants. When the operator narrows a proxy's rights it revokes the
  old user in the account; every user also expires after 30 days and is issued again, so a copied
  credential does not outlive both.
- **The application's adapter.** A module that implements `EhosContract.Bus` over HTTP to the proxy,
  in a package of ehos-tools that `ehos_app`'s template configures. A workload is given its proxy's
  address at start, as `EHOS_BUS_URL` (D-56). The workload reaches its proxy over plain HTTP inside
  the installation.
- **While EHOS is down.** NATS, the proxies and their configuration need neither the governance plane
  nor the operator to carry what is in force (P-7). A publication or grant dropped while EHOS is
  down takes effect when the operator runs again ([G-20](../ADR.md#g-20)).
- **When the volume is lost.** The bus stops until the operator runs: it pushes the accounts to the
  server again, finds the streams and consumers it expects missing, makes them again, and records
  that it did, so that a person resets the publishers' relays, which
  publish their logs again under the same ids, and the inboxes drop what they took. Positions and
  lag are lost with the volume.
- **The Elixir client.** The proxy and the operator talk to NATS with `gnat`, the Elixir client that
  carries the JetStream API. Its version is the newest when they are built, checked then.

**What the network rule does not stop.** The proxy takes a request as its application's when it
comes from a pod labelled as that application's workload in its environment, or from the node's
network. Whoever can make such a pod, or reach the node's network, can publish as that
application: the operator, the installation administrator, a compromised governance plane through
the operator, and, for a moment after a new proxy pod starts, any pod ([G-23](../ADR.md#g-23)).
Every workload of the application, its migrations among them, is the application. Through the
egress proxy such a pod only reaches the application's hosts; here it can put a fact into another
application's inbox. Whoever holds the NATS signing keys reads and forges every application's
events in every environment: the operator, a compromised governance plane through it, and whoever
reads the operator's Secret, which includes the installation administrator, the controllers that
read every secret in the cluster (cert-manager, CloudNativePG's operator, k3s's volume provisioner)
and whoever holds a backup of the cluster's store with its key.

**What is not protected.** Events are not encrypted at rest: the administrator, the node and any
copy of the server's disk can read what the streams hold, for up to their maximum age. Between a
workload and its proxy they travel in the clear, unlike the TLS an egress proxy carries; in a
cluster of three that hop can cross between servers, readable on the network between them. The
publications carry no field declared personal, but may carry identifiers of people and confidential
amounts (D-41).

**When it is built.** With the roadmap's second application, after D-41's manifest keys and grants.
The same work adds the threat model's rows for a workload to its bus proxy, a bus proxy to NATS, the
operator's NATS keys and the NATS volume, and the operator's new reach to
[the governance plane's trust](../architecture/cross-cutting/governance-plane-trust.md). It asks
`ehos_contract` to say that its adapter in an installation is a client of EHOS's proxy.

### Consequences

- Good, because no workload holds a transport credential, and every message passes a check outside
  its application (D-41).
- Good, because the bus needs no workload identity: the network rule to an application's own proxy
  is the identity, as it already is for egress, with the limits stated above.
- Good, because one slow subscriber, or one environment's storage, cannot stop another's delivery:
  streams discard the oldest, and each account has its own limits.
- Good, because the broker is not the record: losing its volume costs a reset of the relays, and
  the inboxes drop what they took.
- Good, because the application's side is the same code with `Bus.Local` in tests and the proxy in
  an installation.
- Bad, because the operator gains the NATS signing keys: it, a compromised governance plane through
  it, and everyone who reads its Secret can read and forge every application's events. The operator
  already reads every secret, and the same holders already read every secret's value.
- Bad, because the chart gains a stateful server to upgrade and watch. Mitigation: it is one program,
  and its state can be rebuilt from the logs.
- Bad, because each application that publishes or subscribes costs a proxy pod per environment, a
  preview included. Mitigation: none runs for an application with neither, and its limits are
  measured with the server's.
- Bad, because every message makes one more hop, through the proxy. Mitigation: both are in the
  installation, and the relay batches.
- Bad, because a subscriber away longer than a stream's limits misses messages until a person resets
  its publisher's relay. Mitigation: the limits are chart values, and each consumer's lag is
  reported.
- Bad, because events are kept in the clear on the server's disk, for up to 7 days by default.
- Neutral: the seam stays `EhosContract.Bus`; another transport is another proxy and another server
  ([the replaceable seams](../architecture/cross-cutting/replaceable-seams.md)).

### Confirmation

- `EhosContract.Bus.Suite` runs against the application's HTTP adapter, through a proxy, against
  NATS, in CI's Cluster job, with a test's configuration that approves the suite's names and fields
  and makes its consumers as the operator would for a grant.
- [FM-22](../TESTING.md#environments-and-promotion): a workload of an ephemeral environment
  publishes nothing to production's account and consumes nothing from it.
- A test of the network rule: a pod of application B, a pod in another namespace and a pod in
  `ehos-egress` cannot reach A's proxy; a pod in `ehos-bus` cannot reach another proxy; a workload
  cannot reach NATS.
- A test of the proxy: a batch with a name not approved for its application, a field name not
  approved for that name, or a message over 256 KiB is refused whole; a fetch for a name or an engine
  consumer not granted is refused; during a rollout that removes a field, an old pod's message with
  it is still published.
- A test of two engine consumers of one name: while one is stopped, the other keeps receiving, and
  the stopped one gets what it missed when it comes back.
- A test of the NATS user: A's credential cannot publish on B's subjects, fetch from or acknowledge
  B's consumers, receive B's deliveries, get a message by sequence, or create, list or delete a
  stream or a consumer.
- A test of limits: a stream full of unacknowledged messages still accepts its publisher's messages
  and delivers to its other subscribers; an ephemeral environment that fills its storage leaves
  production's relays publishing.
- [P-7](../TESTING.md#a1-the-nine-properties): with the governance plane and the operator stopped,
  a message published by A reaches B's inbox.
- A test of loss: with the NATS volume emptied, the operator makes the streams and consumers again,
  a reset relay publishes again, and B's inbox takes each event once
  ([FM-04](../TESTING.md#between-applications), [FM-08](../TESTING.md#between-applications)).
- The server's and a proxy's resources, measured on k3d with two applications, are the chart's
  defaults.

## Pros and cons of the options

### NATS JetStream

- Good, because durable consumers, acknowledgement, redelivery, deduplication by id, accounts with
  limits and signed users with exact permissions are built in.
- Bad, because it is a new server for the chart, and its permissions for consumers need care, which
  EHOS's naming of every consumer makes exact.

### RabbitMQ

- Good, because it is mature, with durable quorum queues, per-vhost permissions and topic
  authorisation.
- Bad, because it is a heavier server and a second messaging stack, with its own clustering, for
  nothing JetStream does not give.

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
- Bad, because every workload would need a credential, which only some have, the gateway would need
  their keys, and its compromise would reach every application.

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
  a managed broker of its cloud, when events must be encrypted at rest, or when workloads get an
  identity of their own (G-2), which would allow one gateway per environment.
