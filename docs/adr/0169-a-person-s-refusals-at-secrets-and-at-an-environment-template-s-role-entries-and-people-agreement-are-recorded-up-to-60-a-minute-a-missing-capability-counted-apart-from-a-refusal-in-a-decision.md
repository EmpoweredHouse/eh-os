---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: []
---

# D-169 · A person's refusals at secrets and at an environment template's role entries and people agreement are recorded up to 60 a minute, a missing capability counted apart from a refusal in a decision

*Amended by [D-193](0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md)
(proposed, 22 November 2026):* a person's refusals at a data session are bounded too, with the
same two keys.

## Context and problem statement

[D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)
bounds the refusals a caller can repeat at will: a credential EHOS's API refuses before any route
decides, and a workload's refused read of the people or refused mail. Each is a row up to 60 a
minute for each key it is counted against, and past that it is refused unrecorded. D-145 kept a
person's refusals a row each, since they are refusals "which a person makes by hand", and listed among what it does
not cover "every refusal of a person's own credential that may open the console".

That premise does not hold for every call a person makes. Through EHOS's API or `ehosctl`, a person
can repeat a refused call as fast as a workload, up to the API's 600 calls a minute on each node,
and each refusal was a row of the longest-kept table:

- a person who may not read or change the secrets of an application
  ([D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)),
  or the role entries and the people agreement of an environment template
  ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)),
  was refused and recorded each time
  ([#1304](https://github.com/EmpoweredHouse/eh-os/issues/1304));
- a person who may make the change was recorded each time the decision refused it: a secret name
  that is not valid, a role that is not the application's, an entry that is not there
  ([#1516](https://github.com/EmpoweredHouse/eh-os/issues/1516)).

The fix for #1304 bounded the first without a record, as the builds had already bounded a person's
refused read of a build and refused registration ([#1045](https://github.com/EmpoweredHouse/eh-os/issues/1045)). Both reviews of #1516 found that the code then
contradicted D-145 and [FM-21](../TESTING.md#authority).

## Decision drivers

- A person who loops on a refused call cannot fill the record, as D-145 asks of a workload.
- An auditor still sees each person who was refused, and at every minute they were refused, what
  they asked for in the first 60 refusals of each kind, for each action, on each node.
- One kind of refusal does not hide another, as D-145 asks: cheap refusals where a person may act
  do not hide their refusals where they may not.
- One mechanism, D-145's, not one per module.

## Considered options

1. **Each a row.** Keep D-145 as written: undo #1304's bound, and record each refusal in a decision.
2. **A row up to the bound, one key.** Count every refusal of a person at an action against
   `<action>_refused:<principal>`.
3. **A row up to the bound, two keys.** Count a missing capability against
   `<action>_refused:<principal>`, and any other refusal in a decision against
   `<action>_refused_in_decision:<principal>`.

## Decision outcome

Chosen option: **3, "A row up to the bound, two keys"**, because it ends the growth without letting
the cheap refusals hide the ones an auditor looks for.

- **What it covers.** A person's refusals at the secrets of an application, and at the role entries
  and the people agreement of an environment template, a credential that may open the console
  included.
- **The two kinds**, each up to 60 rows a minute for each action and person on each governance
  node, so with N nodes the bound is N × 60, as D-145 says:

  | Refusal | Counted against |
  | --- | --- |
  | A capability the person does not hold, at the first check or lost under [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)'s lock while the decision waited, or a principal that is not a person where a person must decide | `<action>_refused:<principal>` |
  | Any other refusal the decision makes, such as a value that is not valid, an entry that is not there, a secret in use, or OpenBao not answering | `<action>_refused_in_decision:<principal>` |

- **Past the bound** the call is refused all the same, with the same answer, leaves no row, and is
  counted in EHOS's own logs as D-145 says.
- **Where it is decided.** `Ehos.Audit.recordable_refusal?/3`, whose kind every caller names, and
  `Ehos.Audit.decide/5` with `bounded: true`, which asks it after the decision's transaction.
- **What it does not cover.** Every other refusal of a person stays as D-145, or the record that
  bounds it, says. A person's refusals at role bindings, environment templates and resources are
  still a row each ([#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521)).

This record amends D-145's "What it does not cover" and its driver that a person's refusals stay
recorded each time, and FM-21's wording in [TESTING.md](../TESTING.md#authority).

### Consequences

- Good, because a person who loops on a refused call at secrets or template entries adds at most
  60 rows a minute of each kind for each action on each node, and an auditor sees each of those
  minutes.
- Good, because 60 cheap refusals where a person may act leave the row of their refusal where they
  may not, a capability lost under the lock included.
- Bad, because the key has no scope: it names the action and the person, not the application or
  the environment. Cheap refusals in one environment can hide a refusal in a decision in another,
  such as the deletion of a secret in use in production, though not a missing capability. And 60
  refusals of a missing capability at one application hide the next at any other. Mitigation: the
  first 60 of each minute are rows. The rest are counted in EHOS's own logs, by key only, so the
  logs keep no application or environment.
- Bad, because OpenBao not answering is a refusal in a decision too, so a person who retries during
  an outage is recorded 60 times a minute at most. Mitigation: the outage shows in EHOS's own logs.
- Neutral: the bound covers two modules, not every refusal of a person. #1521 extends it.

### Confirmation

[FM-21](../TESTING.md#authority), as amended. Each test denies the key through
`Ehos.RateLimits.stub_hits/1`, and each is tagged `FM-21`:

- `test/ehos/audit/recordable_test.exs`, "counts a refusal in a decision apart from a refusal of a
  missing capability";
- `test/ehos/audit_test.exs`, "that is bounded records a refusal only within the bound of a refusal
  in a decision", and "that is bounded counts a capability lost in it as missing, apart from its
  other refusals";
- `test/ehos/secrets_test.exs`, "does not record a setting or a deletion refused to a person who
  may make it, past their bound", and "does not record a setting refused in its decision past the
  person's bound";
- `test/ehos/template_entries_test.exs`, "does not record a change refused to a person who may make
  it, past their bound", and "records a missing capability of an action while the person's
  refusals of it in a decision are past their bound".

## Pros and cons of the options

### Each a row

- Good, because D-145 holds as written, and each refusal is a row.
- Bad, because one person in a loop fills the longest-kept table, up to the API's 600 calls a
  minute on each node.

### A row up to the bound, one key

- Good, because one key per action and person is the simplest bound.
- Bad, because 60 cheap refusals where a person may act, such as an invalid secret name in staging,
  leave no row of their refusal where they may not, such as a secret set in production. Before the
  bound, such a probe was itself a row.

### A row up to the bound, two keys

- Good, because each kind has its own bound, as D-145's driver asks.
- Bad, because a refusal in a decision can still hide another of its kind in another scope.

## More information

Decided under [#1516](https://github.com/EmpoweredHouse/eh-os/issues/1516), in
[#1522](https://github.com/EmpoweredHouse/eh-os/pull/1522), after
[#1304](https://github.com/EmpoweredHouse/eh-os/issues/1304) in
[#1517](https://github.com/EmpoweredHouse/eh-os/pull/1517). The user chose to change D-145 rather
than to undo #1304's bound. The change was first written as a dated amendment inside D-145, and
moved here, since an accepted record is not rewritten.

Revisit when [#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521) bounds the other
refusals of a person, or if an auditor needs the scope in the key.
