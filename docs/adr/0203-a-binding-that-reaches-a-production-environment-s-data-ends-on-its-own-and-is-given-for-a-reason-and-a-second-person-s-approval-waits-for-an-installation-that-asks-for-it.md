---
status: accepted
date: 2026-11-26
decision-makers: [Emil]
consulted: ["#1072", "#1070", "#570", "#574", "#1594", "#1595", D-31, D-37, D-47, D-116, D-128, D-149, D-171, "PostgreSQL 18.6's VALID UNTIL", "CloudNativePG 1.30.1's DatabaseRole"]
---

# D-203 · A binding that reaches a production environment's data ends on its own and is given for a reason, and a second person's approval waits for an installation that asks for it

*Amended on 27 November 2026 ([#1889](https://github.com/EmpoweredHouse/eh-os/issues/1889)):* an
ended binding is removed by an expirer of its own on each governance node,
`Ehos.RoleBindings.Expirer`, every minute, rather than by the data sessions' watch on its ten-second
pass. The watch belongs to `Ehos.DataAccess`, and `Ehos.RoleBindings`, which removes and records a
binding, depends on `Ehos.DataAccess` for the installation's durations, so the watch cannot call it
without a cycle between the two. The removal reads, locks, deletes and records as "When it ends"
says. Nothing waits on the removal: from its end a binding holds nothing, and each pass of the watch
still moves sessions' ends and ends those no binding holds, so the minute bounds only how long an
ended binding stays listed. "The watch removes" below, in "When it ends", "Consequences" and
"Confirmation", reads as this expirer.

Amends [D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
(it settles the later decision of "Who may reach a production environment", and narrows which
roles hold the data capabilities there by name) and
[D-31](0031-roles-and-the-union-credential.md) (a role binding can have an end). Leaves
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
as it is, and uses what it built: a live session's end moves earlier, and its role follows.

## Context and problem statement

D-149 made reading or writing a production environment's data need a role binding of
`ehos.data_reader` or `ehos.data_writer` at that application × environment by name. For the people
who administer it this is self-service: an installation's administrator binds either role to
themselves, and an application's administrator `ehos.data_reader`. The binding is recorded and is
on the bindings page until someone removes it, but nobody else agrees to it, nothing says why it
was made, and it never ends. A binding made for one incident on Monday still opens production's
data, its people's personal data among it, a year later. D-149 left two answers to a later
decision, [#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072): a second person's consent,
or a binding that expires.

Today `role_bindings` has no end and no reason
([`lib/ehos/authority/role_binding.ex`](../../lib/ehos/authority/role_binding.ex)), and one binding
exists per principal, role and scope (a unique index). A data session lasts one hour by default
and at most the chart's `dataAccess.maxSessionTtl`, eight hours at most ([D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)); it is not
renewed. When the right that admitted a session goes, the governance plane's watch ends it as
`revoked` within one pass, and the data gateway closes its tunnels within fifteen seconds (D-149).
When a session reaches its own end, nothing in the governance plane has to act: the role's
`VALID UNTIL` refuses a new sign-in, the keeper ends its open connections, and the gateway closes
its tunnels (D-171).

Two more facts shape the answer. An installation can have one administrator: [D-37](0037-principals-share-one-key.md) keeps at least
one, never two, and [D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md) turned four eyes on promotions off by default for that reason. And D-149's
rule as built counts every role that holds `ehos.data.read` or `ehos.data.write`
(`Ehos.Authority.allowed_by_name?/3`), so `ehos.application_administrator` or
`ehos.administrator` bound at a production environment opens its data too, with no end.

## Decision drivers

1. Nobody reaches a production environment's data on a binding that nobody looks at again: the
   access ends unless someone gives it again.
2. Each grant says why it was made, in the record a reviewer reads later.
3. An installation of one administrator keeps reaching its own data. No new control locks it out.
4. A session never outlives the end its binding had when the session opened, and it ends at that
   time with the governance plane stopped, as it ends at its own end today.
5. The console, the API and `ehosctl` ask for and show the same things.
6. An upgrade does not cut off access that people use, and does not keep a binding that never ends.

## Considered options

1. **As D-149 left it**: a binding by name, recorded, with no end and no reason.
2. **An end and a reason on each binding of the two data roles at a production environment**, and
   a second person's approval as an installation option, off by default and not built yet.
3. **A second person's approval always**, as D-105 first set four eyes on promotions.
4. **A reason with each session** instead of with the binding, the binding left without an end.

## Decision outcome

Chosen option: **"An end and a reason on each binding of the two data roles at a production
environment"**, because it ends every access to production's data on its own, records why it was
given, and asks for no second account an installation may not have. The user chose it on
26 November 2026.

### Which bindings have an end

- **A binding of `ehos.data_reader` or `ehos.data_writer` at a production environment always has an
  end**, `expires_at`, and a reason. No other binding has either: a binding at the whole platform,
  at an application, in an ephemeral environment, or of any other role is as it was. An end on
  other bindings is a later decision.
- **Only these two roles hold the data capabilities at production.** In a production environment,
  `ehos.data.read` and `ehos.data.write` hold only from a binding of `ehos.data_reader` or
  `ehos.data_writer` at that application × environment whose end has not passed. Such a binding
  with no end, which nothing makes once this is built, grants nothing: a read fails closed rather
  than trusting that the upgrade ran. A binding of
  `ehos.application_administrator` or `ehos.administrator`, at the platform, at the application or
  at that environment by name, holds neither there. D-149 already refused the wider scopes; this
  record adds the wider roles bound by name, which would otherwise reach the data with no end and
  no reason. The binder's check (D-31's escalation rule) is unchanged: it counts what the binder
  holds before this rule, so who may bind the two roles at production is as D-149 says.
- **Nothing else makes them.** An environment template binds only in ephemeral environments
  ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)), an application's grant binds only its own roles ([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)), and the release command binds
  only the first administrator (D-37). None of them makes a binding at production that needs an end.

### How long, and who sets it

- **The installation sets a default and a maximum**, in the chart's values beside the session's:
  `dataAccess.productionBinding.defaultDuration`, 24 hours unless set, and
  `dataAccess.productionBinding.maxDuration`, 7 days unless set. Each is a whole number of hours;
  the maximum is from 1 hour to 90 days, and the default from 1 hour to the maximum. The chart
  refuses anything else, as it refuses a `maxSessionTtl` past eight hours.
- **The binder chooses a duration**, the default when they give none, from 1 hour to the
  maximum. The governance plane counts it from its own clock when it makes the binding, so a
  client's clock does not move the end.
- **A lowered maximum** applies to bindings made after it. A binding already made keeps its end.
- **Binding again extends or shortens it.** A binding of either data role to the same principal at
  the same production environment is not refused as `already_bound`, whether its end has passed or
  not: the same row gets the new end, the new reason and the new binder (`granted_by_id`), under
  D-47's lock, and is decided as a first binding is, D-31's escalation rule included. The update
  matches the row it read, and is refused `not_found` when the row is gone, as when its environment
  was removed meanwhile. Its record keeps the end, the reason and the binder the row had. Every
  other binding bound again is still refused `already_bound`. The unique index stays, and a binding that ended and is not
  removed yet never blocks a new one. A shorter end is the way to cut an access short without
  removing it.

### The reason

- **Required** for these bindings, and refused for every other: from 10 to 500 code points after
  trimming, one line, with no character of Unicode's category C (no control character, no format
  character such as a bidirectional override or a zero-width space, and no private-use, surrogate
  or unassigned one) and no line or paragraph separator (U+2028, U+2029).
