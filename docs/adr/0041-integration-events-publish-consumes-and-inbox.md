---
status: proposed
date: 2026-11-27
decision-makers: []
consulted: [ehos_contract's contract-v2 §16 (D11, D12) and its `EhosContract.Bus`, D-52, D-98, D-105, D-119, D-123, D-132, "#96", "#201"]
---

# D-41 · An event leaves an application only through a declared `publish` under its own name, reaches another only along a subscription its environment granted, which the bus adapter enforces, and the domain log is the outbox

Amends [D-03](../ADR.md#d-03): there is no outbox table. Gives [G-16](../ADR.md#g-16) its
enforcement point, and leaves open the transport that carries a message between two containers.
Leaves the checks between a publisher and its readers to
[D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)
(names, at a promotion) and to [D-16](../ADR.md#d-16)'s build stage (fields).

## Context and problem statement

[D-03](../ADR.md#d-03) gives an application two logs. Its domain log holds every fact. The
integration stream holds the subset other applications were promised and is "governed by its own
contract". An event reaches the stream through an outbox table written in the state change's
transaction, and in v1 an in-process relay publishes it. [D-04](../ADR.md#d-04) makes idempotency a
declared property. [D-10](../ADR.md#d-10) makes every permission something requested and granted
per environment. None of this says what refuses a subscription that was not granted, or a message
published under another application's name. [G-16](../ADR.md#g-16) records the first gap, and
[#96](https://github.com/EmpoweredHouse/eh-os/issues/96) the second.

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
  values, or the message id when there are none or one of them is empty. That fact carries the message as its cause and the
  message's correlation. The acknowledgement goes out after the commit. A duplicate is acknowledged
  and dropped. A foreign event never enters the receiver's domain log.
- **`EhosContract.Bus`** is a behaviour: publish a batch with ids, run a named durable consumer,
  acknowledge. The library ships `EhosContract.Bus.Local`, which works inside one running program,
  and `EhosContract.Bus.Suite`, the tests any adapter must pass. It says who may consume a name is
  the platform's to decide, and that the adapter routes by the platform's grant.

Since this record was first proposed, three accepted records decided parts of what it proposed:

- [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md) made the manifest `ehos.yaml`
  extended by what the contracts offer, generated at deploy. A key the contract adds under `needs`
  that names a subscription is part of the authority form.
- [D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
  takes each deployment's domain documents (`graph.v1`), which name every name the application
  publishes and subscribes to, and refuses a published name outside the application's own.
- [D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)
  refuses a promotion that stops publishing a name a reader there subscribes to, from those
  documents, unless someone who may approve both sides breaks it on purpose. It keeps a check of
  fields (C-3) for D-16's build stage and the edition for an organization
  ([D-20](../ADR.md#d-20)).

What EHOS still has to decide is the authority half: where a subscription is requested, who grants
it, and what enforces the grant and the right to publish under a name.

## Decision drivers

1. EHOS configures the path and is not on it (P-7). A message is delivered with the governance plane
   stopped.
2. A subscription is authority. Something outside the subscribing application refuses one that was
   not granted, per environment ([D-10](../ADR.md#d-10), FM-22).
3. A message under an application's name comes from that application. A receiver acts on it without
   checking who sent it ([#96](https://github.com/EmpoweredHouse/eh-os/issues/96)).
4. EHOS never reads application code or data (P-5, P-3). It learns what an application asks for from
   what its deployment carries.
5. One document of authority per application version, with one digest
   ([D-32](0032-application-manifest.md), [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)).
6. One source for each fact: what D-123 and D-132 already take from the domain documents is not
   taken a second time from somewhere else.

## Considered options

For where a subscription is requested:

1. **Under `needs` in the application manifest**, as `subscribes`, an authority key of D-52.
2. **In the domain documents** a deployment carries (D-123), which already name each subscription.
3. **In a separate integration registry document** per application.

For who grants it:

1. **The subscriber's side**, as every other change of authority: a deployment or promotion that
   puts a new subscription in force waits for whoever may put that authority in force
   ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md),
   [D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).
2. **The publisher's side too**, which accepts each subscriber before it is delivered anything.

For what enforces the grant and the right to publish:

1. **The bus adapter**, EHOS's implementation of `EhosContract.Bus`, which routes only along granted
   subscriptions and accepts a publish only under the publisher's own name.
2. **The receiver**, which checks on arrival that its application holds the grant.
3. **Nothing until a transport is chosen**, with the surface declared ungoverned.

## Decision outcome

Chosen: **`needs.subscribes` in the manifest**, granted by **the subscriber's side**, and enforced
by **the bus adapter**.

The manifest wins because a subscription is authority, and the manifest is the one document of
authority, with a digest, versions and an activation that is audited. The domain documents are
optional and describe; D-123 says nothing is granted from them. A separate document would be a
second thing to version and activate.

The subscriber's side wins because a publication is offered to the company: the publisher chose
its fields, and decides what any reader in that environment can see by what it publishes. A
publisher that accepts each reader turns every new reader into a request to another team, and a
team that is gone holds every new reader back. D-132 did not take this option either (its option
III), for its own reasons. The cost is stated under the consequences: a publication cannot be
restricted to some readers.

The adapter wins because the receiver's own check is the application checking itself, which a
defect in that application bypasses. Declaring the surface ungoverned is the claim G-16 says must
not be made to a client.

**What the manifest carries.** A new `ehos.manifest` version takes `needs.subscribes`, as each
key added under `needs` came with a version of its own: the versioned names the
application subscribes to, sorted, written by `mix ehos_contract.manifest` from the contracts and
never by hand. `Ehos.Applications.Manifest.V2` marks the key `:authority`, so it is part of the
authority form and its digest. The capability `<name without version>.subscribe` is derived from
each name. It is a capability of the subscribing **application** in one environment. It is never
part of a role and never bound to a person. The manifest carries no fields read, and no list of
what is published: the right to publish follows from the application's name, below.

**Granting.** A deployment or promotion whose `needs.subscribes` adds a name changes the authority
digest, and so does one that moves to another version of a name. It waits for whoever may put that authority in force, as D-52 and D-119 say for any change
of authority, and the console shows the new subscription before it is confirmed. Once that version
is in force in an environment, the application holds `<name>.subscribe` there. A version that drops
the name drops the grant.

**The enforcement point.** The bus adapter is EHOS's code. It runs in the data plane, beside the
applications, never in the governance plane. EHOS gives it, per environment, the applications there
and the subscriptions each holds.

- It delivers a message to an application's durable consumer only if that application holds
  `<name>.subscribe` in that environment, and only under the versioned names its version in force
  lists. A grant for `v1` does not deliver `v2`, which the approver did not see.
- It accepts a publish under a name only from the application whose name, followed by a dot,
  begins it: the rule D-123 holds a domain's documents to, so `my` cannot publish under
  `my-shop.order_placed.v1`. The right to publish needs no capability of its own. The adapter is
  the one check that sees every message: D-123 checks only the documents a deployment chooses to
  carry.
- Each environment has its own routes, and a workload of one environment never reaches another's
  (FM-22).
- It keeps the last routing it was given, so with EHOS stopped, delivery continues on the grants in
  force (P-7). A grant dropped while EHOS is down takes effect when EHOS returns. That bound is
  [G-20](../ADR.md#g-20)'s for a workload's grants, and it is not yet stated.

The adapter knows which application sent a message by an identity EHOS gives each workload for the
transport ([#201](https://github.com/EmpoweredHouse/eh-os/issues/201), [G-2](../ADR.md#g-2)). What
that identity is depends on the transport.

**The checks between a publisher and its readers are not this record's.** The names: D-123 refuses
a published name outside the application's own when a deployment's documents arrive, and D-132
refuses a promotion that stops publishing a name a reader there subscribes to. Fields: a reader's
field removed or retyped (C-3) is for D-16's build stage, which has the contracts. This record
grants and delivers; it does not check whether a version may be promoted.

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
  subject permissions. Those permissions are the enforcement point for both delivering and
  publishing, and separate accounts per environment give FM-22. The cost is a stateful component in
  the distribution chart and its operation.

**Cross-application runs.** A run that spans two applications is correlated by `correlation_id` and
assembled by EHOS ([G-14](../ADR.md#g-14)). The domain log stays application-local, so the first
half of G-14 is answered. What stays open is how EHOS assembles a run without log data crossing
the boundary, which [G-18](../ADR.md#g-18) and P-3 forbid today.

**When it is built.** The application's half is built in `ehos_contract`. EHOS's half,
`needs.subscribes`, the grant and the adapter, is built by the roadmap's second application, with
the record that chooses the transport.

### Consequences

- Good, because G-16 gets an enforcement point that is not a convention, for subscribing and for
  publishing.
- Good, because a subscription is a change of authority like any other: it is in the digest, shown
  before it is confirmed, and approved by whoever may approve that application's authority.
- Good, because names are checked once, from the domain documents (D-123, D-132), and not a second
  time from the manifest.
- Good, because there is no outbox table to prune. One fewer store per application, and the
  publisher can no longer diverge from its log.
- Good, because an integration event without personal fields keeps crypto-shredding meaningful.
  Limits: the library refuses a field the current contract declares personal, when the publisher
  compiles, and EHOS and the adapter do not check a payload. A subject's identifier still goes out
  in the clear, also after the subject is erased, and a field personal in an earlier version can
  still go out sealed (ehos_contract's `EhosContract.Relay`).
- Bad, because the adapter is a new data-plane component that EHOS owns and ships, and it has to
  pass the library's shared adapter suite.
- Bad, because whoever may approve an application's authority in an environment can grant it
  every integration event published there. The publisher's process owner is not asked, and a
  publication cannot be restricted to some readers. A field that is not personal can still be
  confidential, such as an amount. Mitigation: a publisher publishes only what any reader there
  may see, and EHOS can show it the applications granted its names, from the grants in force. The
  landscape (D-123) shows only readers whose deployments carry domain documents.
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
- A test of the adapter: an application without `<name>.subscribe` in an environment is delivered
  nothing under that name; one granted `v1` is delivered nothing under `v2`; a publish under
  another application's name is refused, and so is one by `my` under `my-shop.…`.
- [P-7](../TESTING.md#a1-the-nine-properties): with the governance plane stopped, a message is still
  delivered along a route granted before.
- A test of the manifest: `needs.subscribes` is in the authority form, so a version that adds a name
  has another authority digest than one that does not.
- [P-1](../TESTING.md#a1-the-nine-properties) is restated for applications on `ehos_contract`.
  Either the state change and its fact exist, or neither does. There is no outbox row to assert.
- [FM-04](../TESTING.md#between-applications) and [FM-08](../TESTING.md#between-applications): a
  redelivered message, or one arriving under a new message id for the same `idempotent_on` values, none of them empty,
  leaves one result.

## Pros and cons of the options

### Subscriptions under `needs` in the manifest

- Good, because authority is in one document, with one digest and one activation.
- Bad, because the manifest names subscriptions that the domain documents name too. Both are
  generated from the same contracts of the same commit, so they cannot differ by hand.

### Subscriptions in the domain documents

- Good, because they already name each subscription, and EHOS already keeps them by deployment.
- Bad, because they are optional and outside the authority digest: a grant would follow a document
  D-123 says grants nothing.

### A separate integration registry document

- Good, because the manifest stays smaller.
- Bad, because it is a second document to version, activate and keep consistent with the first.
  Its `subscribe` capabilities would be authority outside the manifest.

### Granted by the subscriber's side

- Good, because it is the path every other change of authority takes, and needs nothing new.
- Bad, because the publisher learns of a reader after it is granted.

### Accepted by the publisher's side too

- Good, because the publisher knows each reader before the reader depends on it.
- Bad, because a reader then waits on another team for data already offered to the company, and a
  publisher's team that is gone holds every new reader back.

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
version was activated. D-52, D-123 and D-132, accepted since, decided where those names come from
and what a promotion refuses; this revision keeps to what they leave open. `consumes` became
`subscribe`, as ehos_contract has named it since 0.3.0.

- `EmpoweredHouse/ehos_contract`: `docs/adr/contract-v2.md` §16 (D11, D12) and §19 (transport, left
  to EHOS); `packages/ehos_contract/lib/ehos_contract/bus.ex`, `inbox.ex` and `bus/suite.ex`.
- JetStream from Elixir: `gnat`, named by contract-v2 as the library for EHOS's adapter. Not
  verified here. It is verified in the record that chooses the transport.
- Revisit when the transport is chosen, when a consumer needs history rather than reaction (that
  would reopen [D-03](../ADR.md#d-03)'s "history comes from the owner's API"), or when D-16's build
  stage checks fields.
