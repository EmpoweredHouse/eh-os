---
status: accepted
date: 2026-11-05
decision-makers: [Emil]
consulted: [a senior Elixir developer's review of how EHOS's code is structured]
---

# D-160 · eh-os's code is behaviour-driven as ehos-tools' is: a collaborator or a setting a test replaces is a behaviour with its implementation beside it, mocked with Hammox

## Context and problem statement

ehos-tools decided in
[T-20](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0020-code-in-ehos-tools-and-the-applications-it-generates-is-behaviour-driven-with-hammox-mocks.md)
that a collaborator a test replaces is a behaviour `X`, with its implementation `XImpl` in the same
file, mocked with Hammox, and that no test swaps an implementation or a setting with
`Application.put_env/3`. The applications it generates follow the same rule, and the
`ehos-dev:elixir` skill teaches it. eh-os kept its own rule: `AGENTS.md` says "mocks here use
`Mox`, not `Hammox`", and [CONTRIBUTING.md](../../CONTRIBUTING.md), "Tests", says mocks exist only
at boundaries we own a behaviour for, using Mox.

An audit of eh-os on 5 November 2026
([#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201)) counted 6 behaviours and no
`XImpl`. The six implementations (`Ehos.Environments.Cluster.Kubernetes`,
`Ehos.Operator.Kube.Client` and the others, 40 to 101 lines each) are in files of their own; five
are named in an `impl/0` that reads the application environment with a default in code, and
`Ehos.SignIn.Clients` reads `compile_env` with a default. The tests call `Application.put_env/3` or
`System.put_env/2` 190 times in 60 files, and 91 of 294 test modules outside `test/cluster/` are
`async: false`. What those calls change falls in three groups:

- **Settings that `config/runtime.exs` sets** from the environment, read at each call: `:mail`,
  `Ehos.Mailer`, `Quotas`, `Ephemeral`, `SignIn.Client`, `Promotions` (`four_eyes`),
  `Installation`, `Credentials`, and the egress proxy of GitHub's keys (`req_options` from
  `EHOS_EGRESS_PROXY`, D-125).
- **Test hooks**, values that no production configuration sets and only a test changes:
  `:rate_limits`, read with a default in code by the rate-limit plug, `Ehos.Mail`, `Ehos.Audit`,
  `Ehos.SignIn.Token` and `Ehos.DeploymentIdentities.Exchange`; `Ehos.Mail.Relay`'s `:lookup`, a
  function in place of DNS; the timings of `Ehos.Telemetry.Follower` and `EhosWeb.LogController`;
  and the `plug: {Req.Test, …}` entries in `config/test.exs` in place of OpenBao, GitHub's keys and
  the log store.
- **Switches of supervised processes**: `enabled: false` and `interval_ms: nil` for the poller,
  the expirers, the pruner and the audit's checks. A test sets them so that it runs a process by
  hand; `config/dev.exs` and `config/conformance.exs` set some of them on purpose, so that EHOS run
  from source does not poll or expire what the cluster's governance plane owns (D-65, D-98).

`Ehos.Authority`'s `:bindings_lock` is none of these: `config/test.exs` sets it for every test, and
it is compiled in so that a release cannot turn the global lock off.

A cluster test also swaps an implementation at run time: `test/support/cluster/deployments.exs`
runs in the governance pod through `bin/ehos eval` and sets `:deployments_cluster` to a writer
that dies before it writes, to prove what an abandoned deployment does.

The clock is read directly in 71 places (`DateTime.utc_now/0`, `System.os_time/1`,
`System.system_time/1`). Each test that changes global state cannot run with the others, and a Mox
mock is not held to the types of the module it replaces. The question is whether eh-os takes T-20's
rule, and what replaces each of the three groups.

## Decision drivers

- A test replaces what it needs per process, so it stays `async` where the code runs in the test's
  processes.
- A replacement is held to the types of the module it replaces.
- One rule across eh-os, ehos-tools and the applications, so a reader or an agent applies it
  without a judgement call.
- No test hook in production code.
- A security-relevant default, such as four eyes on a promotion or a rate limit, is tested where it
  is applied.
- The move costs no step of the roadmap: old code moves area by area, each in a pull request of
  its own.

## Considered options

1. **T-20's rule for an application, with a setting a test varies read through a behaviour.**
2. **T-20's rule, with a setting a test varies passed through the process tree**, using the
   [`process_tree`](https://hex.pm/packages/process_tree) package: a test puts the value in its own
   process dictionary, and the code reads it from its ancestors before the application
   environment.
3. **Hammox in place of Mox, and nothing else.**
4. **Keep eh-os's rule**: Mox, behaviours only for the cluster and the outside systems, settings in
   the application environment.

## Decision outcome

Chosen option: **"T-20's rule for an application, with a setting a test varies read through a
behaviour"**, because it gives eh-os the shape that ehos-tools and the applications already have,
and it removes the reason for `put_env` with the mechanism that removes the reason for a mock that
drifts.

- **What gets a behaviour.** As T-20 says: every way out (a program, the network, DNS, the process
  environment, mail, the clock or randomness where a test must say what they return), and every
  module whose callers' tests should not run it. Not a pure module, not a path, not an Oban worker,
  not a GenServer's own state. An HTTP client is a behaviour; `Req.Test` stays in its `XImpl`'s own
  test, passed to the function as a `plug:` option, never read from configuration. The option is
  validated and merged before the client's fixed bounds (redirects, size, timeout), so no caller
  lifts them.
- **A setting a test varies.** A setting that `config/runtime.exs` sets and a test needs at a
  different value is read through a behaviour of the context that owns it, for example
  `Ehos.Promotions.Settings` with `four_eyes?/0`. Its defaults are in one place: the function that
  `config/runtime.exs` calls to validate the value at boot (`from_env!`, or one it calls), whose own
  test holds each default. The `XImpl` reads the application environment and fetches each key with
  no default of its own. A wrong value stops the node at boot and is never defaulted later. A setting that every test reads at the same
  value stays in `config/test.exs`.
- **A test hook** goes. A value that only a test changes, such as `:rate_limits`, is a constant of
  the code or a behaviour; nothing in production reads it from configuration.
- **A supervised process.** A Hammox expectation reaches the test's own process, the processes it
  starts and those `$callers` or `allow/3` name, so it does not reach a process the application
  starts. Such a process (the poller, the expirers, the pruner, the follower) takes its settings,
  its collaborators and its name as start options, each defaulting to its production value, and a
  test starts its own instance with `start_supervised/1`. Whether the application starts the
  process stays a validated setting, read by the pure `Ehos.Application.children/1`, which
  `config/dev.exs`, `config/conformance.exs` and `config/test.exs` set; a test of `children/1` with
  production settings holds that each such process starts. A test that needs the application's own
  instance stays `async: false` and says why.
- **The shape.** `X` declares the `@callback`s, each with a `@doc`, and `current/0`; `XImpl` is in
  the same file. Callers name `X`, never `XImpl`. `config/config.exs` names `XImpl` and
  `config/test.exs` the mock, under a key that `config/runtime.exs` never writes (`config :ehos,
  Ehos.Environments.Cluster, impl: …` is read as `[Ehos.Environments.Cluster, :impl]`, apart from
  the `conn:` that `runtime.exs` sets there), so a release's boot check never sees the value
  change. `current/0` reads `Application.compile_env!/2`, unless the implementation must change
  after compilation, when it reads at each call and says why. `Ehos.Deployments.Cluster` is that
  case until the cluster test above can give its dying writer another way; step 3 of the plan
  decides which.
- **Mocks.** Hammox, test-only, every mock declared in `test/support/mocks.ex` of its project:
  eh-os's, or `tools/ehos_dev`'s ([D-159](0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)),
  which follows this record too. `Hammox.Protect`
  holds an `XImpl` to its behaviour where its test reaches no real resource. A test's expectations
  are `mock_<function>` helpers at the bottom of the file.
- **No error prints a value.** An `{:error, message}` or an exception names what failed, never
  the value of a credential, a secret or the environment, as `ehos-dev:elixir`'s rule 4 says.
- **Old code.** The rule applies to new code at once. The code written before it moves area by
  area, in the steps of [elixir-code-standards.md](../plans/elixir-code-standards.md). Until its
  area moves, it is not a finding in a review, even in a change that touches it.

### Consequences

- Good, because a test that varies a setting or a collaborator of code in its own processes stays
  `async`, and the suite runs more of its 340 files at once.
- Good, because every replacement is checked against the types of the module it replaces.
- Good, because eh-os, ehos-tools and the applications read alike, and `ehos-dev:elixir` applies
  without an exception for eh-os.
- Good, because a default that guards something is tested in the function that applies it, not in
  each caller's test.
- Bad, because there are more modules: a behaviour and a config line for each setting a test
  varies, and start options for each supervised process. Mitigated: one behaviour holds the
  settings of one context, and a setting that no test varies needs none.
- Bad, because a test that expects a setting must say so in each test that reaches it. Mitigated:
  `stub/3` in a `setup` gives the common value, and a test `expect`s only the one it is about.
- Bad, because the tests of a process the application starts stay `async: false` where they need
  that instance. Mitigated: most can start their own.
- Bad, because the move touches 60 test files, the six behaviours and their callers. Mitigated: it
  goes area by area, each pull request on its own, and the plan says the order.
- Neutral: Hammox 1.0 depends on Mox 1.2, so Mox's global mode and `allow/3` keep working for the
  tests that need them.

### Confirmation

- `CONTRIBUTING.md`, "Code" and "Tests", and `AGENTS.md` state the rule, and `.claude/review.md`
  names it for a reviewer.
- To write in the plan's last step: a test that fails when a file under `test/` calls
  `Application.put_env/3` or `System.put_env/2`, and when a module under `lib/` that is not an
  `XImpl` runs a program, calls HTTP, reads the process environment, resolves DNS or sends mail
  through the mailer. Files written before the rule are listed until they move. The clock and
  randomness need a behaviour only where a test must say what they return, which no search can
  tell, so they stay a reviewer's question, as T-20 says. The scripts under `test/support/cluster/`, which run
  in a release rather than in the test's VM, are named as a lasting exception with their reason.

## Pros and cons of the options

### T-20's rule, with a setting a test varies read through a behaviour

- Good, because one mechanism covers collaborators and settings.
- Good, because it is the rule the other repositories follow.
- Bad, because a setting a test varies costs a callback.
- Bad, because, as with option 2, it does not reach a process the application starts; start
  options do.

### T-20's rule, with settings passed through the process tree

- Good, because a setting stays one line in the application environment, and a test sets it with
  one call.
- Bad, because production code then reads a value that only a test puts there: a test hook by
  another name.
- Bad, because the value does not reach a process the application starts, as with option 1.

### Hammox in place of Mox, and nothing else

- Good, because it is a small change: Hammox's mocks are Mox's.
- Bad, because the 190 `put_env` calls and the test hooks stay, and the tests that make them stay
  `async: false`.

### Keep eh-os's rule

- Good, because nothing moves.
- Bad, because eh-os stays the one repository where `ehos-dev:elixir` has an exception.
- Bad, because a mock can drift from the module it replaces, and the suite keeps running 91 modules
  one at a time.

## More information

Decided under [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201). Follows T-20 in
ehos-tools, decided under
[ehos-tools#506](https://github.com/EmpoweredHouse/ehos-tools/issues/506). The plan that moves the
old code is [elixir-code-standards.md](../plans/elixir-code-standards.md), steps 3 to 5.

Revisit if Hammox stops being maintained, or if Elixir's type system checks a replacement against a
behaviour on its own.