- **Kept** on the binding (`role_bindings.reason`) and in the details of the `role_binding.bind`
  record, so the audit keeps it after the binding is gone.
- **Shown** on the bindings page, by `ehosctl role-bindings list`, and in the record of each data
  session that holds from it: the session's `data.session.open` record names the binding.
- **What it is not.** Nobody checks it; it is the binder's own words. The form asks for the reason
  and not for an application's user's data, but nothing can stop that; a reason is personal data of
  its binder like the rest of the audit, and its erasure is #570's.

### When it ends

- **From its end, a binding holds nothing.** Every read of bindings that decides a capability
  leaves out one whose `expires_at` has passed, so the end needs no process to run.
- **The governance plane's watch removes an ended binding** on its ten-second pass. It reads
  whether any binding has ended without a lock; when one has, it takes D-47's lock and, in one
  transaction, deletes only the rows whose end has still passed, returning them, and records each
  row removed, so a binding extended meanwhile is kept and two servers record each removal once.
  The record is `role_binding.expire`, scoped to its application × environment, with its role, principal, end
  and reason. An ended binding is not on the bindings page. A partial index on `expires_at` keeps
  the read cheap.
- **A session never outlives the bindings it holds from.** A session holds from the bindings of
  its level at its application × environment: `ehos.data_writer` for a write session, either role
  for a read session.
  - *Opening.* Its end is the earliest of the time asked for, the installation's session maximum
    and the latest end among those bindings less ten seconds, a margin of its own against a skew
    between the governance plane's clock and the instance's, which judges `VALID UNTIL`. The
    session maximum keeps its own ten seconds, against the API server's clock that the admission
    policy measures from. A larger skew is the installation's to prevent. When
    that leaves less than the shortest session, one minute, the session is refused with
    `binding_ends`, which says when the binding ends and how to extend it.
  - *While it is open.* Each pass of the watch compares a session's end with the latest end of the
    bindings it holds from, read by the same query that decides whether they hold it, so a pass
    makes no query more per session. When that is earlier, the session's end moves to it: the operator writes
    the earlier `validUntil`, CloudNativePG 1.30.1 applies it with `ALTER ROLE … VALID UNTIL`, and
    the keeper follows `rolvaliduntil` (D-171, amended on 26 November 2026). When no binding holds
    it, the session ends as `revoked`, as today.
  - *At the binding's end.* For an end the binding was given when it was made, the session's end
    is that time or earlier, so it ends as `expired`, by
    the same parts that end it at its own end, with the governance plane stopped: PostgreSQL 18.6
    refuses a new sign-in past `rolvaliduntil`, the keeper ends the open connections, and the
    gateway closes the tunnels.
  - *A binding shortened under an open session.* Once the new end passes, the binding holds
    nothing, so the gateway's next fifteen-second check finds the session not held, ends it as
    `revoked` and closes its tunnels, whether or not the watch, the operator or CloudNativePG runs;
    if the watch moved the session's end first, the check closes it as `expired` instead. The
    moved end is what ends it with the gateway or the governance plane stopped: until the watch has
    moved it, the operator has written it and CloudNativePG has applied it, the keeper keeps the
    session's connections to the end it had, and a gateway that cannot reach the governance plane
    keeps its tunnels to that end, since it arms a tunnel's timer once, when it opens
    (`Ehos.Gateway.Tunnel`). With the governance plane and those parts all stopped, the session
    lasts to its own end, at most the session maximum.
