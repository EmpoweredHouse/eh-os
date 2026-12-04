# Stage 17 · Events between applications

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this stage opens goes under the
[Stage 17 · Events between applications milestone](https://github.com/EmpoweredHouse/eh-os/milestone/30).
The stage is the roadmap's "A second application". It builds
[D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) and
[D-206](../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md),
both accepted on 27 November 2026.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decisions, this plan, the milestone | ☑ | D-41 in [#1892](https://github.com/EmpoweredHouse/eh-os/pull/1892), D-206 in [#1898](https://github.com/EmpoweredHouse/eh-os/pull/1898) and [#1904](https://github.com/EmpoweredHouse/eh-os/pull/1904); this plan |
| 1 · `ehos.manifest/v10` carries publications and subscriptions, as authority | ☑ | [#1907](https://github.com/EmpoweredHouse/eh-os/issues/1907); [#1913](https://github.com/EmpoweredHouse/eh-os/pull/1913) |
| 2 · `ehos_contract` writes the two keys | ☑ | [ehos_contract#702](https://github.com/EmpoweredHouse/ehos_contract/issues/702); [ehos_contract#704](https://github.com/EmpoweredHouse/ehos_contract/pull/704), released in ehos_contract v0.19.0 ([ehos_contract#705](https://github.com/EmpoweredHouse/ehos_contract/pull/705)) |
| 3 · A deployment shows them, and the version in force grants them | ☑ | [#1918](https://github.com/EmpoweredHouse/eh-os/issues/1918); [#1922](https://github.com/EmpoweredHouse/eh-os/pull/1922) |
| 4 · A promotion's reader check reads the subscriptions in force | ☑ | [#1924](https://github.com/EmpoweredHouse/eh-os/issues/1924); [#1927](https://github.com/EmpoweredHouse/eh-os/pull/1927) |
| 5 · The landscape shows what is in force | ☑ | [#1929](https://github.com/EmpoweredHouse/eh-os/issues/1929); [#1934](https://github.com/EmpoweredHouse/eh-os/pull/1934) |
| 6 · The chart installs NATS, and the operator holds its keys | ☑ | [#1931](https://github.com/EmpoweredHouse/eh-os/issues/1931); [#1944](https://github.com/EmpoweredHouse/eh-os/pull/1944), [#1948](https://github.com/EmpoweredHouse/eh-os/pull/1948), [#1952](https://github.com/EmpoweredHouse/eh-os/pull/1952) |
| 7 · An account per environment, with limits | ☑ | [#1949](https://github.com/EmpoweredHouse/eh-os/issues/1949); [#1951](https://github.com/EmpoweredHouse/eh-os/pull/1951) |
| 8 · Streams and durable consumers from what is in force | ☑ | [#1954](https://github.com/EmpoweredHouse/eh-os/issues/1954); [#1957](https://github.com/EmpoweredHouse/eh-os/pull/1957) |
| 9 · The `bus-proxy` role | ☑ | [#1959](https://github.com/EmpoweredHouse/eh-os/issues/1959); [#1964](https://github.com/EmpoweredHouse/eh-os/pull/1964) |
| 10 · The operator runs a bus proxy per application and environment | ☑ | [#1969](https://github.com/EmpoweredHouse/eh-os/issues/1969); [#1975](https://github.com/EmpoweredHouse/eh-os/pull/1975), [#1990](https://github.com/EmpoweredHouse/eh-os/pull/1990) |
| 11 · The application's adapter, and the template uses it | ☑ | [#1995](https://github.com/EmpoweredHouse/eh-os/issues/1995); [#2000](https://github.com/EmpoweredHouse/eh-os/pull/2000), [ehos-tools#1271](https://github.com/EmpoweredHouse/ehos-tools/pull/1271), [ehos-tools#1279](https://github.com/EmpoweredHouse/ehos-tools/pull/1279), [ehos-tools#1286](https://github.com/EmpoweredHouse/ehos-tools/pull/1286) |
| 12 · The closing test | ☑ | [#2016](https://github.com/EmpoweredHouse/eh-os/issues/2016); [#2018](https://github.com/EmpoweredHouse/eh-os/pull/2018) |
| 13 · Two applications on a server, and the stage closes | ☑ | [#2072](https://github.com/EmpoweredHouse/eh-os/issues/2072); [#2077](https://github.com/EmpoweredHouse/eh-os/pull/2077), [#2106](https://github.com/EmpoweredHouse/eh-os/pull/2106), [ehos_kestrow_sales#14](https://github.com/EmpoweredHouse/ehos_kestrow_sales/pull/14), [ehos_kestrow_field_service#11](https://github.com/EmpoweredHouse/ehos_kestrow_field_service/pull/11), the stage's [evidence](../evidence/stage-17.md) |

**Current:** the user agreed to the plan on 27 November 2026, with the proposed answers under
[Decided with the plan](#decided-with-the-plan). EHOS accepts `ehos.manifest/v10`, with an
application's publications and subscriptions as authority, and `ehos_contract_auth` 0.20.0, in
ehos_contract v0.19.0, writes it. A deployment's and a promotion's review show the events, each
EhosDeployment carries the publications and subscriptions of its version, and the environments API
lists the events in force. A promotion's reader check counts the subscriptions in force as
readers, and the landscape lists, beside the picture, which events are in force and who is granted
them. With `events.enabled`, on by default since EHOS 0.36.0, the chart runs a NATS server in operator mode, under a
CA of its own, and the operator makes and holds its keys and connects to it over TLS, from the
replica that leads. Each environment has an account there, with limits, within the server's store,
removed with the environment. In each account, the operator makes a stream per
publishing application and a durable consumer per granted subscriber, from what is in force, and
records a stream the server lost. EHOS's image has a `bus-proxy` role that holds an
application's NATS user and serves its adapter JSON over HTTP under `/v1`, as
[D-210](../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md)
decides. The operator runs one for each application and environment that uses events, in
`ehos-bus`, with a NATS user of its own that it renews and revokes; the server takes a proxy's
credential of up to 128 KiB. ehos-tools' `ehos_bus` 0.1.0 is an application's adapter to its proxy,
and CI's Cluster job runs `EhosContract.Bus.Suite` through it, a proxy and NATS. `ehos_app` 0.42.0
configures it on `ehos_contract` 0.19.0, so a new application's manifest is `ehos.manifest/v10` with
its publications, and `ehosctl` 0.59.0 makes new applications from that template
([#1997](https://github.com/EmpoweredHouse/eh-os/issues/1997)). EHOS 0.33.0 reads v10, and EHOS
0.34.0 carries the bus proxy, and so `EHOS_BUS_URL`. CI's full Cluster run delivers
events between three applications that `ehosctl init` makes, through their bus proxies and NATS,
also with EHOS stopped and after NATS's volume is emptied; event-delivery and event-bus are Built.
On the Kestrow installation, EHOS 0.36.0 runs events, and `kestrow-sales` hands an accepted quote
to `kestrow-field-service` as an event, which field service takes once; the console and
`ehosctl landscape` show the granted arrow. A bus proxy used about 240 MiB there, and
[#2106](https://github.com/EmpoweredHouse/eh-os/pull/2106) raises its request to 256 MiB.
The stage closed on 4 December 2026 with its [evidence](../evidence/stage-17.md).

**Next:** none in this stage. Its open follow-ups move to the Hardening milestone when the
milestone closes, and the user has not chosen the next stage in [the roadmap](../ROADMAP.md) yet.

Each step ends in one pull request in eh-os, or in the repository its row names; a step that needs
two says so. The steps run in order, except where a step's text says it can run beside another.

## Context

An application on EHOS cannot send an event to another. The application's half is built in
`ehos_contract`: a contract `publish`es an integration event under a versioned name, another
contract `subscribe`s to it, a relay reads the domain log and hands each batch to
`EhosContract.Bus`, and the inbox commits what a policy decides before it acknowledges. The library
ships `EhosContract.Bus.Local`, which works inside one program, and `EhosContract.Bus.Suite`, the
tests every adapter must pass. Nothing carries a message between two containers, and nothing
decides which application may send or take which name.

D-41 decides the authority half: each publication is approved for its publisher, with its field
names, and each subscription is granted per environment, both in the manifest and both enforced by
a bus adapter outside each application. D-206 decides the transport and where the check runs: NATS
JetStream, installed by the chart, reached by each application only through a bus proxy of its own,
which the operator runs in `ehos-bus` and which alone holds that application's NATS user.

What is there to build on:

- **The manifest** at `ehos.manifest/v9` (`Ehos.Applications.Manifest`,
  `Ehos.Applications.Manifest.V2`), with its authority form and digest (D-52). `needs.egress` is the
  one `:authority` key under `needs` today, and D-135's plan carried it from the schema to the
  operator; this stage follows the same path.
- **What a deployment shows before it is confirmed** (`Ehos.Review.preview/3`, the console's deploy
  page, `ehosctl deploy`), and who may confirm an authority change (D-52, D-119).
- **D-132's reader check** (`Ehos.Promotions.ReaderCheck`, `Ehos.Promotions.Readers`), which reads
  readers from the graph documents a deployment carries.
- **The landscape** (`Ehos.Landscape`, D-123, D-137), drawn from those documents.
- **The egress proxy** (`Ehos.Operator.EgressProxy`, D-135): a proxy per application in a namespace
  of its own, EHOS's image in a role of its own, a network rule that admits only that application's
  pods, a configuration the operator writes, and no service account token. The bus proxy has the
  same shape.
- **Stateful servers the chart installs** with an image pinned by digest: OpenBao (D-99) and
  VictoriaLogs (D-94).
- **The environment's teardown** (`Ehos.Operator.EnvironmentTeardown`), which gains a step to remove
  an environment's account.

## The shape

- **The manifest.** `offers.publishes` lists each versioned name with its fields, their types and
  its `idempotent_on` fields. `needs.subscribes` lists each versioned name with the engine consumers
  that take it (`<contract id>:inbox:<name>`). Both come from the contracts, written by
  `mix ehos_contract.manifest`, and neither comes from `ehos.yaml`, which keeps its version.
- **Authority.** Both keys are in the authority form, so a version that adds a publication, a field
  or a subscription waits for whoever may put that authority in force, in each environment. What is
  in force in an environment is what its version in force says; there is no grant of its own to
  keep.
- **The data plane.** One NATS server in `ehos-system`. One account per environment, with limits.
  One stream per publishing application in each environment, discarding the oldest. One durable
  consumer per granted engine consumer. One bus proxy per application and environment, in
  `ehos-bus`. The operator makes all of them from what is in force, and holds the NATS signing keys.
  The governance plane holds no NATS key and never reaches NATS.
- **The application.** A module that implements `EhosContract.Bus` over HTTP to the proxy, in a
  package of ehos-tools, configured by `ehos_app`'s template, which reads the proxy's address from
  `EHOS_BUS_URL`.

## Work in other repositories

- **ehos_contract**: `mix ehos_contract.manifest` (in `ehos_contract_auth`) writes the two keys in
  `ehos.manifest/v10` (step 2). The name of a published event is being changed in
  [EmpoweredHouse/ehos_contract#697](https://github.com/EmpoweredHouse/ehos_contract/issues/697),
  to `<domain>.<publication>.v<version>`. EHOS's checks depend only on two things that hold for
  either form: the name begins with the application's name and a dot, and it ends with `.v` and a
  version. Step 2's issue settles the format with #697. The library's documentation says that its
  adapter in an installation is a client of EHOS's proxy (D-206).
- **ehos-tools**: `ehosctl` shows the two keys in a deployment's and a promotion's review (step 3)
  and on the landscape (step 5), with their rows in `docs/ehosctl.md`. A new package holds the
  application's adapter, and `ehos_app`'s template configures it (step 11).

## The steps

### 0 · The decisions, this plan, the milestone

D-41 and D-206 are accepted. This plan, the stage in `docs/ROADMAP.md`, and the milestone. Done when
the user agrees to the plan.

### 1 · `ehos.manifest/v10` carries publications and subscriptions, as authority

`Ehos.Applications.Manifest.V2` reads `ehos.manifest/v10`, which takes the same `ehos.yaml`
versions as v9, plus `offers.publishes` and `needs.subscribes`. `needs.subscribes` is validated by
the manifest, not by `ehos.yaml`, and marked `:authority`. The authority form takes
`offers.publishes` beside `capabilities` and `roles`, and `needs.subscribes` under `needs`, both
left out when empty, so every stored version keeps its authority digest. The two migrations that
compute stored versions' authority digests are checked against the new key, as the comment on
`@needs` asks.

EHOS refuses:

- a published name that does not begin with the application's name and a dot, or does not end with
  `.v` and a version;
- a field, or an `idempotent_on` field, named twice, and an `idempotent_on` field the publication
  does not carry;
- a subscription to one of the application's own names;
- either key in a utility service's manifest (D-175).

`docs/manifest.md` gets the `v10` section and its JSON schema. Bounds: the most publications,
fields, subscriptions and consumers a manifest may hold, and the longest name, each stated.

Done when a test shows that a version adding a publication, a field, a retyped field or a
subscription has another authority digest, that a v9 manifest keeps its digest, and that each
refusal above is given.

### 2 · `ehos_contract` writes the two keys

An issue and a pull request in ehos_contract: `mix ehos_contract.manifest` writes `offers.publishes`
from each `publish`, and `needs.subscribes` from each `subscribe` with the engine consumers that
take it, sorted, in `ehos.manifest/v10`, and only when there is one; a manifest without either stays
at the version it is today. The name format is the one #697 settles. Can run beside step 3 once
step 1 is merged. Done when a release of `ehos_contract_auth` writes a v10 manifest that step 1's
EHOS accepts.

### 3 · A deployment shows them, and the version in force grants them

`Ehos.Review.preview/3` says what the deployment adds and removes: `+ publishes
clinic.visit_closed.v1: visit_id, closed_at`, a field added or retyped, `+ subscribes to
clinic.visit_closed.v1`. The console's deploy page and a promotion's review show it; the change is
an authority change, so it waits for `ehos.application.register`, and in production for whoever
approves the promotion (D-52, D-119). The deployment's `EhosDeployment` carries its publications,
with their field names, and its subscriptions, with their engine consumers, as it carries its
egress hosts; the operator reads them there in steps 8 and 10, and never asks the governance plane.
EHOS's API returns, for an environment, the publications and subscriptions in force there, for the
applications the reader may see, with its row in `docs/ehosctl.md`.

`ehosctl deploy` and `ehosctl promote` show the same lines: an issue and a pull request in
ehos-tools.

Done when a test deploys a version that adds a publication and a subscription, sees both in the
review, sees the deployment wait for `ehos.application.register`, and reads both as in force once
it is approved; and a version that drops a name drops it.

### 4 · A promotion's reader check reads the subscriptions in force

`Ehos.Promotions.ReaderCheck` takes readers from the subscriptions in force in production too, so a
reader whose deployment carries no graph documents still stops a promotion that would stop
publishing its name (D-41's amendment of D-132). What it tells a person stays
`Ehos.Promotions.Readers`'. Done when a test refuses a promotion that drops a name a reader with no
documents is granted, and lets one through after that reader's grant is dropped.

### 5 · The landscape shows what is in force

For one environment, the landscape shows, from the manifests in force (D-41, D-137 as amended):

- for each publication of an application the reader may open, whether it is in force or only
  declared, and its fields;
- for each arrow to a subscriber, whether its subscription is granted or only declared;
- for a publisher the reader may open, the granted readers it may open, also those with no
  documents, and for each name a count of the granted readers it may not open, with no names.

The console's landscape, EHOS's API and `ehosctl landscape` (an issue in ehos-tools) show the same.
Can run beside steps 6 to 10. Done when a test shows each of D-41's landscape confirmations: what a
reader who may open the publisher sees, and that a reader who may not sees nothing of the kind.

### 6 · The chart installs NATS, and the operator holds its keys

The chart installs NATS with JetStream, in `ehos-system`, from the official image pinned by digest,
on a volume, in operator mode, with a resolver the operator pushes accounts to. Connections use TLS
under a CA of its own, not the data CA, whose admission policy an upgrade from a release would
still enforce ([#1931](https://github.com/EmpoweredHouse/eh-os/issues/1931)). Its network rule
admits in only the bus proxies and the operator
(and its peers, in a cluster); its monitoring port is off. A chart value makes it a cluster of three.
Its resources and its volume's size are chart values; the first values are measured in CI's Cluster
job, not on the shared local cluster.

The operator holds the NATS operator and account signing keys in a Secret of `ehos-system`. It
makes them, and the system account, on its first start, and writes the server's configuration,
which the server waits for (decided with the plan). NATS's JWTs are written by the operator with `nkeys`, unless the issue finds a library that
writes them; the step's issue says which and why.

The threat model gains the rows for the operator's NATS keys and the NATS volume, and
`docs/architecture/cross-cutting/governance-plane-trust.md` the operator's new reach, in the same
pull request. `docs/INSTALLING.md` says what the server costs.

Done when CI's Cluster job installs the chart, the server answers the operator over TLS, a pod in
an environment cannot reach it, and an upgrade from the previous release keeps the keys.

### 7 · An account per environment, with limits

The operator makes a NATS account when it makes an environment, with JetStream limits for storage,
streams and consumers, and removes the account, its streams and its consumers as a step of the
environment's teardown. It holds the two sums of D-206: an account's storage is at least its stream
limit times a stream's maximum size, and every account's storage together fits the server's store.
It refuses to make an ephemeral environment's account that would break the second sum, and the
environment waits, with a condition a person reads. The limits are chart values. Done when a test
makes and removes an environment's account, and an ephemeral environment that does not fit waits.

### 8 · Streams and durable consumers from what is in force

In each environment, the operator makes one stream per publishing application, of
`<application>.>`, with file storage, a maximum age and size (chart values, 7 days by default,
and step 7's `events.streams.maxBytes`, 1 GiB) and the oldest discarded first. It makes one durable pull consumer per subscribing
application, versioned name and engine consumer granted there, from what is in force, delivering
what is published from then on, with a bound on unacknowledged messages, and deletes it when the
grant is dropped. A consumer's NATS name encodes its three parts so that two triples never share
one. When the volume is lost, the operator makes them again and records that it did, so that a
person resets the publishers' relays. The `gnat` version is the newest when this step starts. Done
when a test against a NATS server in CI makes, keeps and removes streams and consumers as grants
change, and makes them again after the server's store is emptied.

### 9 · The `bus-proxy` role

EHOS's image gains a fourth role, `bus-proxy` (D-26's amendment), started by `EHOS_ROLE`. It reads a
configuration the operator writes (the application, the environment, its publications in force with
their field names, its consumers, and its NATS credential), and serves over HTTP:

- **publish** a batch of at most 100 messages, refused whole when a message carries a name or a
  field name not approved, or more than 256 KiB, as an error a new try does not correct; a missing
  stream or a server that does not answer is an error a new try corrects; otherwise each message is
  published with `Nats-Msg-Id` set to its id, and the answer comes once JetStream has acknowledged
  each;
- **fetch** the next messages of one engine consumer, with a long poll of at most 30 seconds, one
  poll at a time per consumer, refused for a consumer or a name the configuration does not hold;
- **acknowledge** a message, passed to NATS.

The HTTP interface between the adapter and the proxy is a wire format that two repositories depend
on. It gets a reference page, `docs/bus-proxy.md`, a version in its path, and a record of its own,
proposed before the step's code is merged (decided with the plan). Done when tests against a NATS server
in CI show each refusal and bound of D-206's proxy confirmation.

### 10 · The operator runs a bus proxy per application and environment

When `events.enabled` is on, the chart adds the namespace `ehos-bus`, with a deny-by-default, the
operator's rights there, and admission that holds what the operator writes there to a proxy's
shape, as for `ehos-egress`. For each deployment that publishes or subscribes, the operator runs a
proxy there, from step 9's role, before the workload: no service account token, a read-only root,
its configuration in a Secret whose digest is on its pods, a rule that admits in only pods labelled
as that application's workloads in that environment and out only DNS and NATS, and a Service. It
issues the proxy's NATS user, with step 9's rights: publish only its approved names, request the
next messages and acknowledge only on its own durable consumers by their exact names, receive only
on an inbox prefix of its own. A user expires after 30 days and is issued again after 20; a user
replaced while still valid is revoked once the proxy's pod that holds its successor is available
and its old pod has stopped, and one whose proxy goes is revoked first. During a
rollout, until the `Deployment` is complete with no pod of another version left, the proxy holds
the union of the spec's and the last available spec's publications, fields and consumers, and of
what it held. The
revocations are kept in the environment's status, so a lost volume does not lose them, and pushed
in the account's JWT. An account keeps at most 1000: past that a replaced user, and the user of a
proxy that goes, work until they expire, within 30 days, and `Ready` says so while the proxy runs. A
workload of such an application is given `EHOS_BUS_URL` and a rule to its proxy (D-56's amendment);
one with neither key is given no proxy and no address. Without `events.enabled`, a deployment that
publishes or subscribes is applied without them, and its `Ready` says why.

The threat model gains the rows for a workload to its bus proxy and a bus proxy to NATS. Done when
tests show the proxy's rule, its configuration, its user's rights and renewal, the revocation and
the rollout union, and CI's Cluster job shows D-206's network rule and NATS user confirmations
through a proxy the operator runs.

### 11 · The application's adapter, and the template uses it

In ehos-tools: a new package, `ehos_bus`, implements `EhosContract.Bus` over HTTP to the proxy, at
the address `EHOS_BUS_URL` names, and passes `EhosContract.Bus.Suite` against a proxy of its tests'
own. `ehos_app`'s template configures it in production when the address is set, and
`EhosContract.Bus.Local` in development and tests; without the address, production has no bus and
its relays wait. Released, and pinned by `ehosctl`. In eh-os, CI's Cluster job runs
`EhosContract.Bus.Suite` against the adapter, through a proxy, against NATS, with a configuration
that approves the suite's names and fields. Done when that job passes.

### 12 · The closing test

The rest of D-41's and D-206's confirmations, in CI's Cluster job, with two applications from the
template in one environment: A publishes, B subscribes and is granted, C is not. B's inbox takes
each event once; C receives nothing; a field A's version does not approve is refused; a workload of
an ephemeral environment publishes nothing to production's account (FM-22); a stream full of
unacknowledged messages still takes A's messages; with the governance plane and the operator
stopped, A's message reaches B (P-7); with the NATS volume emptied, a reset relay publishes again
and B's inbox takes each event once (FM-04, FM-08). The badges of
`docs/architecture/system/event-delivery.md` and `event-bus.md` move to Built with what they cite.

### 13 · Two applications on a server, and the stage closes

On the user's installation at <https://ehos.kestrow.empowered.house/>, with the releases that carry
the stage, on the Kestrow example (decided by the user on 30 November 2026): its two applications,
`kestrow-sales` (`ehos_kestrow_sales`) and `kestrow-field-service` (`ehos_kestrow_field_service`),
made by `ehosctl init`. Today sales hands an accepted quote to field service as an order by calling
it as the person signed in (`KestrowSales.FieldService`). In this step that hand-over becomes an
event that sales publishes and field service subscribes to: the publication and the subscription
are approved in the console, an accepted quote crosses as an event, and the landscape shows the
granted arrow. The server's and a proxy's resources measured there with two applications become
the chart's defaults if they differ. The evidence record, the milestone closed, the roadmap's status
line.

The step settles first:

- both applications on `ehos_contract` 0.19.0, which writes `ehos.manifest/v10`, and on the
  template that configures `ehos_bus`;
- `events.enabled` on that server, and an EHOS release there that reads v10
  ([#1917](https://github.com/EmpoweredHouse/eh-os/issues/1917));
- whether sales needs anything back from field service once the hand-over is one-way: today the
  call answers with the order, and sales also asks for an estimate and reads an order's progress,
  which stay calls;
- the demo's hand-over is no longer a person's click: an accepted quote publishes the event, and
  the demo's script says so.

Step 12 stays in CI's Cluster job, on applications from the template, unchanged: it stops the
governance plane and the operator, empties the NATS volume and fills a stream, which a live demo
cannot take, and it guards against regressions after the stage closes.

## Done when

Two applications made by `ehosctl init` and deployed to one environment exchange an event: A's
publication and B's subscription are approved as authority changes, B's inbox takes the event once,
an application without the grant receives nothing, A's proxy refuses a field A did not have
approved, delivery goes on with the governance plane and the operator stopped, and the landscape
shows the granted arrow. CI's Cluster job shows this on applications from the template (step 12);
the Kestrow example shows the publication, the grant, the crossing and the arrow on the user's
installation, with sales' hand-over of an accepted quote as the event (step 13).

## Decided with the plan

The user agreed to these on 27 November 2026, with the plan.

1. **What the authority form takes of each key** (step 1): a publication whole, with its fields,
   their types and `idempotent_on`, as D-41 says; a subscription by its name only, since the engine
   consumers D-206 added grant nothing and choose only how many durable consumers there are. A new
   policy for a name already granted needs no approval.
2. **The proxy's HTTP interface** (step 9) gets a record of its own, proposed before the step's code
   is merged, since two repositories depend on it.
3. **How NATS's keys first exist** (step 6): the operator makes them on its first start and writes
   the server's configuration, which the server waits for.

## Not in this stage

- **Restricted publications**, which a publisher's side accepts per subscriber (D-41): they need a
  mark in `ehos_contract` and their own record when a client asks.
- **The check of fields a reader reads** (C-3): D-16's build stage.
- **A run assembled across applications** (G-14, G-18).
- **Encryption at rest of the streams**, and TLS from a workload to its proxy (D-206 states both).
- **A workload identity** (G-2), which would allow one gateway per environment.
- **A preview's publisher**: an ephemeral environment holds one application, so nothing publishes to
  a subscriber there (D-41).

## Risks

- **NATS operator mode from Elixir.** No Elixir library is known to write NATS's account and user
  JWTs. If `nkeys` and a few hundred lines are not enough, step 6 reopens how the keys are handled.
- **The resources on one server.** NATS's own guidance is for production clusters. The first values
  come from CI's Cluster job, and the step on a server checks them.
- **The name of a published event changes under the stage** (#697). EHOS's checks are written to
  hold for both forms; step 2 waits for #697's answer.
- **The rollout union.** The proxy must never refuse what a running pod of either version publishes
  lawfully. Step 10's tests cover a rollout that adds and one that removes a field.
