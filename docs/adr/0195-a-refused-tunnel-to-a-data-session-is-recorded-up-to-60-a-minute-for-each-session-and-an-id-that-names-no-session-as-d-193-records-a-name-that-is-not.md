---
status: accepted
date: 2026-11-23
decision-makers: [Emil]
consulted: []
---

# D-195 · A refused tunnel to a data session is recorded up to 60 a minute for each session, and an id that names no session as D-193 records a name that is not

*Amended on 26 November 2026 ([#1827](https://github.com/EmpoweredHouse/eh-os/issues/1827)), as Emil
decided:* someone who may open or manage data sessions nowhere is refused with one row whatever the
name or id names: `ehos.data.read`, no scope, and what they sent, cut by `Ehos.Audit.given/1`.
Before, their own activity showed `ehos.role_binding.manage` for a session or an application that
exists and `ehos.data.read` for one that does not, so it told them which existed. A session's own
person still reads and ends it whatever they hold now, as before. An agent that asks to open one is
refused as not a person before that, also whatever the name names. The test is
`test/ehos/data_access_test.exs`, "sees the same refused row in their own activity, whatever the id
or name names", and "still reads and ends their own session, once they hold nothing".

## Context and problem statement

[FM-21](../TESTING.md#authority) says that any refusal leaves an audit record.
[D-193](0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md)
bounds a person's refusals at a data session, and names two refusals it does not cover:

- **A tunnel the data gateway refuses**
  ([#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722)). `Ehos.DataAccess.resolve_tunnel/2`
  recorded only a session ended as `revoked`. A client that tried another person's session, or an
  ended one, left no trace. The refusal comes before EHOS knows who asks: the client proves a key
  ([D-179](0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)),
  not a person, so D-193's key, which names the person, does not apply.
- **A session id that names no session**
  ([#1807](https://github.com/EmpoweredHouse/eh-os/issues/1807)). `get/2` and `end_session/2`
  answered 404 with no row. Also, a refused read or end did not say which session it asked for,
  or whose.

[D-46](0046-audit-records-own-account-links-and-api-refusals.md) leaves a credential that names
nobody unrecorded, since there is no one to record. [D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)
and [D-169](0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md)
bound a refusal a caller can repeat at will, so that a loop cannot fill the record.

## Decision drivers

- An auditor sees a client that tries a session with a key that is not its own, and a person's
  client that retries an ended session.
- A client in a loop cannot fill the record, and hides as few refusals of other sessions as the
  bound allows.
- A refusal that names nothing EHOS holds is treated as D-46 treats a credential that names nobody.
- One mechanism, D-145's and D-169's.

## Considered options

For a tunnel:

1. **Not recorded.** The record says that a refused tunnel carries no data and proves no person.
2. **Recorded, bounded for each gateway replica.** Every refusal the governance plane decides, an
   unknown session included, up to 60 a minute for each replica.
3. **Recorded, bounded for each person.** A refusal of a session that exists, counted against the
   session's person, as D-193 counts.
4. **Recorded, bounded for each session.** A refusal of a session that exists, counted against the
   session, with two kinds as D-169 counts.

For an id that names no session:

1. **Not recorded**, as D-46 leaves a credential that names nobody.
2. **Recorded as D-193 records a name that is not.**

## Decision outcome

Chosen options: **4, "Recorded, bounded for each session"**, and **2, "Recorded as D-193 records a
name that is not"**, because each refusal that names something EHOS holds is then a row, and a
loop on one session hides no refusal in the decision at another.

- **A refused tunnel** is a row of a new action, `data.session.tunnel`, recorded only when
  refused. The row names the session's application × environment, its person as `subject_id`, and
  in its details the session's id and the replica's name, cut by `Ehos.Audit.given/1`. The answer
  to the gateway does not change.

  | Refusal | Reason | Actor | Counted against |
  | --- | --- | --- | --- |
  | A key that is not the session's | `not_the_key` | nobody, `via: api`: the client proved no key of the session | `data.session.tunnel_refused:session:<id>`, then `data.session.tunnel_refused:replica:<replica>` |
  | The session ended or expired | `ended`, with `end_reason` | the session's person, `via: api`: only that person's client holds the session's key | `data.session.tunnel_refused_in_decision:session:<id>` |
  | The session's role is not applied yet | `not_applied` | the session's person | the same |
  | The session has its three tunnels open | `too_many` | the session's person | the same |

  Each key is up to 60 rows a minute on each governance node. Another key is counted against the
  gateway's replica too, so a client that knows more session ids adds no more rows. Past a bound,
  the tunnel is refused all the same and counted in EHOS's own logs, as D-145 says. The bound is
  asked through `Ehos.Audit.recordable_refusal_against?/3`, and the row is written on the gateway's
  own database pool, after the transaction that refused, before the answer.
- **Not recorded, for a tunnel:** a session id that names no session, or a request the governance
  plane cannot read, since it names nobody (D-46); a refusal the gateway makes before it asks the
  governance plane (no client certificate, an upgrade without `ehos-tunnel.v1`, a source past its 60
  requests a minute, a replica at its bound), since EHOS decides nothing there; and what the gateway
  does after the governance plane allowed the tunnel (an instance it cannot reach, a frame past 1
  MiB that closes the tunnel), since that is no decision of EHOS either. A session its person may no
  longer open is ended as `revoked` and recorded as `data.session.end`, as before.
- **An id that names no session**, at `data.session.read` or `data.session.end`, is refused as
  `unknown/3` refuses an application or environment that is not: whoever may open or manage
  sessions somewhere is answered 404, recorded `not_found` in the decision, counted against
  `<action>_refused_in_decision:<principal>`; anyone else is refused as a missing capability,
  counted against `<action>_refused:<principal>`. The id is kept in `details` cut to 64 code
  points. The person is known here, only the object is not, so this is not D-46's case.
- **A read or end refused because the caller may not see the session**, to someone who may open
  or manage sessions somewhere, keeps the session's id in its details, and names no subject: a refused row shows in the caller's own activity, with its
  subject's label, and the caller may not know whose the session is. The session's id leads to its
  person, and the row of the session's opening names them.
- **An end that passed that check** names the session's person as its subject, as before, whether
  it is allowed or refused in the decision, such as a session already ended: its caller is the
  session's person or manages role bindings there, and may see whose it is.

This record amends D-193's "What it does not cover": the tunnel and the id that names no session
are covered now.

### Consequences

- Good, because a client that tries a session with another key leaves a row against the session's
  person, and a person's client that retries an ended session leaves one too.
- Good, because a loop on one session adds at most 60 rows a minute of each kind on each node, and
  hides no refusal in the decision at another session.
- Good, because an auditor sees which session a refused read or end asked for, and through the
  session, whose it is.
- Bad, because the bound is for each session, not for each person: a person with ten sessions in
  the hour can add ten times 60 rows a minute of each kind. Mitigation: D-116 limits a person to ten
  sessions an hour, and the gateway refuses a source address past 60 requests a minute before it
  asks the governance plane.
- Bad, because 60 refusals of another key against one session, or at one replica, hide the next
  for a minute, at any session for the replica's. Mitigation: the first 60 of each minute are rows,
  and the rest are counted in EHOS's own logs.
- Bad, because a refusal of a session that exists now takes longer than one of an id that names no
  session, by a rate-limit count and a write. A client that holds a session id can confirm that it
  names a session. Mitigation: a session id is a random UUID, so this confirms only an id that the
  client already has, and the answer stays the same.
- Bad, because a session id that names no session at the gateway stays unrecorded. Mitigation: a
  session id is a random UUID, so a client that guesses one reaches nothing.
- Neutral: a refused tunnel's row names its actor `via: api`. The gateway reaches EHOS's internal
  listener, not its API, but the client is `ehosctl`, as at the API; a value of its own would
  change the audit table's check on `via` for one action.

### Confirmation

[FM-21](../TESTING.md#authority). Each test is tagged `FM-21`:

- `test/ehos/data_access/gateway_test.exs`, "records another key against the session's person, by
  nobody, and nothing for a session that is not", "records a refusal after the session's key as
  its person's: three tunnels, ended, opening", "does not record a refusal of either kind past
  the session's bound, and records another session's", and "does not record another key past the
  replica's bound, whichever session it names";
- `test/ehos/data_access_test.exs`, "is recorded as a refusal in the decision, cut short, for
  whoever may open somewhere", "is refused as a missing capability to someone who may open or
  manage nowhere", "is not recorded past the person's bound of refusals in the decision", and
  "names the session, and not its person, whom the caller may not know";
- `test/ehos/data_access_test.exs`, "sees the same refused row in their own activity, whatever the
  id or name names", and "still reads and ends their own session, once they hold nothing".

## Pros and cons of the options

### Not recorded

- Good, because nothing changes, and a refused tunnel carries no data.
- Bad, because FM-21 would not hold for a tunnel, and a client that tries another person's session
  stays invisible.

### Recorded, bounded for each gateway replica

- Good, because an unknown session id is counted too.
- Bad, because one client in a loop hides every other client's refusals on that replica for a
  minute.
- Bad, because a row for an unknown id names nobody and no scope.

### Recorded, bounded for each person

- Good, because it is D-193's key.
- Bad, because a refusal of another key has no person who asked, only the session's person. One
  session in a loop hides the refusals of the person's other sessions for a minute.

### Recorded, bounded for each session

- Good, because every refusal it records names a session, so the key is always known.
- Good, because another key is bounded at the replica too, so a client's rows do not grow with the
  session ids it knows.
- Good, because a loop on one session hides no refusal in the decision at another; another key is
  hidden at the same replica only.
- Bad, because a person's sessions together can add more rows than D-193's bound would.

### An id that names no session not recorded

- Good, because nothing changes, and a UUID that names nothing cannot be guessed into one that
  does.
- Bad, because a person who loops on stale ids is invisible, and a name that is not is recorded
  while an id that is not is not.

### An id that names no session recorded as a name that is not

- Good, because D-193 treats an id and a name alike.
- Bad, because a loop on made-up ids adds up to 60 rows a minute for each action. Mitigation: the
  bound.

## More information

Decided under [#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722) and
[#1807](https://github.com/EmpoweredHouse/eh-os/issues/1807), by the user on 23 November 2026.

The same pull request adds D-179's tests of a frame past 1 MiB and of an upgrade without the
subprotocol. The test of the frame found that Bandit counts a frame's header in its bound, so the
gateway closed a frame whose payload was exactly 1 MiB, which `ehosctl` sends; the gateway's bound
is now 1 MiB of payload, as D-179 says.

Revisit with D-193 and D-169: when [#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521)
bounds the other refusals of a person.