- **A binding removed early**, by someone who manages it, ends its sessions as `revoked` within one
  pass of the watch, and the gateway closes their tunnels within fifteen seconds, as D-149 says.
  The removal's record keeps the binding's end and reason.
- **What PostgreSQL does not do.** `VALID UNTIL` is checked only when a connection signs in with a
  password (`get_role_password` in `src/backend/libpq/crypt.c` at `REL_18_6`), and CloudNativePG's
  role reconciler writes `VALID UNTIL` and ends no connection
  (`internal/management/controller/roles/postgres.go` at `v1.30.1`). So the keeper, not the
  role's end, closes what is open; this record changes nothing there.

### What the console and `ehosctl` show and ask for

- **The bindings page.** When the role is `ehos.data_reader` or `ehos.data_writer` and the
  environment is a production one, the form asks for a duration, filled with the installation's
  default and offering no more than its maximum, and for the reason, which it requires. The list
  shows each such binding's end and reason, and offers to extend it, which binds again. The two
  roles' descriptions say that at production a binding ends; those of
  `ehos.application_administrator` and `ehos.administrator`, and the capabilities', say that at
  production the data is reached only through the two data roles.
- **A data session.** The console's data page and `ehosctl db connect` and `ehosctl db tunnel` say
  when the session ends and, when the binding ends it, that the binding ends then and that
  someone who manages role bindings at that environment can extend it. It names no person: a
  holder of `ehos.data_reader` may not read the directory.
- **The API.** `POST /api/v1/role-bindings` takes `duration`, in seconds, and `reason`. A binding
  at production of the two roles without a reason is refused `reason_required`, a duration that is
  not a whole number of seconds from 1 hour to the maximum `invalid_duration`, and a reason or a duration on any other binding `not_expiring`. A
  binding's JSON carries `expires_at` and `reason`, `null` where it has none.
- **`ehosctl`.** `ehosctl role-bindings bind … --for <duration> --reason <text>`, the duration
  in hours or days (`4h`, `7d`), which `ehosctl` sends in seconds: it asks for the
  reason when it is missing and a terminal is attached, and otherwise says which flag the refusal
  wants. `ehosctl role-bindings list` shows the end and the reason. The routes' rows in
  [`docs/ehosctl.md`](../ehosctl.md) change with the code, and the `ehosctl` part is an issue in
  ehos-tools, opened with the plan.

### Bindings that exist at the upgrade

