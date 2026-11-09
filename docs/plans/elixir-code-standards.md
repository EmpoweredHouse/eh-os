# Elixir code standards in eh-os

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Elixir code standards milestone](https://github.com/EmpoweredHouse/eh-os/milestone/24).
The plan runs beside the stages, as the user decided on 5 November 2026. It builds
[D-159](../adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)
and
[D-160](../adr/0160-eh-os-s-code-is-behaviour-driven-as-ehos-tools-is-a-collaborator-or-a-setting-a-test-replaces-is-a-behaviour-mocked-with-hammox.md),
both accepted by the user on 5 November 2026 in [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decisions | ☑ | [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201); [#1205](https://github.com/EmpoweredHouse/eh-os/pull/1205) |
| 1 · A session works with the skills that eh-os pins, and they cover eh-os's code | ☑ | [#1214](https://github.com/EmpoweredHouse/eh-os/issues/1214); [ehos-tools#816](https://github.com/EmpoweredHouse/ehos-tools/pull/816), [#1234](https://github.com/EmpoweredHouse/eh-os/pull/1234); follow-up [#1239](https://github.com/EmpoweredHouse/eh-os/issues/1239) |
| 2 · The developer tools are an application of their own | ☑ | [#1213](https://github.com/EmpoweredHouse/eh-os/issues/1213); [#1223](https://github.com/EmpoweredHouse/eh-os/pull/1223); follow-up [#1224](https://github.com/EmpoweredHouse/eh-os/issues/1224) |
| 3 · Behaviours take their implementation beside them, mocked with Hammox | ☑ | [#1216](https://github.com/EmpoweredHouse/eh-os/issues/1216); [#1219](https://github.com/EmpoweredHouse/eh-os/pull/1219), [#1228](https://github.com/EmpoweredHouse/eh-os/pull/1228), [#1233](https://github.com/EmpoweredHouse/eh-os/pull/1233); follow-ups [#1217](https://github.com/EmpoweredHouse/eh-os/issues/1217), [#1218](https://github.com/EmpoweredHouse/eh-os/issues/1218), [#1225](https://github.com/EmpoweredHouse/eh-os/issues/1225), [#1229](https://github.com/EmpoweredHouse/eh-os/issues/1229), [#1232](https://github.com/EmpoweredHouse/eh-os/issues/1232) |
| 4 · Every way out is a behaviour, and no test hook stays in production code | ☑ | [#1243](https://github.com/EmpoweredHouse/eh-os/issues/1243); [#1246](https://github.com/EmpoweredHouse/eh-os/pull/1246), [#1247](https://github.com/EmpoweredHouse/eh-os/pull/1247), [#1251](https://github.com/EmpoweredHouse/eh-os/pull/1251); follow-up [#1248](https://github.com/EmpoweredHouse/eh-os/issues/1248) (fixed) |
| 5 · A setting a test varies is read through a behaviour | ☑ | [#1260](https://github.com/EmpoweredHouse/eh-os/issues/1260); [#1265](https://github.com/EmpoweredHouse/eh-os/pull/1265), [#1267](https://github.com/EmpoweredHouse/eh-os/pull/1267), [#1268](https://github.com/EmpoweredHouse/eh-os/pull/1268), [#1269](https://github.com/EmpoweredHouse/eh-os/pull/1269), [#1277](https://github.com/EmpoweredHouse/eh-os/pull/1277), [#1281](https://github.com/EmpoweredHouse/eh-os/pull/1281), [#1294](https://github.com/EmpoweredHouse/eh-os/pull/1294), [#1315](https://github.com/EmpoweredHouse/eh-os/pull/1315), [#1336](https://github.com/EmpoweredHouse/eh-os/pull/1336); follow-ups [#1262](https://github.com/EmpoweredHouse/eh-os/issues/1262), [#1266](https://github.com/EmpoweredHouse/eh-os/issues/1266), [#1295](https://github.com/EmpoweredHouse/eh-os/issues/1295), [#1316](https://github.com/EmpoweredHouse/eh-os/issues/1316), [#1330](https://github.com/EmpoweredHouse/eh-os/issues/1330), [#1333](https://github.com/EmpoweredHouse/eh-os/issues/1333), [#1334](https://github.com/EmpoweredHouse/eh-os/issues/1334), [#1335](https://github.com/EmpoweredHouse/eh-os/issues/1335) |
| 6 · Each context is a boundary, and the web layer calls only contexts | ☑ | [#1249](https://github.com/EmpoweredHouse/eh-os/issues/1249); [#1261](https://github.com/EmpoweredHouse/eh-os/pull/1261), [#1273](https://github.com/EmpoweredHouse/eh-os/pull/1273), [#1274](https://github.com/EmpoweredHouse/eh-os/pull/1274), [#1278](https://github.com/EmpoweredHouse/eh-os/pull/1278), [#1283](https://github.com/EmpoweredHouse/eh-os/pull/1283), [#1286](https://github.com/EmpoweredHouse/eh-os/pull/1286), [#1287](https://github.com/EmpoweredHouse/eh-os/pull/1287), [#1290](https://github.com/EmpoweredHouse/eh-os/pull/1290), [#1300](https://github.com/EmpoweredHouse/eh-os/pull/1300), [#1303](https://github.com/EmpoweredHouse/eh-os/pull/1303), [#1308](https://github.com/EmpoweredHouse/eh-os/pull/1308), [#1309](https://github.com/EmpoweredHouse/eh-os/pull/1309), [#1317](https://github.com/EmpoweredHouse/eh-os/pull/1317), [#1314](https://github.com/EmpoweredHouse/eh-os/pull/1314), [#1321](https://github.com/EmpoweredHouse/eh-os/pull/1321), [#1325](https://github.com/EmpoweredHouse/eh-os/pull/1325), [#1327](https://github.com/EmpoweredHouse/eh-os/pull/1327), [#1328](https://github.com/EmpoweredHouse/eh-os/pull/1328), [#1331](https://github.com/EmpoweredHouse/eh-os/pull/1331), [#1339](https://github.com/EmpoweredHouse/eh-os/pull/1339), [#1341](https://github.com/EmpoweredHouse/eh-os/pull/1341), [#1342](https://github.com/EmpoweredHouse/eh-os/pull/1342), [#1344](https://github.com/EmpoweredHouse/eh-os/pull/1344), [#1346](https://github.com/EmpoweredHouse/eh-os/pull/1346), [#1347](https://github.com/EmpoweredHouse/eh-os/pull/1347), [#1350](https://github.com/EmpoweredHouse/eh-os/pull/1350), [#1352](https://github.com/EmpoweredHouse/eh-os/pull/1352), [#1353](https://github.com/EmpoweredHouse/eh-os/pull/1353), [#1354](https://github.com/EmpoweredHouse/eh-os/pull/1354), [#1355](https://github.com/EmpoweredHouse/eh-os/pull/1355), [#1356](https://github.com/EmpoweredHouse/eh-os/pull/1356); follow-ups [#1270](https://github.com/EmpoweredHouse/eh-os/issues/1270), [#1271](https://github.com/EmpoweredHouse/eh-os/issues/1271), [#1272](https://github.com/EmpoweredHouse/eh-os/issues/1272), [#1288](https://github.com/EmpoweredHouse/eh-os/issues/1288), [#1297](https://github.com/EmpoweredHouse/eh-os/issues/1297), [#1302](https://github.com/EmpoweredHouse/eh-os/issues/1302), [#1306](https://github.com/EmpoweredHouse/eh-os/issues/1306), [#1307](https://github.com/EmpoweredHouse/eh-os/issues/1307), [#1313](https://github.com/EmpoweredHouse/eh-os/issues/1313), [#1318](https://github.com/EmpoweredHouse/eh-os/issues/1318), [#1326](https://github.com/EmpoweredHouse/eh-os/issues/1326), [#1329](https://github.com/EmpoweredHouse/eh-os/issues/1329), [#1343](https://github.com/EmpoweredHouse/eh-os/issues/1343), [#1351](https://github.com/EmpoweredHouse/eh-os/issues/1351) |
| 7 · Changesets where input meets a schema, and queries inside their context | ☑ | [#1215](https://github.com/EmpoweredHouse/eh-os/issues/1215); [#1220](https://github.com/EmpoweredHouse/eh-os/pull/1220), [#1230](https://github.com/EmpoweredHouse/eh-os/pull/1230), [#1242](https://github.com/EmpoweredHouse/eh-os/pull/1242); follow-ups [#1226](https://github.com/EmpoweredHouse/eh-os/issues/1226), [#1227](https://github.com/EmpoweredHouse/eh-os/issues/1227), [#1231](https://github.com/EmpoweredHouse/eh-os/issues/1231) |
| 8 · Flat control flow | ☑ | [#1363](https://github.com/EmpoweredHouse/eh-os/issues/1363); [#1374](https://github.com/EmpoweredHouse/eh-os/pull/1374), [#1379](https://github.com/EmpoweredHouse/eh-os/pull/1379), [#1380](https://github.com/EmpoweredHouse/eh-os/pull/1380), [#1381](https://github.com/EmpoweredHouse/eh-os/pull/1381), [#1382](https://github.com/EmpoweredHouse/eh-os/pull/1382), [#1383](https://github.com/EmpoweredHouse/eh-os/pull/1383); follow-ups [#1369](https://github.com/EmpoweredHouse/eh-os/issues/1369), [#1372](https://github.com/EmpoweredHouse/eh-os/issues/1372), [#1373](https://github.com/EmpoweredHouse/eh-os/issues/1373), [#1384](https://github.com/EmpoweredHouse/eh-os/issues/1384) |
| 9 · Documentation in the code | ☑ | [#1405](https://github.com/EmpoweredHouse/eh-os/issues/1405); [#1426](https://github.com/EmpoweredHouse/eh-os/pull/1426), [ehos-tools#859](https://github.com/EmpoweredHouse/ehos-tools/pull/859), [#1427](https://github.com/EmpoweredHouse/eh-os/pull/1427); follow-ups [#1423](https://github.com/EmpoweredHouse/eh-os/issues/1423), [#1424](https://github.com/EmpoweredHouse/eh-os/issues/1424) |
| 10 · Tests that read as scenarios, and properties where examples miss cases | ☑ | [#1403](https://github.com/EmpoweredHouse/eh-os/issues/1403); [#1428](https://github.com/EmpoweredHouse/eh-os/pull/1428), [#1429](https://github.com/EmpoweredHouse/eh-os/pull/1429), [#1431](https://github.com/EmpoweredHouse/eh-os/pull/1431), [#1432](https://github.com/EmpoweredHouse/eh-os/pull/1432), [#1433](https://github.com/EmpoweredHouse/eh-os/pull/1433), [#1434](https://github.com/EmpoweredHouse/eh-os/pull/1434), [#1435](https://github.com/EmpoweredHouse/eh-os/pull/1435); took [#1369](https://github.com/EmpoweredHouse/eh-os/issues/1369); follow-ups [#1415](https://github.com/EmpoweredHouse/eh-os/issues/1415), [#1416](https://github.com/EmpoweredHouse/eh-os/issues/1416), [#1417](https://github.com/EmpoweredHouse/eh-os/issues/1417), [#1418](https://github.com/EmpoweredHouse/eh-os/issues/1418), [#1419](https://github.com/EmpoweredHouse/eh-os/issues/1419) |
| 11 · A test holds the rules | ☑ | [#1362](https://github.com/EmpoweredHouse/eh-os/issues/1362); [#1376](https://github.com/EmpoweredHouse/eh-os/pull/1376), [#1411](https://github.com/EmpoweredHouse/eh-os/pull/1411), [#1420](https://github.com/EmpoweredHouse/eh-os/pull/1420), [#1421](https://github.com/EmpoweredHouse/eh-os/pull/1421), [#1407](https://github.com/EmpoweredHouse/eh-os/pull/1407), [#1408](https://github.com/EmpoweredHouse/eh-os/pull/1408); follow-ups [#1364](https://github.com/EmpoweredHouse/eh-os/issues/1364), [#1365](https://github.com/EmpoweredHouse/eh-os/issues/1365), [#1366](https://github.com/EmpoweredHouse/eh-os/issues/1366), [#1367](https://github.com/EmpoweredHouse/eh-os/issues/1367), [#1368](https://github.com/EmpoweredHouse/eh-os/issues/1368) (fixed), [#1412](https://github.com/EmpoweredHouse/eh-os/issues/1412), [#1413](https://github.com/EmpoweredHouse/eh-os/issues/1413) |

**Current:** steps 0 to 11 are done. Step 5 ended with no test changing `Application` or process
environment outside `test/support/cluster/`; step 6 with no context listing `dirty_xrefs:`, after
the user chose the new contexts `Ehos.Review`, `Ehos.EnvironmentLifecycle` and
`Ehos.SignInSessions`, the `Promotion` schema in `Ehos.Deployments`, and protocols for what
`Ehos.Authority` and `Ehos.Audit` ask of a principal, with each context labelling its own (#1249). Step 7 keeps `Repo.transact/2` where
its text says `Ecto.Multi`: under OTP 28 Dialyzer refuses every call into `Ecto.Multi` (#1215).
Step 8 left no `case` or `with` inside another in `lib/` or the developer tools, and two
credo checks of eh-os's own fail a new one (#1363); step 10 flattened the 39 in the tests and
emptied the check's exclusions (#1369). Step 11's conventions test runs in `mix check` (#1362), and its list of files written before a rule
is empty; CI on the last merges did not reach the tests, and the milestone's close runs them.
Step 9 left every moduledoc in `lib/` with two records at most and no issue, as the user decided,
and `mix check` holds every public function's `@spec` and every doc's references (#1405).
Step 10 left each area's tests with their mocks in `mock_<callback>` helpers at the bottom, known
answers compared whole, and `stream_data` properties for `ehos.yaml`, quotas, derived names and
the audit bound; no property found a defect reachable from outside (#1403).

**Next:** the plan is done; the milestone closes once its follow-ups are settled or moved.

## Context

A senior Elixir developer's review recommended three things for EHOS's code: changesets where Ecto
is used, behaviours that structure the code and make it testable, and code split into OTP
applications. ehos-tools took the second as T-20 in October 2026, and the `ehos-dev:elixir` skill
teaches it. eh-os kept its own rules. An audit on 5 November 2026 measured where eh-os stands, area
by area. The counts come from `grep`, credo and an AST walk, so they are estimates; each step
measures its own area again before it starts.

### What the audit found, by area

| Area | Today | Steps |
| --- | --- | --- |
| The skills a session uses | `.claude/settings.json` pins `ehos-dev` 0.11.0, and a session can hold 0.10.0, which has no `ehos-dev:pull-request`. `ehos-dev:elixir` says nothing about Ecto, changesets, contexts or supervision; `ehos-app:elixir` has `references/data.md`, and only `ehos-app` has `elixir-anti-patterns-review`. `.claude/review.md` still asks for Mox mocks | 1 |
| Structure and OTP applications | One OTP application (D-26). `Ehos.Dev`, about 5,300 lines of developer tools, is compiled into the production image with `ehos_platform`. 6 boundaries for about 30 contexts. The largest modules: `Ehos.Deployments` 2,680 lines, `Ehos.Operator.DeploymentController` 2,205, `Ehos.Promotions` 1,931, `EhosWeb.ApplicationLive` 1,873. 3 modules of the web layer query the database themselves | 2, 6 |
| Behaviours | 6 behaviours, no `XImpl`, the default implementation named in code, Mox mocks. Ways out with no behaviour: DNS in `Ehos.Mail.Relay` (a function read from configuration), the clock (71 direct reads of `DateTime.utc_now/0`, `System.os_time/1` and `System.system_time/1`), HTTP to OpenBao, GitHub and the log store (`Req.Test` through configuration) | 3, 4 |
| Settings and test hooks | 190 `Application.put_env`/`System.put_env` calls in 60 test files; 91 of 294 test modules outside the cluster tests are `async: false`. Test hooks that no production configuration sets: `:rate_limits` (20 of the calls), `Ehos.Mail.Relay`'s `:lookup`, the timings of `Ehos.Telemetry.Follower` and `EhosWeb.LogController`, the `plug:` entries of `Req.Test` in `config/test.exs`. Supervised processes switched off for tests with `enabled: false` and `interval_ms: nil` | 4, 5 |
| Ecto and changesets | 15 of 41 schemas have a changeset; 42 of 62 forms are built from a map; no `Ecto.Multi`. Much of the rest is deliberate: input refused by parsers and JSON Schema, idempotent `insert_all` with `on_conflict`, conditional `update_all` against races | 7 |
| Control flow | About 104 `case` or `with` blocks inside another; 176 of 447 `with` blocks have an `else` | 8 |
| Documentation and language | About 230 public functions in `lib/` without `@spec` (credo's `Readability.Specs`), 113 of them in controllers and 48 in components. 12 of 306 modules say `@moduledoc false`. About 2,700 citations of records and issues in `lib/`. No ExDoc build, so nothing checks that a doc's references resolve. The pages under `docs/` and the console's words have their own plans | 9 |
| Tests | Real PostgreSQL in the SQL sandbox, 322 tests tagged with what they prove, a coverage floor of 94%. 486 `expect`/`stub` calls in test bodies and no `mock_<function>` helper. 0 property tests, though `CONTRIBUTING.md` asks for them | 3, 10 |

What already holds, and stays: one OTP application for EHOS
([D-26](../adr/0026-one-image-two-roles.md)) with module boundaries checked at compile time; the
tests against a real database, with groups that keep shared fixtures apart; credo `--strict`,
dialyzer and sobelow in `mix check`; English documentation written with the `ehos-dev:voice` skill.

What the review's material holds that this plan does not take, and why:

- A root module per application that only `defdelegate`s. eh-os's contexts are already the API
  their callers use; step 6 makes that a rule the compiler checks.
- ExMachina factories. The fixture modules in `test/support/fixtures/` do the same job, and a second
  way to build test data would split the suite.
- A tracing decorator on every implementation. EHOS's telemetry has its own design
  ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)),
  and a decision about tracing goes there.
- A context as a behaviour for every caller. eh-os's LiveView and controller tests run the real
  context against the database, which is what they prove; a context gets a behaviour only where a
  caller's test should not run it, as step 3 lists.

### How each step is done

Each step runs through its issue (`ehos-dev:stage-issue`). Code follows `ehos-dev:elixir`, and from
step 1 on its references for data and structure. A decision past the threshold gets its record
first (`ehos-dev:write-adr`). A change to what the architecture names updates its pages
(`ehos-dev:architecture`). Text a person reads follows `ehos-dev:voice`. Each pull request is
reviewed with `ehos-dev:pre-pr-review`, which from step 1 on includes the anti-patterns review, and
opened with `ehos-dev:pull-request`.

## Steps

### 0 · The decisions

D-159 and D-160, written as proposed, and this plan. Once the user accepts both: `CONTRIBUTING.md`
("Code", "Tests") and `AGENTS.md` state the rules, `AGENTS.md` drops "mocks here use `Mox`, not
`Hammox`", and `.claude/review.md` ("Elixir and OTP") asks for Hammox mocks and `XImpl` in place of
Mox. The rules include both halves of `ehos-dev:elixir`'s rule 4: no test hook in production code,
and no error that prints the value of a credential, a secret or the environment.
`ehos-dev:architecture` updates [Components and
interfaces](../architecture/platform/components-and-interfaces.md) for D-159. Ends with the records
accepted and the rules merged ([#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201)).

### 1 · A session works with the skills that eh-os pins, and they cover eh-os's code

In eh-os: `mix ehos.doctor` warns when the `ehos-dev` that Claude Code holds is older than the tag
`.claude/settings.json` pins, and says to run `/reload-plugins`, if Claude Code's plugin directory
lets it tell. In ehos-tools, through an issue of its own: `ehos-dev:elixir` gains a reference for
data (contexts own their queries, changesets for input, `Ecto.Multi`, constraints mapped to
refusals), adapted from `ehos-app:elixir`'s `references/data.md`, and one for structure (contexts,
boundaries, supervision, where a GenServer reads its configuration); `elixir-anti-patterns-review`
becomes a skill of `ehos-dev` too, and `ehos-dev:pre-pr-review` runs it on Elixir. eh-os then pins
the release that has them. Depends on step 0. Ends with the skills released and pinned, and with a
session in eh-os that lists them.

### 2 · The developer tools are an application of their own

D-159: `Ehos.Dev`, its modules under `lib/ehos/dev/` and the 11 tasks that are `classify_to:
Ehos.Dev` move to `tools/ehos_dev`, with their tests from `test/ehos/dev/` and `test/mix/tasks/`
and the two `EhosPlatform` mocks from `test/test_helper.exs`, which go to the tools'
`test/support/mocks.ex`. The tests of the product's tasks, `ehos.gen.crds_test.exs` and
`ehos.release.file_test.exs`, stay. eh-os takes it as
`{:ehos_dev, path: "tools/ehos_dev", only: [:dev, :test]}`. The tools' `mix.exs` shares eh-os's
`mix.lock` and `deps/`, has its own `build_path`, and names, with no `only:` of their own,
`ehos_platform`, `ehos_diagrams`, `ehos_design` and `boundary`, and test-only Hammox, credo and
dialyxir for its gate. A test requires the two `ehos_design` pins to be one ref, and
`pins_test.exs` reads the tools' `mix.exs` for `ehos_platform`; Renovate updates the two
`ehos_design` pins together. The `@compile {:no_warn_undefined, …}` lines go, and `plt_add_apps`
names `ehos_diagrams` in the tools' project. The tools find the checkout's root in place of
`File.cwd!/0`. `mix check` compiles the tools with warnings as errors and runs their tests with a
coverage floor, credo and dialyzer; eh-os's root runs `deps.unlock --check-unused`. A test of
eh-os fails when a module under `lib/` calls `Ehos.Dev`, `EhosPlatform` or `EhosDiagrams`. CI's
workflows and Renovate's configuration follow the paths. Depends on step 0. Ends with an image
built from the branch that contains neither `Ehos.Dev` nor `ehos_platform`, and with every
`mix ehos.*` task running from the root as before.

### 3 · Behaviours take their implementation beside them, mocked with Hammox

D-160: Hammox in place of Mox; every mock of eh-os in `test/support/mocks.ex`, including the one in
`test/support/sign_in_clients_mock.ex`. Step 2 moves the two `EhosPlatform` mocks to the tools;
whichever of the two steps merges second takes the other's change to `test/test_helper.exs`. The six
behaviours (`Ehos.Health`, `Ehos.SignIn.Clients`, `Ehos.Environments.Cluster`,
`Ehos.Installation.Cluster`, `Ehos.Deployments.Cluster`, `Ehos.Operator.Kube`) take their
implementation as `XImpl` in the same file, name it in `config/config.exs` under an `:impl` key that
`config/runtime.exs` never writes, and read it with `current/0`. `Ehos.Deployments.Cluster` reads at
each call while the cluster test in `test/support/cluster/deployments.exs` swaps in a writer that
dies before it writes; the step gives that test another way, or records why the runtime read stays.
Each implementation's own test goes through `Hammox.Protect` where it reaches no real resource. The
tests of the health check, the sign-in clients and the installation move their `expect`s into
`mock_<function>` helpers; those of the environments', deployments' and operator's mocks (about 420
calls in 64 files) move in step 10, once steps 4 and 5 have rewritten the same tests. The step also
lists the modules whose callers' tests should not run them, such as the cluster's side of a context,
and gives each a behaviour. A test that Hammox finds calling a mock with the wrong types is fixed in
this step. Takes up [#1128](https://github.com/EmpoweredHouse/eh-os/issues/1128) if it is still
open. Depends on step 0.

### 4 · Every way out is a behaviour, and no test hook stays in production code

`Ehos.Mail.Relay`'s `:lookup` becomes a DNS behaviour. `:rate_limits`, which no production
configuration sets, goes: each limit is a constant of the code that applies it, and a test that
needs a smaller one replaces the limiter through a behaviour. A clock behaviour, `Ehos.Clock`,
replaces `DateTime.utc_now/0`, `System.os_time/1` and `System.system_time/1` where a test must say
what time it is: token expiry, credentials, the refresh store, the expirers, the pruner, the
follower and sign-in; where no test cares, the code keeps reading the clock. Tests that wait with
`Process.sleep/1` for time to pass, about 30 outside the cluster tests, `expect` the time instead.
The HTTP clients of OpenBao, GitHub's keys and the log store become behaviours. Only the `plug:`
entries in `config/test.exs` are test hooks: `Req.Test` moves into each `XImpl`'s own test as a
`plug:` option of the call, validated and merged before the client's fixed bounds (redirects, size,
timeout), never after them. The proxy that `config/runtime.exs` gives GitHub's keys from
`EHOS_EGRESS_PROXY` (D-125) stays a setting, named and validated, under step 5. The cluster tests
`test/cluster/secret_store_test.exs` and `test/cluster/secrets_test.exs`, which reach OpenBao
through a port forward, pass that option to the call too. Depends on step 3.

### 5 · A setting a test varies is read through a behaviour

D-160: each context whose settings a test varies gets a settings behaviour, and its tests `expect`
the values in place of `Application.put_env/3`. One pull request per area, in the order of how many
tests each one holds back: mail and the mailer, quotas and ephemeral environments, sign-in limits,
promotions' four eyes, installation, credentials, GitHub's keys and their proxy, telemetry, the
operator. Each pull request turns the area's tests to `async: true`, and says how many remain
`async: false` and why. The defaults of a setting are in one place, the function that
`config/runtime.exs` calls (`from_env!` or one it calls); the settings `XImpl` fetches each key with
no default of its own, and that function's test holds each default, four eyes first. The timings
that `Ehos.Telemetry.Follower` (`:lasts`, `:check_every`, `:answer_within`) reads for a test
become its start options; `EhosWeb.LogController`'s `:heartbeat`, read in a request, becomes a
callback of the telemetry settings behaviour. The operator's environment keeps its boot check:
`config/runtime.exs` records a refused value as `environment_error`, and the operator raises with
it when it starts, so the operator's role stops at boot while the governance role, which reads the
same file, does not.

The 11 GenServers take their settings, their collaborators and their name as start options, each
defaulting to its production value, so a test starts its own instance with `start_supervised/1`.
Whether the application starts one stays a validated setting, read by the pure
`Ehos.Application.children/1`, which `config/dev.exs` and `config/conformance.exs` keep setting
(the poller and the expirers stay off when EHOS runs from source, D-65, D-98) and `config/test.exs`
sets for tests. A test of `children/1` with production settings holds that the expirers, the
pruner, `Ehos.Audit.Unrecorded`, `Ehos.DeploymentIdentities.Refusals` and the trusted repositories
start. A test that needs the application's instance stays `async: false` and says why.
`Ehos.Authority`'s `:bindings_lock` stays in `config/test.exs`, compiled in on purpose so a release
cannot turn the global lock off; only `Ehos.Unboxed`'s `put_env` of it goes.
`test/test_helper.exs`'s operator environment moves to `config/test.exs` or to start options.
Depends on step 3. Ends with no `put_env` under `test/`, apart from the scripts in
`test/support/cluster/`, which run in a release.

### 6 · Each context is a boundary, and the web layer calls only contexts

Each context under `Ehos` (`Deployments`, `Promotions`, `Environments`, `Applications`, `Builds`,
`Secrets`, `Authority`, `Accounts`, `SignIn`, `Mail` and the others) becomes a `boundary` of its own
with the modules it exports, so a call into another context's inner module is a compile error. The
step starts by listing today's calls between contexts, and opens a decision record if the list
shows a cycle that changes what the architecture names. `EhosWeb.EnvironmentLive`,
`EhosWeb.EnvironmentsLive` and `EhosWeb.EnvironmentController`, which query the database themselves
today, call their context instead. Controllers and LiveViews call contexts and render; a call that
stitches two contexts together moves into a context. Then `Ehos.Deployments`,
`Ehos.Operator.DeploymentController`, `Ehos.Promotions` and `EhosWeb.ApplicationLive` split along
the seams the boundaries show, each module a part a reader can hold at once. Depends on step 3.

### 7 · Changesets where input meets a schema, and queries inside their context

A form in the console is built from a changeset, schemaless where no schema holds the fields, so a
wrong value shows next to its field. A schema written from a person's or an API's input has a
changeset that casts and validates it. An insert that can collide on a unique index maps the
collision with `unique_constraint/3` to a refusal, in place of a raised error. What stays as it is,
with the reason in `CONTRIBUTING.md`: a record EHOS writes for itself (a token, an audit event); an
`insert_all` or `update_all` with `on_conflict` or a `where` that makes a decision idempotent or
safe from a race, as `Ehos.Builds` and `Ehos.Promotions` do; input that `Ehos.JsonSchema` or a
parser already refuses. `Ecto.Multi` replaces a `Repo.transaction/1` where it names the steps of one
decision better, starting with the deployment and promotion decisions; a transaction that is one
step stays. A query lives in the context that owns its schema. Depends on nothing.

### 8 · Flat control flow

The `case` and `with` blocks inside another are given names as functions, and the `with … else`
blocks that only pass errors through lose their `else`. Area by area, after the area's step 6 split
where there is one, so a function is not rewritten twice. A credo check, from a library if one
fits, fails a new nested block. Depends on step 6.

### 9 · Documentation in the code

Credo's `Readability.Specs` is turned on, and the about 230 public functions it lists get a `@spec`.
A public function without a `@doc` gets one, and a module's `@moduledoc` starts with what the module
does for its caller. `ex_doc` builds the reference of the code in `mix check`, with its warnings as
failures, so a reference to a module or a function that is gone fails. The step decides, with the
user, how many records and issues a `@moduledoc` cites, and changes `ehos-dev:elixir` in ehos-tools
if the rule changes. The pages under `docs/` and the console's words stay with the plans that own
them: [architecture-documentation.md](architecture-documentation.md) and
[console-clarity.md](console-clarity.md). Depends on step 6, so a module is documented once it has
its final shape.

### 10 · Tests that read as scenarios, and properties where examples miss cases

The tests of each area take the shape of `ehos-dev:elixir`'s rule 7: named for what the code does,
comparing whole results with `==` where the rest can be known, success first, `mock_<function>`
helpers at the bottom, including those step 3 left for the environments', deployments' and
operator's mocks. `stream_data` becomes a test dependency, with properties for the code whose inputs
are open: the parser of `ehos.yaml`, the quota arithmetic, the names EHOS derives (environments,
schemas, hosts) and their limits, and the bounding of audit details. If the user decides that no
property is worth it, the rule goes from `CONTRIBUTING.md` in place of this part. Depends on step 5,
so a test is rewritten once its settings no longer need `put_env`.

### 11 · A test holds the rules

A conventions test, as T-20 asks of ehos-tools: it fails when a file under `test/` calls
`Application.put_env/3` or `System.put_env/2`; when a module under `lib/` that is not an `XImpl`
runs a program, calls HTTP, resolves DNS, reads the process environment or sends mail through the
mailer; and when a module of the web layer calls `Ehos.Repo`. The clock and randomness stay a
reviewer's question, since only a reader can tell where a test must say what they return. Step 2
already holds that nothing under `lib/` calls `Ehos.Dev`. The test has two lists of its own. The
first excludes the path `test/support/cluster/` for good, with its reason: those scripts run in a
release rather than in the test's VM. The second names each file written before a rule, with the
rule it breaks; a file leaves it when its area moves, a file not on it fails, and the list is empty
at the end. The first list also excludes `test/apps/`, the applications a cluster test deploys,
which are not EHOS's tests. A third list holds the one exception the user allowed in #1260, which
stays: `take_release_token/0` of `test/support/ehosctl.ex` deletes `EHOSCTL_RELEASE_TOKEN`.
Depends on steps 2 to 6. Ends with the test in `mix check`, the second list empty, and the plan's
evidence on its issue.
