---
status: accepted
date: 2026-12-04
decision-makers: [Emil]
consulted: [D-03, D-39, D-41, D-94, D-206, D-210, "#2107", "#2108", "ehos_contract's EhosContract.Inbox and EhosContract.Bus", "nats-server 2.15.3"]
---

# D-216 · A message a subscriber does not take after ten deliveries is parked in its environment, where a person sees it and delivers it again or drops it

*Accepted, 4 December 2026,* by Emil, under
[#2108](https://github.com/EmpoweredHouse/eh-os/issues/2108). Nothing of it is built.

Amends [D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md):
a durable consumer stops delivering a message after ten deliveries, and an environment's account
gains two streams of EHOS's own, in which the operator keeps what was parked. Keeps
[D-210](0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md)'s
wire format as it is.

## Context and problem statement

An application's inbox (`ehos_contract`'s `EhosContract.Inbox`) answers `:nack` when a message's
payload does not fit the fields its subscription declares, or when a policy raises. It rolls back,
logs the message's name and id and the kind of failure, and leaves the limit on deliveries to the
transport: "JetStream's `MaxDeliver` is what stops one that never succeeds". The application's
adapter, `ehos_bus`, then does not acknowledge, and JetStream delivers the message again after the
acknowledgement wait.

D-206 made each durable consumer with `max_deliver: -1`, an acknowledgement wait of 30 seconds and
at most 1,000 messages unacknowledged (`Ehos.Operator.Nats.Streams`), on streams kept by limits: 7
days and 64 MiB by default, the oldest discarded first. So a message that a subscriber can never
take is delivered every 30 seconds, about 20,000 times, and then leaves the stream with no trace.
Limits retention discards by age and size whatever a consumer has acknowledged. The fact is still
in the publisher's log ([D-03](../ADR.md#d-03), D-41), but only a reset of the publisher's whole
relay brings it back, and nothing tells a person to do that. A thousand such messages also stop the
consumer: JetStream delivers nothing more to it until one is acknowledged. For a business process,
an event of work done from which another application makes an invoice, this is an invoice nobody
makes and nobody knows about ([#2108](https://github.com/EmpoweredHouse/eh-os/issues/2108)).

[#2107](https://github.com/EmpoweredHouse/eh-os/issues/2107), decided apart, makes the operator
read each durable consumer's state and show waiting, redelivered and missed messages in the
environment's status, the console and `ehosctl`. It shows that a message fails; it does not keep
the message, nor stop it from blocking the others.

## Decision drivers

1. A message that a subscriber was granted is never lost without a person being told, by name and
   id ([D-41](0041-integration-events-publish-consumes-and-inbox.md), D-206's driver 4).
2. One message that fails does not stop the messages after it, and a subscriber does not stop its
   publisher or another subscriber (D-206's driver 5).
3. A failure that a fix or a short outage corrects needs no person: the message is taken once the
   subscriber works again.
4. A person who fixes the subscriber can have the message taken, without a reset of the
   publisher's relay, which every subscriber of the publisher would receive.
5. The governance plane never reaches NATS and holds no event's payload (D-206); events keep
   moving while it is down (P-7).
6. JetStream's own mechanisms, not a broker's work written by hand (D-206's driver 6).

## Considered options

1. **Park in the environment's account.** A durable consumer delivers a message at most ten times,
   further apart each time. JetStream then stops delivering it and publishes its advisory; a stream
   of EHOS's own keeps the advisory, and the operator copies the message into a parked stream. The
   console and `ehosctl` list what is parked; a person delivers it again to that consumer only, or
   drops it.
2. **Retry forever and never drop.** Keep `max_deliver: -1`, alert on a message delivered too many
   times, and keep streams by interest or with no limit, so that a message nobody acknowledged is
   never discarded.
3. **Retry forever, alert, and recover from the publisher's log.** Keep D-206 as it is, alert
   through #2107, and when a message leaves the stream unhandled, have a person reset the
   publisher's relay.
4. **Park in the subscriber's database.** After a number of deliveries the inbox writes the message
   into a table of its own, in the application's database, and acknowledges it; the application
   tells EHOS, and takes the message again when it is asked to.

## Decision outcome

Chosen: **park in the environment's account** (option 1), because it is JetStream's dead-letter
pattern, keeps the message on the bus that already holds it, needs no change of the application's
adapter or inbox, and gives a person both the list and the action from EHOS.

Option 2 cannot keep every message without giving up driver 2. A stream kept by interest with a
bound must discard new messages when it is full, which stops the publisher's relay; with no bound,
one failing subscriber fills the server's store, and every environment on it stops. Option 3 is
today's design with an alert: the message still blocks up to 1,000 others for 7 days, and the
reset delivers the publisher's whole log again to every subscriber, for one message of one. Option
4 keeps the message where the subscriber already keeps such data, without a size limit of NATS. But
EHOS cannot read an application's database, so the list and the action in the console need a new
path from EHOS to every application, and a change of `ehos_contract`, its migrations, `ehos_bus` and
D-210 to carry the number of deliveries.

### What changes

- **Deliveries.** The operator makes each durable consumer with `max_deliver: 10` and an
  acknowledgement wait that grows, JetStream's `backoff`: 30 seconds, then 1, 2, 5, 10 and 30
  minutes, 1, 2 and 4 hours. A message that a subscriber never takes is delivered ten times over
  about 12 hours, and is parked 4 hours after its tenth delivery: far inside a stream's 7 days, long
  enough for a fix to reach a running subscriber in a working day, and short enough that 1,000
  failing messages do not stop a consumer for days. A pass changes a consumer that already exists
  to these settings and to the filters below, as JetStream allows for these fields; it keeps the
  start it was made with, which JetStream does not let it change.
- **What JetStream does.** Checked against nats-server 2.15.3 (`server/consumer.go`): at the
  delivery after the last, the consumer takes the message out of its pending ones, moves its
  acknowledgement floor past it and publishes `$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.<stream>.<consumer>`
  with the stream's sequence and the number of deliveries (`hasMaxDeliveries`,
  `notifyDeliveryExceeded`). A `+TERM`, as the bus proxy sends for a message no proxy published, is
  taken as an acknowledgement and publishes `$JS.EVENT.ADVISORY.CONSUMER.MSG_TERMINATED.<stream>.<consumer>`
  with the reason after `+TERM` (`processTermLocked`). JetStream sends an advisory only when
  something in the account listens on its subject (`sendAdvisory`), so a stream must take them. The
  message itself stays in its stream, under the stream's limits, which do not look at
  acknowledgements.
- **Two streams of EHOS's own in each account.** The operator makes them as it makes the
  publishers' streams, under names an application cannot have, since an application's stream is
  named in lower case:
  - `EHOS_PARKING` takes both advisories, kept by limits up to 10,000 messages, the oldest
    discarded first; an advisory is about 300 bytes.
  - `EHOS_PARKED` takes the copies, on subjects `$EHOS.PARKED.<stream>.<consumer>`, kept with no
    maximum age, up to a publisher's stream's maximum size, and refuses new messages when full.

  The account's limits count both: two streams more, and the storage of one stream more and 4 MiB,
  in the sums D-206 states.
- **The operator's pass.** On each pass of the environment, after its streams and consumers, the
  operator reads `EHOS_PARKING` from the sequence it recorded in the environment's status. For each
  advisory it gets the message by its stream's sequence and publishes a copy into `EHOS_PARKED`,
  with the message's headers and the consumer, the deliveries and the time it was parked; then it
  records the next sequence. A message that its stream no longer holds is recorded as lost, with
  the consumer and the sequence. When `EHOS_PARKED` is full, the operator stops at that advisory and
  the environment's status says so; the advisories wait in `EHOS_PARKING`, and their messages in
  their streams, until a person delivers again or drops what is parked. Sequences that
  `EHOS_PARKING` discarded before the operator read them are a count of parked messages it never
  saw, in the status. So every loss on the way has a number and a place where a person reads it.
- **What a person sees.** The environment's status lists what is parked, for each subscribing
  application and engine consumer: the name, the message's id, when it was published and parked,
  and how many deliveries it had; never its payload. The status holds the 100 oldest and the count
  of all. The console's environment page and `ehosctl` show it, with the counts #2107 shows and
  through the same path, and an environment with parked messages is a warning where #2107 raises
  one. The reason it failed is in the subscriber's own log, where the inbox wrote it with the
  message's id ([D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)):
  the console links to the subscriber's logs found by that id, for a person who may read them.
- **Deliver again, or drop.** A person who may deploy the application in the environment
  (`ehos.application.deploy`) asks the console or `ehosctl` to deliver one parked message again, or
  all of one consumer's, or to drop them. The governance plane records the request in the audit
  record ([D-39](0039-audit-record-of-platform-decisions.md)) and writes it onto the environment's
  object, as it writes what is in force there; the operator does it on its next pass, removes it
  from `EHOS_PARKED`, and writes that it did. To deliver again, the operator publishes the copy, with
  its id, into the publisher's stream on `<name>.again.<consumer>`, a subject only that durable
  consumer takes: each durable consumer filters on its name and on that subject. Every other
  subscriber of the name gets nothing. A message delivered again that fails ten more times is
  parked again.
- **The bus proxy.** A fetch gives a message delivered again under its own name, so the adapter and
  the inbox see the message they saw before, with the same id and key; the wire of D-210 does not
  change. The proxy's NATS user keeps its rights: it may publish only on its application's approved
  names, never on a subject `again`, and acknowledge only its own consumers. The operator's user of
  the account may publish on `$EHOS.PARKED.>` and on the `again` subjects.
- **The application.** Nothing changes in `ehos_contract` or `ehos_bus`: the inbox still answers
  `:nack`, and the transport's limit stops it, as `EhosContract.Inbox` says. The inbox's row still
  drops a message it took before, so a message delivered again after it was taken is acknowledged
  and writes nothing.
- **When the volume is lost.** The parked streams go with it. As D-206 says for the publishers'
  streams, a person resets the publishers' relays; a message that still fails is parked again.

### Consequences

- Good, because a message that a subscriber never takes is listed by name and id in the console and
  `ehosctl` about half a day after its first delivery, and stays there until a person acts on it.
- Good, because a failing message stops blocking its consumer after ten deliveries, and only that
  consumer gets it again.
- Good, because a short outage of a subscriber costs nothing: the deliveries over 12 hours take
  the message once it works.
- Good, because the governance plane still holds no payload and no NATS key; it asks, and the
  operator does it.
- Bad, because a subscriber gets a parked message only when a person acts, where today it would get
  it on a later delivery within 7 days. Mitigation: a fix in a working day comes before the message
  is parked; after that, delivering again is one command.
- Bad, because up to 1,000 failing messages still stop a consumer, now for up to 12 hours instead of
  7 days. Mitigation: #2107 shows a consumer that waits on its unacknowledged messages.
- Bad, because a parked message keeps its payload on the server's disk with no maximum age, longer
  than D-206's 7 days. Mitigation: it stays until a person drops or delivers it, and the console
  never shows the payload.
- Bad, because each account holds two streams more, and the storage of one stream more, in the
  server's sum. Mitigation: at the defaults that is 68 MiB of an account's storage, and the sum is
  checked as it is now.
- Bad, because a message is parked only on the operator's pass, and only from the advisory. If both
  are missing, the message is lost as before; the count of advisories discarded unread says how
  many.
- Neutral: the order of messages, which the bus does not promise, is further from the publisher's:
  a message delivered again comes after later ones.

### Confirmation

- A test of the consumer's settings in `test/ehos/operator/nats/streams_test.exs`: ten deliveries,
  the back-off above, and the two filters; an existing consumer is changed to them.
- A test of the pass: an advisory read gives a copy in `EHOS_PARKED` and an entry in the status; a
  full `EHOS_PARKED` stops the pass at that advisory; a gap in `EHOS_PARKING` is counted; a message
  its stream lost is recorded as lost.
- A test of the proxy: a message on `<name>.again.<consumer>` is given under `<name>`, with its id.
- A cluster test in CI's Cluster job, against the chart's NATS server: a subscriber that answers
  `:nack` to one message gets the others; the message is parked after its tenth delivery, with
  delivery times shortened for the test; it shows in the environment's status; delivered again, it
  reaches that consumer only, and a second subscriber of the name does not get it again.
- Tests of the console and `ehosctl`: the list, and a request to deliver again or drop that is
  refused without `ehos.application.deploy` and recorded in the audit record when it is not.
- [FM-04](../TESTING.md#between-applications) and [FM-08](../TESTING.md#between-applications) still
  hold: the inbox takes each event once.

## Pros and cons of the options

### Park in the environment's account

- Good, because it is JetStream's own `MaxDeliver`, `backoff` and advisory, which the NATS
  documentation gives as the dead-letter pattern, and it keeps the message on the bus.
- Good, because nothing changes in the application, its adapter or the wire.
- Bad, because the operator does a broker's work for one case: it copies messages and delivers them
  again, with a stream it must keep in the account's sums.

### Retry forever and never drop

- Good, because a message is never given up while it waits.
- Bad, because the only bound that keeps it is to refuse new messages, which stops the publisher,
  and with no bound one subscriber fills the store of every environment on the server.
- Bad, because a failing message still blocks the 1,000 after it.

### Retry forever, alert, and recover from the publisher's log

- Good, because it needs nothing but #2107.
- Bad, because the message blocks its consumer for 7 days, and the reset sends every message of
  the publisher to every subscriber, which the inboxes then drop, for one message of one.

### Park in the subscriber's database

- Good, because the message stays with the application that was granted it, in a database with
  backups and no limit of NATS.
- Bad, because EHOS cannot read it, so the console's list and action need a path from EHOS into
  every application.
- Bad, because it changes `ehos_contract`, every application's migrations, `ehos_bus` and the wire
  of D-210, which must carry the number of deliveries.

## More information

Decided under [#2108](https://github.com/EmpoweredHouse/eh-os/issues/2108). What shows a
consumer's state is [#2107](https://github.com/EmpoweredHouse/eh-os/issues/2107)'s, and this record
uses it.

- nats-server 2.15.3, `server/consumer.go`: `hasMaxDeliveries`, `notifyDeliveryExceeded`,
  `processTermLocked`, `sendAdvisory`, and the fields `updateConfig` refuses to change;
  `server/jetstream_test.go` makes a stream on `$JS.EVENT.>`.
- NATS: [consumers](https://docs.nats.io/nats-concepts/jetstream/consumers) (`MaxDeliver`,
  `BackOff`) and [monitoring JetStream](https://docs.nats.io/running-a-nats-service/nats_admin/monitoring/monitoring_jetstream)
  (advisories).
- `ehos_contract`: [`EhosContract.Inbox`](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/lib/ehos_contract/inbox.ex)
  and [`EhosContract.Bus`](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/lib/ehos_contract/bus.ex).
- Revisit when an application needs a message never given up (then option 4, with the path from
  EHOS into the application), when ten deliveries over 12 hours prove too few or too many, or when
  the bus keeps more than one server's streams.