- **Each binding of the two roles at a production environment** gets an end at the upgrade: the
  installation's default counted from the moment the release command migrates, and the reason
  "Bound before bindings at production had an end (D-203)". The release command does it, since it
  reads the chart's default, and records `role_binding.expire_set` for each, so a reviewer sees which
  bindings got an end they were not given. It runs on every `migrate`, which each governance
  plane's pod runs when it starts, as one `UPDATE … WHERE expires_at IS NULL … RETURNING` with
  its records in the same transaction, under D-47's lock: two pods starting together record each
  binding once, and an end once given is never moved forward by a restart. A binding an older pod
  makes without an end during a rolling upgrade grants nothing; the bindings page and `ehosctl
  role-bindings list` show it so, and binding it again gives it an end, as the next start does. Whoever still needs one binds it again, with a reason of
  their own, before it ends. Open sessions keep their ends, which the watch moves earlier if a
  binding ends first.
- **A binding of a wider role at a production environment** keeps its other capabilities and stops
  opening the data there; a session open through it ends as `revoked` at the watch's first pass
  after the upgrade. Its holder binds `ehos.data_reader` or `ehos.data_writer` to reach it. The
  bindings page stops showing a data role's binding at production as included in a wider one.
- **The changelog says both**, with the setting's name, since an installation whose people
  reached production's data now sees that access end.

### A second person's approval

- **It is an installation option, off unless an installation turns it on**, as D-128 set four eyes
  on promotions. When it is on, a binding of the two roles at a production environment is a request
  until another holder of `ehos.role_binding.manage` over that scope, who could bind it themselves,
  approves it; its end counts from the approval. The requester never approves their own, and a
  refusal or a withdrawal is recorded.
- **It is not built until an installation asks for it.** Off is the only answer an installation of
  one administrator can live with: on, nobody could approve that administrator's request, and the
  installation would be locked out of its own production data. Building it now would build a
  control no installation runs. Nothing reserves its chart value now; the record that builds it
  amends this one and follows D-128's way of keeping an installation's answer across upgrades.

### Not in this record

- An end on any other binding, and a reason for any other grant.
- A mail or notice before a binding ends.
- Port sessions, [#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070), deferred until an
  application needs one. When they are decided, a port session at a production environment
  follows this record's rules for data: a binding at that environment by name, with an end and a
  reason.
- What a session ran, and personal data beyond who may read it (#570, #574), as D-149 left them.

### Consequences

- Good, because every access to a production environment's data ends on its own, at the latest
  after the installation's maximum, and has to be given again to continue.
- Good, because each grant carries its binder's reason into the audit, and each session names the
  binding it held from.
- Good, because an installation of one administrator loses nothing it can do today, and an
  installation of several can later turn a second person on without a change of data model.
- Good, because the end a binding has when a session opens ends that session with the governance
  plane stopped: the session's end is never later than it.
- Good, because a wider role no longer reaches production's data by a binding by name that never
  ends.
- Bad, because a person who reaches production's data every week, for support, binds again each
  time the binding ends. Mitigated: the installation can raise the maximum to 90 days, and the
  bindings page offers to extend.
- Bad, because a reason is unverified text, and can be a word that says nothing. Mitigated only by
  being in the audit beside its binder's name.
- Bad, because one person still grants themselves production's data with no one else agreeing,
  until the second person is built and turned on.
- Bad, because an upgrade ends existing access after the default, and stops a wider role's access
  at once. Mitigated: the changelog says so, and the record of each end set at the upgrade shows
  whose.
- Bad, because the watch now moves sessions' ends and removes ended bindings as well as ending
  sessions. With the governance plane stopped too, a session outlives a binding that was shortened
  or removed until its own end, as it outlives a removed binding today.
- Neutral: what a governance plane taken over reaches is unchanged ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)): it can make a binding
  with any end, or none.

### Confirmation

