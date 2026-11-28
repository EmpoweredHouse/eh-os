# Access to a production environment's data ends on its own

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue, and those that span the plan on
[#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072) (`CONTRIBUTING.md`, "Where the work is
recorded"). Everything this plan opens goes under the
[Access to production data ends milestone](https://github.com/EmpoweredHouse/eh-os/milestone/28),
where #1072 already is. The plan runs beside the stages. It builds
[D-203](../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md),
accepted on 26 November 2026 under #1072. Its `ehosctl` part is one issue in ehos-tools,
[EmpoweredHouse/ehos-tools#1164](https://github.com/EmpoweredHouse/ehos-tools/issues/1164), which
steps 1, 3 and 4 feed.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-203, accepted on 26 November 2026, in [#1877](https://github.com/EmpoweredHouse/eh-os/pull/1877) |
| 1 · A role binding to production data is made with an end and a reason | ☑ | [#1882](https://github.com/EmpoweredHouse/eh-os/issues/1882), [#1886](https://github.com/EmpoweredHouse/eh-os/pull/1886) |
| 2 · Only an unended role binding of the two data roles opens production's data | ☑ | [#1887](https://github.com/EmpoweredHouse/eh-os/issues/1887), [#1888](https://github.com/EmpoweredHouse/eh-os/pull/1888) |
| 3 · Ended role bindings are removed, and a session never outlives its role binding | ☑ | [#1889](https://github.com/EmpoweredHouse/eh-os/issues/1889), [#1890](https://github.com/EmpoweredHouse/eh-os/pull/1890) |
| 4 · The console | ☑ | [#1891](https://github.com/EmpoweredHouse/eh-os/issues/1891), [#1894](https://github.com/EmpoweredHouse/eh-os/pull/1894) |
| 5 · The cluster end to end | ☑ | [#1930](https://github.com/EmpoweredHouse/eh-os/issues/1930), [#1933](https://github.com/EmpoweredHouse/eh-os/pull/1933) |
| 6 · The architecture, the pages and the changelog | ◐ | [#1941](https://github.com/EmpoweredHouse/eh-os/issues/1941) |

**Current:** step 5 is done, in [#1933](https://github.com/EmpoweredHouse/eh-os/pull/1933). Point 9 of Stage 14's closing test, in CI's Cluster job, shows the whole path with `ehosctl` 0.53.0: a role binding of `ehos.data_reader` in production, given with `--for` and `--reason`, then shortened; with the governance plane stopped, the keeper ends the held connection at the session's moved end, and a new sign-in is refused.

**Next:** step 6, the architecture, the pages and the changelog, which closes the plan. Steps 1 to 5 are merged and can go into one release of EHOS, which is the user's decision. Ask the user before a step starts: this plan may run on another computer.

Steps 1, 2 and 3 each depend on the one before, and go into one release of EHOS: after step 2 alone,
a session can outlive its role binding's end by up to one check of the data gateway, and after
step 1 alone, nothing ends. Step 4 needs step 1 for the form and step 3 for what the data pages say,
and may run beside step 3 for the bindings page. Step 5 needs steps 1 to 3 and a release of
`ehosctl` with EmpoweredHouse/ehos-tools#1164. Step 6 is last.

## Context

D-149 made reading or writing a production environment's data need a role binding of
`ehos.data_reader` or `ehos.data_writer` there by name. It is self-service, says nothing about why
it was made, and never ends. Worse, `Ehos.Authority.allowed_by_name?/3` counts every role that holds
`ehos.data.read` or `ehos.data.write`, so `ehos.application_administrator` or `ehos.administrator`
bound in a production environment by name opens its data too. D-203 gives such a role binding an
end and a reason, lets only the two data roles open production's data, keeps a data session within
its role binding's end, and leaves a second person's approval as an installation option that is not
built.

What exists is reused:

- `role_bindings` and its unique index on principal, role and scope; `Ehos.RoleBindings.bind/4`
  under D-47's lock (`Ehos.Authority.lock_bindings/0`), with D-31's escalation rule.
- `Ehos.DataAccess.open/5`, which already caps a session's end at the chart's
  `dataAccess.maxSessionTtl` less a clock margin, and `revoke_unheld/1`, which each pass of the watch
  (`Ehos.DataAccess.Watch`) calls and which reads per session whether the person still holds it
  (`holds_now?/1`).
- D-171's path for an earlier end: `finish/4` already moves a session's `EhosSession` end, the
  operator's admission policy already allows a session role's `validUntil` to move only earlier,
  CloudNativePG applies it, and the keeper ends the connections. Nothing in the operator, the keeper
  or the data gateway changes.
- `Ehos.Release.migrate/0`, which each governance plane's pod runs when it starts, for the upgrade.
- `Ehos.DataAccess.Settings` and the chart's `ehos.dataSessionMaxTtl` helper and its tests, the
  pattern for the two new chart values, read as start options or settings, never from `Application`
  environment in a test (D-160).

Out of this plan, as D-203 says: an end on any other role binding, a notice before an end, a second
person's approval, and port sessions ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)).

## Steps

### 1 · A role binding to production data is made with an end and a reason

A migration adds `role_bindings.expires_at` (`utc_datetime`, null) and `reason` (text, null), and a
partial index on `expires_at` where it is not null. The chart gets
`dataAccess.productionBinding.defaultDuration` (24h unless set) and `maxDuration` (7 days unless
set), whole hours, the maximum from 1 hour to 90 days and the default from 1 hour to the maximum,
refused by a helper as `maxSessionTtl` is, with chart tests in `deploy/charts/ehos/tests/`; the
governance plane and the release command read both through `Ehos.DataAccess.Settings`.

`Ehos.RoleBindings.bind/4` takes `duration` (seconds) and `reason`. For `ehos.data_reader` or
`ehos.data_writer` in a production environment, it requires the reason (10 to 500 code points after
trimming, one line, no character of Unicode's category C, no U+2028 or U+2029) and sets
`expires_at` from the governance plane's clock to the duration, the default when none is given,
from 1 hour to the maximum. Binding such a role again to the same principal in the same environment,
ended or not, updates the row it read under D-47's lock with the new end, reason and binder, decided
as a first binding is; a row gone meanwhile is `not_found`. Its `role_binding.bind` record keeps the
reason, and on binding again the end, reason and binder it replaced. Any other role binding bound
again is still `already_bound`. Refusals: `reason_required`, `invalid_duration` and `not_expiring`
(a reason or a duration on any other role binding), each with its row and sentence in
`docs/refusals.md`.

`POST /api/v1/role-bindings` takes `duration` and `reason`; a role binding's JSON carries
`expires_at` and `reason`, `null` where it has none; the rows of `POST` and `GET
/api/v1/role-bindings` in `docs/ehosctl.md` say so. The `ehosctl` part is
EmpoweredHouse/ehos-tools#1164 (`role-bindings bind --for --reason`, `role-bindings list`).

Depends on nothing. Ends with D-203's Confirmation tests on the refusals, the reason's characters,
a duration under one hour and past the maximum, and binding again (`test/ehos/role_bindings_test.exs`,
the controller's test), and the chart's tests.

### 2 · Only an unended role binding of the two data roles opens production's data

Every read of role bindings that decides a capability leaves out one whose `expires_at` has passed
(`Ehos.Authority`'s `granting/2` and the reads behind `allowed?/3`, `scopes/2` and
`Ehos.RoleBindings.held_roles/2`). In a production environment, `allowed_by_name?/3` holds
`ehos.data.read` and `ehos.data.write` only from a role binding of `ehos.data_reader` or
`ehos.data_writer` at that application × environment whose `expires_at` is set and later than now:
a row with no end grants nothing, and a wider role bound there by name holds neither. D-31's
escalation check counts what the binder holds before this rule, so who may bind the two roles is
unchanged. The bindings page stops showing a data role's binding at production as included in a
wider one (`included_by/3`). The role descriptions in `Ehos.Authority` say that at production the
two data roles' role bindings end, and that the wider roles and the capabilities reach the data
there only through the two data roles. Test fixtures that bind the data roles at production get an
end.

The release command (`Ehos.Release.migrate/0`, after the migrations) gives each role binding of the
two roles at a production environment with no end the installation's default end, counted from that
moment, and the reason "Bound before bindings at production had an end (D-203)": one
`UPDATE … WHERE expires_at IS NULL … RETURNING` under D-47's lock, with a `role_binding.expire_set`
record for each row in the same transaction, so two pods starting together record each role binding
once and a restart never moves an end. `docs/ehosctl.md` gets the record's row (none: the release
command makes it). The changelog line says that existing access to production's data ends after the
default, naming `dataAccess.productionBinding.defaultDuration`, and that a wider role bound in a
production environment stops opening its data at once.

Depends on step 1. Ends with D-203's Confirmation tests: past its end a role binding grants nothing
before the watch removes it; a row with no end grants nothing; the wider roles bound by name at
production are refused a session and still open one in an ephemeral environment
(`test/ehos/authority_test.exs`, `test/ehos/data_access_test.exs`); the release command's step run
twice, and by two at once, records each role binding once (`test/ehos/release_test.exs`).

### 3 · Ended role bindings are removed, and a session never outlives its role binding

**Removal.** Every minute, an expirer of its own on each governance node
(`Ehos.RoleBindings.Expirer`, as `Ehos.Builds.Expirer` is; the data sessions' watch cannot call
`Ehos.RoleBindings`, which depends on `Ehos.DataAccess`) reads without a lock whether any role
binding has ended; when one has, `Ehos.RoleBindings` takes D-47's lock and, in one transaction, deletes only the rows whose
end has still passed, returning them, with a `role_binding.expire` record for each, scoped to its
application × environment, with its role, principal, end and reason. A role binding extended between
the read and the delete stays. `docs/ehosctl.md` gets the record's row (none: the expirer makes it).

**Opening.** `Ehos.DataAccess.open/5` reads the latest end of the role bindings the session holds
from (`ehos.data_writer` for a write session, either role for a read session) with the query that
decides whether they hold it, and sets the session's end to the earliest of the time asked, the
session maximum less its margin, and that end less 10 seconds. Less than a minute left is refused
`binding_ends`, a conflict whose sentence says when the role binding ends and that someone who
manages role bindings there can extend it, with its row in `docs/refusals.md`. The
`data.session.open` record names the role binding, its end and its reason. The session's JSON says
whether the role binding sets its end; the field's name is decided here and written on
EmpoweredHouse/ehos-tools#1164 for `db connect` and `db tunnel`, and on the session routes' rows in
`docs/ehosctl.md`.

**While it is open.** `revoke_unheld/1` reads, per group of sessions, the latest end of the role
bindings that hold it, from the same query that decides whether they do, so a pass adds no query per
session. A session whose end is later than that has its row's end and its `EhosSession`'s
`validUntil` moved to it, as `finish/4` moves an end, without ending it; a session no role binding
holds ends `revoked`, as today.

Depends on step 2. Ends with D-203's Confirmation tests in `test/ehos/data_access_test.exs` and
`test/ehos/role_bindings_test.exs`: a session under a role binding that ends in 30 minutes ends in
30 minutes whatever it asked; less than a minute is refused `binding_ends`; a shortened role binding
moves the session's end, and its `EhosSession`'s, earlier; a removed one ends it `revoked`; the
removal keeps a role binding extended between its read and its delete, and two passes at once record
one `role_binding.expire` per role binding; a role binding shortened under an open session ends the
session within one check of the data gateway after the new end, with the watch stopped.

### 4 · The console

The bindings page (`EhosWeb.BindingsLive`) and "My roles", through the row they share (`EhosWeb.BindingComponents.binding_role/1`): the form's duration and reason came with step 1, so
the console never loses a way to bind the two roles at production ([#1882](https://github.com/EmpoweredHouse/eh-os/issues/1882)). The
list shows each such role binding's end and reason, offers to extend it (binding again, with a new
duration and reason), and shows a role binding of the two roles at production with no end as
granting nothing. The data pages (`EhosWeb.MyDataSessionsLive` and the environment's sessions)
show when a session ends and, when its role binding ends it, that the role binding ends then and
that someone who manages role bindings there can extend it, naming nobody. The words follow
`ehos-dev:voice`. The `ehosctl` part is EmpoweredHouse/ehos-tools#1164; nothing in this step needs
a route of its own.

Depends on step 1, and on step 3 for the data pages. Ends with LiveView tests of the form's
duration and reason, its refusals, the extension, the list's end and reason, and the data pages'
end.

### 5 · The cluster end to end

A cluster test, in CI's Cluster job only, under `test/cluster/` beside
`data_sessions_closing_test.exs`: a person binds `ehos.data_reader` in a production environment
with `ehosctl role-bindings bind --for … --reason …`, opens a session with `ehosctl db connect`,
and holds a connection open; the role binding is shortened so the session's end comes within the
test; the governance plane is scaled to zero; at the session's end, the keeper ends the connection
and a new sign-in is refused. The governance plane is scaled back after the test, whatever its
result. It never runs on the shared local cluster unasked. Depends on steps 1 to 3 and on a release
of `ehosctl` with EmpoweredHouse/ehos-tools#1164. Ends with that D-203 Confirmation test passing in
CI's Cluster job.

### 6 · The architecture, the pages and the changelog

The `ehos-dev:architecture` skill: "Roles, capabilities and role bindings" and "Reaching an
application's data" describe D-203 as built and drop their "what runs today" lines, the glossary's
"Role binding" stays as #1877 wrote it, `maturity.yml` moves the badges the merged steps make true,
and D-149's and D-31's "not built yet" notes go. D-203's Confirmation names its tests. The chart's values file
describes the two new values beside `maxSessionTtl`, which step 1 adds; no page under `docs/` tells
how to reach an application's data apart from `ehosctl`'s, which EmpoweredHouse/ehos-tools#1164
changes. The changelog lines of the steps are read together. A release is the
user's decision. Depends on steps 1 to 5. Ends with `mix ehos.gen.diagrams --check` passing, the
milestone closed and #1072 closed with what came of the plan.
