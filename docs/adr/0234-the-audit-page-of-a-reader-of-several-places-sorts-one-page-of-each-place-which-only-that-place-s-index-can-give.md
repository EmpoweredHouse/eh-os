---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: []
---

# D-234 · The audit page of a reader of several places sorts one page of each place, which only that place's index can give

## In short

A person can read the audit record of several applications or environments. EHOS shows one page
from a page of each place. If one place has many old decisions, the database can walk back through
the whole record to fill that place's part. In a record of 5 million decisions, one such page took
up to 1.8 seconds. After this decision, the database reads each place's page through the index of
that place, and sorts it. It no longer guesses where the rows of a place are in time. A page of 2
places then takes about 1 millisecond. A page of 60 places takes 5 to 40 milliseconds, against 1 to
2 when the old plan was good.

## Context and problem statement

[D-39](0039-audit-record-of-platform-decisions.md) keeps every platform decision in one
append-only table. A reader bound in several places, and not in the whole installation, reads it
through `Ehos.Audit.list_events/3`. Since #2509 it is a `UNION ALL` of one part for each place,
`WHERE application_id = $x [AND environment_id = $y] ORDER BY occurred_at DESC, id DESC LIMIT n`.
PostgreSQL merges the parts in time order (`Merge Append`), and stops when the page is full.

The parts compare their place with `=`. PostgreSQL then drops the place from the order, and the
index on the time (`audit_events_occurred_at_index`) gives the order too, with an Incremental Sort
on `id`. The planner expects the rows of a place to be spread evenly through time, and stops early
on that guess. For a place whose rows are old, it walks back through the record instead. On a copy
of 5.2 million decisions, the generic plan took 106–217 ms for 2 places and 0.5–1.8 s for 60
places, of which 8 are in an environment. #2511 fixed the same mistake for a page of one place. It
compared the place with `= ANY` and ordered the page by its place first, so only the place's index
gives the order. That form does not fit a merge: a part ordered by its place first is not in the
order `Merge Append` needs. The measurements are on #2517.

## Decision drivers

- The cost of a page is bounded by what the reader may read, not by the size of the whole record.
- No plan rests on the planner's guess of where a place's rows fall in time, in a custom or a
  generic plan.
- The page of a reader of several places stays fast for the common case: a few places.
- No new index on the record, where every decision writes.

## Considered options

1. Each part ordered by its place first and compared with `= ANY`, then sorted by time: a sort of
   one page a part.
2. As option 1, but each part gives only its ids and times; the page's rows are read by id at the
   end.
3. One query a place, merged in Elixir, as `list_events_by/3` merges an actor's pages.
4. The parts as on `main`, with an index `(application_id, environment_id, occurred_at, id)` and
   `enable_incremental_sort` off for the read.
5. The parts as on `main`.

## Decision outcome

Chosen option: **1**, because it is the only option measured whose plans hold on both copies, in
custom and in generic plans. The order of each part comes from the index of its place: a place of
an application from `(application_id, occurred_at, id)`, a place in an environment from
`(application_id, environment_id, occurred_at)` with both columns compared with `= ANY`. Or it
comes from a sort of all of the place's rows, when the planner counts them as few. Both are costs
the planner counts from the place's size. No plan of a first page stops early on a guess of where
the place's rows fall in time.

### Consequences

- Good, because the first page of a reader of several places is bounded by what that reader may
  read. Measured as execution time, on copies of 1 and 5.2 million decisions: 0.07–2.4 ms for 2
  places, 4.7–19 ms for 60 places at 201 rows, 14–40 ms at 500 rows. Through Postgrex, planning
  and decoding included, the medians were 0.6–1.1 ms, 6.6–7.3 ms and 13.7–14.9 ms.
- Good, because the plan test of a reader of two places passes with sorts on, and the custom plan
  of `main`'s form fails it.
- Good, because the change has no migration of its own: a revert undoes it. The refusals of a place
  in an environment are read through the index of #2510 (`20261215082450`).
