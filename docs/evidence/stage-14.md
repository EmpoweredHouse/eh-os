# Evidence · Stage 14 · Reaching an application's data through EHOS

The record that closes Stage 14, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, a run, an issue or a pull request.

**Status: closed** on the merge of this record. A person opens a data session on an application's
database with `ehosctl` 0.44.0, decided from their role bindings and recorded, and reaches the
instance through the data gateway. EHOS 0.30.0 is the first release that carries the data gateway
([v0.30.0](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.30.0), at `f0755482`, where
run 44536494959 passed every tier). Each step's record of decisions and proof is its issue under the
[Stage 14 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/11), from step 1's (#609)
to step 9's (#1721), and EmpoweredHouse/ehos-tools#924 for step 6. The plan is
[stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `d97af54a`, the merge of PR #1715 on 18 November 2026, which holds every step and the closing test with `ehosctl` 0.44.0. The closing test passed all eight points in PR #1715's [run 44258958729](https://github.com/EmpoweredHouse/eh-os/actions/runs/44258958729) on `f1edd02b`, shard "full": 26 passed, none skipped. The other shards of that run passed but "core 3 of 3", which failed only in `Ehos.Cluster.ExternalResourceTest`'s `setup_all` (#1718, a test of another plan, fixed by PR #1717, on `main` from `d2f96846`); `DataGatewayTest` passed in that shard. #1686's fix, PR #1711, merged after it (`82f78b1b`): its own [run 44253398299](https://github.com/EmpoweredHouse/eh-os/actions/runs/44253398299) on `d2329085` passed every core shard. `main` at `93c200f1`, which holds both fixes, ran every tier by hand in [run 44390972877](https://github.com/EmpoweredHouse/eh-os/actions/runs/44390972877) |
| `ehosctl` | 0.42.0, tag `v0.42.0` in ehos-tools, published on 17 November 2026: `db connect`, `db tunnel`, `db sessions` and `db end` (EmpoweredHouse/ehos-tools#924, PRs EmpoweredHouse/ehos-tools#961 and #967). 0.44.0, tag `v0.44.0`, published on 18 November 2026: `db connect` starts `psql` on a terminal (EmpoweredHouse/ehos-tools#976, #977, #986). The cluster tests run 0.44.0, pinned by SHA-256 in `Ehos.Dev.Ehosctl` |
| `ehos_tunnel` | 0.1.0, from ehos-tools at the commit tagged `ehos_tunnel-v0.1.0`, which `mix.exs` pins: the tunnel's wire, shared by the data gateway, eh-os's tests and `ehosctl` ([D-180](../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md)) |
| The cluster | CI's k3d cluster, its two instances `shared`, with a standby, and `trial`, CloudNativePG 1.30.1 and PostgreSQL 18; the closing test's application is ehos-ledger in production on `shared` |
| The other client | pgjdbc 42.7.14 from Maven Central, checked against its SHA-256 at each run (#1668) |

## The steps

| Step | Merged | Cluster |
| --- | --- | --- |
| 1 · The record, D-116 | PR #611 (`0bacd574`), #617 (the acceptance), 17 October 2026 | No code |
| 1b · A data gateway of its own, D-149 | PR #1068 (`a6d686fa`), 28 October 2026 | No code |
| 2 · A managing role on every instance, D-150 | PR #1077 (`690a357f`), 29 October 2026 | [Run 40867995270](https://github.com/EmpoweredHouse/eh-os/actions/runs/40867995270) on its head `4a399127`, 241 passed. Taken back by step 3a |
| 3 · OpenBao issues the credential, D-167 | PR #1500 (`03f92683`), 12 November 2026 | [Run 43197301453](https://github.com/EmpoweredHouse/eh-os/actions/runs/43197301453) on its head `4f4c46ee`, 255 passed. Taken back by step 3a |
| 1c · The record after the audit, D-171 | PR #1549 (`57526060`), #1555 (the acceptance), 12 November 2026 | The measurement, PR #1542, closed unmerged: [run 43270507488](https://github.com/EmpoweredHouse/eh-os/actions/runs/43270507488), 260 passed |
| 3a · OpenBao's part out, `ehos_sessions` disarmed and dropped | PR #1559 (`66def778`), #1561 (`76a2f321`), 13 November 2026 | On `main` at `76a2f321`, [run 43390688966](https://github.com/EmpoweredHouse/eh-os/actions/runs/43390688966), 254 passed |
| 3b · Two group roles on every resource binding | PR #1567 (`d5862d41`), 13 November 2026 | On its head `1a20c4dc`, [run 43400705750](https://github.com/EmpoweredHouse/eh-os/actions/runs/43400705750), 255 passed, finished after the merge. On `main`, run 43402323805 failed in `BindingTest`; [run 43509087341](https://github.com/EmpoweredHouse/eh-os/actions/runs/43509087341) at `bd44dc37` passed |
| 3c · A session's role, from an object | PR #1596 (`0e4670b9`), #1597 (D-177), #1598, 14 November 2026 | On its head `d281562f`, run 43563331948: the main suite passed, 261; the public certificates suite failed in its setup. On `main`, [run 43570808929](https://github.com/EmpoweredHouse/eh-os/actions/runs/43570808929) at `b23fcd60`: Cluster passed |
| 3d · The keeper, D-178 | PR #1602 (`f5e26bd7`), 14 November 2026 | Run 43597643744 on `48deb77b`, twice: every keeper test passed, and `RolloutTest` failed in its setup for want of CPU (#1609, fixed by PR #1610) |
| 4 · A session: decided, recorded, ended | PR #1608 (`f307f962`), #1617 (`73518f0b`), 16 November 2026 | [Run 43678840690](https://github.com/EmpoweredHouse/eh-os/actions/runs/43678840690) on #1608's head, 273 passed; [run 43717709806](https://github.com/EmpoweredHouse/eh-os/actions/runs/43717709806) on #1617's head, 273 passed |
| 5 · The data gateway, D-179 to D-181 | PR #1626 (`c4125e0b`), 17 November 2026 | On its head `e4f4d62d`, run 44033730157 failed in `DataGatewayTest`'s close after an end, which PR #1658 made wait for either close. On `main`, [run 44099477364](https://github.com/EmpoweredHouse/eh-os/actions/runs/44099477364) at `708ee76f`: every core shard passed |
| 6 · `ehosctl db connect` and `db tunnel` | ehos-tools PRs #961 (`b4d751dd`), #967 (`d9da711f`), 17 November 2026; `ehosctl` 0.42.0 | ehos-tools' own CI |
| 7 · The console's sessions | PR #1650 (`f302f50b`), #1659, 17 November 2026 | No path Cluster runs. Cluster ran on #1650's head anyway, run 44046859029, and failed only in the same `DataGatewayTest` close, before PR #1658 |
| 8 · The closing test | PR #1669, #1671 (`54a4359c`), #1715 (`d97af54a`), 17 and 18 November 2026 | [Run 44258958729](https://github.com/EmpoweredHouse/eh-os/actions/runs/44258958729), shard "full", all eight points |

Steps 2 and 3 were built and taken back: [D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
supersedes D-150 and D-167. `ehos_sessions`, which EHOS 0.24.0 to 0.28.0 made, is disarmed and
dropped by step 3a (`test/cluster/sessions_role_test.exs`).

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 14. "Full"
is the shard of run 44258958729 that ran `test/cluster/data_sessions_closing_test.exs` (tier
`:cluster_full`); "core" is a core shard of the same run; "Check" is `mix check` on every pull
request, last on `main` at `d97af54a` in run 44385394066.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| FM-16 and FM-21 for opening a session, through the API | pass | Check | `test/ehos/data_access_test.exs`, "is refused without the capability there, recorded, and writes no object", "is refused to an agent, recorded, and writes no object", "in production, only from a binding at that application × environment"; `test/ehos_web/controllers/data_session_controller_test.exs`, "refuses a person without the capability, with what to ask for" |
| … through `ehosctl` | pass | full | Closing test, "2. a person without a data role, and one bound in another environment, are refused, and no session object is written": `ehosctl db tunnel` exits 3 and each refusal is recorded as `data.session.open` |
| … for a tunnel | pass, in part | core 3; Check | `test/cluster/data_gateway_test.exs`, "refuses another key, a malformed identifier, one that is no session's, and an ended session" and "refuses a handshake without a client certificate, and plain HTTP". A tunnel the gateway refuses leaves no audit record: [#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722) |
| … through the console | pass, for what the console does | Check; full | The console opens no session: it lists and ends them (step 7). `test/ehos_web/live/data_sessions_live_test.exs`, "refuses to end a session that is not theirs, and records the refusal". Closing test "5. a session ended as the console ends it closes its tunnel, and its connection answers no more" calls `Ehos.DataAccess.end_session/2`, the function the console's **End data session** calls |
| FM-20: a capability removed while a session is open ends it within fifteen seconds | pass | core 3; Check | `data_gateway_test.exs`, "closes the tunnel within fifteen seconds of the person's binding being removed" (`@tag evidence: "FM-20"`); `data_access_test.exs`, "is ended as revoked once its role binding is removed, recorded". On the cluster the gateway often closes the tunnel as "instance closed" before its check sends the end reason, so EHOS's API and the refusal of a new tunnel show the reason: [#1653](https://github.com/EmpoweredHouse/eh-os/issues/1653). A connection opened outside the gateway keeps its rights until the role ends: [#1707](https://github.com/EmpoweredHouse/eh-os/issues/1707) |
| A session's credential refused after it expires, its open connection ended | pass | full; core 1 | Closing test "4. at its end a session's connections end and its sign-in is refused with the governance plane and the operator stopped, also for a role that made a large object"; `test/cluster/keeper_test.exs`, "a session's connections on the primary and on a standby end at its time, with the governance plane, the operator and OpenBao stopped" |
| A session role can neither create a table nor read another schema (P-3) | pass | full; core 2 | Closing tests "1. a reader selects through ehosctl db connect, and is refused an insert", "3. a writer inserts through ehosctl db connect --write, and cannot create a table" (in its schema and in `public`), and "8. no role of an instance, but the instance's own, holds a privilege on more than one schema"; `test/cluster/binding_test.exs`, "a member of the schema's read or write group reads, or writes its rows, and nothing more", with a role made a member as a session's role is |
| No password in EHOS's database, logs or audit record | pass | full; Check | Closing test "7. an opening, a refusal and an end are recorded, and the session's password is in nothing EHOS keeps, returns or logs": not in the audit record, the session's row, the `EhosSession`, the `DatabaseRole`, its Secret, `ehosctl`'s output, or the logs of the governance plane, the operator, both gateway pods and the keeper; `test/ehos/operator/session_test.exs`, "holds the verifier the session carries, never a password". The instance's own log is not searched ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)) |
| D-116's and D-171's confirmation | pass, with the items below | — | Below |

### The records' *Confirmation*

D-116 is read as D-171 amends it: OpenBao makes, renews and drops nothing, and a lease's end is a
session's end. The items not listed pass, each with the test the record names; the step's issue
cites its run.

| Record | Item | Result |
| --- | --- | --- |
| D-116, D-171 | P-3 with a role an `EhosSession` made: a temporary table, another schema, a routine of the migrations | In part. `binding_test.exs` shows each with a role made a member of the group as a session's role is, and point 8 that no role holds two schemas ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)) |
| D-116 | No password in the instance's log after a failed statement | Not shown ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)) |
| D-116 | A resource binding taken down ends its sessions, and no other resource binding's | In Check only: `test/ehos/operator/session_controller_test.exs`, "with no deployment, or one being removed, is ended, and nothing is written"; `data_access_test.exs`, "ends every open session on its application × environment first, recorded, writing nothing to the cluster" |
| D-171 | The keeper signs in and ends an expired session while sessions hold every connection the instance does not reserve | Not shown ([#1601](https://github.com/EmpoweredHouse/eh-os/issues/1601), item 3) |
| D-171 | After an upgrade from 0.28.0, `ehos_sessions` is disarmed and dropped | On an instance made as 0.28.0 left it, not by an upgrade: `sessions_role_test.exs`, "an instance 0.28.0 left the role on keeps it disarmed while a kept schema holds it, …" (core 2) |
| D-171, D-177 | One session signs in within 2 seconds, each of 50 together within 30 | Pass in the load shard of run 44258958729: `test/cluster/data_session_test.exs`, "a session opened alone signs in within 2 seconds, and its end through the API takes its sign-in", "of 50 sessions opened together, each signs in within 30 seconds of its request". The bound of 30 seconds failed twice on a busy node ([#1624](https://github.com/EmpoweredHouse/eh-os/issues/1624)) |
| D-149 | A gateway pod stopped without reporting releases its slots within 30 seconds; a PROXY header from another pod is not believed; the bound on a source address | Shown by unit tests and network rules, not on a cluster ([#1625](https://github.com/EmpoweredHouse/eh-os/issues/1625)) |
| D-149 | A failed revocation stops a deployment | Nothing to show since D-171: no session is revoked. The deployment waits for every session's role to end (`Ehos.Operator.DeploymentController.SessionsFirst`, in Check) |
| D-149, D-179, D-181 | `ehosctl` keeps the data CA and the gateway CA, refuses another server and writes the session's key nowhere | In ehos-tools' tests (EmpoweredHouse/ehos-tools#924). In eh-os, closing test "6. a client other than psql connects through ehosctl db tunnel with the CA verified and channel binding required" shows the CA verified and channel binding required with pgjdbc |
| D-179 | The gateway refuses a frame past 1 MiB and an upgrade without the subprotocol | Not tested: the router sets both ([#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722)) |
| D-186 | A move to another host upgrades the chart | Pass: `test/cluster/move_test.exs`, shard "public certificates" of run 44258958729 |

## The roadmap's "done when"

From [ROADMAP.md, Stage 14](../ROADMAP.md#stage-14--reaching-an-applications-data-through-ehos).

| Part | Result | Notes |
| --- | --- | --- |
| A person bound the capability opens a database session on an application in an environment | pass | Closing tests 1 and 3, with `ehosctl db connect` 0.44.0 |
| One without it is refused | pass | Closing test 2 |
| Both recorded | pass | Closing tests 2 and 7 |
| The credential they were given stops working when it expires | pass | Closing test 4 |
| A tunnel to an application's port | not in this stage | D-149 left it to a decision of its own ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)) |

## Found by the stage and fixed in it

- **The managing role `ehos_sessions` could read and change every application's data on its
  instance**, with one password that never changed: D-171 took OpenBao's part out, and step 3a
  disarms and drops the role (#1527, #1532 and the other OpenBao follow-ups, closed as obsolete).
- **An instance made again under its name got no grants** (#1536, PR #1567).
- **A periodic pass of the operator that took over 5 seconds stopped its sweep** (#1190, fixed as
  #1551 by PR #1562).
- **A step reached `main` without Cluster on `main`**, and the Cluster gate could miss a pull request
  (#1539, #1571, PR #1570, D-176).
- **CI's Cluster job had no CPU for `RolloutTest`'s grants Job** once the keeper ran (#1609, PR
  #1610).
- **Installing EHOS 0.29.0 needed an `ehosctl` with `ehos_platform` 0.18.1** (#1633, PR #1652).
- **A move to another host failed its upgrade**: the gateway CA's admission refused the new
  certificate (#1673, PR #1680, D-186).
- **A data session's role could still sign in from an application's pod after its person lost the
  role binding**: each pass of the data watch ends such a session (#1686, PR #1711).
- **`ehosctl db connect` could not start `psql`** without a terminal (EmpoweredHouse/ehos-tools#976,
  released in `ehosctl` 0.44.0).
- **The changelog and the guide put `ehos_sessions` in 0.23.0**, whose first release is 0.24.0 (#1556,
  `6b7d43d0`, `45db70ed`).
- **The data gateway's close after a session's end** failed its cluster test now and then: the test
  takes either close within the check's time (PR #1658).

## Carried

Moved to the *Hardening* milestone on 18 November 2026, as the user decided, each with a comment
on why and its reason on the issue:

- The user's decisions: [#1075](https://github.com/EmpoweredHouse/eh-os/issues/1075), what a write
  session may execute (an insert where a default calls a routine of the schema is refused); and
  [#1723](https://github.com/EmpoweredHouse/eh-os/issues/1723), whether D-169's bound on recorded
  refusals covers a data session's;
- [#1707](https://github.com/EmpoweredHouse/eh-os/issues/1707), admit a session's role only from the
  data gateway, which the user chose as a second guard to #1686;
- [#1656](https://github.com/EmpoweredHouse/eh-os/issues/1656), a session's answer names no schema,
  so `db connect` sets no search path;
- [#1722](https://github.com/EmpoweredHouse/eh-os/issues/1722), a tunnel the gateway refuses leaves
  no audit record, and two refusals have no test;
- [#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538), the instance's log after a failed
  statement, and P-3 with a role an `EhosSession` made;
- [#1625](https://github.com/EmpoweredHouse/eh-os/issues/1625), a gateway pod held to its own name
  and slots, and three of D-149's cases on a cluster;
- [#1601](https://github.com/EmpoweredHouse/eh-os/issues/1601), the keeper's own stale connections,
  an IPv6-only cluster, and a test with every connection taken;
- [#1604](https://github.com/EmpoweredHouse/eh-os/issues/1604), the keeper's pod and a private image,
  and an instance taken out of the chart's list;
- [#1594](https://github.com/EmpoweredHouse/eh-os/issues/1594) and
  [#1595](https://github.com/EmpoweredHouse/eh-os/issues/1595), a verifier replaced before the role
  is first applied, and an end moved earlier but still ahead;
- [#1568](https://github.com/EmpoweredHouse/eh-os/issues/1568), the operator's account can drop an
  application's role through a second object;
- [#1569](https://github.com/EmpoweredHouse/eh-os/issues/1569), an instance made again may wait an
  hour for its grants;
- [#1624](https://github.com/EmpoweredHouse/eh-os/issues/1624), the test of 50 sessions together
  exceeds 30 seconds on a busy node;
- [#1076](https://github.com/EmpoweredHouse/eh-os/issues/1076), a granted resource binding reads the
  instance's version and its `Database` more than it needs;
- [#1186](https://github.com/EmpoweredHouse/eh-os/issues/1186), the operator's logins to OpenBao for
  secrets' values;
- [#1540](https://github.com/EmpoweredHouse/eh-os/issues/1540), sentences of D-116 that its tools'
  source contradicts;
- [#1572](https://github.com/EmpoweredHouse/eh-os/issues/1572), a pull request can merge while a
  record it adds is proposed;
- [#1091](https://github.com/EmpoweredHouse/eh-os/issues/1091), the sign-in's 413 test times out
  under load.

In ehos-tools: EmpoweredHouse/ehos-tools#983, `db connect` opens a session for nothing when
`script` is missing or is BusyBox's; EmpoweredHouse/ehos-tools#936 and #937, the tunnel's client
and large frames, and a local client that stops reading.

Beyond the stage: a tunnel to an application's port ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)),
an inventory of each instance's connections ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)),
and a second person for production data ([#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072)).

## Deviations

- **The console opens no session.** TESTING.md's row names the console for opening; step 7 gave it
  the list and the end, and a person opens a session with `ehosctl` or the API (#1647).
- **The closing test ends a session through the console's function**, not by a click in a browser,
  as the other closing tests do; the page has LiveView tests (#1668).
- **Steps 2 and 3 were built, released and taken back.** EHOS 0.24.0 to 0.28.0 made
  `ehos_sessions` on each instance; step 3a disarms and drops it, and the guide gives the statement
  for a schema kept from a removed deployment (#1558).
- **Several steps merged before their Cluster job ended** (3a, 3b, 3c, 5). Each one's Cluster on
  `main` is in the table of steps; 3b's failed once on `main` in its own area before it passed.
- **EHOS 0.29.0 opens sessions through the API and runs no data gateway.** It holds step 4 and not
  step 5, so on that release a person signs in with a session's role only from a pod of an
  application bound to its instance (#1707). 0.29.0 also lacks #1686's fix.
- **The full tier ran on a pull request's run.** Run 44258958729 is PR #1715's, as D-183 lets a
  pull request with the label `cluster-full` run every tier; its shard "core 3 of 3" failed only on
  #1718.
