---
status: proposed
date: 2026-10-25
decision-makers: []
consulted: []
---

# D-145 · A refusal a credential can repeat at will is recorded up to 60 a minute of the credential and of its principal, and past that is refused unrecorded

## Context and problem statement

[D-39](0039-audit-record-of-platform-decisions.md) makes every platform decision a row in an
append-only record, and [FM-21](../TESTING.md#authority) asks that any refusal leave one.
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)'s
Confirmation asks the same of each read of the people refused to a workload. A row is never
deleted, and the record is kept longest of all.

A caller holding a credential can repeat a refused call as fast as EHOS answers it. Until #974, each
people read refused to a workload was a row, bounded only by the people API's limit of 600 calls a
minute per principal: about 860,000 rows a day from one workload that loops. Since
[D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
any workload that asks to send mail holds such a credential, not only one that reads the people. A
workload's own credential refused on any other route of EHOS's API was a row each time too.

EHOS already bounds some refusals, without a record saying so. `EhosWeb.Plugs.APIAuth` records at
most 60 a minute of one credential, and 60 of all its principal's, for three kinds:

- a pipeline's credential refused outside what it may call (D-110, #530);
- a person's credential a workload presented, refused at a route that does not take it (D-112,
  #736);
- a person's credential without the console (D-131, #831).

[D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)
amended D-39 for a fourth kind: an exchange refused before its repository is known to be trusted.
Anyone can send one, so it is counted, and each node writes one row a minute per reason, with the
count and a sample. This record says which refusals may be bounded, and how.

## Decision drivers

- The record cannot be filled by a caller EHOS has already refused: a buggy or hostile workload an
  administrator agreed to must not grow the longest-kept table without limit.
- An auditor still sees that a principal was refused, what it asked for and when, at every minute
  it was refused.
- A person's refusals, which a person makes by hand, stay recorded each time, as D-46 asks of a
  disabled person's call.
- One kind of refusal does not hide another: a workload's cheap refused calls do not hide its
  refused reads, nor a disabled person's credential it presented.
- One mechanism, not one per route.

## Considered options

1. Record each refusal, as FM-21 reads now, bounded only by each route's limit on calls.
2. Record each refusal up to 60 a minute of the credential and of its principal, counted apart for
   each kind of refusal, and refuse the rest unrecorded.
3. Count past the bound, as D-110 counts refused exchanges: up to the bound a row each, then one row
   a minute per principal and kind with how many went unrecorded.

## Decision outcome

Chosen option: **2, "Record each refusal up to 60 a minute, and the rest unrecorded"**. It is the
bound EHOS already applies to three kinds of refusal; it ends #974's growth with no new kind of row;
and option 3 can be built on it later (#1000).

- **What it covers.** A refusal made with a credential the caller can repeat at will, at EHOS's API:
  - a workload's credential, of its own or a person's it presented;
  - a pipeline's credential;
  - a person's credential without the console.

  A person's own refusal with a credential that may open the console stays a row each time. A
  person's refused read of the people is one.
- **The bound.** At most 60 rows a minute of one credential, and, but for a person's credential
  without the console, 60 of all its principal's of the same kind. The kinds are:
  - a workload's refused reads of the people;
  - its own refused calls;
  - refused calls with a person's credential it presented;
  - a pipeline's refused calls.

  Each window opens at the first refusal it counts, and each governance node counts on its own
  (`Ehos.RateLimit`): with N nodes, up to N × 60 rows.
- **Past the bound** the call is refused all the same, with the same answer, and leaves no row.
- **Where it is decided.** `Ehos.Audit.recordable?/1`, asked once for each refusal before
  `Audit.refused/4`. `:ehos, :rate_limits, :refusals` may set another limit or window.

This amends D-39 and D-81's Confirmation, and FM-21's wording in [TESTING.md](../TESTING.md#authority)
says the bound.

### Consequences

- Good, because a workload looping on a refused call adds at most 60 rows a minute of each kind, on
  each node, where it added up to 600.
- Good, because the bounds APIAuth already kept are now named by a record and decided in one
  function, not three.
- Good, because each kind has its own count. Cheap refused calls do not hide a workload's refused
  reads, nor a disabled person's credential it presented.
- Bad, because an auditor cannot tell a principal refused 61 times in a minute from one refused
  60,000 times. Mitigation: option 3, filed as #1000, writes the count.
- Bad, because a principal could spend its 60 rows on cheap refusals of one kind to hide a later
  refusal of the same kind in that minute. Mitigation: the first 60 of each minute show it was
  refused; an allowed call is always recorded; and #1000's count would show how many more.
- Bad, because with N governance nodes the bound is N × 60. A node that restarts counts again. This
  is so for every limit EHOS keeps.
- Neutral: a refused `mail.send` is still a row each time, bounded by the mail route's own limit.
  #1000 brings it under this bound.

### Confirmation

- [FM-21](../TESTING.md#authority), as amended: `test/ehos_web/workload_people_api_test.exs`, "is
  refused each time, but recorded only up to the bound in a window", with the bound lowered to 2 rows
  in 2 seconds:
  - three refused reads leave two rows, and a read after the window is recorded again;
  - three refused calls, with two of the workload's credentials, leave two rows;
  - a person's three refused reads leave three rows.
- On the cluster, `test/cluster/people_directory_test.exs`, "the workload's credential is refused at
  every other route of EHOS's API, and recorded up to its bound": every route refuses the workload,
  and exactly the first 60 refusals are rows.

## Pros and cons of the options

### Record each refusal

- Good, because every refusal is a row, as FM-21 reads now.
- Bad, because a credential that loops writes as many rows as the route answers: about 860,000 a
  day from the people API alone, in a table that is never trimmed.

### Record up to 60 a minute, the rest unrecorded

- Good, because it bounds the growth with the mechanism EHOS already uses at three places, and no new
  kind of row.
- Bad, because how many refusals went unrecorded is not kept.

### Count past the bound

- Good, because the record keeps how many: an auditor sees the scale of a loop.
- Bad, because it needs a count kept per principal and kind on each node, and written when its
  window closes. Refusals counted when a node stops are lost, as D-110 accepts for its own count.
  That is more than #974 needs, and it fits as a later step on top of option 2.

## More information

Decided under [#974](https://github.com/EmpoweredHouse/eh-os/issues/974), in
[#999](https://github.com/EmpoweredHouse/eh-os/pull/999). The count past the bound, and a refused
`mail.send` brought under the bound, are [#1000](https://github.com/EmpoweredHouse/eh-os/issues/1000).

Revisit when #1000 writes the count, or when EHOS takes a refusal that has no credential to bound by.
