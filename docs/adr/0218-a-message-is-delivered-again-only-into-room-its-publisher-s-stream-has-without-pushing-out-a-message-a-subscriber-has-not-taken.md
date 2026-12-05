---
status: accepted
date: 2026-12-05
decision-makers: [Emil]
consulted: [D-206, D-210, D-216, "#2107", "#2144", "nats-server 2.15.3"]
---

# D-218 · A message is delivered again only into room its publisher's stream has, without pushing out a message a subscriber has not taken

*Accepted, 5 December 2026,* by Emil, under
[#2144](https://github.com/EmpoweredHouse/eh-os/issues/2144).

Amends [D-216](0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md):
what the operator checks before it delivers a parked message again.

## Context and problem statement

D-216 delivers a parked message again by publishing a copy into its publisher's stream, on
`<name>.again.<consumer>`, a subject only that durable consumer takes. The publisher's stream is
kept by limits ([D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)):
7 days and 64 MiB by default, the oldest message discarded first. A copy delivered again takes room
there like any message, so it can push out the oldest messages of the stream, also ones that other
subscribers of that publisher have not taken yet.

The amount is not small. `EHOS_PARKED` holds up to one publisher's stream's size, and a person who
may deploy one subscriber in the environment (`ehos.application.deploy`) can deliver again every
message parked for it, 100 a pass, a pass every 30 seconds. A stream's worth of parked messages
delivered again writes up to that stream's size into it: every message the other subscribers had
not taken would go. Before D-216, no subscriber's action wrote into its publisher's stream, and
D-206's driver 5 says that a subscriber does not stop its publisher or another subscriber.

The review of [#2126](https://github.com/EmpoweredHouse/eh-os/pull/2126) found it.

## Decision drivers

1. One subscriber's request never costs another subscriber a message it has not taken (D-206's
   driver 5).
2. A person who fixed a subscriber can still have its parked messages taken, also when the
   publisher is busy and its stream is at its size limit, which is its usual state.
3. A request that waits says why, where the person reads the request.
4. No change of the application's adapter, the inbox, or
   [D-210](0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md)'s
   wire, as D-216 keeps them.
5. The account's storage and consumers stay within the sums D-206 and D-216 state.

## Considered options

1. **Deliver again into room that every consumer has taken.** Before a request's copies are
   published, the operator reads the publisher's stream and each of its durable consumers. The
   copies may take the stream's free room, and the room of the oldest messages that every durable
   consumer of the stream has acknowledged. The rest of the request waits for a later pass, and the
   status says why.
2. **Deliver again into free room only.** The operator publishes a request's copies only while the
   stream's maximum bytes less its bytes holds them; otherwise the request waits, and the status
   says why.
3. **Deliver again from a stream of the subscriber's own.** The operator publishes a copy into a
   stream of EHOS's own in the account (`EHOS_AGAIN`, on `$EHOS.AGAIN.<stream>.<consumer>`), with a
   second durable consumer for each subscriber that takes only its own subject. The bus proxy
   fetches from both durable consumers of a fetch, and acknowledges each message to the one it came
   from.
4. **Keep D-216 as it is, with a bound.** The operator delivers again at most a share of the
   publisher's stream's size in a window, such as an eighth of it in an hour, and the console warns
   that delivering again can push out other subscribers' messages.

## Decision outcome

Chosen option: **"Deliver again into room that every consumer has taken"** (option 1), because it
keeps D-216's mechanism, changes nothing outside the operator's pass and the status, and holds back
only what would cost another subscriber a message: a stream at its size limit still takes copies as
fast as its subscribers take what it holds.

Option 2 fails driver 2: a busy publisher's stream sits at its size limit, so it has no free room,
and a request would wait until its traffic stopped. Option 3 meets drivers 1 to 3 best: it isolates
a subscriber completely, and the copies take room only in storage that parking already counts. But
it doubles the durable consumers of the account, which counts against the account's limit of
consumers (driver 5), and it changes the bus proxy's fetch and acknowledgement and the parking pass,
which must take the advisories of the second consumer. Option 4 only slows the harm.

### What changes

- **The check.** Before it publishes a request's copies, the operator reads the publisher's stream
  (its bytes, its maximum bytes, its messages, its first sequence) and the acknowledgement floor of
  each of its durable consumers. The room is half of two amounts together: the free bytes, and the
  bytes of the messages from the first sequence up to the lowest acknowledgement floor, estimated
  from the stream's average message size. The other half is kept back as a margin, for the estimate
  and for what the publisher writes after the read. A copy is published only while its size fits
  what is left.
- **A request that does not fit.** It waits for a later pass, as a request does when NATS does not
  answer. The status records each waiting request with the reason, and the console and `ehosctl`
  show it beside the request.
- **A consumer that takes nothing.** Its acknowledgement floor holds the room at the free bytes
  alone. [#2107](https://github.com/EmpoweredHouse/eh-os/issues/2107)'s alerts already show such a
  consumer as stuck or at risk.

### Consequences

- Good, because a request to deliver again does not push out a message that a subscriber of the
  publisher has not acknowledged, within the margin of the estimate.
- Good, because the bus proxy, the adapter, the inbox and D-210 do not change.
- Bad, because a request can wait while another subscriber of the publisher is behind. Mitigation:
  the status says so, and #2107's alerts name the subscriber that is behind.
- Bad, because the room is an estimate from the average message size. A stream whose acknowledged
  oldest messages are smaller than half its average can still lose a message. Mitigation: the margin
  of half the room, and at most 100 copies a pass.
- Good, because the check needs no request to NATS beyond the pass's own: the operator reads each
  durable consumer and its stream on every pass already, to report how it takes its messages.

### Confirmation

- A test of the pass in `test/ehos/operator/nats/streams_test.exs`: a stream at its size limit whose
  consumers have acknowledged its oldest messages takes the copies; one whose slowest consumer has
  acknowledged nothing takes only what its free bytes hold; a request that does not fit waits, and
  the status gives the reason.
- A cluster test in CI's Cluster job, in `test/cluster/parked_messages_test.exs`: a publisher's
  stream at its limit with a second subscriber behind; delivering again to the first subscriber
  waits, and leaves the second subscriber's messages in the stream, until the second subscriber
  takes them.

## Pros and cons of the options

### Deliver again into room that every consumer has taken

- Good, because it holds back only what would cost another subscriber a message.
- Good, because the change is in the operator's pass and the status alone.
- Bad, because the room is an estimate, and a request can wait on another subscriber.

### Deliver again into free room only

- Good, because the check is exact and cheap: one read of the stream.
- Bad, because a busy publisher's stream has no free room, so delivering again waits for its traffic
  to stop.

### Deliver again from a stream of the subscriber's own

- Good, because a copy never takes room in a stream another subscriber reads.
- Good, because the copies take room only in storage that parking counts.
- Bad, because it doubles the durable consumers of the account, and changes the bus proxy's fetch
  and acknowledgement, and the parking pass.

### Keep D-216 as it is, with a bound

- Good, because it is the smallest change.
- Bad, because it only slows the loss of other subscribers' messages; it does not stop it.

## More information

Decided under [#2144](https://github.com/EmpoweredHouse/eh-os/issues/2144). Revisit when the
account's limit of consumers is no longer a constraint, or when a stream's messages vary in size so
much that the estimate fails: option 3 then costs less than it does now.
