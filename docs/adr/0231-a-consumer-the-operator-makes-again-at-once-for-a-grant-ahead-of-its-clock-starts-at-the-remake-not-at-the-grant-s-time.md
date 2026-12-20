---
status: accepted
date: 2026-12-14
decision-makers: [Emil]
consulted: []
---

# D-231 · A consumer the operator makes again at once for a grant ahead of its clock starts at the remake, not at the grant's time

## In short

When a person revokes a subscription and gives it again, EHOS replaces the subscriber's queue. If
the clock of the governance plane is ahead, the new grant seems to start in the future. If the old
queue is still there, EHOS replaces it at once. An earlier decision says that the subscriber then
misses the events up to that future start. A test in a real cluster shows that the new queue gets
every event published after it is made. This record corrects the earlier decision for that case.
It also says what the subscriber still loses, and that the loss is larger when EHOS deleted the
old queue during the revocation.

## Context and problem statement

[D-228](0228-a-grant-takes-a-new-time-later-than-its-last-whenever-its-version-in-force-may-have-broken-it-and-the-operator-makes-again-at-once-a-consumer-whose-new-grant-is-ahead-of-its-clock.md),
item 5, has the operator make again at once a durable consumer that an earlier grant made, when
the new grant's time is more than 1 minute ahead of the operator's clock. The operator purges the
consumer's parked copies and makes it with `opt_start_time` set to the grant's time. D-228 accepted
a consequence of that: "If the governance plane's clock is wrong, the subscriber misses what was
published between the real grant and that time."

