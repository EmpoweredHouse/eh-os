---
status: accepted
date: 2026-12-14
decision-makers: [Emil]
consulted: []
---

# D-227 · A grant takes a new time, later than its last, whenever its version in force may have broken it, and the operator makes again at once a consumer whose new grant is ahead of its clock

## In short

When a person revokes a subscription and gives it again, the subscriber must not get the events
published in between. EHOS tells one grant from the next by its start time. Two grants can still
get the same time: during an upgrade, from an older version of EHOS, or within one second. The
subscriber then keeps its old queue, with the events of
the gap. Now the database counts each change of the version in force, and a new grant always
starts at least one second after the last one. A grant that starts in the future by the operator's
clock now replaces the old queue at once.

## Context and problem statement

[D-226](0226-the-governance-plane-writes-since-when-each-grant-of-a-subscription-is-in-force-and-the-operator-starts-a-durable-consumer-there-and-makes-again-one-an-earlier-grant-made.md)
has the governance plane write since when each grant is in force, in whole seconds rounded up, and
the operator keep that time in the durable consumer's metadata. The operator makes a consumer
again when the spec's time is later than the metadata's, and keeps it when the two are equal. A
grant is told from the next by its time alone. The review of its pull request found two ways for a
new grant to carry the old grant's time ([#2475](https://github.com/EmpoweredHouse/eh-os/issues/2475)):

- **An older governance plane revokes and gives a grant again on the same version.** During an
  upgrade, an older governance plane puts in force version B, which drops the grant, and then
  version A again. It does not know the table of grants and leaves its row. The new governance
  plane keeps a grant's time when the row names the version in force before the write. The row
  names A, and the version before is A again, so the time stays. The row of `versions_in_force` is
  updated in place, so its id does not tell either, and its `activated_at` has whole seconds.
- **A grant given, revoked and given again within one second.** A time is rounded up to the next
  whole second, so a grant given again in the same second as the grant before it gets the same
  time. If both are put
  in force before the operator sees the revocation, it reads the metadata as the same grant and
  keeps the consumer.

