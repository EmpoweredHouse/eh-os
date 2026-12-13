---
status: accepted
date: 2026-12-13
decision-makers: [Emil]
consulted: []
---

# D-226 · The governance plane writes since when each grant of a subscription is in force, and the operator starts a durable consumer there and makes again one an earlier grant made

## Context and problem statement

[D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)
gives each engine consumer that a subscriber's deployment is granted ([D-41](0041-integration-events-publish-consumes-and-inbox.md))
a durable consumer on the publisher's stream. The operator makes it on its pass, and starts it 5
minutes before the pass that first wanted it, which the environment's status records while the
consumer waits. No object says when the grant itself came in force. The operator cannot tell a
grant that held without a break from one revoked and given again between two of its passes.

[#2316](https://github.com/EmpoweredHouse/eh-os/issues/2316) tied the recorded time to the uid and
generation of the subscriber's `EhosDeployment`, so that a record made under an earlier grant is
not used. [#2413](https://github.com/EmpoweredHouse/eh-os/issues/2413) holds the two cases that this
leaves:

- **A consumer in place keeps what was published while its grant was revoked.** If a grant is
  revoked and given again while no pass runs (the operator is down, or NATS or the API server does
  not answer), the next pass finds the consumer held and keeps it. Its pending messages include
  what was published while the subscriber had no grant, and the subscriber gets them.
- **A release restarts the time of a consumer that waits.** Any write of the deployment's spec, a
  release, a secret, a domain or `callers` included, raises its generation. The record then does not
  hold, and a consumer not made yet starts 5 minutes before the pass that finds it. It misses what
  was published before that while it waited, as while NATS is slow or the account is at its limit
  of consumers.

A third limit follows from the same lack: if no pass runs for more than 5 minutes after a grant,
the consumer misses what was published in between. And a new consumer on a stream already there
gets up to 5 minutes of messages published before its grant.

## Decision drivers

- A subscriber gets only events published while its grant was in force, and every one of them
  that the stream still holds ([D-41](0041-integration-events-publish-consumes-and-inbox.md)).
- The operator decides from what the environment's objects carry; it never asks the governance
  plane ([D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
- A decision to keep or make again a consumer compares no two clocks that nothing keeps together,
  the governance plane's and the NATS server's: a wrong answer there loses a consumer's pending
  messages.
- A rollout of EHOS has old and new governance planes and operators side by side for a while.

## Considered options

1. **The governance plane writes a grant's time; the operator keeps the grant in the consumer's
   metadata.**
2. **The governance plane writes a grant's time; the operator compares it with the consumer's
   creation time** (the issue's proposal).
3. **The operator deletes and makes again a consumer whenever its deployment's generation changes.**
4. **Keep D-206 as it is**, and state the two cases as limits.

## Decision outcome

Chosen option: **"The governance plane writes a grant's time; the operator keeps the grant in the
consumer's metadata"**, because it fixes both cases and the third limit, and it decides whether to
make a consumer again from the spec and the metadata alone. Where a consumer starts still compares
the governance plane's clock with the NATS server's, and errs by their skew.

1. **The governance plane keeps since when each grant is in force.** For each application, environment,
   event and engine consumer that the version in force there subscribes with, it records the
   time that version, or the first of an unbroken run of versions with that grant, was put in force.
   It writes the time in the same transaction that puts the version in force: a version that keeps
   the grant keeps the time; a version without it drops the row; one that grants it again writes a
   new time. A removal of the application or of its version in force drops the rows. Each row also
   names the version in force that last carried the grant. If the version in force before this
   write is another one, as when an older governance plane put versions in force during a rollout,
   the grant may have broken in between, and the write takes a new time. A new time only makes a
   consumer again; it never gives a subscriber more. The migration writes its own time for each
   grant held when it runs, never an earlier one.
2. **It writes the time into each `EhosDeployment` it writes**, beside each engine consumer:
   `spec.subscribes[].granted[]`, each `{consumer, since}`, a time in whole seconds (UTC), rounded
   up to the next second, so that the consumer never starts before the grant. The CRD declares it
   `format: date-time` with no fraction. `granted` is a list of type map keyed on `consumer`, as
   `subscribes` is keyed on `name`, so that admission can refuse a write that moves a consumer's
   `since` earlier than the object's old value. That rule holds within one item's life: an item
   removed and added again, or an object made again, is not compared. The governance plane writes
   the later of its row's time and the one the object already carries, so that a table restored
   from a backup never makes a release refused. Every write of the spec, for any reason, carries
   the same times, so a release or a change of secrets changes none of them.
3. **The operator starts a consumer it makes at its grant's time**, in place of 5 minutes before
   the pass that first wanted it. Only a stream it makes in the same pass gives
   the consumer all it holds, as now. A stream it finds held but not recorded in the status, as
   after a pass whose write of the status failed, gets the grant's time like any other.
4. **The operator writes the grant's time into the consumer's metadata** (`ehos_granted`), and
   deletes and makes again, at its grant's time, a consumer in place whose metadata names an
   earlier time. It parses and compares both as times, never as text, so a change in how a time is
   written makes nothing again. Before it makes the consumer again, it forgets what it remembered
   of it (its acknowledgement floor), as it does before it makes any consumer again, and purges
   the consumer's parked copies in `EHOS_PARKED`, so that none from before the revocation can be
   delivered again. It parks no copy of an advisory of the old consumer whose message the stream
   took before the grant's time. A grant's time earlier than the metadata, a time it cannot parse,
   or one more than 1 minute in the future by the operator's clock, keeps the consumer as it is
   and is refused in the pass's result. If NATS answers a consumer it made without the metadata,
   the operator refuses on that pass and on each pass after, writes nothing more to the consumer,
   and does not delete it again. Remakes count against the pass's budget for the consumers it
   makes, so that many at once are spread over passes. As for the consumers it makes, only a
   request NATS does not answer stops them; a refused remake holds back no other.
5. **A spec without the field** (from a governance plane before this decision) is decided as now:
   the time recorded in the status, as #2316 holds it. **A consumer without the metadata** (made
   before this decision) is kept, and the operator writes its grant's time into its metadata. A
   person who wants none of those kept can delete them after the rollout; the operator makes them
   again from their grants.

This amends D-206: the 5 minutes back from the first pass, the status's records of the times, and
the limit of a pass more than 5 minutes late, hold only for a spec without grants' times.

### Consequences

- Good, because a consumer revoked and given again while no pass ran is made again, and gets none
  of what was published while it had no grant.
- Good, because a consumer that waits keeps its start over any number of releases.
- Good, because a consumer made late, however late, gets every event published since its grant
  that the stream still holds, and none published before it.
- Good, because the operator decides whether to make a consumer again by comparing the spec's time
  with the one it wrote from the spec, and no clock of NATS.
- Bad, because the governance plane gets a table, with a unique index on application,
  environment, event and engine consumer, a migration and a field of the CRD. Mitigation: the
  field is optional, and an older operator ignores it.
- Bad, because the governance plane now decides from when a subscriber reads, back to the stream's
  maximum age, where today a grant on a stream already there reaches back about 5 minutes. A
  governance plane that is compromised, or a table restored from an old backup, could choose an
  old time for a new consumer. Mitigation: admission does not let a consumer's time move earlier
  within its item's life, and the operator never makes a consumer again for an earlier time. A new
  consumer, or one added again, still starts at whatever time the spec names: no bound from the
  cluster holds it, since the governance plane puts in force the version that grants it and makes
  the object. A governance plane that is compromised can already grant a subscription to any event.
  The threat model's rows for the governance plane to the cluster
  and the operator to the NATS server, and the governance plane's trust boundary, say so when this
  is built.
- Bad, because a consumer made again loses what it had pending and not acknowledged from before the
  revocation, and its parked copies, which the operator purges. That is what the subscriber was
  entitled to before the revocation; the revocation ended it. A new time the governance plane
  takes only to be safe, after a rollout, makes the same loss for a grant that did not break.
- Bad, because a consumer made long after its grant, as one deleted by hand, starts from the grant:
  it can get up to the stream's age of messages, 7 days by default, again. The inbox drops what it
  took before ([D-41](0041-integration-events-publish-consumes-and-inbox.md)).
- Bad, because the grant's time is the governance plane's clock, and the messages carry the NATS
  server's. If the governance plane's clock is behind by a few seconds, the consumer gets the
  messages of those seconds before the grant, which is less than the 5 minutes it gets now. If it
  is ahead, the consumer misses the messages of those seconds after the grant. Both are as large
  as the skew between two clocks that NTP keeps.
- Neutral: until every consumer has the metadata, one made before this decision and revoked and
  given again while no pass ran, before its first pass of a new operator, keeps what it had.
- Neutral: a consumer still waiting when the migration runs starts at the migration's time, and
  misses what was published between its grant and the migration. Any earlier time the migration
  could take, as when the version in force was put in force, is not known to be within an unbroken
  grant, and could give a consumer messages from a revocation.
- Neutral: a chart rolled back to a CRD without the field drops the times on the next write, and
  the operator decides as before this decision until the field returns.

### Confirmation

- `test/ehos/operator/nats/streams_test.exs`: "makes again a consumer an earlier grant made, from
  its grant's time", "makes a consumer late from its grant's time after a release" and "writes its
  grant's time into a consumer made before grants had times". All three are written now, tagged
  `:known_defect`, and fail on the code before this decision. "Keeps a consumer whose metadata
  names its grant's time" passes now and must keep passing: it fails an operator that makes every
  consumer with a grant's time again.
- Further tests in `streams_test.exs`: a grant's time earlier than the metadata keeps the
  consumer and refuses; a time it cannot parse, or one more than 1 minute in the future, is
  refused; the same time written another way keeps the consumer;
  a consumer NATS answers without the metadata is refused and not deleted again; a consumer made
  again has its parked copies purged, and parks no copy of a message from before its grant; a
  stream held but not recorded gives a consumer its grant's time.
- A test of `Ehos.Applications` that a version which keeps a grant keeps its time, that one which
  grants it again after a version without it writes a new time, and that a version in force the
  row does not name before the write gives a new time.
- A test of the CRD's admission that a write moving a consumer's `since` earlier is refused, and a
  test of `Ehos.Deployments.Cluster` that a row earlier than the object's time writes the object's.
- A test of `Ehos.Deployments.Cluster.spec/2` that each write of the spec carries the times.
- `test/cluster/nats_streams_test.exs`: a consumer whose grant is revoked and given again while the
  operator is stopped gets no message published in between.

## Pros and cons of the options

### The governance plane writes a grant's time; the operator keeps the grant in the consumer's metadata

- Good, because it fixes both cases of #2413 and the 5-minute limit.
- Good, because whether to make a consumer again compares the spec with what the operator wrote
  from the spec: no clock skew decides it.
- Good, because NATS 2.10 and later keep a consumer's metadata, and the chart installs 2.15.
- Bad, because the governance plane must keep a time per grant across versions, which it does not
  keep now: a table, and a write in the transaction that puts a version in force.

### The governance plane writes a grant's time; the operator compares it with the consumer's creation time

- Good, because the operator needs no metadata.
- Bad, because the creation time is the NATS server's clock and the grant's time the governance
  plane's. If the governance plane is ahead, a consumer made just after its grant looks older than
  the grant, and the operator makes it again until the NATS clock passes the grant: for about the
  skew, a pass or two, while the consumer has little pending. A tolerance that prevents this also
  misses a revocation shorter than it.
- Bad, because it trusts the creation time NATS reports, which a store restored or copied from
  another server carries over. A consumer restored with an old creation time is made again; one
  made again by hand after a revocation keeps nothing that tells the operator which grant made it.
- Neutral: the two options are close; the metadata names the grant that made the consumer, where
  the creation time only suggests it.

### The operator deletes and makes again a consumer whenever its deployment's generation changes

- Good, because nothing new is written by the governance plane.
- Bad, because every release, secret or domain change drops each consumer's pending messages and
  restarts it: the subscriber loses events on every release. The fix is worse than the defect.
- Bad, because it does not fix the second case.

### Keep D-206 as it is

- Good, because nothing changes.
- Bad, because a subscriber can get events from a time it had no grant, against D-41.
- Neutral: both cases need a stretch with no pass, or a consumer the operator cannot make, at the
  same time as a change of the grant or a release. The issue weighs them low.

## More information

Decided under [#2413](https://github.com/EmpoweredHouse/eh-os/issues/2413), which follows
[#2316](https://github.com/EmpoweredHouse/eh-os/issues/2316) and its pull request
[#2414](https://github.com/EmpoweredHouse/eh-os/pull/2414).

The start at the grant's time is a choice beside the issue's proposal, which starts at the later of
the grant's time and the time the operator recorded. That keeps D-206's 5-minute limit and drops
the messages of a late pass; this record starts at the grant's time, so that a late pass loses
nothing. Revisit if a stream keeps far more than 7 days, where a consumer made long after its
grant would get much more again.
