---
status: accepted
date: 2026-10-25
decision-makers: [Emil]
consulted: []
---

# D-145 · A credential refused before a route decides, and a workload's refused reads of the people, are recorded up to 60 a minute, and past that refused unrecorded

*Amended on 26 October 2026 ([#1000](https://github.com/EmpoweredHouse/eh-os/issues/1000), Emil):*
a workload's refused `mail.send` is bounded too, counted apart from its other refusals and for each
of its five reasons, so at most 60 rows a minute for each reason: a workload's malformed calls do
not hide one beyond its agreement. A refusal past the bound is counted by the key it was past,
emitted as telemetry and written to EHOS's own logs once a minute on each node
(`Ehos.Audit.Unrecorded`), never to the record: the count option 3 asked for, kept where it cannot
grow the record. The tests the Confirmation lacked are written
(`test/ehos/audit/recordable_test.exs`, `test/ehos/audit/unrecorded_test.exs`,
`test/ehos/mail_test.exs`, `test/ehos_web/grant_api_test.exs`).

*Amended on 12 November 2026 ([#1304](https://github.com/EmpoweredHouse/eh-os/issues/1304),
[#1516](https://github.com/EmpoweredHouse/eh-os/issues/1516), Emil):* a person's refusals at the
secrets of an application (D-103), and at the role entries and the people agreement of an
environment template (D-161), are bounded too, with a credential that may open the console
included. A person can repeat these calls through EHOS's API or `ehosctl` as fast as a workload,
so "made by hand" no longer holds for them. Two kinds are counted apart, each up to 60 rows a
minute for each action and person. The first is a refusal of a capability the person does not hold
(`<action>_refused:`), a capability lost under D-47's lock while the decision waited included. The
second is any other refusal that the decision makes to a person who holds it, such as a secret name
that is not valid, a role that is not the application's, an entry that is not there, or OpenBao not
answering (`<action>_refused_in_decision:`). So a person's cheap refusals where they may act do not
hide their refusals of a capability they lack, as a driver below asks. The key has no scope: cheap
refusals in one environment can still hide a refusal in a decision in another, such as a secret
in use. Refusals of a person elsewhere are as below, or as the record that bounds them says.
`Ehos.Audit.recordable_refusal?/3` is the key, and
`Ehos.Audit.decide/5` with `bounded: true` asks it; the tests are in
`test/ehos/audit/recordable_test.exs`, `test/ehos/audit_test.exs`, `test/ehos/secrets_test.exs` and
`test/ehos/template_entries_test.exs`.

## Context and problem statement

[D-39](0039-audit-record-of-platform-decisions.md) makes every platform decision a row in an
append-only record, and [FM-21](../TESTING.md#authority) asks that any refusal leave one.
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)'s
Confirmation asks the same of each read of the people refused to a workload. A row is never
deleted, and the record is kept longest of all.

A caller holding a credential can repeat a refused call as fast as EHOS answers it. Two such
refusals had no bound before #974:

- **A workload's refused read of the people** was a row each time. The only bound was the people
  API's limit of 600 calls a minute per principal: about 860,000 rows a day from one workload that
  loops. Since
  [D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md),
  any workload that asks to send mail holds such a credential, not only one that reads the people.
- **A workload's own credential refused at any other route** was a row each time, with no bound at
  all. `EhosWeb.Plugs.APIAuth` refuses it before the route's limit on calls is counted.

`EhosWeb.Plugs.APIAuth` already bounds three kinds of refusal it makes before any route decides,
without a record saying so. Each is at most 60 rows a minute:

- a pipeline's credential, refused outside what it may call or once revoked: of one credential, and
  of all its deployment identity's
  ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
  #530);
- a person's credential a workload presented, refused at a route that does not take it or once the
  person is disabled: of one credential, and of all the workload's
  ([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md),
  #736);
- a person's credential without the console: of one credential
  ([D-131](0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md),
  #831).

D-110 also amended D-39 for one more kind of refusal: an exchange refused before its repository is
known to be trusted. Anyone can send one, so it is counted, and each node writes one row a minute
per reason, with the count and a sample.

This record says which refusals may be bounded, and how.

## Decision drivers

- A caller EHOS has already refused cannot fill the record. A buggy or hostile workload an
  administrator agreed to must not grow the longest-kept table without limit.
- An auditor still sees that a principal was refused, what it asked for and when, at every minute
  it was refused.
- A person's refusals, which a person makes by hand, stay recorded each time, as
  [D-46](0046-audit-records-own-account-links-and-api-refusals.md) asks of a disabled person's call.
- One kind of refusal does not hide another: a workload's cheap refused calls do not hide its
  refused reads, nor a disabled person's credential it presented.
- One mechanism, not one per route.

## Considered options

1. **Each a row.** Record each refusal, as FM-21 reads now.
2. **A row up to the bound.** Record each refusal up to 60 a minute, counted apart for each kind of
   refusal, and refuse the rest unrecorded.
3. **A count past the bound.** Count past the bound, as D-110 counts refused exchanges: a row each
   up to the bound, then one row a minute for each principal and kind, saying how many went
   unrecorded.

## Decision outcome

Chosen option: **2, "A row up to the bound"**. It is the bound APIAuth already applies to three
kinds of refusal. It ends #974's growth with no new kind of row. Option 3 can be built on it later
(#1000).

- **What it covers.** Two kinds of refusal, both made with a credential the caller can repeat at
  will:
  - a credential `EhosWeb.Plugs.APIAuth` refuses before any route decides: a workload's own, a
    person's a workload presented, a pipeline's, and a person's without the console;
  - a workload's refused read of the people (`Ehos.Accounts`).
- **What it does not cover.** These stay a row each, bounded only by their route's limit on calls:
  - a refusal a route decides after APIAuth has admitted the credential, such as a grant refused to
    a presented credential (D-112), a pipeline refused at an environment, a deployment or a trust,
    or a workload's refused `mail.send` (D-140);
  - every refusal of a person's own credential that may open the console, a refused read of the
    people included;
  - a disabled person's own call (D-46).
- **The bound.** At most 60 rows a minute for each key a refusal is counted against:

  | Refusal | Counted against |
  | --- | --- |
  | A workload's own credential, at a route it may not call | The credential, and all the workload's own refused calls |
  | A person's credential a workload presented | The credential, and all the workload's presented refused calls |
  | A pipeline's credential | The credential, and all its deployment identity's refused calls |
  | A person's credential without the console | The credential |
  | A workload's refused read of the people | All the workload's refused reads |

  Each key's window opens at the first refusal it counts. Each governance node counts on its own
  (`Ehos.RateLimit`), so with N nodes the bound is N × 60 rows.
- **Past the bound** the call is refused all the same, with the same answer, and leaves no row.
- **Where it is decided.** `Ehos.Audit.recordable?/1`, asked once for each refusal before
  `Audit.refused/4`. `:ehos, :rate_limits, :refusals` may set another limit or window.

This record amends D-39, and D-81's Confirmation. FM-21's wording in
[TESTING.md](../TESTING.md#authority) states the bound.

### Consequences

- Good, because a workload that loops on a refused call adds at most 60 rows a minute of each kind,
  on each node. Before, its refused reads could add up to 600 rows a minute, and its own refused
  calls elsewhere had no bound at all.
- Good, because the bounds APIAuth already kept are now named by a record, and decided in one
  function, not three.
- Good, because each kind has its own count. Cheap refused calls do not hide a workload's refused
  reads, nor a disabled person's credential it presented.
- Bad, because an auditor cannot tell a principal refused 61 times in a minute from one refused
  60,000 times. Mitigation: option 3, filed as #1000, writes the count.
- Bad, because a principal could spend its 60 rows on cheap refusals of one kind, to hide a later
  refusal of the same kind in that minute. Mitigations:
  - the first 60 refusals of each minute show that it was refused;
  - an allowed call is always recorded;
  - #1000's count would show how many more there were.
- Bad, because with N governance nodes the bound is N × 60, and a node that restarts starts
  counting again. This is so for every limit EHOS keeps.
- Neutral: a refusal a route decides stays a row each time, bounded by that route's limit on calls.
  #1000 brings a workload's refused `mail.send` under this bound.

### Confirmation

- [FM-21](../TESTING.md#authority), as amended. `test/ehos_web/workload_people_api_test.exs`, "is
  refused each time, but recorded only up to the bound in a window", lowers the bound to 2 rows in
  2 seconds:
  - three refused reads leave two rows;
  - three refused calls, made with two of the workload's credentials, leave two rows;
  - a person's three refused reads leave three rows;
  - a read after the window is recorded again.
- On the cluster, `test/cluster/people_directory_test.exs`, "the workload's credential is refused at
  every other route of EHOS's API, and recorded up to its bound": every route refuses the workload,
  and 60 of those refusals are rows.
- Not yet written: a test that a presented credential's refusals are counted apart from the
  workload's own, and that the pipeline and no-console bounds take the configured limit. #1000
  writes them with its count.

## Pros and cons of the options

### Each a row

- Good, because every refusal is a row, as FM-21 reads now.
- Bad, because a credential that loops writes as many rows as EHOS answers. That is about 860,000 a
  day from the people API alone, and unbounded where APIAuth refuses before a route, in a table that
  is never trimmed.

### A row up to the bound

- Good, because it bounds the growth with the mechanism APIAuth already uses in three places, and no
  new kind of row.
- Bad, because the record does not keep how many refusals went unrecorded.

### A count past the bound

- Good, because the record keeps how many: an auditor sees the scale of a loop.
- Bad, because each node must keep a count for each principal and kind, and write it when the window
  closes. Refusals counted when a node stops are lost, as D-110 accepts for its own count. That is
  more than #974 needs, and it fits as a later step on top of option 2.

## More information

Decided under [#974](https://github.com/EmpoweredHouse/eh-os/issues/974), in
[#999](https://github.com/EmpoweredHouse/eh-os/pull/999). The count past the bound, a workload's
refused `mail.send` brought under the bound, and the tests the Confirmation lacks are
[#1000](https://github.com/EmpoweredHouse/eh-os/issues/1000).

Revisit when #1000 writes the count, or when EHOS takes a refusal that has no credential to bound by.
