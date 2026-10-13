---
status: accepted
date: 2026-10-13
decision-makers: [Emil]
consulted: [D-93, D-94, #464]
---

# D-97 · The API follows logs as server-sent events, each tail checked again every fifteen seconds and ended after an hour

## Context and problem statement

[D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)
has people read an application's logs through EHOS, `ehosctl logs --follow` among them, and
[D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)
names the store's live tail, `/select/logsql/tail`: plain chunked HTTP, narrowed by the same tenant
headers and `extra_stream_filters` as a query. The console follows a tail inside its LiveView.
`/api/v1` needs a way to hand the same new lines to a client outside the cluster, and `ehosctl`
(ehos-tools, Stage 15's step 5) will rely on that format. Changing it later means changing a
released client, so it is recorded before its code.

Following is a read held open over time, unlike any read the API has had so far. Two rules for
reading carry over to it. A refusal and an accepted read are recorded (`telemetry.read`, D-93; FM-21
in [TESTING.md](../TESTING.md#authority)). A revoked grant stops taking effect within its bound
(FM-20): for a single read the next call is refused, but a tail that lasts an hour has no next call.

## Decision drivers

- A revoked binding ends a tail already running, within a bound EHOS states.
- One follow is one audit record, not one per few seconds.
- A standard format that a client library and a proxy already know, with heartbeats and resuming
  after a dropped connection.
- Work held per tail on the governance plane is bounded: in time, in count per principal, and in
  what is buffered.

## Considered options

1. Server-sent events (`text/event-stream`), one long response per tail.
2. Long poll: a `GET` with an `after` cursor and a wait of up to 25 seconds, the same JSON as a
   single read.
3. Newline-delimited JSON, the store's chunked tail passed on nearly as it is.

## Decision outcome

Chosen option: **"Server-sent events"**, the user's choice on 13 October 2026 (#464), with the
bounds below, which the user accepted the same day. It wins because one follow is one request and
one audit record. The format names its own heartbeats and its resuming point, and the governance
plane can check the binding again between events.

- **The route.** `GET /api/v1/applications/:name/environments/:environment/logs/tail`, and
  `GET /api/v1/platform/logs/tail` for EHOS's own. They take the same filters as a single read except
  `limit` and `after`, and answer `text/event-stream`. A refusal before the stream starts is the
  API's usual JSON refusal with its status (403, 404, 422, 503 `unavailable`).
- **The events.**
  - `event: line`: `data` is one line as the single read returns it, and `id` is its `_time`.
  - A comment line (`: keep-alive`) every fifteen seconds without a line.
  - `event: end` ends the tail, with `data` saying why: `refused` when the binding is gone,
    `expired` after an hour, `unavailable` when the store stops answering.
- **Resuming.** A client that reconnects with `Last-Event-ID` gets the lines after that time,
  through the store's `start_offset`, at most five minutes back.
- **Checked again.** Every fifteen seconds, with the heartbeat, `Ehos.Telemetry` asks
  `Ehos.Authority` again. A binding removed ends the tail within fifteen seconds: this is FM-20's
  bound for a tail.
- **Bounded.**
  - A tail lasts at most an hour, and a principal holds at most three at once; a fourth is refused
    `429`.
  - A line over the single read's byte limit is cut, as it is there.
  - A client too slow to take lines is disconnected rather than buffered for.
- **Recorded.** One `telemetry.read` when the tail starts, with its scope and filters and
  `"follow": true`. Each refusal is recorded too, the one that ends a running tail included.

### Consequences

- Good, because a follow costs one audit row and one rate-limit hit, however long it runs.
- Good, because Req (`into:`) and every browser read the format, and Traefik passes it unbuffered.
- Good, because the stream says why it ended, so `ehosctl` can tell a revoked binding from a dropped
  connection, and reconnect only after the second.
- Bad, because the governance plane holds a connection to the client and one to the store for every
  tail. Mitigated by the three-per-principal cap and the hour's end. A server with many followers
  would need a cap per installation, which this record does not set.
- Bad, because a proxy in front of EHOS that buffers responses holds the events back. Mitigated by
  the heartbeat, which keeps it from timing out, and by a note in
  [INSTALLING.md](../INSTALLING.md) for proxies that buffer.
- Bad, because a binding removed is noticed only within fifteen seconds, not at once. The single
  read has no such window.
- Neutral: the console does not use this route. Its LiveView holds the store's tail itself, with the
  same checks.

### Confirmation

- A controller test: the tail answers `text/event-stream`, its events are `line` with `id`, and the
  heartbeat comment comes when no line does.
- A controller test of FM-20 for a tail: the binding removed mid-tail ends it with `event: end` and
  `refused`, recorded as a refusal.
- A unit test: the store's tail request carries the tenant's headers and the checked scope's filter,
  whatever the filters (D-94's request-builder test, extended to the tail).
- Tests for a fourth tail refused `429`, a tail ended after its hour (with the hour shortened in the
  test), and `Last-Event-ID` resuming after its time.
- On the cluster (Stage 15's step 4): a person bound on one application follows its tail and sees a
  line written after it started, and is refused another application's tail.

## Pros and cons of the options

### Server-sent events

- Good, because a follow is one request: one audit record, one rate-limit hit.
- Good, because heartbeats, event ids and resuming are part of the format.
- Bad, because the governance plane holds a connection per tail, and some proxies buffer it.

### Long poll

- Good, because each request is a single read, stateless, with the same JSON and cursor, and every
  proxy passes it.
- Good, because a removed binding is refused at the next poll, with no window beyond the poll's.
- Bad, because each poll is a `telemetry.read`: a person following for an hour leaves over a hundred
  audit rows, and counts against the API's 600 requests a minute.
- Bad, because a line arrives up to a poll's wait late, or the store is asked often.

### Newline-delimited JSON

- Good, because it is the store's tail passed on, with the least work on the server.
- Bad, because it has no heartbeat, no event id and no way to say why it ended: a client cannot
  tell a refusal from a dropped connection, or resume.
- Bad, because a client and a proxy must be told it is a stream; nothing standard says so.

## Clarification, 13 October 2026 (#464)

The user decided, on the review of the tail's code, that **an API tail ends with the credential
that opened it**. An API credential lasts ten minutes (D-33), and a tail held for an hour would
let a credential read on for fifty minutes after it expired: a leaked one, for instance. So an API
tail ends at the credential's expiry with `event: end`, `data: credential_expired`, distinct from
`expired`, the hour's end; a client renews its credential and reconnects with `Last-Event-ID`,
losing no line. The console's tails, held by a signed-in session and checked every 15 seconds,
keep the hour. The confirmation adds a test that a tail ends at its credential's expiry with that
reason.

## More information

Decided under [#464](https://github.com/EmpoweredHouse/eh-os/issues/464). The store's tail is
described in [VictoriaLogs' querying documentation](https://docs.victoriametrics.com/victorialogs/querying/)
(`start_offset`, `offset`, `refresh_interval`).

Revisit if an installation has more followers than three per principal makes room for, or if
`ehosctl` needs to follow several environments at once.
