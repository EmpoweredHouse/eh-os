---
status: proposed
date: 2026-12-13
decision-makers: []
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
- No decision may compare two clocks that nothing keeps together: the governance plane's and the
  NATS server's.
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
consumer's metadata"**, because it fixes both cases and the third limit, and it compares no two
clocks.

1. **The governance plane keeps since when each grant is in force.** For each application, environment,
   event and engine consumer that the version in force there subscribes with, it records the
   time that version, or the first of an unbroken run of versions with that grant, was put in force.
   It writes the time in the same transaction that puts the version in force: a version that keeps
   the grant keeps the time; a version without it drops the row; one that grants it again writes a
   new time. A removal of the application or of its version in force drops the rows.
2. **It writes the time into each `EhosDeployment` it writes**, beside each engine consumer:
   `spec.subscribes[].granted[]`, each `{consumer, since}`, a time in whole seconds (UTC). Every
   write of the spec, for any reason, carries the same times, so a release or a change of secrets
   changes none of them.
3. **The operator starts a consumer it makes at its grant's time**, in place of 5 minutes before
   the pass that first wanted it. A stream it makes in the pass still gives the consumer all it
   holds, as now.
4. **The operator writes the grant's time into the consumer's metadata** (`ehos_granted`), and
   deletes and makes again, at its grant's time, a consumer in place whose metadata names another
   time. It forgets what it remembered of that consumer first (its acknowledgement floor), as it
   does before it makes any consumer again.
5. **A spec without the field** (from a governance plane before this decision) is decided as now:
   the time recorded in the status, as #2316 holds it. **A consumer without the metadata** (made
   before this decision) is kept, and the operator writes its grant's time into its metadata.

This amends D-206: the 5 minutes back from the first pass, the status's records of the times, and
the limit of a pass more than 5 minutes late, hold only for a spec without grants' times.

### Consequences

- Good, because a consumer revoked and given again while no pass ran is made again, and gets none
  of what was published while it had no grant.
- Good, because a consumer that waits keeps its start over any number of releases.
- Good, because a consumer made late, however late, gets every event published since its grant
  that the stream still holds, and none published before it.
- Good, because the operator compares a time with a time from the same source, the spec, and no
  clock of NATS.
- Bad, because the governance plane gets a table, a migration and a field of the CRD. Mitigation:
  the field is optional, and an older operator ignores it.
- Bad, because a consumer made again loses what it had pending and not acknowledged from before the
  revocation, parked copies included. That is what the subscriber was entitled to before the
  revocation; the revocation ended it.
- Bad, because a consumer made long after its grant, as one deleted by hand, starts from the grant:
  it can get up to the stream's age of messages, 7 days by default, again. The inbox drops what it
  took before ([D-41](0041-integration-events-publish-consumes-and-inbox.md)).
- Bad, because the grant's time is the governance plane's clock, and the messages carry the NATS
  server's. A clock that is behind by a few seconds gives the consumer the messages of those
  seconds before the grant. That is less than the 5 minutes it gets now.
- Neutral: until every consumer has the metadata, one made before this decision and revoked and
  given again while no pass ran, before its first pass of a new operator, keeps what it had.

### Confirmation

- `test/ehos/operator/nats/streams_test.exs`: "makes again a consumer an earlier grant made, from
  its grant's time" and "makes a consumer late from its grant's time after a release". Both are
  written now, tagged `:known_defect`, and fail on the code before this decision.
- A test of `Ehos.Applications` that a version which keeps a grant keeps its time, and one that
  grants it again after a version without it writes a new time.
- A test of `Ehos.Deployments.Cluster.spec/2` that each write of the spec carries the times.
- `test/cluster/nats_streams_test.exs`: a consumer whose grant is revoked and given again while the
  operator is stopped gets no message published in between.

## Pros and cons of the options

### The governance plane writes a grant's time; the operator keeps the grant in the consumer's metadata

- Good, because it fixes both cases of #2413 and the 5-minute limit.
- Good, because it compares the spec with what the operator wrote from the spec: no clock skew.
- Good, because NATS 2.10 and later keep a consumer's metadata, and the chart installs 2.15.
- Bad, because the governance plane must keep a time per grant across versions, which it does not
  keep now: a table, and a write in the transaction that puts a version in force.

### The governance plane writes a grant's time; the operator compares it with the consumer's creation time

- Good, because the operator needs no metadata.
- Bad, because the creation time is the NATS server's clock and the grant's time the governance
  plane's. If the governance plane is ahead, every consumer made just after its grant looks older
  than the grant, and the operator deletes and makes it again on each pass. A tolerance that
  prevents this also misses a revocation shorter than it.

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
