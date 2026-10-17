---
status: proposed
date: 2026-09-25
decision-makers: []
consulted: [ehos-contract v2, §16 D11 and D12]
---

# D-41 · An event leaves an application only through a declared `publish`, EHOS checks each subscriber against the publisher's registered declaration, and the domain log is the outbox

Amends [D-03](../ADR.md#d-03): there is no outbox table. Gives [G-16](../ADR.md#g-16) its
enforcement point, and leaves open the transport that carries a message between two containers.
Makes [C-3](../ADR.md#c-3) and [C-4](../ADR.md#c-4) concrete for integration events.

## Context and problem statement

[D-03](../ADR.md#d-03) gives an application two logs. Its domain log holds every fact. The
integration stream holds the subset other applications were promised and is "governed by its own
contract". An event reaches the stream through an outbox table written in the state change's
transaction, and in v1 an in-process relay publishes it. [D-04](../ADR.md#d-04) makes idempotency a
declared property. [D-16](../ADR.md#d-16) says C-3 and C-4 are the reason contracts are registered
centrally at all. None of this says what the separate contract of an integration event looks like,
where EHOS learns it, or what refuses a subscription that was not granted. [G-16](../ADR.md#g-16)
records the last gap: in v1 there is no stream to enforce at.

`ehos-contract` answered the library's part on 25 September 2026 (v2 §16, decisions D11 and D12):

```elixir
# publisher: Rehmed
publish :visit_closed, as: "rehmed.visit.closed.v1",
  from: :visit_closed_commercially,
  fields: [:visit_id, :closed_at],
  idempotent_on: [:visit_id]

# subscriber: another application
consumes "rehmed.visit.closed.v1", as: :visit_closed do
  field :visit_id, :id
  field :closed_at, :timestamp
end
```

- **A `publish`** names a versioned integration event under the publisher's namespace, the domain
  event it comes from, a subset of that event's fields and the fields that make two deliveries one
  fact. A personal field is refused, because a copy on a broker cannot be crypto-shredded. The
  publisher never names a subscriber.
- **A `consumes`** lists the fields the subscriber reads. From it the library derives the capability
  `rehmed.visit.closed.subscribe`. The subscriber has none of the publisher's code, so its compiler
  cannot check that the fields exist. The v2 text names that check as EHOS's.
- **The relay** is one more ordered subscription over the domain log, with a checkpoint. The log is
  the outbox, so there is no outbox table. A message's id is `<source event id>/<publish name>`.
- **The inbox.** In one transaction the receiver writes `(name, message id)` to its inbox, runs the
  policy and commits the resulting fact. That fact carries the message as its cause and the
  message's correlation. The acknowledgement goes out after the commit. A duplicate is acknowledged
  and dropped. A foreign event never enters the receiver's domain log.
- **`EhOsContract.Bus`** is a behaviour: publish a batch with ids, subscribe a named durable
  consumer, acknowledge. The library ships a local adapter and a shared adapter test suite. The
  transport adapters are EHOS's. The library does not depend on NATS.

What EHOS has to decide is its own half: where the declarations are registered, when the check
runs and what it refuses, who grants a subscription, and what enforces the grant.

## Decision drivers

1. EHOS configures the path and is not on it (P-7). A Sales → Delivery run completes with the
   governance plane stopped.
2. Every published event is an interface. It changes only when its consumers in force can still
   read it, or under a new versioned name ([D-03](../ADR.md#d-03)).
3. A subscription is authority. Something refuses one that was not granted, per environment
   ([D-10](../ADR.md#d-10), FM-22).
4. EHOS never reads application code or data (P-5, P-3). It learns the declarations from what an
   application submits.
5. One document of authority per application version ([D-32](0032-application-manifest.md)).

## Considered options

For where the declarations are registered:

1. **In the application manifest.** `ehos.manifest/v2` carries `publishes` and `consumes`. The
   registry is the set of versions in force per environment.
2. **In a separate integration registry document** per application, submitted beside the manifest.
3. **In the AsyncAPI export**, which `ehos-contract` generates from `publish` (its stage E10).

For what enforces a subscription grant:

1. **The transport adapter**, which delivers only along granted subscriptions, with routing that
   EHOS writes and the data plane holds.
2. **The receiver**, which checks on arrival that its own application holds the grant.
3. **Nothing until a broker exists**, with the subscription surface declared ungoverned in v1.

## Decision outcome

Chosen: **the application manifest** as the registry, and **the transport adapter** as the
enforcement point.

The manifest wins because a subscription is authority, and D-32 made the manifest the one document
of authority, with a digest, versions and an activation that is audited. A separate document would
be a second thing to version, activate and diff. AsyncAPI describes messages for tools, not
authority for EHOS. D-32 rejected it as the manifest for the same reason.

The adapter wins because the receiver's own check is the application checking itself, which a
defect in that application bypasses. Declaring the surface ungoverned is the claim G-16 says must
not be made to a client.

**What the manifest carries** (`ehos.manifest/v2`, written in [docs/manifest.md](../manifest.md)
when it is built, under [D-38](0038-manifest-schema-and-digest.md)'s rules):

- `publishes`: for each integration event, its versioned name, its fields with their types, and
  `idempotent_on`. The source domain event is left out. It is the publisher's internal, and nothing
  EHOS checks depends on it.
- `consumes`: for each consumed name, the fields read, with their types.
- The capability `<name>.subscribe` for each consumed name, derived and never written by hand. It is
  a capability of the subscribing **application**, requested and granted per environment as
  [D-10](../ADR.md#d-10) says. It is never part of a role and never bound to a person.

`ehos-contract`'s `Model.to_data/1` is asked to export these lists, so the manifest is generated,
never edited.

**The composition check** runs when a version is activated in an environment: by hand in Stage 4,
by deployment from Stage 5, and again at promotion ([FM-27](../TESTING.md#environments-and-promotion)).
It runs against the versions in force in that environment and names both sides when it refuses:

| Class | Refused |
| --- | --- |
| [C-2](../ADR.md#c-2) | A `publishes` name outside the application's namespace. Refused at submission |
| [C-3](../ADR.md#c-3) | A consumer whose field is missing, or has another type, in the publisher's version in force. A publisher version that drops or retypes a field a consumer in force reads |
| [C-4](../ADR.md#c-4) | A publisher version that stops publishing a name a consumer in force reads. A consumer of a name that no version in force publishes |

A field the publisher adds changes nothing for its consumers. Removing or retyping one that a
consumer in force reads means a new versioned name, published beside the old one until no consumer
in force reads the old one. A publisher therefore goes first, and a consumer can only be activated
where the name it reads is already published.

**The domain log is the outbox.** An application built on v2 has no outbox table. Its relay is a
checkpointed subscription over its domain log. [D-03](../ADR.md#d-03) keeps its two logs and its
reasons. What changes is its mechanism sentence: "written to an outbox table" is replaced by "the
fact in the log is what the relay publishes". The row "Outbox rows" in
[Where the state lives](../architecture/cross-cutting/where-state-lives.md) becomes the relay's checkpoint.

**The enforcement point.** A grant of `<name>.subscribe` for application × environment is what the
transport adapter routes by. A message is delivered to a durable consumer only if that consumer's
application holds the grant in that environment, and each environment has its own routes (FM-22).
The adapter is EHOS's code. It runs in the data plane, beside the applications, never in the
governance plane. It keeps the last routing it was given, so with EHOS stopped, delivery continues
on the grants in force (P-7). A grant revoked while EHOS is down takes effect when EHOS returns.
That bound is [G-20](../ADR.md#g-20)'s for a workload's grants, and it is not yet stated.

**Not decided here: what carries a message between two containers.** D-03's "in-process relay"
works inside one deployment unit. Between two, something has to carry the message. Only the `Bus`
adapter depends on the answer, and it is needed first by the two-application milestone. It gets its
own record before that milestone. The candidates, as far as they are assessed now:

- **A table in EHOS's database.** Ruled out by this record: it puts the governance plane on the
  path, and P-7 stops the governance plane in the middle of a run.
- **HTTP from the publisher's relay to the subscriber's entry point.** It needs a workload identity
  so that the receiver knows the sender ([G-2](../ADR.md#g-2), unbuilt). It also needs a checkpoint
  per subscriber in each publisher, and retries. That is a broker's work, written by hand.
- **NATS JetStream from the start.** It has durable consumers, deduplication on the message id, and
  per-account subject permissions. Those permissions are the enforcement point, and separate
  accounts per environment give FM-22. The cost is a stateful component in the distribution chart
  and its operation.

**Cross-application runs.** A run that spans two applications is correlated by `correlation_id` and
assembled by EHOS ([G-14](../ADR.md#g-14)). The domain log stays application-local, so the first
half of G-14 is answered. What stays open is how EHOS assembles a run without log data crossing
the boundary, which [G-18](../ADR.md#g-18) and P-3 forbid today.

**When it is built.** Nothing in Stage 4 changes. The registry and the check need a manifest with
`publishes` and `consumes`, so they wait on `ehos-contract`'s E10. The adapter waits on its E12.
The roadmap does not yet have the two-application stage that builds them.

### Consequences

- Good, because the subscriber's compiler cannot check what it consumes, and the composition check
  can: C-3 and C-4 become refusals with both sides named.
- Good, because G-16 gets an enforcement point in v1 that is not a convention.
- Good, because there is no outbox table to prune. One fewer store per application, and the
  publisher can no longer diverge from its log.
- Good, because an integration event without personal fields keeps crypto-shredding meaningful. An
  erased person does not survive on a broker.
- Bad, because the adapter is a new data-plane component that EHOS owns and ships, and it has to
  pass the library's shared adapter suite.
- Bad, because a consumer can only be activated where its publisher is already in force. Ephemeral
  environments need the publisher's verified artifact or a generated mock ([D-16](../ADR.md#d-16)),
  and the mock has to publish the declared names.
- Bad, because a publisher that wants to change a consumed field must run two versioned names side
  by side until every consumer has moved. That is intended, and it is friction.
- Bad, because who approves a subscription is [D-10](../ADR.md#d-10)'s environment policy, which is
  not built ([G-17](../ADR.md#g-17)). Until it is, a grant is a recorded decision without an
  approval gate.
- Bad, because the change reaches into accepted text: D-03, G-16, G-14, ARCHITECTURE §3.2, §3.3,
  §4.4, Where the state lives and Seams, and TESTING's P-1. It is made in the same pull request as
  this record and reverted with it if the record is rejected.
- Neutral: [ARCHITECTURE §3.3](../architecture/system/the-stream.md) stays true. The seam it
  names is `EhOsContract.Bus`.

### Confirmation

- The library's shared adapter suite runs against EHOS's adapter.
- [FM-22](../TESTING.md#environments-and-promotion): an ephemeral consumer is never delivered a
  production message. The adapter refuses it.
- [FM-27](../TESTING.md#environments-and-promotion) extends to integration events: a promotion that
  would drop a field a consumer in force reads is refused.
- [P-7](../TESTING.md#a1-the-nine-properties): with the governance plane stopped, a message is still
  delivered along a route granted before.
- EHOS tests, written with the stage that builds the check: one refusal per row of the table above,
  each naming both applications, and a field the publisher adds that refuses nothing.
- [P-1](../TESTING.md#a1-the-nine-properties) is restated for v2. Either the state change and its
  fact exist, or neither does. There is no outbox row to assert.
- [FM-04](../TESTING.md#between-applications) and [FM-08](../TESTING.md#between-applications): a
  redelivered message, or one arriving under a new message id for the same `idempotent_on` values,
  leaves one result.

## Pros and cons of the options

### Registry in the application manifest

- Good, because authority is in one document, with one digest and one activation.
- Bad, because the manifest grows past what [D-32](0032-application-manifest.md) set out as
  capabilities and roles.

### A separate integration registry document

- Good, because the manifest stays about people's authority.
- Bad, because it is a second document to version, activate and keep consistent with the first.
  Its `subscribe` capabilities would be authority outside the manifest.

### The AsyncAPI export

- Good, because `ehos-contract` generates it anyway.
- Bad, because it describes messages for tools. EHOS would parse a messaging specification to find
  authority, which D-32 already rejected.

### Enforcement by the transport adapter

- Good, because it is outside the application being checked.
- Bad, because the adapter must hold routes while EHOS is down, and revocation waits for EHOS.

### Enforcement by the receiver

- Good, because it needs no new component.
- Bad, because it is the application checking itself.

### Nothing until a broker

- Good, because it costs nothing now.
- Bad, because it is a claim that must not be made to a client ([G-16](../ADR.md#g-16)).

## More information

*Note, 17 October 2026 ([#590](https://github.com/EmpoweredHouse/eh-os/issues/590)):* since
eh-os-contract 0.3.0 a subscription to another application's facts is declared with `subscribe`, and
`consumes` names a sibling contract in the same application. Where this record says `consumes` for
another application's facts, in the declaration and in the manifest, read `subscribe`; the wording
is settled when the record is decided.

- `EmpoweredHouse/eh-os-contract`, `main` at `c61ce5b`: `docs/adr/contract-v2.md` §16 (D11, D12) and
  §19 (transport, and the model's schema, left to EHOS). Its `PLAN.md` stages E7, E10 and E12.
- JetStream from Elixir: `gnat`, named by v2 as the library for EHOS's adapter. Not verified here.
  It is verified in the record that chooses the transport.
- Revisit when the transport is chosen, or when a consumer needs history rather than reaction. That
  would reopen [D-03](../ADR.md#d-03)'s "history comes from the owner's API".