A third case is D-226's own limit. A grant's time more than 1 minute ahead of the operator's clock
is refused, and the consumer kept as it is: when that grant replaced the one that made the
consumer, the subscriber can fetch what was published while it had no grant until the clocks agree
([#2474](https://github.com/EmpoweredHouse/eh-os/issues/2474)).

D-226 is not released yet. This record ships in the same release, so no released governance plane
or operator holds D-226's rules without this record's.

## Decision drivers

- A subscriber gets only events published while its grant was in force
  ([D-41](0041-integration-events-publish-consumes-and-inbox.md)), also during a rollout of EHOS
  with old and new governance planes side by side.
- The operator decides from what the environment's objects carry; it never asks the governance
  plane ([D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
- A grant that held without a break keeps its consumer, and what that consumer has pending.
- What an older governance plane writes is seen without its knowing the new column.
- Few new moving parts between the governance plane, the cluster and the operator.

## Considered options

1. **A counter of the changes of the version in force, kept by the database, and a new time
   strictly later than the grant's last.**
2. **An identity for each grant**, written into the spec beside its time and kept in the consumer's
   metadata, with the same counter.
3. **The version in force's `activated_at` on the row**, the fix the issue first named.
4. **Times with their fraction of a second**, in the spec and the metadata.
5. **Keep D-226 as it is**, and state the cases as limits.

For the ahead case, two ways were weighed: delete the consumer an earlier grant made and make it
once the operator's clock reaches the grant, or make it again at once with that start.

## Decision outcome

Chosen option: **"A counter of the changes of the version in force, kept by the database, and a new
time strictly later than the grant's last"**, because it closes both cases of #2475 in the
governance plane alone. The spec, the CRD and the operator's rules for a time stay as D-226 has
them, and a grant that held keeps its time and its consumer. For the ahead case, the operator makes
the consumer again at once.

1. **The database counts the changes of each version in force.** `versions_in_force` gets a column
   `writes` (`bigint`, not null, default 0). A trigger, before each update of the row that changes
   `manifest_version_id`, sets it to the old value plus one, whoever writes the row. An insert
   takes the default. A write that puts the same version again counts nothing; every break of a
   grant puts in force a version without it, which changes the version, so B and then A counts
   twice.
2. **Each grant's row names the count it was written at** (`writes`, `bigint`). The governance plane
   keeps a grant's time only when the row's count is the count of the version in force before this
   write: the count the write returns, less one if the write changed the version. Any other count
   means another writer changed the version in between, and the grant takes a new time. This
   replaces D-226's comparison of the version the row names.
3. **The poller takes a new time too.** Before it writes a subscriber's object, the governance plane
   compares each grant's count with its version in force's: only for an object with grants, with
   the object's lock taken first and the application's row after it, as a deployment takes them. A
   grant whose count differs, as after an older governance plane's writes, takes a new time there,
   so an object never carries a time that a change of version may have broken.
4. **A new time is strictly later than the grant's last.** A revoked grant's row stays, marked
   revoked, with its last time, so that a grant given again knows it. A new time is the later of the
   time now and one second after the last time, rounded up to the next whole second as D-226 writes
   it. Grants in force are the rows not marked revoked. A removal of the application or of its
   version in force drops the rows, as D-226 says.
5. **A consumer an earlier grant made is made again at once when the new grant is ahead of the
   operator's clock.** When the spec's time is more than 1 minute ahead of the operator's clock and
   the metadata names an earlier time, the operator forgets the consumer, purges its parked copies
   and makes it again, starting at the spec's time, as it does for any later grant. The pass's
   result still says that the time is ahead, so that a person makes the clocks agree. A consumer
   not in place whose grant is ahead is refused as D-226 says: nothing is held for a revoked grant,
   and the refusal shows the clocks. A consumer whose metadata names a later time than the spec is
   kept and refused, as D-226 says, and the refusal tells the person to delete the consumer, which
   the operator then makes again from its grant.
6. **The migration** adds the columns, sets each grant row's count to its version in force's (0),
   and creates the trigger, in that order, in one transaction, so that the first write after the
   upgrade keeps every time.

This amends D-226, items 1 and 4. The rest of D-226 holds: how times are written and rounded,
admission, the spec and the metadata, and what a spec or a consumer without them gets.

### Consequences

- Good, because a grant revoked and given again takes a later time while its row is kept, so the
  operator makes its consumer again, whatever the clocks or the version of the governance plane
  that revoked it, once a governance plane of this version writes the object.
- Good, because the CRD, the spec and the consumer's metadata stay as D-226 has them: no rollout
  of a field, and no rule of the operator for a spec and a metadata that disagree on a new field.
- Good, because a grant that held keeps its time over any number of releases, and a write that puts
  the same version again counts nothing.
- Bad, because a grant given again less than one second after the grant before it started starts
  up to one second later than the person gave it: the subscriber misses the events of that second.
  That is of the size D-226 already accepts for the difference between two clocks.
- Bad, because a removal of the application or of its version in force drops the rows, and with
  them the last times: the next grant takes the time now alone, as in D-226. If the old consumer
  is still in place and the governance plane's clock is behind its metadata's, it is kept.
- Bad, because the table of versions in force gets a trigger, the first in eh-os's schema outside
  the audit record's, and the table of grants keeps a row for each grant ever given in an
  environment, until its application or version in force is removed.
- Bad, because a data migration that changes `manifest_version_id` of a version in force raises
  its count, and every grant there takes a new time: each consumer is made again and loses what it
  has pending.
- Bad, because between an older governance plane's write and the next pass of a poller of this
  version, the object still carries the old time, and the operator keeps the consumer.
  Mitigation: the poller passes every few seconds and takes the new time before it writes.
- Bad, because a consumer made again for a grant ahead of the operator's clock starts at that time
  by the NATS server's clock. If the governance plane's clock is wrong, the subscriber misses what
  was published between the real grant and that time, as a consumer made later at the same time
  would.
- Neutral: after a restore of the governance plane's database from a backup, the backup's rows and
  counts agree, so the grants keep the backup's times, and the governance plane writes the later of
  those and the object's, as D-226 says. A grant given again after the backup keeps the object's
  later time, and its consumer. A grant revoked after the backup comes back with its old time,
  which is D-226's own risk of a restore.

### Confirmation

- A test of the migration: the trigger raises `writes` on the upsert the governance plane sends
  when it puts another version in force, and not when it puts the same version; an insert takes 0;
  after the migration, each grant's count equals its version in force's, and the first put keeps
  every time.
- Tests of `Ehos.Applications`:
  - a version put in force again by a write that does not touch the table of grants, as an older
    governance plane makes, gives a new time, later than the old;
  - a version that keeps a grant keeps its time;
  - a grant given, revoked and given again within one second gets a time one second later than its
    last;
  - the poller's read takes a new time for a grant whose count differs from its version in force's.
- Tests in `test/ehos/operator/nats/streams_test.exs`: a consumer an earlier grant made is purged
  and made again at once, starting at the spec's time, while its grant is more than 1 minute ahead,
  and the result says the time is ahead; one its own grant made is kept and refused; a consumer
  whose metadata names a later time is refused with the remedy.
- `test/cluster/nats_streams_test.exs`: a grant given, revoked and given again within one second,
  with the operator stopped, gets no message published in between, and the test asserts that both grants
  were put in force within that second; a consumer made with a start time in the future gets
  nothing published before it.

## Pros and cons of the options

### A counter kept by the database, and a new time strictly later than the last

- Good, because it closes both cases in the governance plane, and changes nothing the operator or
  the CRD reads.
- Good, because a trigger sees every change of the version in force, also one by code that does
  not know the column.
- Bad, because a same-second regrant costs the subscriber one second of events, and revoked grants
  keep their rows.

### An identity for each grant, in the spec and the consumer's metadata

- Good, because it tells two grants apart exactly, with no second lost.
- Bad, because it adds a field to the CRD and the metadata, and rules for a spec without the field
  and a metadata with it, written by a governance plane or a chart that does not know it: two
  pollers of different versions write the field and take it away on each pass.
- Bad, because after a restore the object's later time goes with the backup's identity, and the
  consumer of a grant given again after the backup is made again.

### The version in force's `activated_at` on the row

- Good, because the column is there, and an older governance plane already writes it.
- Bad, because it has whole seconds: B and then A put in force within one second leave it equal.
- Bad, because it does nothing for the same-second case.

### Times with their fraction of a second

- Good, because two grants rarely share a time to the microsecond.
- Bad, because the CRD declares a time without a fraction, and admission compares the times as
  written: a change of format needs a new version of the field.
- Bad, because an older governance plane's write still keeps the old time, as it keeps the row.

### Keep D-226 as it is

- Good, because nothing changes.
- Bad, because each case leaves a subscriber the events published while it had no grant. Each
  needs a rare coincidence, but D-226 was made to close exactly this.

### For the ahead case: delete and wait

- Good, because no consumer starts at a time the operator's clock has not reached.
- Bad, because the consumer is missing until then, the operator must carry the deletion across
  passes, and the subscriber's bus proxy meets a consumer that is not there. It delivers no message
  that a consumer made at once with the same start would not.

## More information

Decided under [#2475](https://github.com/EmpoweredHouse/eh-os/issues/2475). The ahead case comes
from [#2474](https://github.com/EmpoweredHouse/eh-os/issues/2474), whose fix in
[#2479](https://github.com/EmpoweredHouse/eh-os/pull/2479) left it here.

### Red team

A red team and a blue team read the first draft, which gave each grant an identity in the spec
and the consumer's metadata, and deleted a consumer whose new grant is ahead until the clock
reached it. One round; the blue team conceded each finding. What changed, on the user's go:

- A counter and a later time replaced the identity: it closes both cases without a field of the
  CRD, and without rules for a spec and a metadata of different versions, which the identity
  needed (a spec without it, a pruning CRD, two pollers that write it and take it away).
- The ahead case makes the consumer again at once: it delivers the same messages as a deletion
  that waits, with no state across passes. That NATS takes a start time in the future is for the
  cluster test in Confirmation.
- The counter counts only a change of the version, with its defaults, seeding and trigger stated;
  the poller takes a new time when a count differs; the line on restores was false and is
  corrected; the claim of what it covers is narrowed to once a governance plane of this version
  writes; a refusal names its remedy; Confirmation has the upsert, the seeding, the poller, the
  same-second precondition and a future start.

Revisit when the governance plane can refuse writes from an older version during a rollout, which
would make the counter unnecessary.