Tests under P-6 in [TESTING.md](../TESTING.md#a1-the-nine-properties), written by the steps of
[the plan that built this record](../plans/production-data-access-ends.md):

- A binding of `ehos.data_reader` or `ehos.data_writer` at a production environment without a
  reason is refused, and so is one past the maximum, also a maximum the installation lowered; a
  reason or a duration on any other binding is refused (`test/ehos/role_bindings_ends_test.exs`,
  `test/ehos_web/controllers/role_binding_controller_test.exs`).
- Past its end, a binding grants nothing, before the watch removes it; the watch's pass removes it
  and records `role_binding.expire` (`test/ehos/authority_test.exs`,
  `test/ehos/role_bindings_expire_test.exs`).
- `ehos.application_administrator` and `ehos.administrator` bound at a production environment by
  name are refused a session there; the same roles still open one in an ephemeral environment
  (`test/ehos/data_access_test.exs`).
- A session opened under a binding that ends in thirty minutes ends in thirty minutes, whatever it
  asked; one opened with less than a minute left is refused `binding_ends`; a binding shortened
  under an open session moves the session's end, and its `EhosSession`'s, earlier; a binding
  removed ends it `revoked` (`test/ehos/data_access_test.exs`,
  `test/ehos_web/controllers/data_session_controller_test.exs`).
- Binding again extends the end, sets the new binder and records the end, reason and binder it
  replaced; binding again over a binding whose end passed and that the watch has not removed
  succeeds (`test/ehos/role_bindings_ends_test.exs`).
- The watch's removal keeps a binding extended between its read and its delete, and records one
  `role_binding.expire` per binding with two passes at once
  (`test/ehos/role_bindings_expire_lock_test.exs`).
- A binding shortened under an open session ends the session within one gateway check of the new
  end, with the watch stopped (`test/ehos/data_access/gateway_test.exs`).
- A reason with a bidirectional override, a zero-width space or U+2028 is refused, and so is a
  duration under one hour (`test/ehos/role_bindings_ends_test.exs`).
- A binding of the two roles at production with no end grants nothing
  (`test/ehos/authority_test.exs`, `test/ehos/data_access_test.exs`). The release command gives
  each such binding the default end and its reason and records each; run twice, it records each
  binding once (`test/ehos/release_production_ends_test.exs`).
- The chart refuses a maximum past 90 days and a default past the maximum
  (`deploy/charts/ehos/tests/governance_test.yaml`).
- The bindings page asks for the duration and the reason, shows each such binding's end and
  reason and extends it, and the data sessions page says when a binding ends a session
  (`test/ehos_web/live/bindings_live_test.exs`, `test/ehos_web/live/data_sessions_live_test.exs`,
  `test/ehos_web/live/my_roles_live_test.exs`).
- On the cluster, in CI only: a session whose binding is shortened has its connection ended by the
  keeper at the moved end with the governance plane scaled to zero, and a new sign-in refused, with
  the released `ehosctl` (point 9 of `test/cluster/data_sessions_closing_test.exs`).

## Pros and cons of the options

### As D-149 left it

- Good, because nothing changes and nothing is asked of the binder.
- Bad, because an access given once stays until someone remembers to remove it, and nothing says
  why it was given.

### An end and a reason, a second person as an option off by default

- Good, because it meets drivers 1 to 5, and a second person can be added without changing what
  is stored.
- Bad, because it meets driver 6 only in part: the upgrade gives the data roles' bindings time
  before they end, but a wider role bound at production stops opening the data at once, and its
  open sessions end.
- Bad, because a binder still decides alone, and people who reach the data often bind again.

### A second person's approval always

- Good, because nobody reaches production's data on their own word.
- Bad, because an installation of one administrator could never reach its own production data,
  the reason D-128 turned four eyes on promotions off by default.
- Bad, because an approval with no end still never ends.

### A reason with each session

- Good, because each reason is about one session's work, a few hours long.
- Bad, because the binding still never ends, and a person writes a reason several times a day.
- Bad, because the reason would then be on a record that a session can write without anyone else
  ever reading it at the time of the grant.

## More information

Decided under [#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072). The user chose the
end, the reason and a second person off by default on 26 November 2026, and deferred port sessions
(#1070) the same day; this record settles the rest.

- PostgreSQL 18.6, [`CREATE ROLE`](https://www.postgresql.org/docs/18/sql-createrole.html),
  [`ALTER ROLE`](https://www.postgresql.org/docs/18/sql-alterrole.html), and
  [`crypt.c` at `REL_18_6`](https://github.com/postgres/postgres/blob/REL_18_6/src/backend/libpq/crypt.c).
- CloudNativePG 1.30.1,
  [declarative role management](https://github.com/cloudnative-pg/cloudnative-pg/blob/v1.30.1/docs/src/declarative_role_management.md)
  and
  [the role reconciler's statements](https://github.com/cloudnative-pg/cloudnative-pg/blob/v1.30.1/internal/management/controller/roles/postgres.go).

Revisit when an installation asks for a second person, which builds it; when an end is wanted on
other bindings; or if people bind again so often that the reason stops saying anything.
