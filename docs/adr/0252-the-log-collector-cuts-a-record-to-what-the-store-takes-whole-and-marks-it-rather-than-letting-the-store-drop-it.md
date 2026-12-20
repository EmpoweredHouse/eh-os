---
status: accepted
date: 2026-12-17
decision-makers: [Emil]
consulted: [D-93, D-238, D-246, the comments on #2605, the red team of this record]
---

# D-252 · The log collector cuts a record to what the store takes whole, and marks it, rather than letting the store drop it

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
a stored line can differ from what its workload wrote, and then says so. Closes the risk
[D-238](0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)
accepted until #2605 was fixed: a record that grows past the batch limit inside the collector.

## In short

The log store refuses a whole line that has a long field name, too many fields or a very large
size. It only notes this in its own log, so the line disappears and nobody is told. A line with
deep nesting can also take all the memory of the program that collects the lines. After this
decision, the collector cuts such a line before it sends it. It drops the names that are too long
and the fields past a limit, and it shortens long values. The stored line then carries a field that
says it was cut. The line is kept, and a person who reads it knows that it is not complete.

## Context and problem statement

Issue #2605 found that a record growing past the exporters' batch limit of 4 MiB is dropped inside the
collector, counted nowhere. Reading the pinned versions (collector contrib v0.162.0, VictoriaLogs
v1.53.0; the facts and their sources are on #2605) showed that the store's limits are tighter, and
that the batch limit is not the first one a record meets:

- **The store drops a whole entry past three limits.** `lib/logstorage/log_rows.go`,
  `MustAddInsertRow`: an entry with a field name over 128 bytes is ignored; an entry whose
  estimated JSON length (names and values, raw) passes 2 MiB is ignored; both log a throttled
  warning and count nothing. An entry with more than `-insert.maxFieldsPerLine` fields (1000 by
  default; the chart sets none) is dropped and counted in `vl_rows_dropped_total`, which nothing in
  EHOS reads. A JSON line flattened ten levels deep joins its keys with dots: eleven keys of ten
  characters pass 128 bytes.
- **The batch counts more than the record.** `queuebatch/logs_batch.go`, `extractLogs`: a record's
  room is `max_size` less its resource's and scope's sizes, which a workload sets over OTLP.
- **`flatten` is quadratic.** `func_flatten.go` writes each leaf's key as its parent's key and its
  own, so a parent's key is copied once per leaf below it, in one statement, before
  `memory_limiter` can act. Measured with the collector's own statements: a line of 200 KB, one key
  of 20 000 characters above 20 000 leaves, held the collector at 450 MiB and over with nothing out
  after 90 seconds.
- **OTTL has the means to bound a record** (`truncate_all`, `limit`, `Substring`, `Len`,
  `keep_keys`, `delete_matching_keys`), but no measure of a record's encoded size, and its regular
  expressions count characters, not bytes.

So the question is what the collector does with a record the store would drop whole, and how it
keeps the memory one record takes linear in its size.

## Decision drivers

- **No line disappears without a trace** (D-93, D-238): what the store would drop quietly, the
  collector must handle where it shows.
- **A stored line is evidence**: where it differs from what was written, it says so; a reader must
  never take a cut line for the whole one.
- **One record cannot take the collector's memory**: the memory a record takes grows linearly with
  it.
- **Nothing new to run**: the pinned image and the chart's one configuration file (D-246).
- **Credentials are dropped first**: bounding changes nothing about what the redaction removes.

## Considered options

1. Cut a record to the store's limits in the collector, and mark it.
2. Drop a record past the store's limits in the collector, and count it.
3. Raise the store's limits.
4. Leave a large JSON line as text, unparsed.

## Decision outcome

Chosen option: **1, cut and mark**, the user's choice on 17 December 2026: a line is kept, and its
mark tells its reader that it is not whole. Option 2 keeps every stored line whole, but of a long
line leaves only a count; options 3 and 4 do not work (below).

What the collector does, in both collectors, in `deploy/charts/ehos/files/telemetry/collector.yaml`:

- **It flattens one level at a time**, ten times, in place of `flatten(attributes, depth=10)`.
  Before each level and after the last it drops every empty key (#454), the fields past the limit,
  and then every key the store would refuse. Each level then copies a key at most once per child,
  so memory grows linearly with the record. The same 200 KB line now leaves the collector at
  85 MiB; five lines of 1 MiB, each a key of 120 characters above 100 000 leaves, take about
  4 seconds at half a core, the collector's start included. Time is not linear: see the
  consequences.
- **A key is too long** past 128 characters, past 42 with a character outside ASCII (3 bytes each
  at most), or past 32 with one outside the Basic Multilingual Plane (4 bytes). So every key kept is
  128 bytes or less. The pattern runs after the limit on fields, so it sees at most 500 keys, it
  stops by a key's 129th character, where `^.{129}` matches, so a key of 3 MB costs 0.01 seconds.
- **A record keeps at most 500 fields**; `message`, `msg`, `log.level`, `level`, `log.iostream` and
  `log.file.path` are kept first, the rest at random (`limit`).
- **Its body is cut to 1 MiB**, and emptied when it is not text (bytes or a list over OTLP).
  `file_log` flushes a line past 1 MiB in pieces; each piece of 1 MiB or more is marked.
- **Each value is cut to 32 KiB**, ending in `[cut]`. Past 512 KiB of fields in all, measured as
  JSON once after that cut, each value is cut to 1 KiB, and past that again only the level, the
  stream and the file are kept. A record the measure fails on, for a double that is NaN or
  infinite, is cut to 1 KiB a value and marked; a resource or a scope it fails on keeps its 1 KiB
  cut, which bounds it, and its mark.
- **The resource keeps 64 fields and the scope 32**, each value cut to 1 KiB, and 128 KiB and
  64 KiB in all; the resource keeps the collector's own names first.
- **A cut record carries `ehos.truncated: true`**, and a cut resource or scope
  `ehos.truncated_resource: true` on the resource, so on each of its records. A workload cannot set
  either: the collector deletes its own names from what a workload sends before it sets them.
- **A span** sent to the destination gets the same bounds on keys, fields and values, and no mark
  on the span; its resource and scope get theirs, and their mark.

With these bounds a record holds at most 1 MiB of body, 512 KiB of fields, and 192 KiB of resource
and scope, under the store's 2 MiB and the batch's 4 MiB, and about 600 fields with those the
collector and the store add, under 1000.

### Consequences

- Good, because the store no longer drops an ordinary line for a long field name, too many fields
  or its size; the line is kept, and a query of the store for `ehos.truncated:true` or
  `ehos.truncated_resource:true` finds every one that was cut.
- Good, because one record no longer takes the collector's memory: the memory it takes is linear in
  it.
- Good, because the risk D-238 accepted until #2605 is gone: a record no longer grows past the
  batch limit inside the collector.
- Bad, because a stored line is not what its workload wrote, and the mark says only that something
  was cut, not what. A record past 500 fields keeps a random 500, which differ if the line is read
  again; a line past 512 KiB of fields after the second cut keeps its body, level and stream
  alone. Mitigation: the limits are far above what EHOS and the application template write.
- Bad, because nobody is told that a line was cut: the mark is among a line's fields in EHOS's API
  and `ehosctl logs --json`, not in the console, and EHOS offers no search by it, only the store does (#2719), and the operator
  counts no cut. That is the option the user chose over a count.
- Bad, because a key with a character outside ASCII is dropped past 42 characters, though it may be
  under 128 bytes: a regular expression cannot count bytes. A flattened path in Polish of more than
  42 characters is dropped and the line marked.
- Bad, because the configuration grows to about 165 KB, with 50 levels of flattening, each matching
  a pattern of about 2 KB against at most 500 keys. An ordinary line of 12 fields costs about
  0.13 ms of CPU against 0.05 ms before, about 4 % of a core for each 1000 lines a second; the
  collector's memory at rest rises from about 46 MiB to about 110 MiB, near its request. Both are
  measured locally; #952 weighs them against the collector's resources.
- Bad, because the time one record takes is still quadratic in the width of one level: a list or
  an object with very many entries is spread one key at a time, with a lookup per key. This
  decision halves that time, and a line of 1 MiB built for it still holds the applications'
  collector for minutes, while the other workloads' lines on the node wait: #2717.
- Bad, because a workload can still lose its own line whole, unmarked, on purpose: nesting past
  twenty levels in a record, or ten in a resource or a scope, is not flattened by the collector but
  is by the store, whose names then pass its limits; a resource lost this way takes each of its
  records. Only the workload's own lines are lost. #2657 has the operator read the store's count of
  what it refuses. A credential nested that deep is not redacted, as before.
- Bad, because a line past 1 MiB is still stored in pieces, of which the last is not marked, each
  unparsed with its raw text and so its credentials: #2655.
- Bad, because a stored line of more than 1 MiB, which these bounds allow, ends a person's follow of
  the logs: #2656.

### Confirmation

- `deploy/charts/ehos/tests/telemetry_test.yaml`, "bounds every record below the store's limits,
  and marks what it cut" and "bounds EHOS's own records as an application's": no flatten of more
  than one level, the key pattern before each level, the limits, the body, the values, the resource,
  the scope and the marks. Both fail on the configuration before this record.
- `test/cluster/telemetry_test.exs`, "a line past what the store takes is cut, kept, and says it was
  cut": a line with a key of 130 bytes beside a few fields reaches the applications' store marked,
  without the key and with the others; a line of 1200 fields keeps fewer than 500; a value of
  40 000 bytes is cut to 32 KiB. Before this record the store ignored the first two lines whole.
- The same file's redaction test still passes, and its line, within the limits, carries no mark.
- What only a local run shows, recorded on #2605: OTLP bodies, resource and scope, the second cut,
  a double that is NaN, keys outside ASCII and of 3 MB, and memory and time on the largest lines.

## Pros and cons of the options

### 1. Cut a record to the store's limits in the collector, and mark it

- Good, because no line is lost whole, and its reader knows that it is not complete.
- Good, because it uses the pinned image and the chart's one configuration file, and is undone in
  a release.
- Bad, because a stored line holds less than was written, chosen in part at random.

### 2. Drop a record past the store's limits in the collector, and count it

A `filter` processor drops a record past the limits, its counter
`otelcol_processor_filter_logs_filtered` is read by the operator beside the exporters' counts, and
the operator logs it.

- Good, because every stored line is whole.
- Bad, because of a long line only a count is left: no trace of what it said, from whom, or when,
  beyond the operator's log.
- Bad, because the flattening must still be bounded, so most of option 1's work is needed anyway.

### 3. Raise the store's limits

- Bad, because the 128 bytes of a field name and the 2 MiB of an entry are fixed in VictoriaLogs'
  code, and its documentation says they will not grow. Only the number of fields can be raised, at a
  cost in memory on every query.

### 4. Leave a large JSON line as text, unparsed

- Bad, because the raw text of a JSON line holds what the redaction would drop (#425): it would
  keep the credentials a large line carries.
- Bad, because a small line can still flatten into long keys and many fields.

## More information

Decided under #2605, which also holds the facts read at the pinned versions and the local
measurements. The red team's report of this record is on #2605.