The cluster test of D-228 showed that this consequence is wrong for the consumer made again
([#2475](https://github.com/EmpoweredHouse/eh-os/issues/2475), comment of 14 December 2026; the
test corrected in [#2503](https://github.com/EmpoweredHouse/eh-os/pull/2503), commit 28836bd79).
NATS reads a consumer's start time when it makes the consumer, to choose the first message: the
first one the stream took at or after that time. A time ahead of every message chooses the next
message published. NATS does not hold back a later message whose time is before the start time.
So the consumer made again gets every message published after the remake, and nothing published
before it.

The remake runs only while the old consumer is in place. A pass that lists the stream during the
revocation deletes the consumer, since no grant names it
([`streams.ex`](../../lib/ehos/operator/nats/streams.ex), `stream_pruned`). A new grant ahead whose
consumer is not in place is refused and not made, as D-228 says, until the operator's clock is
within 1 minute of the grant. So the remake covers a revocation and a new grant that both fall
between two passes that list the stream: two passes of the environment, about 30 seconds apart,
or more while the operator does not run, or its passes do not list the stream because NATS is
slow or does not answer.
In the other case D-228's consequence is about right: the subscriber loses close to the whole
skew.

D-228 is accepted, so its text stays, and this record corrects it.

## Decision drivers

- A subscriber gets only events published while its grant was in force
  ([D-41](0041-integration-events-publish-consumes-and-inbox.md)): none from the revocation.
- A record says what EHOS does: a consequence that does not happen misleads a person who decides
  how urgently to make the clocks agree.
- The operator cannot place the real grant on the NATS server's clock while the clocks disagree.

## Considered options

1. **Keep the remake at the grant's time, and correct D-228's consequence.**
2. **Start the remade consumer at the operator's own clock, less a margin**, so that it also gets
   what was published between the grant and the remake.
3. **Start the remade consumer at the time the API server gave the write that carried the new
   grant**, which comes after the grant and does not depend on the governance plane's clock.

## Decision outcome

Chosen option: **"Keep the remake at the grant's time, and correct D-228's consequence"**, because
the remade consumer gets nothing from the revocation, and either other start can reach back into a
revocation that, in this case, is shorter than a pass.

1. **The operator keeps D-228, item 5, as it is.** It makes a consumer again at once, starting at
   the grant's time, when that time is more than 1 minute ahead of its clock and the consumer's
   metadata names an earlier time. The pass's result still says that the time is ahead.
2. **The consumer made again starts at the remake**, when the grant's time is ahead of the NATS
   server's clock too. It gets every message published after it is made, and none published
   before. A copy the operator parks for it is of a message after the remake. A person's request
   to deliver such a copy again waits while the time is ahead, because parking does not know the
   grant yet.
3. **The subscriber loses, in this case**:
   - what was published between the real grant and the remake that it did not fetch from the old
     consumer before the remake;
   - what the old consumer held and the subscriber had not acknowledged, and its parked copies,
     which the remake purges, as for any later grant.

   That replaces D-228's consequence for a consumer made again, which said the subscriber misses
   what was published up to the grant's time. For a consumer not in place, D-228's consequence
   holds.

This amends D-228's consequences. Its decision outcome holds as written.

### Consequences

- Good, because the record says what NATS does: a subscriber whose old consumer was in place gets
  the events of the time ahead, which D-228 said were lost.
- Good, because nothing changes in how the operator decides, the CRD or the spec.
- Bad, because the subscriber still loses the events between the grant and the remake that it did
  not fetch, about one pass, longer while the operator does not run or NATS does not answer. A
  consumer of a grant that is not ahead gets them. Mitigation: the pass's result says that the
  time is ahead until real time is within 1 minute of it.
- Bad, because when a pass saw the revocation, the old consumer is gone, and a new grant ahead
  makes no consumer until the operator's clock is within 1 minute of the grant. The subscriber
  loses what was published from the real grant until then: close to the whole skew. A remake whose
  delete succeeds and whose create fails ends in the same place. Mitigation: the refusal shows the
  clocks.
- Bad, because a request to deliver a parked copy of the consumer made again waits until the time
  is no longer ahead ([#2529](https://github.com/EmpoweredHouse/eh-os/issues/2529) asks parking to
  read a time ahead).
- Bad, because while the time is ahead, every message after the remake comes before the grant's
  time. If a pass does not know when NATS made the consumer, parking takes a message the subscriber
  failed too many times for one of the earlier grant, and drops it without counting it as lost
  ([#2531](https://github.com/EmpoweredHouse/eh-os/issues/2531)).
- Bad, because the start depends on how NATS chooses a consumer's first message. If a release of
  NATS held back messages before the start time, the consumer would get nothing until the clocks
  reach the grant's time. Mitigation: the cluster test fails then.
- Bad, because, unverified, NATS may choose the start again when it recovers a consumer after a
  restart or a change of leader, if the consumer has delivered nothing. A start still in the
  future would then skip what was published since the remake. The source of nats-server's consumer
  recovery for the version the chart pins, or a cluster test that restarts NATS between the remake
  and a publish, would settle it ([#2530](https://github.com/EmpoweredHouse/eh-os/issues/2530)).

  *Note, 18 December 2026 ([#2530](https://github.com/EmpoweredHouse/eh-os/issues/2530)):* NATS
  keeps the start. nats-server 2.15.3, which the chart pins, writes the starting sequence into
  the state file of a consumer of one replica when it makes the consumer (`selectStartingSeqNo`,
  `SetStarting`), and reads that file when it recovers the consumer instead of choosing again
  (`HasState`, `readStoredState`). `test/cluster/nats_recovery_test.exs` restarts the server after
  a remake for a grant 40 minutes ahead, and the consumer keeps what was published after the
  remake. The file is written without fsync: a node that loses power before it reaches the disk
  loses it, and NATS then chooses the start again from the time ahead. The consumer's
  configuration is written the same way, so on a single server the consumer itself can be lost,
  and a grant ahead makes it again only once the operator's clock is within 1 minute of it.
- Neutral: the start is decided on the NATS server's clock, and "ahead" on the operator's. If only
  the operator's clock is behind, the grant's time is in NATS's past, and the consumer starts at
  the real grant and loses nothing. If the NATS server's clock is ahead of the governance plane's,
  the consumer gets the messages of that skew from before the grant, as D-226 already accepts.
- Neutral: before the remake, the subscriber can still fetch from the old consumer, the
  revocation's messages included. That is D-226's own limit, which the remake ends.

### Confirmation

- `test/cluster/nats_streams_test.exs`, "a consumer whose new grant is ahead of the operator's
  clock is made again at once, and gets nothing published before that":
  - the consumer made again for a grant 10 minutes ahead starts `by_start_time` at the grant's
    time, which fails if the operator starts it anywhere else;
  - it holds no message published before the remake, which fails if it starts at every message or
    minutes back;
  - it holds the three published after it, which fails if NATS holds back messages before the
    start time.
- `test/ehos/operator/nats/streams_test.exs`: the tests of D-228, item 5, which make the consumer
  with `opt_start_time` set to the grant's time.
- No test publishes between the grant and the remake: the loss in item 3 follows from where the
  consumer starts, which the cluster test shows.

## Pros and cons of the options

### Keep the remake at the grant's time, and correct the consequence

- Good, because no message from the revocation reaches the subscriber from the remade consumer.
- Good, because the code and its tests already hold it.
- Bad, because the events between the grant and the remake that the subscriber did not fetch are
  lost.

### Start the remade consumer at the operator's own clock, less a margin

- Good, because the consumer would also get what was published between the grant and the remake,
  when the margin covers the pass.
- Bad, because the remake runs only when no pass listed the stream during the revocation, often
  a revocation shorter than a pass. A margin long enough to cover the pass covers at least part of
  the revocation, and gives the subscriber its events, against D-41.
- Bad, because the operator's clock is not the NATS server's either.

### Start the remade consumer at the API server's time of the write

- Good, because the API server writes the time of each write to an object, after the grant, and it
  does not depend on the governance plane's clock.
- Bad, because it saves at most the time between that write and the remake, about one pass.
- Bad, because it swaps one unaligned clock for another: if the NATS server's clock is ahead of
  the API server's, the start reaches back into a revocation shorter than the skew. If the API
  server's clock is ahead, the start moves later, and the subscriber loses more.

## More information

Decided under [#2475](https://github.com/EmpoweredHouse/eh-os/issues/2475), whose comment of 14
December 2026 holds what the cluster test showed. The test is in
[#2503](https://github.com/EmpoweredHouse/eh-os/pull/2503).

### Red team

A red team and a blue team read the first draft, one round. The blue team conceded the findings
but one. What changed, on the user's go:

- The draft stated the corrected loss in general. The remake runs only while the old consumer is
  in place, a revocation shorter than a pass; otherwise the subscriber loses close to the whole
  skew. The record is narrowed to that case, and the other case and a failed remake are
  consequences.
- The loss now names what the subscriber had not fetched or acknowledged, and the parked copies.
- Parked copies of the consumer made again cannot be delivered again while the time is ahead: a
  consequence, and a follow-up for parking.
- The cluster test read only what was pending, so a remake at another start passed too: it now
  asserts the deliver policy and the start time.
- A consumer recovered by NATS after a restart may choose its start again: unverified, accepted as
  a risk with a follow-up.
- The API server's time of the write is weighed as an option. The blue team's defence of the
  revisit clause held: a server time in NATS's answers would place the operator against NATS, not
  the governance plane.
- The condition on NATS's clock, and the old consumer before the remake, are stated.

Revisit if the operator gets a way to read the NATS server's clock against the governance
plane's, which would let it start a remade consumer at the real grant.
