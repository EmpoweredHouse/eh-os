---
status: proposed
date: 2026-12-15
decision-makers: []
consulted: []
---

# D-232 · The audit page of a reader of several places sorts one page of each place, which only that place's index can give

## In short

A person can read the audit record of several applications or environments. EHOS shows one page
from a page of each place. If one place has many old decisions, the database can walk back through
the whole record to fill that place's part. In a record of 5 million decisions, one such page took
up to 1.8 seconds. After this decision, the database reads each place's page through the index of
that place, and sorts it. The database cannot then walk the record. A page then costs one sorted
page for each place. That is below 1 millisecond for 2 places, and 5 to 20 milliseconds for 60
places, where a good plan took 1 millisecond.

## Context and problem statement

[D-39](0039-audit-record-of-platform-decisions.md) keeps every platform decision in one
append-only table. A reader bound in several places, and not in the whole installation, reads it
through `Ehos.Audit.list_events/3`. Since #2509 it is a `UNION ALL` of one part for each place,
`WHERE application_id = $x [AND environment_id = $y] ORDER BY occurred_at DESC, id DESC LIMIT n`.
PostgreSQL merges the parts in time order (`Merge Append`), and stops when the page is full.

The parts compare their place with `=`. PostgreSQL then drops the place from the order, and the
index on the time (`audit_events_occurred_at_index`) gives the order too, with an Incremental Sort
on `id`. The planner expects the rows of a place to be spread evenly through time. For a place
whose rows are old, it walks back through the record. On a copy of 5.2 million decisions, the
generic plan took 106–217 ms for 2 places and 0.5–1.8 s for 60 places, of which 8 are in an
environment. #2511 fixed the same mistake for a page of one place. It compared the place with
`= ANY` and ordered the page by its place first, so only the place's index gives the order. That
form does not fit a merge: a part ordered by its place first is not in the order `Merge Append`
needs. The measurements are on #2517.

## Decision drivers

- A page's cost is bounded by what the reader may read, not by the size of the whole record.
- The bound holds in a custom and in a generic plan, whatever the statistics say.
- The page of a reader of several places stays fast for the common case: a few places.
- No new index on the record, where every decision writes.

## Considered options

1. Each part ordered by its place first and compared with `= ANY`, then sorted: a sort of at most
   one page a part.
2. One query a place, merged in Elixir, as `list_events_by/3` merges an actor's pages.
3. The parts as on `main`, with an index `(application_id, environment_id, occurred_at, id)` and
   `SET LOCAL enable_incremental_sort = off` for the read.
4. The parts as on `main`.

## Decision outcome

Chosen option: **1**, because it is the only option whose bound does not depend on the planner's
costs. The order of each part can come only from the index of its place: a place of an
application from `(application_id, occurred_at, id)`, a place in an environment from
`(application_id, environment_id, occurred_at)` with both columns compared with `= ANY`. No plan
can walk the record by time. Each part reads at most one page through its index. The page sorts at
most one page a part.

### Consequences

- Good, because the worst page is bounded by the number of places times the page size, read
  through the places' indexes: 0.1–2.4 ms for 2 places and 5–40 ms for 60 places at 201 to 500
  rows, cold runs included.
- Good, because the plan test of a reader of two places passes with sorts on, and the walk back by
  time fails it.
- Good, because there is no migration: a revert undoes it.
- Bad, because a reader of many places pays for a page of each: 5–8 ms for 60 places at 201 rows,
  14–19 ms at 500, where `main`'s good plan took 0.6–2 ms. The console reads pages of 201 rows;
  `GET /api/v1/audit` reads 100 by default and 500 at most.
- Bad, because the cost grows with the number of places, without a cap. A person bound in 500
  places would pay for 500 pages. The planner's walk back by time also grew with the record. This
  cost grows with what the person may read.

### Confirmation

`Ehos.Audit.PlansTest`, "the page of a reader of two places merges a page of each", with sorts on,
as a custom and as a generic plan. It asserts that each place is read through its own index, and
that nothing walks `audit_events_occurred_at_index`. The tests in `test/ehos/audit_test.exs`,
"narrowing", hold the rows and their order.

## Pros and cons of the options

### 1. A sort of one page a part

- Good, because only the index of the place gives the order of a part.
- Good, because 2 places cost about as much as one: 0.1–0.9 ms.
- Bad, because 60 places cost 5–40 ms, where `main` takes 0.6–2 ms when its plan is good.

### 2. One query a place, merged in Elixir

- Good, because each query is the form of a page of one place, which #2511 holds to its index.
- Bad, because 60 places took 126–136 ms (the median of 30 runs): 60 round trips, and 30,000 rows
  decoded to keep 500.

### 3. An index with `id` and no incremental sort

- Good, because it was the fastest: 0.1–3.5 ms at 2 and at 60 places, on a copy of 1 million
  decisions.
- Bad, because the walk back by time is only made expensive, not impossible. The bound depends on
  the planner's costs again.
- Bad, because it needs a new index as large as `(application_id, environment_id, occurred_at)`,
  230 MB at 5.2 million decisions. It could replace that index, but a replacement drops an index
  that other reads use.
- Bad, because a planner setting in production code runs the read in a transaction of its own: 3
  more round trips, 0.4–1.2 ms at 60 places. Without the new index, a part in an environment then
  sorts every row of its place: 8.9 ms against 3.2 ms for 1,500 rows.

### 4. The parts as on `main`

- Good, because it is the fastest when the plan is good.
- Bad, because the plan is not good for a place whose rows are old: 38–854 ms for 2 places on a
  copy of 1 million decisions, 0.5–1.8 s for 60 places on 5.2 million.

## More information

Decided under [#2517](https://github.com/EmpoweredHouse/eh-os/issues/2517), where the
measurements are. The merged page came from #2509, the form of a page of one place from #2511.

Revisit when a reader of many places is common, for example a person bound in more than 100
places, or when PostgreSQL can use the order of an index whose first column `= ANY` fixes to one
value. Option 3 is then the next to measure.
