---
status: accepted
date: 2026-11-22
decision-makers: [Emil]
consulted: []
---

# D-193 · A person's refusals at a data session are recorded up to 60 a minute, as D-169 bounds them, a missing capability counted apart from a refusal in a decision

*Amended by [D-195](0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)
(accepted, 23 November 2026):* a refused tunnel to a session, and an id that names no session, are
recorded now, so "What it does not cover" keeps only the refusals at role bindings, environment
templates and resources and a session the cluster or the operator ends. A refused read or end
names the session and its person.

## Context and problem statement

[D-169](0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md)
bounds a person's refusals at the secrets of an application and at an environment template's role
entries and people agreement: each is a row up to 60 a minute for each action and person on each
governance node, with two keys, and past that it is refused unrecorded. It says that every other
refusal of a person stays a row each.

Stage 14 gave a person a database session through EHOS
([D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)).
Its step 4 ([#1606](https://github.com/EmpoweredHouse/eh-os/issues/1606)) built `Ehos.DataAccess`
with D-169's bound for a person's refusals at a session, through `Ehos.Audit.recordable_refusal?/3`
and `Ehos.Audit.decide/5` with `bounded: true`, and
[FM-21](../TESTING.md#authority) names data sessions beside D-169's cases. No accepted record says
so: the code does what D-169 excludes
([#1723](https://github.com/EmpoweredHouse/eh-os/issues/1723)).

D-169's reason holds for a session as well. Through EHOS's API or `ehosctl` a person can repeat a
refused call to open, read or end a session up to the API's 600 calls a minute on each node, and
each refusal would be a row of the longest-kept table.

## Decision drivers

- A person who loops on a refused call at a data session cannot fill the record, as D-169 asks at
  secrets.
- A missing capability, the refusal an auditor looks for at data access, is not hidden by cheap
  refusals where the person may act, such as a verifier that is not valid or a session already
  open.
- One mechanism, D-145's and D-169's, not one per module.

## Considered options

1. **Each a row.** Keep D-169 as written: take the bound out of `Ehos.DataAccess`, and record each
   refusal at a data session.
2. **D-169's bound, two keys.** Amend D-169 so that it covers a person's refusals at a data
   session, as `Ehos.DataAccess` bounds them.

## Decision outcome

Chosen option: **2, "D-169's bound, two keys"**, because D-169's reason holds here as well, and the
code already does it.

- **What it covers.** A person's refusals at a data session, for each of three actions:

  | Action | Calls |
  | --- | --- |
  | `data.session.open` | Opening a session |
  | `data.session.read` | Listing the sessions on an application × environment, and reading one session |
  | `data.session.end` | Ending a session |

- **The two kinds**, as D-169 counts them, each up to 60 rows a minute for each action and
  principal on each governance node:

  | Refusal | Counted against |
  | --- | --- |
  | A capability the person does not hold: `ehos.data.read` or `ehos.data.write` to open, at that application × environment in production ([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)); `ehos.role_binding.manage` to read or end a session that is not their own, or to list the sessions there for someone who may open a session nowhere; one lost under [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)'s lock while the decision waited. Also a principal that is not a person where a session is opened (D-116), and an application or environment that is not, named by someone who may open and manage sessions nowhere | `<action>_refused:<principal>` |
  | Any other refusal the decision makes: an application or environment that is not, named by someone who may open or manage sessions somewhere; a level, time to live, verifier or public key that is not valid; a session already open there; ten sessions in the hour; an instance without room; an application with no database there, or one outside the installation; a session already ended | `<action>_refused_in_decision:<principal>` |

- **Past the bound** the call is refused all the same, with the same answer, leaves no row, and is
  counted in EHOS's own logs, as D-145 says.
- **Where it is decided.** The same two functions as D-169: `Ehos.Audit.recordable_refusal?/3`,
  called by `Ehos.DataAccess` with the kind, and `Ehos.Audit.decide/5` with `bounded: true` for
  opening and ending.
- **What it does not cover.** A tunnel the data gateway refuses
  ([#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722)), and a person's refusals at role
  bindings, environment templates and resources
  ([#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521)), stay as they are. A session id
  that names no session is answered not found and leaves no row at all, bounded or not
  ([#1807](https://github.com/EmpoweredHouse/eh-os/issues/1807)). A session the cluster or the
  operator ends after the decision is recorded as `data.session.end` by EHOS, not as the person's
  refusal.

This record amends D-169's "What it covers" and "What it does not cover".

### Consequences

- Good, because a person who loops on a refused call at a data session adds at most 60 rows a
  minute of each kind for each action on each node.
- Good, because 60 refusals of a verifier that is not valid leave the row of a missing capability,
  such as a person who asks to write in production without a binding there.
- Bad, because the key names the action and the person, not the application or the environment, as
  D-169 says of its own: 60 refusals of a missing capability at one application hide the next at
  any other, for a minute. Mitigation: the first 60 of each minute are rows. The rest are
  counted in EHOS's own logs, one line for each of the 100 most refused keys on each node and the
  rest summed, so the logs keep neither the application nor the environment.
- Bad, because a session already open, or ten in the hour, is a refusal in a decision, so a client
  that retries in a loop is recorded 60 times a minute at most. Mitigation: each session that
  counts against the limit was recorded when it opened.
- Neutral: the code does not change; this record says what it does.

### Confirmation

[FM-21](../TESTING.md#authority). Each test denies the key through `Ehos.RateLimits.stub_hits/1`,
and each is tagged `FM-21`, in `test/ehos/data_access_test.exs`:

- "does not record a missing capability past the person's bound, and still records their refusal
  in its decision", and "does not record a refusal in its decision past the person's bound, and
  still records their missing capability", and "counts a name that is not, for whoever may open
  somewhere, as a refusal in its decision, and an agent as a missing capability", for
  `data.session.open`;
- "does not record a refused read or list past the person's bound, and records another's", for
  `data.session.read`;
- "does not record a refusal of either kind past the person's bound", for `data.session.end`.

## Pros and cons of the options

### Each a row

- Good, because D-169 holds as written, and each refusal at a data session is a row.
- Bad, because one person in a loop fills the longest-kept table, up to the API's 600 calls a
  minute on each node, which D-169 ended at secrets.
- Bad, because the code changes to record more, and a data session is the one place where D-169's
  bound would not hold.

### D-169's bound, two keys

- Good, because one mechanism covers secrets, template entries and data sessions.
- Good, because each kind has its own bound, so a missing capability is not hidden by cheap
  refusals.
- Bad, because a refusal can still hide another of its kind in another scope, as at secrets.

## More information

Decided under [#1723](https://github.com/EmpoweredHouse/eh-os/issues/1723), by the user on
22 November 2026, after the review of Stage 14's closing
([#1721](https://github.com/EmpoweredHouse/eh-os/issues/1721)). The bound was built in
[#1606](https://github.com/EmpoweredHouse/eh-os/issues/1606).

Revisit with D-169: when [#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521) bounds the
other refusals of a person, or if an auditor needs the scope in the key.
