---
status: accepted
date: 2026-11-05
decision-makers: [Emil]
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
environment, so the image that [D-26](0026-one-image-two-roles.md) runs in two roles contains the
code that drives `git`, `helm`, `tofu`, `kubectl` and `mise`, though the image has none of those
programs. Two things show the cost already:

- `ehos_diagrams` is `only: [:dev, :test]`, so `Ehos.Dev.Diagrams` and `mix ehos.gen.diagrams`
  compile in `:prod` only because they declare `@compile {:no_warn_undefined, …}`. A call that
  is wrong in `:prod` is not caught.
- `EhosPlatform` is used only by `Ehos.Dev` and `mix ehos.server.check`. The image carries
  `ehos_platform`
  ([D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md))
  and its manifests for the developer tools alone, and a production `deps.get` fetches and
  evaluates it.

A review of eh-os's structure on 5 November 2026 recommended putting such code in an OTP
application of its own ([#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201)). The
question is where it goes and how eh-os reaches it.

## Decision drivers

- A production build contains only what the governance plane, the operator and the egress proxy
  run.
- A developer and CI keep running every workflow as a `mix ehos.*` task from the root of the
  checkout (D-27), with no extra step.
- The tools' tests, coverage, credo and dialyzer stay in `mix check`, so nothing leaves the gate.
- One set of pins: the tools and the product resolve each shared dependency at one version.

## Considered options

1. **A Mix application in this repository, `tools/ehos_dev`, taken as a path dependency
   `only: [:dev, :test]`.**
2. **Keep `Ehos.Dev` in `lib/`**, with the boundary as it is, and leave it out of the release with
   `elixirc_paths/1` per environment.
3. **Move `Ehos.Dev` to ehos-tools** as a package, as `ehos_platform` was (D-92).
4. **An umbrella project**, the product in `apps/ehos` and the tools in `apps/ehos_dev`, with one
   release.

## Decision outcome

Chosen option: **"A Mix application in this repository, `tools/ehos_dev`"**, because a dependency
that is `only: [:dev, :test]` is the standard way in Mix to keep code out of a production build,
and the tools stay beside the chart, the modules and the documents they check.

- `tools/ehos_dev` has its own `mix.exs`, `lib/` and `test/`. It holds `Ehos.Dev` and its modules,
  the Mix tasks that are `classify_to: Ehos.Dev` today, their tests, and the two mocks of
  `EhosPlatform` that `test/test_helper.exs` declares for them. The modules keep their names, so a
  task's name, `mix ehos.cluster` and the others, does not change.
- eh-os's `mix.exs` takes it as `{:ehos_dev, path: "tools/ehos_dev", only: [:dev, :test]}`. Mix
  makes the tasks of a dependency available in the project, so every workflow runs from the root as
  before.
- `ehos_platform` becomes a dependency of `ehos_dev` alone, so the image no longer has it.
  `ehos_diagrams` moves there too, and the tools also name `ehos_design`, which `ehos_diagrams`
  reads from its host, and `boundary`. The tools' `mix.exs` names them with no `only:` of their
  own: Mix leaves out a dependency's `only: [:dev, :test]` dependencies, and eh-os's
  `only: [:dev, :test]` already keeps the whole of `ehos_dev` out of `:prod`. Hammox, credo and
  dialyxir are test-only dependencies of the tools' own gate. `@compile {:no_warn_undefined, …}`
  goes, and `plt_add_apps` names `ehos_diagrams` in the tools' project, not in eh-os's.
- `tools/ehos_dev/mix.exs` sets `lockfile: "../../mix.lock"` and `deps_path: "../../deps"`, so the
  tools and the product share one `mix.lock`, and keeps a `build_path` of its own, since it
  compiles without eh-os's configuration. `test/ehos/dev/pins_test.exs` reads the tools' `mix.exs`
  for `ehos_platform`. eh-os keeps `ehos_design` for the console, so two `mix.exs` files pin it: a
  test requires one ref in both, and Renovate updates them together. eh-os's root runs
  `deps.unlock --check-unused`.
- The tools read the checkout from its root, not from the current directory: `Ehos.Dev.source/0`
  and the paths to `deploy/`, `docs/` and `priv/schemas/` are resolved from a root the code finds
  (the directory of eh-os's `mix.exs`), so the tools' tests give the same answers when they run in
  `tools/ehos_dev`.
- The tasks that belong to the product stay in `lib/mix/tasks/` with their tests:
  `ehos.release.file` and `ehos.resources.register` (`classify_to: Ehos`), and `ehos.gen.crds`
  (`classify_to: Ehos.Cluster`).
- `mix check` runs the tools' project with `compile --warnings-as-errors`, its tests with their
  coverage floor, credo and dialyzer, before `mix test` of the product.
- The tests in `test/cluster/` and `test/support/` that call `Ehos.Dev` keep calling it, since the
  dependency is there in `:test`.
- A test of eh-os fails when a module under `lib/` calls `Ehos.Dev`, `EhosPlatform` or
  `EhosDiagrams`. In `:dev` and `:test` the dependency is present and `boundary` does not check
  calls into another application by default, so without this test only the image's `:prod` build
  would catch such a call.

### Consequences

- Good, because a production build contains no developer tools and no `ehos_platform`: less code
  and fewer dependencies to scan, and less code evaluated by a production `deps.get`. It removes no
  capability: a person who can run `bin/ehos eval` in a pod can run any code there. The token that
  a production `deps.get` holds does not change, since it still fetches `ehos_design` from
  ehos-tools.
- Good, because the tools compile only in the environments where they run, with warnings as
  errors, so a wrong call to `ehos_diagrams` fails `mix check` in place of being hidden by
  `no_warn_undefined`.
- Bad, because `mix check` has a second project to run, and the coverage floor, credo and dialyzer
  need configuration for it. Mitigated: `mix check` runs the second project from an alias, which
  D-27 allows.
- Bad, because the move touches about 45 files (the tools, their tasks and their tests), CI's
  workflows and Renovate's configuration, and the tools must stop resolving paths from the current
  directory. Mitigated: the module names stay, so most of the move changes paths, not code.
- Neutral: CI's steps that run the tools still evaluate this repository's own `mix.exs` files, so
  what a token minted for such a step can reach does not grow.

### Confirmation

- The test above: a module under `lib/` that calls `Ehos.Dev`, `EhosPlatform` or `EhosDiagrams`
  fails it, and so does an eh-os `mix.exs` that names `ehos_platform` as its own dependency.
- An image built from the branch that moves the tools contains no `ehos_platform` and no
  `Ehos.Dev` modules.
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
- Bad, because the same `lib/` compiles differently in each environment, and the boundary stays a
  rule of the `boundary` library alone.

### Move `Ehos.Dev` to ehos-tools

- Good, because ehos-tools already holds the other shared packages.
- Bad, because the code is specific to eh-os (its review gate, `maturity.yml`, the chart in this
  checkout), and no other repository would use it.
- Bad, because a change of a check would need a release of ehos-tools and a new pin in eh-os.

### An umbrella project

- Good, because the two applications would be explicit, with one release, as D-26 keeps.
- Bad, because it moves the whole product, its `lib/`, `test/`, `priv/`, `assets/` and every path
  CI, the Dockerfile and the documentation name, into `apps/ehos`, to separate code that one more
  Mix project separates.

## More information

Decided under [#1201](https://github.com/EmpoweredHouse/eh-os/issues/1201). The plan that builds
it is [elixir-code-standards.md](../plans/elixir-code-standards.md), step 2. D-26 considered an
umbrella with two releases, one image each, as its fallback; this record's option 4 has one
release, and is weighed on its own cost.

When it is accepted,
[Components and interfaces](../architecture/platform/components-and-interfaces.md) changes: eh-os's
tools depend on `ehos_platform`, and the image does not.

Revisit if a production role must run one of these tasks, or if Mix stops making a dependency's
tasks available in the project.
