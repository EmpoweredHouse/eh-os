---
status: accepted
date: 2026-11-27
decision-makers: [Emil]
consulted: [ehos_contract's contract-v2 §16 (D11, D12) and its `EhosContract.Bus`, D-52, D-98, D-105, D-119, D-123, D-132, D-137, "#96", "#201"]
---

# D-41 · An event leaves an application only through a publication its environment approved, reaches another only along a subscription its environment granted, both enforced by the bus adapter, and the domain log is the outbox

*Accepted, 27 November 2026,* by Emil, after the revision in
[#1892](https://github.com/EmpoweredHouse/eh-os/pull/1892). Nothing of EHOS's half is built.

*Amended by [D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md) (accepted, 27 November 2026, not built yet):* the transport is
NATS JetStream. The bus adapter's check runs in a bus proxy of each application's own, run by the
operator in `ehos-bus`; the application's implementation of `EhosContract.Bus` is a client of that
proxy over HTTP. `needs.subscribes` also names, for each versioned name, the engine consumers of the
application that take it, so that each gets a durable consumer of its own.

Amends [D-03](../ADR.md#d-03): there is no outbox table. Amends
[D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md),
which takes readers from the subscriptions in force too, and
[D-137](0137-the-landscape-tells-a-reader-how-many-applications-there-it-leaves-out-for-them-and-names-none-of-them.md),
whose landscape tells a publisher how many hidden readers each of its names has. Gives
[G-16](../ADR.md#g-16) its enforcement point, and leaves open the transport that carries a message
between two containers. What a promotion refuses stays D-132's, and the check of fields D-16's
build stage's.

## Context and problem statement

[D-03](../ADR.md#d-03) gives an application two logs. Its domain log holds every fact. The
integration stream holds the subset other applications were promised and is "governed by its own
contract". An event reaches the stream through an outbox table written in the state change's
transaction, and in v1 an in-process relay publishes it. [D-04](../ADR.md#d-04) makes idempotency a
declared property. [D-10](../ADR.md#d-10) makes every permission something requested and granted
per environment. None of this says who decides what leaves an application, what refuses a
subscription that was not granted, or a message published under another application's name.
[G-16](../ADR.md#g-16) records the second gap, and
[#96](https://github.com/EmpoweredHouse/eh-os/issues/96) the third.

`ehos_contract` has the application's half, built
([its contract-v2 document](https://github.com/EmpoweredHouse/ehos_contract/blob/main/docs/adr/contract-v2.md),
§16, decisions D11 and D12):

```elixir
# publisher: the clinic application
publish :visit_closed, as: "clinic.visit.closed.v1",
  from: :visit_closed_commercially,
  fields: [:visit_id, :closed_at],
  idempotent_on: [:visit_id]

# subscriber: another application
subscribe "clinic.visit.closed.v1", as: :visit_closed do
  field :visit_id, :id
  field :closed_at, :timestamp
end
```

- **A `publish`** names a versioned integration event under the publisher's domain name, the
  domain event it comes from, a subset of that event's fields and the fields that make two
  deliveries one fact. The library refuses a personal field when the publisher compiles, because a
  copy on a transport cannot be crypto-shredded. The publisher never names a subscriber.
- **A `subscribe`** names another application's published event and the fields the subscriber
  reads. For an event a policy handles, the library derives the capability
  `clinic.visit.closed.subscribe`: the name without its version. (`consumes` is another
  declaration: it names a sibling contract of the same application.)
- **The relay** is one more ordered subscription over the domain log, with a checkpoint. The log is
  the outbox, so there is no outbox table. A message's id is `<source event id>/<publish name>`.
- **The inbox.** In one transaction the receiver writes the message's key to its inbox, runs the
  policy and commits the resulting fact. The key is a hash of the name and the `idempotent_on`
  values, or the message id when there are none or one of them is empty. That fact carries the
  message as its cause and the message's correlation. The acknowledgement goes out after the
  commit. A duplicate is acknowledged and dropped. A foreign event never enters the receiver's
  domain log.
- **`EhosContract.Bus`** is a behaviour: publish a batch with ids, run a named durable consumer,
  acknowledge. The library ships `EhosContract.Bus.Local`, which works inside one running program,
  and `EhosContract.Bus.Suite`, the tests any adapter must pass. It says who may consume a name is
  the platform's to decide, and that the adapter routes by the platform's grant.

Since this record was first proposed, three accepted records decided parts of what it proposed:

- [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md) made the manifest `ehos.yaml`
  extended by what the contracts offer, generated at deploy. What the contracts offer is under
  `offers`, and a key the contract adds under `needs` that names a subscription is part of the
  authority form.
- [D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
  takes each deployment's domain documents (`graph.v1`), which name every name the application
  publishes and subscribes to, refuses a published name outside the application's own, and joins
  them into the landscape. It grants nothing from them.
- [D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)
  refuses a promotion that stops publishing a name a reader there subscribes to, from those
  documents, unless someone who may approve both sides breaks it on purpose. It keeps a check of
  fields (C-3) for D-16's build stage and the edition for an organization
  ([D-20](../ADR.md#d-20)).

What EHOS still has to decide is the authority half: where a publication and a subscription are
requested, who approves each, what enforces them, and what a person sees of them.

## Decision drivers

1. What leaves an application is its owner's decision. A field outside the application cannot be
   taken back, and a field that is not personal can still be confidential, such as an amount.
2. EHOS configures the path and is not on it (P-7). A message is delivered with the governance plane
   stopped.
3. A subscription is authority. Something outside the subscribing application refuses one that was
   not granted, per environment ([D-10](../ADR.md#d-10), FM-22).
4. A message under an application's name comes from that application. A receiver acts on it without
   checking who sent it ([#96](https://github.com/EmpoweredHouse/eh-os/issues/96)).
5. EHOS never reads application code or data (P-5, P-3). It learns what an application asks for from
   what its deployment carries.
6. One document of authority per application version, with one digest
   ([D-32](0032-application-manifest.md), [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)).
7. A person sees what flows between applications, not only what they declare.

## Considered options

For where a publication and a subscription are requested:

1. **In the application manifest**: `offers.publishes` and `needs.subscribes`, authority keys of
   D-52.
2. **In the domain documents** a deployment carries (D-123), which already name each of them.
3. **In a separate integration registry document** per application.

For what is approved:

1. **Only a subscription**, by the subscriber's side. A publication needs no approval: the right to
   publish follows from the application's name.
2. **A publication by the publisher's side, and a subscription by the subscriber's side**, each as
   any other change of that application's authority
   ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md),
   [D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).
3. **As 2, and the publisher's side also accepts each subscriber** before it is delivered anything.

For what enforces them:

1. **The bus adapter**, EHOS's implementation of `EhosContract.Bus`, which accepts only approved
   publications and routes only along granted subscriptions.
2. **The receiver**, which checks on arrival that its application holds the grant.
3. **Nothing until a transport is chosen**, with the surface declared ungoverned.

## Decision outcome

Chosen: **both in the manifest**, **a publication approved by the publisher's side and a
subscription by the subscriber's side**, and **enforced by the bus adapter**.

The manifest wins because a publication and a subscription are authority, and the manifest is the
one document of authority, with a digest, versions and an activation that is audited. The domain
documents are optional and describe; D-123 says nothing is granted from them. A separate document
would be a second thing to version and activate.

Approving both sides wins because each side decides what is its own. The publisher's side decides
what leaves its application and which fields. The subscriber's side decides what its application
takes in. Approving only the subscription let a publisher send any field that is not personal,
with nobody deciding, and secured only who receives it, after it had left. Accepting each
subscriber as well turns every new reader into a request to another team, and a team that is gone
holds every new reader back; D-132 did not take this option either (its option III), for its own
reasons. It stays open for a publication marked restricted, below.

The adapter wins because the receiver's own check is the application checking itself, which a
defect in that application bypasses. Declaring the surface ungoverned is the claim G-16 says must
not be made to a client.

**What the manifest carries.** A new `ehos.manifest` version takes two keys, as each key added to
the manifest came with a version of its own. `mix ehos_contract.manifest` writes both from the
contracts, never by hand, sorted:

- `offers.publishes`: each versioned name the application publishes, with the fields it carries
  and their types, and its `idempotent_on` fields.
- `needs.subscribes`: each versioned name the application subscribes to. The capability
  `<name without version>.subscribe` is derived from each. It is a capability of the subscribing
  **application** in one environment, never part of a role and never bound to a person.

Both are part of the authority form and its digest: `Ehos.Applications.Manifest.V2` marks
`needs.subscribes` `:authority`, and the authority form takes `offers.publishes` beside
`capabilities` and `roles`. EHOS refuses a manifest whose `offers.publishes` holds a name that does
not begin with the application's name followed by a dot, as D-123 refuses such a document, since a
manifest can be written without the library. A utility service has no contract and offers nothing
([D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)),
so EHOS refuses `offers.publishes` and `needs.subscribes` in its manifest. The manifest carries no fields a subscriber reads: that check is D-16's.

**Approving.** A deployment or promotion that adds a publication, adds or retypes a field of one,
adds a subscription, or moves to another version of a name changes the authority digest. It waits
for whoever may put that authority in force there, as D-52 and D-119 say for any change of
authority: `ehos.application.register` for the application in that environment, and in production
the person who approves the promotion. The console and `ehosctl` show the difference before it is
confirmed, for example `+ publishes clinic.visit.closed.v1: visit_id, closed_at` or `+ subscribes
to clinic.visit.closed.v1`. Once that version is in force, the application may publish and
receive those names there. A version that drops a name drops it.

**The enforcement point.** The bus adapter is EHOS's code. It runs in the data plane, beside the
applications, never in the governance plane. EHOS gives it, per environment, the applications there
and the publications and subscriptions each has in force. It runs outside each application, on the
path of every message: a workload never holds a credential that publishes to the transport or
consumes from it directly, so a defect in an application, or a relay it writes itself, cannot
pass around it. Whatever part of it a library loads into the application's program only hands
messages to it and checks nothing. The record that chooses the transport says how it is placed so.

- It accepts a publish from an application only under a versioned name its version in force
  publishes there, and only with the fields approved for that name. A message that carries
  another field is refused. EHOS refuses such a name outside the application's own when the
  manifest arrives, so `my` never publishes under `my-shop.order_placed.v1`. The adapter is the one
  check that sees every message: D-123 checks only the documents a deployment chooses to carry.
  It checks a message's field names, not their values.
- It delivers a message to an application's durable consumer only if that application holds
  `<name>.subscribe` in that environment, and only under the versioned names its version in force
  lists. A grant for `v1` does not deliver `v2`, which the approver did not see.
- Each environment has its own routes, and a workload of one environment never reaches another's
  (FM-22).
- It keeps the last routing it was given, so with EHOS stopped, publishing and delivery continue on
  what is in force (P-7). A publication or a grant dropped while EHOS is down takes effect when
  EHOS returns. That bound is [G-20](../ADR.md#g-20)'s for a workload's grants, and it is not yet
  stated.

The adapter knows which application sent a message by an identity EHOS gives each workload for the
transport ([#201](https://github.com/EmpoweredHouse/eh-os/issues/201), [G-2](../ADR.md#g-2)). What
that identity is depends on the transport.

**What a person sees.** The landscape (D-123) draws what applications declare. It adds, for one
environment, what is in force there, from the manifests in force:

- for each publication of an application the reader may open, whether it is in force or only
  declared, and its fields;
- for each arrow to a subscriber, whether its subscription is granted or only declared;
- for a publisher the reader may open, the granted readers it may open, also those whose deployments carry no
  documents and are not drawn, and a count of the others for each of its names.

Who sees which application follows D-123 and [D-137](0137-the-landscape-tells-a-reader-how-many-applications-there-it-leaves-out-for-them-and-names-none-of-them.md):
a reader learns how many applications it may not see, and not their names. A publisher's reader
sees by name only the granted readers it may open. For each name of a publisher it may open, it also
learns how many applications it may not open are granted that name, and none of their names. That
count is more than D-137 tells today, which says a reader is not told that its event is subscribed
to outside what it sees, and names anonymous boxes as its next step. A count for each of one's own
names says less than a box: no application, no other name, no edge between hidden applications,
only how many read what the reader's application already publishes. D-137 is amended to say so,
and that a publication's state and fields are shown only to a reader who may open its publisher.
`ehosctl landscape` shows the same.

**Restricted publications, later.** A publication can carry data that even another application of
the company may read only with its owner's consent. For such a publication, marked in the contract,
the publisher's side would also accept each subscriber. It is not built with the rest; it needs the
mark in `ehos_contract`, and it gets its own record when a client needs it.

**What a promotion refuses stays D-132's.** The names: D-123 refuses a published name outside the
application's own when a deployment's documents arrive, and D-132 refuses a promotion that stops
publishing a name a reader there subscribes to; this record adds the readers it finds in the
subscriptions in force. Fields: a reader's
field removed or retyped (C-3) is for D-16's build stage, which has the contracts. This record
approves, grants and delivers; it does not check whether a version may be promoted.

**The domain log is the outbox.** An application built on `ehos_contract` has no outbox table. Its
relay is a checkpointed subscription over its domain log. [D-03](../ADR.md#d-03) keeps its two logs
and its reasons. What changes is its mechanism sentence: "written to an outbox table" is replaced by
"the fact in the log is what the relay publishes".

**Not decided here: what carries a message between two containers.** Only the bus adapter depends on
the answer, and it gets its own record before the roadmap's second application. The candidates:

- **A table in EHOS's database.** Ruled out by this record: it puts the governance plane on the
  path, and P-7 stops the governance plane in the middle of a run.
- **HTTP from the publisher's relay to the subscriber's entry point.** It needs a workload identity
  so that the receiver knows the sender ([G-2](../ADR.md#g-2), unbuilt). It also needs a checkpoint
  per subscriber in each publisher, and retries. That is a broker's work, written by hand.
- **NATS JetStream.** It has durable consumers, deduplication on the message id, and per-account
  subject permissions. Those permissions can enforce which subjects, and so which names, a client
  may publish to and consume, if the JetStream API subjects that create consumers are limited too or
  only the adapter creates them. They do not read a payload, so the check of field names stays the
  adapter's, which holds the credentials. Separate accounts per environment give FM-22. The cost is a stateful component in
  the distribution chart and its operation.

**Cross-application runs.** A run that spans two applications is correlated by `correlation_id` and
assembled by EHOS ([G-14](../ADR.md#g-14)). The domain log stays application-local, so the first
half of G-14 is answered. What stays open is how EHOS assembles a run without log data crossing
the boundary, which [G-18](../ADR.md#g-18) and P-3 forbid today.

**When it is built.** The application's half is built in `ehos_contract`, but for the two keys,
neither of which `mix ehos_contract.manifest` (in `ehos_contract_auth`) writes yet. EHOS's half, the two
keys, the approval, the adapter and what the landscape shows, is built by the roadmap's second
application, with the record that chooses the transport.

### Consequences

- Good, because no integration event leaves an application under a name, or with a field name,
  that its owner's side did not approve, in each environment. The values are not checked.
- Good, because G-16 gets an enforcement point that is not a convention, for publishing and for
  subscribing.
- Good, because a publication and a subscription are changes of authority like any other: in the
  digest, shown before they are confirmed, and approved by whoever may approve that application's
  authority.
- Good, because a person sees on the landscape what is in force, not only what is declared.
- Good, because there is no outbox table to prune. One fewer store per application, and the
  publisher can no longer diverge from its log.
- Good, because an integration event without personal fields keeps crypto-shredding meaningful.
  Limits: the library refuses a field the current contract declares personal, when the publisher
  compiles. EHOS and the adapter check only a payload's field names against the approved list,
  not their values or which fields are personal. A subject's identifier still goes out
  in the clear, also after the subject is erased, and a field personal in an earlier version can
  still go out sealed (ehos_contract's `EhosContract.Relay`).
- Bad, because a new publication or a new field waits for an approval, as a new role does. A team
  that publishes often feels it.
- Bad, because the manifest names publications and subscriptions that the domain documents name
  too. Both are generated from the same contracts of the same commit, so they cannot differ by
  hand, but a deployment can carry the manifest without the documents. Then D-132, which reads
  only documents, does not see that application as a reader, and a promotion of its publisher can
  stop publishing what it is granted with no refusal. Mitigation: once grants exist, D-132 takes
  the readers from the subscriptions in force too; D-132 is amended to say so.
- Bad, because an approved publication can be read by any application whose own side grants it the
  subscription. A publication cannot be restricted to some readers until restricted publications
  are built. Mitigation: the publisher's side approves only fields any reader there may see, and
  sees how many applications are granted each of its names, by name those it may open.
- Bad, because the adapter is a new data-plane component that EHOS owns and ships, and it has to
  pass the library's shared adapter suite.
- Bad, because a reader can depend on a field the publisher may drop, and nothing in the open
  edition refuses that (C-3). Mitigation: a versioned name changes when a field a reader may use
  changes, and the promotion page says the check covers names, not fields.
- Bad, because an ephemeral environment holds one application alone
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)):
  a subscriber is granted there, but nothing publishes to it. Its policies are tested with the
  library's local bus, not with the real publisher.
- Neutral: [the replaceable seams](../architecture/cross-cutting/replaceable-seams.md) stay true.
  The seam is `EhosContract.Bus`.

### Confirmation

- The library's shared adapter suite (`EhosContract.Bus.Suite`) runs against EHOS's adapter.
- [FM-22](../TESTING.md#environments-and-promotion): an ephemeral workload neither publishes to nor
  subscribes on production's bus. The adapter refuses it.
- A test of the adapter:
  - a publish under a name the application's version in force does not publish there is refused,
    and so is one under another application's name, including one by `my` under `my-shop.…`, and
    one that carries a field not approved for its name;
  - an application without `<name>.subscribe` in an environment is delivered nothing under that
    name, and one granted `v1` is delivered nothing under `v2`.
- [P-7](../TESTING.md#a1-the-nine-properties): with the governance plane stopped, a message is still
  published and delivered along what was in force before.
- A test of the manifest: `offers.publishes` and `needs.subscribes` are in the authority form, so a
  version that adds a publication, a field of one or a subscription has another authority digest;
  a manifest of `my` that publishes `my-shop.order_placed.v1` is refused, and so is a utility
  service's manifest with either key.
- A test of the landscape: a publication shows whether it is in force, and its fields, only to a
  reader who may open its publisher; an arrow shows whether its subscription is granted; for a
  publisher the reader may open, the reader sees the readers it may open by name, also those with
  no documents, and a count of the others for each name, and for any other publisher nothing of
  the kind.
- [P-1](../TESTING.md#a1-the-nine-properties) is restated for applications on `ehos_contract`.
  Either the state change and its fact exist, or neither does. There is no outbox row to assert.
- [FM-04](../TESTING.md#between-applications) and [FM-08](../TESTING.md#between-applications): a
  redelivered message, or one arriving under a new message id for the same `idempotent_on` values,
  none of them empty, leaves one result.

## Pros and cons of the options

### Both in the manifest

- Good, because authority is in one document, with one digest and one activation.
- Bad, because the manifest and the domain documents name the same publications and
  subscriptions.

### Both in the domain documents

- Good, because they already name each one, and EHOS already keeps them by deployment.
- Bad, because they are optional and outside the authority digest: an approval would follow a
  document D-123 says grants nothing.

### A separate integration registry document

- Good, because the manifest stays smaller.
- Bad, because it is a second document to version, activate and keep consistent with the first.

### Only a subscription is approved

- Good, because a publisher's team ships a new publication with no one to wait for.
- Bad, because any field that is not personal leaves the application with nobody deciding, and the
  only control is who receives it, after it has left.

### A publication by the publisher's side, a subscription by the subscriber's side

- Good, because each side decides what is its own, on the path every other change of authority
  takes.
- Bad, because a publication cannot be restricted to some readers.

### The publisher's side also accepts each subscriber

- Good, because the publisher knows each reader before the reader depends on it.
- Bad, because a reader then waits on another team for data already offered, and a publisher's
  team that is gone holds every new reader back.

### Enforcement by the bus adapter

- Good, because it is outside the application being checked.
- Bad, because the adapter must hold routes while EHOS is down, and a dropped grant waits for EHOS.

### Enforcement by the receiver

- Good, because it needs no new component.
- Bad, because it is the application checking itself, and it cannot check who published.

### Nothing until a transport is chosen

- Good, because it costs nothing now.
- Bad, because it is a claim that must not be made to a client ([G-16](../ADR.md#g-16)).

## More information

No issue holds the decision. It answers the first two questions of
[#96](https://github.com/EmpoweredHouse/eh-os/issues/96); the third, the identity the transport
checks, stays with [#201](https://github.com/EmpoweredHouse/eh-os/issues/201) and the record that
chooses the transport.

*Revised, 27 November 2026.* First proposed on 25 September 2026, with the manifest carrying
`publishes` and `consumes` with their fields, and EHOS checking C-2, C-3 and C-4 itself when a
version was activated. D-52, D-123 and D-132, accepted since, decided where the names a check reads
come from and what a promotion refuses; this revision keeps to what they leave open. `consumes`
became `subscribe`, as ehos_contract has named it since 0.3.0. A first draft of this revision
approved only subscriptions; the user chose to approve publications too, and to show on the
landscape what is in force.

- `EmpoweredHouse/ehos_contract`: `docs/adr/contract-v2.md` §16 (D11, D12) and §19 (transport, left
  to EHOS); `packages/ehos_contract/lib/ehos_contract/bus.ex`, `inbox.ex`, `relay.ex` and
  `bus/suite.ex`.
- JetStream from Elixir: `gnat`, named by contract-v2 as the library for EHOS's adapter. Not
  verified here. It is verified in the record that chooses the transport.

- Revisit when the transport is chosen, when a client needs a restricted publication, when a
  consumer needs history rather than reaction (that would reopen [D-03](../ADR.md#d-03)'s "history
  comes from the owner's API"), or when D-16's build stage checks fields.
