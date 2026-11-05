---
status: proposed
date: 2026-11-05
decision-makers: []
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
`XImpl`; the six implementations (`Ehos.Environments.Cluster.Kubernetes`,
`Ehos.Operator.Kube.Client` and the others, 40 to 101 lines each) are in files of their own, and
the code names its default implementation in `impl/0` rather than in `config/config.exs`. The tests
call `Application.put_env/3` or `System.put_env/2` 190 times in about 40 files, and 92 test
modules outside `test/cluster/` are `async: false`. Most of those calls change a setting that
`config/runtime.exs` sets from the environment and the code reads at each call: `:rate_limits`,
`:mail`, `Ehos.Mailer`, `Quotas`, `Ephemeral`, `SignIn.Client`, `Promotions` (`four_eyes`),
`Installation`, `Credentials`. Three are test hooks in production code: `Ehos.Mail.Relay` reads a
`:lookup` function in place of DNS, and `Ehos.Telemetry.Follower` and `EhosWeb.LogController` read
their timings. The clock is read directly in 48 places.

Each such test changes global state, so it cannot run with the others, and a Mox mock is not held
to the types of the module it replaces. The question is whether eh-os takes T-20's rule, and what
replaces a setting that a test changes today.

## Decision drivers

- A test replaces what it needs per process, so it stays `async`.
- A replacement is held to the types of the module it replaces.
- One rule across eh-os, ehos-tools and the applications, so a reader or an agent applies it
  without a judgement call.
- No test hook in production code.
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
  not a GenServer's own state.
- **A setting a test varies.** A setting that `config/runtime.exs` sets and a test needs at a
  different value is read through a behaviour of the context that owns it, for example
  `Ehos.Promotions.Settings` with `four_eyes?/0`. Its `XImpl` reads the application environment.
  A test `expect`s the value it needs. A setting that every test reads at the same value stays in
  `config/test.exs`.
- **The shape.** `X` declares the `@callback`s, each with a `@doc`, and `current/0`; `XImpl` is in
  the same file. Callers name `X`, never `XImpl`. `config/config.exs` names `XImpl` and
  `config/test.exs` the mock, and `current/0` reads `Application.compile_env!/2`, unless
  `config/runtime.exs` chooses the implementation, when it reads at each call. Today no
  implementation is chosen there.
- **Mocks.** Hammox, test-only, every mock declared in `test/support/mocks.ex`. `Hammox.Protect`
  holds an `XImpl` to its behaviour where its test reaches no real resource. A test's expectations
  are `mock_<function>` helpers at the bottom of the file.
- **No test hook in production code.** Production code does not read a function, a process to
  notify, a timing or a flag from configuration for a test. Each becomes a behaviour, or a setting
  under the rule above.
- **Old code.** The rule applies to new code at once. The code written before it moves area by
  area, in the steps of [elixir-code-standards.md](../plans/elixir-code-standards.md). Until its
  area moves, it is not a finding in a review, even in a change that touches it.

### Consequences

- Good, because a test that varies a setting or a collaborator stays `async`, and the suite runs
  more of its 340 files at once.
- Good, because every replacement is checked against the types of the module it replaces.
- Good, because eh-os, ehos-tools and the applications read alike, and `ehos-dev:elixir` applies
  without an exception for eh-os.
- Bad, because there are more modules: a behaviour and a config line for each setting a test
  varies. Mitigated: one behaviour holds the settings of one context, and a setting that no test
  varies needs none.
- Bad, because a test that expects a setting must say so in each test that reaches it. Mitigated:
  `stub/3` in a `setup` gives the common value, and a test `expect`s only the one it is about.
- Bad, because the move touches about 40 test files, the six behaviours and their callers.
  Mitigated: it goes area by area, each pull request on its own, and the plan says the order.
- Neutral: Hammox 1.0 depends on Mox 1.2, so Mox's global mode and `allow/3` keep working for
  the tests that need them, such as a LiveView's process.

### Confirmation

- `CONTRIBUTING.md`, "Code" and "Tests", and `AGENTS.md` state the rule, and `.claude/review.md`
  names it for a reviewer.
- To write in the plan's last step: a test that fails when a file under `test/` calls
  `Application.put_env/3` or `System.put_env/2`, and when a module under `lib/` that is not an
  `XImpl` runs a program, calls HTTP, reads the process environment or resolves DNS, with the files
  written before the rule listed until they move.

## Pros and cons of the options

### T-20's rule, with a setting a test varies read through a behaviour

- Good, because one mechanism covers collaborators and settings.
- Good, because it is the rule the other repositories follow.
- Bad, because a setting a test varies costs a callback.

### T-20's rule, with settings passed through the process tree

- Good, because a setting stays one line in the application environment, and a test sets it with
  one call.
- Bad, because production code then reads a value that only a test puts there: a test hook by
  another name.
- Bad, because a value read in a process the test did not start, such as a supervised GenServer,
  does not reach its ancestors' dictionaries, so the test still needs global state.

### Hammox in place of Mox, and nothing else

- Good, because it is a small change: Hammox's mocks are Mox's.
- Bad, because the 190 `put_env` calls and the test hooks stay, and the tests that make them stay
  `async: false`.

### Keep eh-os's rule

- Good, because nothing moves.
- Bad, because eh-os stays the one repository where `ehos-dev:elixir` has an exception.
- Bad, because a mock can drift from the module it replaces, and the suite keeps running 92 modules
  one at a time.

## More information

Decided under [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201). Follows T-20 in
ehos-tools, decided under
[ehos-tools#506](https://github.com/EmpoweredHouse/ehos-tools/issues/506). The plan that moves the
old code is [elixir-code-standards.md](../plans/elixir-code-standards.md), steps 3 to 5.

Revisit if Hammox stops being maintained, or if Elixir's type system checks a replacement against a
behaviour on its own.
