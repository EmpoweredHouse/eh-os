---
status: accepted
date: 2026-10-30
decision-makers: [Emil]
consulted: ["#1106", D-72, D-92, D-106, D-107, "ehos-tools T-21", "ehos_diagrams 0.1.0 (ehos-tools 441dac87)"]
---

# D-153 · The diagram generator is ehos-tools' `ehos_diagrams` package, and eh-os gives it its vocabulary and keeps maturity

Amends [D-107](0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)
(where the generator lives and what eh-os keeps of it). How a diagram is drawn, checked and skinned
is unchanged.

## Context and problem statement

D-107 decided that the architecture's diagrams are hand-laid SVG sources, which a Mix task checks
and writes again in `ehos_design`'s colours and fonts. eh-os built that task as `Ehos.Dev.Diagrams`
(1333 lines) and `mix ehos.gen.diagrams`. On 30 October 2026 the EHOS repositories adopted shared
writing and diagram rules (`ehos-dev:voice`, `ehos-dev:diagrams`), and eh-os-contract must draw the
same way. ehos-tools therefore took the generic part of the generator into a package of its own,
`ehos_diagrams`
([T-21](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0021-eh-os-s-diagram-generator-is-shared-as-ehos-diagrams-a-package-here-that-takes-its-vocabulary-and-ehos-design-from-its-host.md)),
released as `ehos_diagrams-v0.1.0` at commit `441dac87`.

What T-21 decides is what ehos-tools holds. What eh-os does about it is this record's: whether eh-os
uses the package or keeps its own copy, how it depends on it, and what stays in eh-os. eh-os's
generator is otherwise still the copy every other repository's diagrams would drift from.

## Decision drivers

1. **The ten diagrams do not change.** After the switch, every output is byte for byte what it was.
2. **One generator for every EHOS repository**, so a check fixed once is fixed everywhere.
3. **Maturity stays eh-os's architecture model** (D-106): the badges, `maturity.yml` and the pages'
   generated regions are not the package's.
4. **The release does not carry a documentation tool.**
5. **Nothing that runs the generator changes**: `mix check`, CI and the skills call
   `mix ehos.gen.diagrams [--check]`.

## Considered options

1. **Use the package, from eh-os's own task**, with eh-os giving it its paths, its vocabulary and
   its badges.
2. **Use the package's generic task, `mix ehos_diagrams.gen`**, configured in `mix.exs`.
3. **Keep eh-os's own generator** beside the package.

## Decision outcome

Chosen option: **"Use the package, from eh-os's own task"**, because it keeps the one generator
(driver 2) while eh-os keeps what the package cannot do: the pages' generated regions from
`maturity.yml` (driver 3), under the task name everything already runs (driver 5).

- `mix.exs` depends on `ehos_diagrams` from ehos-tools in `:dev` and `:test` only, with
  `runtime: false`, pinned by the commit its tag names, as `ehos_design` is (D-72) and
  `ehos_platform` is (D-92). A new version reaches eh-os as a pull request that moves the pin, and
  `mix ehos.gen.diagrams --check` in it shows what the version changes in eh-os's diagrams.
- `Ehos.Dev.Diagrams` is the adapter. It gives the package eh-os's paths, the vocabulary (the
  glossary's words and the words never shown alone, from `docs/architecture/glossary.md`; each
  concept's badge, from `maturity.yml`; each badge's outline), the line an output names its origin
  with (`mix ehos.gen.diagrams`, D-107), and which pages and documents the package checks.
- `Ehos.Dev.Maturity` stays whole in eh-os.
- `mix ehos.gen.diagrams` keeps its name and its flags. It renders with the package, then writes
  or checks the pages' generated regions with `Ehos.Dev.Maturity`.

The badges keep the outlines D-106 and D-107 gave them: built none, building and decided solid,
planned dashed, idea dotted, open muted.

### Consequences

- Good, because eh-os and eh-os-contract draw with one generator, and a fix reaches both through a
  pin (driver 2).
- Good, because eh-os drops about 1200 lines of code and 800 of tests that ehos-tools now tests,
  including against eh-os's own ten diagrams (`EhosDiagrams.EhOsTest`).
- Good, because the release compiles `Ehos.Dev.Diagrams` without the package and never runs it
  (driver 4).
- Bad, because a fix to the generator reaches eh-os only after an ehos-tools tag and a new pin
  here. Mitigated by the pin being one line, as for `ehos_platform`.
- Bad, because the CI jobs that fetch dependencies need to read ehos-tools. They already do, for
  `ehos_design` and `ehos_platform` (D-72, D-92).
- Bad, because the package's rules are no longer reviewed in eh-os. A change to them arrives as a
  new version, whose changelog says what changed and whose effect on eh-os's diagrams the check
  above shows.
- Neutral: an image a page links from the repository's root (`/docs/…`) is now read from the root,
  as GitHub reads it. The package counts as an output with no source only a file it generated;
  eh-os's task keeps counting every SVG file in `docs/architecture/img/`: `--check` reports one
  that no source writes, and the writing form removes it, so a diagram drawn there by hand cannot
  skip the checks.

### Confirmation

- `mix ehos.gen.diagrams --check`, in `mix check` and CI's Check job, passes on the ten diagrams
  with the outputs committed before the switch, unchanged (P-2,
  `test/mix/tasks/ehos.gen.diagrams_test.exs`).
- `test/ehos/dev/diagrams_test.exs`: the vocabulary from the glossary and `maturity.yml`, the six
  badges with their outlines, and this repository's pages, with nothing wrong.
- The release's `mix compile --warnings-as-errors`, in the Dockerfile, compiles without the
  package.

## Pros and cons of the options

### Use the package, from eh-os's own task

- Good, because the task, its flags and its message stay as they were.
- Good, because the pages' generated regions are written and checked in the same command as the
  diagrams, as before.
- Bad, because eh-os keeps a task of about 100 lines that the package's generic task almost does.

### Use the package's generic task, `mix ehos_diagrams.gen`

- Good, because eh-os keeps no task of its own for diagrams.
- Bad, because the generic task does not write or check the pages' generated regions, so
  `Ehos.Dev.Maturity` needs a task of its own, and `mix check`, CI and the skills change.
- Bad, because its outputs name `mix ehos_diagrams.gen` as their origin, so all ten outputs change.

### Keep eh-os's own generator

- Good, because nothing moves.
- Bad, because the copies drift: a check fixed in the package stays broken in eh-os, and eh-os's
  diagrams start to look different from eh-os-contract's, which is what D-107 was written to stop.

## More information

Decided under [#1106](https://github.com/EmpoweredHouse/eh-os/issues/1106), part B. Accepted by the
user on 30 October 2026, on [#1111](https://github.com/EmpoweredHouse/eh-os/pull/1111). The package's
own record is ehos-tools' T-21, decided under
[ehos-tools#638](https://github.com/EmpoweredHouse/ehos-tools/issues/638).

Revisit if the package's generic task can write a host's own generated regions, so that eh-os's task
is no longer needed.
