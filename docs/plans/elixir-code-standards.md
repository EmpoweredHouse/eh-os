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
both proposed in [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decisions | ◐ | [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201) |
| 1 · The developer tools are an application of their own | ☐ | |
| 2 · Behaviours take their implementation beside them, mocked with Hammox | ☐ | |
| 3 · No test hook in production code, and a clock a test can set | ☐ | |
| 4 · A setting a test varies is read through a behaviour, and its tests run at once | ☐ | |
| 5 · Each context is a boundary of its own | ☐ | |
| 6 · Changesets where a person's input meets a schema | ☐ | |
| 7 · Flat control flow, specs and tests that read as scenarios | ☐ | |
| 8 · Properties where examples miss cases | ☐ | |
| 9 · A test holds the rules | ☐ | |

**Current:** step 0. D-159 and D-160 are written as proposed, and the user decides on them.

**Next:** once both are accepted, step 0 writes the rules into `CONTRIBUTING.md` and `AGENTS.md`,
and step 1 starts. Steps 1 and 2 do not depend on each other.

## Context

A senior Elixir developer's review recommended three things for EHOS's code: changesets where Ecto
is used, behaviours that structure the code and make it testable, and code split into OTP
applications. ehos-tools took the second as T-20 in October 2026, and the `ehos-dev:elixir` skill
teaches it. eh-os kept its own rules. An audit on 5 November 2026 measured where eh-os stands. The
counts come from `grep`, credo and an AST walk, so they are estimates; each step measures its own
area again before it starts.

| What | Today |
| --- | --- |
| Behaviours (`@callback`) | 6, with no `XImpl` and Mox mocks |
| `Application.put_env`/`System.put_env` in tests | 190, in about 40 files |
| Test modules with `async: false`, cluster tests left out | 92 of 294 |
| `expect`/`stub` in test bodies, and `mock_<function>` helpers | 486, and 0 |
| Direct reads of the clock in `lib/` | 48 |
| Boundaries (`use Boundary`) | 6: `Ehos`, `EhosWeb`, `Ehos.Operator`, `Ehos.Cluster`, `Ehos.Dev`, `Ehos.Application` |
| The largest modules | `Ehos.Deployments` 2,680 lines, `Ehos.Operator.DeploymentController` 2,205, `Ehos.Promotions` 1,931, `EhosWeb.ApplicationLive` 1,873 |
| Schemas with a changeset | 15 of 41; forms built from a map, not a changeset: 42 of 62 |
| `case` or `with` inside another, and `with … else` | about 104, and 176 of 447 `with` blocks |
| Public functions in `lib/` without `@spec` (credo's `Readability.Specs`) | 232, of which 113 in controllers and 48 in components |
| Property tests | 0; `CONTRIBUTING.md` asks for them, and `stream_data` is not a dependency |

What already holds, and stays: one OTP application for EHOS ([D-26](../adr/0026-one-image-two-roles.md)) with module boundaries checked
at compile time; tests against a real PostgreSQL in the SQL sandbox, with groups that keep shared
fixtures apart; 322 tests tagged with what they prove; a coverage floor of 94%; credo `--strict`,
dialyzer and sobelow in `mix check`; English documentation written with the `ehos-dev:voice` skill.

What the review's material holds that this plan does not take, and why:

- A root module per application that only `defdelegate`s. eh-os's contexts are already the API
  their callers use; step 5 makes that a rule the compiler checks.
- ExMachina factories. The fixture modules in `test/support/fixtures/` do the same job, and a second
  way to build test data would split the suite.
- A tracing decorator on every implementation. EHOS's telemetry has its own design ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)), and a
  decision about tracing goes there.
- No decision record or issue cited in a `@moduledoc`. The `ehos-dev:elixir` skill allows a
  citation that outlives the work; step 7 decides how many a module carries.

## Steps

### 0 · The decisions

D-159 and D-160, written as proposed, and this plan. Once the user accepts both: `CONTRIBUTING.md`
("Code", "Tests") and `AGENTS.md` state the rules, `AGENTS.md` drops "mocks here use `Mox`, not
`Hammox`", and `.claude/review.md` names them for a reviewer. `ehos-dev:architecture` updates
[Components and interfaces](../architecture/platform/components-and-interfaces.md) for D-159. Ends
with the records accepted and the rules merged
([#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201)).

### 1 · The developer tools are an application of their own

D-159: `Ehos.Dev`, its modules under `lib/ehos/dev/` and the 11 tasks that are `classify_to:
Ehos.Dev` move to `tools/ehos_dev`, with their tests from `test/ehos/dev/` and `test/mix/tasks/`.
eh-os takes it as `{:ehos_dev, path: "tools/ehos_dev", only: [:dev, :test]}`. `ehos_platform` and
`ehos_diagrams` move to its `mix.exs`, and the `@compile {:no_warn_undefined, …}` lines go. `mix
check` runs its tests with a coverage floor, and credo and dialyzer cover it. CI's workflows and
Renovate's configuration follow the paths. Depends on step 0. Ends with an image built from the
branch that contains neither `Ehos.Dev` nor `ehos_platform`, and with every `mix ehos.*` task
running from the root as before.

### 2 · Behaviours take their implementation beside them, mocked with Hammox

D-160: Hammox in place of Mox; every mock in `test/support/mocks.ex`, including the one in
`test/support/sign_in_clients_mock.ex`. The six behaviours (`Ehos.Health`, `Ehos.SignIn.Clients`,
`Ehos.Environments.Cluster`, `Ehos.Installation.Cluster`, `Ehos.Deployments.Cluster`,
`Ehos.Operator.Kube`) take their implementation as `XImpl` in the same file, name it in
`config/config.exs`, and read it with `current/0`. Each implementation's own test goes through
`Hammox.Protect` where it reaches no real resource. The tests that call a mock move their
`expect`s into `mock_<function>` helpers. A test that Hammox finds calling a mock with the wrong
types is fixed in this step. Takes up
[#1128](https://github.com/EmpoweredHouse/eh-os/issues/1128) if it is still open. Depends on step 0.

### 3 · No test hook in production code, and a clock a test can set

`Ehos.Mail.Relay`'s `:lookup` becomes a DNS behaviour. The timings that `Ehos.Telemetry.Follower`
(`:lasts`, `:check_every`, `:answer_within`) and `EhosWeb.LogController` (`:heartbeat`) read for a
test become a behaviour or a setting under D-160. A clock behaviour, `Ehos.Clock`, replaces
`DateTime.utc_now/0` where a test must say what time it is: token expiry, the expirers, the pruner
and sign-in; where no test cares, the code keeps reading the clock. Tests that wait with
`Process.sleep/1` for time to pass, 34 outside the cluster tests, `expect` the time instead.
Depends on step 2.

### 4 · A setting a test varies is read through a behaviour, and its tests run at once

D-160: each context whose settings a test varies gets a settings behaviour, and its tests `expect`
the values in place of `Application.put_env/3`. One pull request per area, in the order of how many
tests each one holds back: rate limits, mail and the mailer, quotas and ephemeral environments,
sign-in limits, promotions' four eyes, installation, credentials, telemetry, the operator. Each pull
request turns the area's tests to `async: true`, and says how many remain `async: false` and why.
Depends on step 2. Ends with no `put_env` in `test/` outside `test/test_helper.exs` and the cluster
tests.

### 5 · Each context is a boundary of its own

Each context under `Ehos` (`Deployments`, `Promotions`, `Environments`, `Applications`, `Builds`,
`Secrets`, `Authority`, `Accounts`, `SignIn`, `Mail` and the others) becomes a `boundary` of its own
with the modules it exports, so a call into another context's inner module is a compile error. The
step starts by listing today's calls between contexts, and opens a decision record if the list
shows a cycle that changes what the architecture names. Then `Ehos.Deployments`,
`Ehos.Operator.DeploymentController` and `Ehos.Promotions` split along the seams the boundaries
show, each module a part a reader can hold at once. Controllers and LiveViews call contexts and
render; a call that stitches two contexts together moves into a context. Depends on step 2, since a
context that becomes a behaviour for its callers' tests is one this step names.

### 6 · Changesets where a person's input meets a schema

A form in the console is built from a changeset, schemaless where no schema holds the fields, so a
wrong value shows next to its field; today 42 of 62 forms come from a map. A schema written from a
person's or an API's input has a changeset that casts and validates it. An insert that can collide
on a unique index maps the collision with `unique_constraint/3` to a refusal, in place of a raised
error. What stays as it is, with the reason in `CONTRIBUTING.md`: a record EHOS writes for itself
(a token, an audit event); an `insert_all` or `update_all` with `on_conflict` or a `where` that
makes a decision idempotent or safe from a race, as `Ehos.Builds` and `Ehos.Promotions` do; input
that `Ehos.JsonSchema` or a parser already refuses. `Ecto.Multi` replaces a `Repo.transaction/1`
where it names the steps of one decision better, starting with the deployment and promotion
decisions; a transaction that is one step stays. Depends on nothing.

### 7 · Flat control flow, specs and tests that read as scenarios

Credo's `Readability.Specs` is turned on, and the 232 public functions it lists get a `@spec`. The
`case` and `with` blocks inside another, and the `with … else` blocks that only pass errors
through, are rewritten area by area, after the area's step 5 split where there is one, so a
function is not rewritten twice. A credo check, from a library if one fits, fails a new one.
Assertions compare whole results with `==` where they match a part today and the rest can be known.
This step also decides, with the user, how many decision records and issues a `@moduledoc` cites,
and changes `ehos-dev:elixir` in ehos-tools if the rule changes. Depends on step 5.

### 8 · Properties where examples miss cases

`stream_data` as a test dependency, and properties for the code whose inputs are open: the parser of
`ehos.yaml`, the quota arithmetic, the names EHOS derives (environments, schemas, hosts) and their
limits, and the bounding of audit details. If the user decides that no such property is worth it,
the rule goes from `CONTRIBUTING.md` in place of this step. Depends on nothing.

### 9 · A test holds the rules

A conventions test, as T-20 asks of ehos-tools: it fails when a file under `test/` calls
`Application.put_env/3` or `System.put_env/2`, when a module under `lib/` that is not an `XImpl`
runs a program, calls HTTP, resolves DNS or reads the process environment, and when a module under
`lib/` calls `Ehos.Dev`. Files written before a rule are listed until their area moves, and the list
is empty at the end. Depends on steps 1 to 4. Ends with the test in `mix check` and the plan's
evidence on its issue.