- Bad, because a reader of many places pays for a whole page of each: up to places × page size
  rows, 30,000 at 60 places and 500 rows, about 23,000 buffers. `main`'s merge read about one page
  and a row a place. On the 5.2 million copy, the first run with a cold cache took 290 ms for 60
  places at 500 rows. The console reads pages of 201 rows; `GET /api/v1/audit` reads 100 by
  default and 500 at most.
- Bad, because the cost grows with the number of places, with no cap. A person bound in 500 places
  pays for 500 pages. The planner's walk back by time grew with the whole record; this cost grows
  with what the person may read.
- Bad, because a part can read and sort all of its place's rows when the planner counts them as
  few: a bitmap scan of about 560 rows did this on the copies. With statistics that count a large
  place as small, the part reads that place whole. The plan tests turn bitmap and sequential scans
  off, so they do not show this.
- Bad, because a later page is not bounded the same way. Each part seeks its cursor, and the planner
  may read through the time index every row older than the cursor and sort them, when it counts
  those rows as few. That is the behaviour of a page of one place since #2511.

### Confirmation

- `Ehos.Audit.PlansTest`, "the page of a reader of two places merges a page of each", with sorts
  on, as a custom and as a generic plan. It asserts that each place is read through its own index,
  and that no plan uses `audit_events_occurred_at_index`. The custom plan of `main`'s form fails
  it. The same file covers a later page, the refusals, and a filter by environment, of a reader of
  two places.
- `Ehos.AuditTest`, "for a reader of two places narrows each place to the place a filter names",
  holds the rows when a filter narrows the places. The other tests in "narrowing" hold the rows
  and their order for a reader of several places.

## Pros and cons of the options

### 1. A sort of one page a part

- Good, because only the index of a place, or a sort of that place's rows, gives the order of its
  part.
- Good, because 2 places cost about as much as one.
- Bad, because 60 places cost 5–40 ms, where `main` takes 0.6–2.1 ms when its plan is good, and a
  first run with a cold cache can take about 300 ms.

### 2. Ids first, rows by id at the end

- Good, because each part's sort holds only ids and times.
- Bad, because it was slower, not faster: 5–44 ms for 60 places at 201 rows and 11–101 ms at 500,
  and 69–115 ms on a first run for 2 places. The page's rows are read by id from the whole table.

### 3. One query a place, merged in Elixir

- Good, because each query is the form of a page of one place, which #2511 holds to its index.
- Bad, because 60 places took 126–136 ms through Postgrex (the median of 30 runs): 60 round trips,
  and 30,000 rows decoded to keep 500.

### 4. An index with `id` and no incremental sort

- Good, because on the copy of 1 million decisions it was the fastest: 0.1–3.5 ms at 2 and at 60
  places.
- Bad, because on the copy of 5.2 million decisions its generic plans took 50–173 ms. Making the
  walk by time expensive did not make it go away.
- Bad, because it rebuilds a 230 MB index concurrently. The new index starts with the columns of
  `(application_id, environment_id, occurred_at)` and could replace it.
- Bad, because a planner setting in production code needs a transaction of its own (3 more round
  trips, 0.4–1.2 ms at 60 places) or a connection pool of its own. Without the new index, the
  setting makes a part in an environment sort every row of its place: 8.9 ms against 3.2 ms for
  1,500 rows.

### 5. The parts as on `main`

- Good, because it is the fastest when the plan is good.
- Bad, because the plan is not good for a place whose rows are old: 38–854 ms for 2 places on the
  copy of 1 million decisions, 0.5–1.8 s for 60 places on 5.2 million.

## More information

Decided under [#2517](https://github.com/EmpoweredHouse/eh-os/issues/2517), where the
measurements are. The merged page came from #2509, the form of a page of one place from #2511.

The options were not all measured the same way. Options 1, 2, 4 and 5 were measured as execution
time with `EXPLAIN ANALYZE`, three custom and three generic plans each. Options 1 and 3, and
`main`'s union, were also measured through Postgrex, 30 runs each.

Revisit when people report slow audit pages who read the record in many places, or when
PostgreSQL can use the order of an index whose first column `= ANY` fixes to one value. Nothing
records today how many places a reader holds.

The red team's report, one round on this record before it was proposed, is [on #2517](https://github.com/EmpoweredHouse/eh-os/issues/2517#issuecomment-7741650230).
