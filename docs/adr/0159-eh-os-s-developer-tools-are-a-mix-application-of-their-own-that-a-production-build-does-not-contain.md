---
status: proposed
date: 2026-11-05
decision-makers: []
consulted: [a senior Elixir developer's review of how EHOS's code is structured]
---

# D-159 · eh-os's developer tools are a Mix application of their own, `tools/ehos_dev`, that a production build does not contain

## Context and problem statement

The `mix ehos.*` tasks that only a developer or CI runs (the local cluster, the chart and OpenTofu
checks, the review gate, the diagrams, the server check) are `Ehos.Dev`: about 5,300 lines under
`lib/ehos/dev/`, and 11 tasks under `lib/mix/tasks/` that `use Boundary, classify_to: Ehos.Dev`.
Its boundary has `deps: []`, and nothing in the product calls it
([D-27](0027-local-toolchain-and-cluster.md) made Mix the only entry point to these workflows).

It is still part of the product's OTP application. `elixirc_paths/1` compiles `lib/` in every
environment, so the image that [D-26](0026-one-image-two-roles.md) runs in two roles contains code
that runs `git`, `helm`, `tofu`, `kubectl` and `mise`. Two things show the cost already:

- `ehos_diagrams` is `only: [:dev, :test]`, so `Ehos.Dev.Diagrams` and `mix ehos.gen.diagrams`
  compile in `:prod` only because they declare `@compile {:no_warn_undefined, …}`. A call that
  is wrong in `:prod` is not caught.
- `EhosPlatform` is used only by `Ehos.Dev` and `mix ehos.server.check`. The image carries
  `ehos_platform`
  ([D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md))
  and the programs it can run for the developer tools alone.

A review of eh-os's structure on 5 November 2026 recommended putting such code in an OTP
application of its own ([#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201)). The
question is where it goes and how eh-os reaches it.

## Decision drivers

- A production build contains only what the governance plane, the operator and the egress proxy
  run.
- A developer and CI keep running every workflow as a `mix ehos.*` task from the root of the
  checkout (D-27), with no extra step.
- The tools' tests, coverage, credo and dialyzer stay in `mix check`, so nothing leaves the gate.
- One OTP application for EHOS itself, as D-26 decided.

## Considered options

1. **A Mix application in this repository, `tools/ehos_dev`, taken as a path dependency
   `only: [:dev, :test]`.**
2. **Keep `Ehos.Dev` in `lib/`**, with the boundary as it is, and leave it out of the release with
   `elixirc_paths/1` per environment.
3. **Move `Ehos.Dev` to ehos-tools** as a package, as `ehos_platform` was (D-92).
4. **An umbrella project** with the product and the tools as two applications.

## Decision outcome

Chosen option: **"A Mix application in this repository, `tools/ehos_dev`"**, because a dependency
that is `only: [:dev, :test]` is the standard way in Mix to keep code out of a production build,
and the tools stay beside the chart, the modules and the documents they check.

- `tools/ehos_dev` has its own `mix.exs`, `lib/` and `test/`. It holds `Ehos.Dev` and its modules,
  and the Mix tasks that are `classify_to: Ehos.Dev` today. The application keeps the module names,
  so a task's name, `mix ehos.cluster` and the others, does not change.
- eh-os's `mix.exs` takes it as `{:ehos_dev, path: "tools/ehos_dev", only: [:dev, :test]}`. Mix
  makes the tasks of a dependency available in the project, so every workflow runs from the root as
  before.
- `ehos_platform` and `ehos_diagrams` become dependencies of `ehos_dev`, and eh-os stops naming
  them, so the image has neither. `@compile {:no_warn_undefined, …}` goes.
- The tasks that belong to the product stay in `lib/mix/tasks/`: `ehos.release.file` and
  `ehos.resources.register` (`classify_to: Ehos`), and `ehos.gen.crds` (`classify_to:
  Ehos.Cluster`).
- `mix check` runs the tools' tests with their coverage floor, and credo and dialyzer cover
  `tools/ehos_dev`, before `mix test` of the product.
- The tests in `test/cluster/` and `test/support/` that call `Ehos.Dev` keep calling it, since the
  dependency is there in `:test`.

### Consequences

- Good, because a production build contains no developer tools, and no `ehos_platform`.
- Good, because the boundary between the product and its tools becomes a dependency that Mix
  enforces, in place of a `boundary` rule.
- Good, because the tools compile in the environments where they run, so a wrong call to
  `ehos_diagrams` is a compile error, not a warning hidden by `no_warn_undefined`.
- Bad, because `mix check` has a second project to run, and the coverage floor, credo and dialyzer
  need configuration for it. Mitigated: `mix check` runs the second project from an alias, which
  D-27 allows.
- Bad, because the move touches about 45 files (the tools, their tasks and their tests), CI's
  workflows and Renovate's configuration. Mitigated: the module names stay, so the move changes
  paths, not code.
- Neutral: `mix.lock` stays one file at the root, so the versions of the tools' dependencies are
  still pinned there.

### Confirmation

- A test fails when a module under `lib/` calls a module under `Ehos.Dev`, or when `mix.exs` names
  `ehos_platform` or `ehos_diagrams` as dependencies of eh-os itself.
- The image build fails if code under `lib/` calls `EhosPlatform` or `EhosDiagrams`, since `:prod`
  no longer compiles them.
- `mix check` runs the tests of `tools/ehos_dev`, with their coverage floor.

## Pros and cons of the options

### A Mix application in this repository, `tools/ehos_dev`

- Good, because `only: [:dev, :test]` is the standard way in Mix to keep code out of a production
  build.
- Good, because the tools stay in the repository whose chart, modules and documents they check.
- Bad, because the repository has two Mix projects to configure.

### Keep `Ehos.Dev` in `lib/`, and leave it out with `elixirc_paths/1`

- Good, because nothing moves.
- Bad, because `ehos_platform` stays a dependency in every environment, unless `deps/0` names it
  per environment too, which spreads one decision across two places.
- Bad, because the boundary stays a rule of the `boundary` library, and the same `lib/` compiles
  differently in each environment.

### Move `Ehos.Dev` to ehos-tools

- Good, because ehos-tools already holds the other shared packages.
- Bad, because the code is specific to eh-os (its review gate, `maturity.yml`, the chart in this
  checkout), and no other repository would use it.
- Bad, because a change of a check would need a release of ehos-tools and a new pin in eh-os.

### An umbrella project

- Good, because the two applications would be explicit.
- Bad, because D-26 rejected an umbrella for the product, and this change needs only one more Mix
  project, not a new layout of the repository.

## More information

Decided under [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201). The plan that builds
it is [elixir-code-standards.md](../plans/elixir-code-standards.md), step 1.

When it is accepted,
[Components and interfaces](../architecture/platform/components-and-interfaces.md) changes: eh-os's
tools depend on `ehos_platform`, and the image does not.

Revisit if a production role must run one of these tasks, or if Mix stops making a dependency's
tasks available in the project.
