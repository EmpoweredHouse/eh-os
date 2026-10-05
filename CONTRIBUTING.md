# Contributing to EHOS

EHOS will be read and judged by technical people who were not in the room when it was built. Every
rule below exists so that they can trust what they read: the code, the tests and the reasons behind
both. The rules apply equally to people and to agents.

## Language

Everything in this repository is in English: code, identifiers, comments, commit messages, pull
requests, documentation and decision records.

## Where things are

| Path | What |
| --- | --- |
| `lib/`, `test/`, `config/` | The EHOS application (from Stage 3 of the [roadmap](docs/ROADMAP.md)) |
| `docs/` | The specification: vision, requirements, architecture, testing, roadmap |
| `docs/ADR.md` | Decisions `D-01`–`D-23`, known gaps, bets and sizing |
| `docs/adr/` | Every decision from `D-24` onwards, one file each |

The specification is the source of truth ([BUILDING.md](docs/BUILDING.md)). A change in behaviour
updates the document that describes it in the same pull request.

## Decisions

Write a decision record in [docs/adr/](docs/adr/README.md) before merging code that depends on the
decision, when either is true:

- reversing it later would cost more than a day, or
- a reasonable engineer could have chosen differently.

Typical cases: choosing a library that becomes part of the public surface or the security model, a
data model other components rely on, a protocol or wire format, a deviation from
[ARCHITECTURE.md](docs/ARCHITECTURE.md), or a deliberate trade-off against a requirement. Record the
options that were really considered and the bad consequences as well as the good. Code that
implements a decision cites it (`# D-24: tokens are verified locally`) where the reason is not
obvious from the code.

The procedure and the template are in the `write-adr` skill (`.claude/skills/write-adr/`); agents
use it, and people can follow the same file.

## Code

- Follow the [Elixir style guide](https://github.com/christopheradams/elixir_style_guide) as
  enforced by `mix format` and `credo --strict`. Formatting is not discussed in review.
- Compile with warnings as errors. A warning is a failure, not a note.
- Module boundaries are declared with the `boundary` library and checked at compile time.
- Every public module has a `@moduledoc`; every public function has a `@doc` and a `@spec`.
  Internal modules say `@moduledoc false` deliberately.
- Dialyzer runs in CI and its warnings fail the build.
- Use the standard, community-proven library or tool for a job instead of writing one. Look for it
  first (hex.pm, the Elixir forum, the tool's own documentation) and check its current version and
  maintenance rather than relying on memory. Anything hand-rolled says in the pull request why no
  existing library fits. A new runtime dependency is justified in the pull request; one that shapes
  the architecture gets a decision record.
- Mix is the only entry point to the project's workflows: aliases such as `mix setup`, and tasks
  under the `ehos.` prefix, written in Elixir and tested like the rest of the code. No Makefile, no
  shell scripts ([D-27](docs/adr/0027-local-toolchain-and-cluster.md)).
- Security checks (`sobelow`, `mix deps.audit`, `mix hex.audit`) run in CI.

## Tests

[TESTING.md](docs/TESTING.md) says what has to be proven and why; this section says how tests are
written.

- Tests describe behaviour, not implementation. A test name reads as a statement of what the system
  does.
- A test that proves a property or failure mode from TESTING.md is tagged with its ID, for example
  `@tag evidence: "FM-16"`, so an evidence record can be produced from the suite.
- Tests run against a real PostgreSQL through the Ecto SQL sandbox, and are `async: true` unless
  they cannot be.
- Mocks exist only at boundaries we own a behaviour for, using `Mox`. We do not mock what we do not
  own; we wrap it in a behaviour first.
- LiveView screens are tested with `Phoenix.LiveViewTest`.
- Invariants are tested with properties (`StreamData`) where examples would miss cases.
- Coverage is measured on every run and must not fall. It is a floor, not a goal: a line executed
  by a test that asserts nothing is not covered.
- A flaky test is a failing test.

## The two commands

`mix check` is exactly what CI runs, and it changes nothing: formatting check, unused locked
dependencies, compilation with warnings as errors, the CRD drift check, the chart checks
(`mix ehos.chart.check`: `helm lint`, helm-unittest, kubeconform and the helm-docs drift check),
`credo --strict`, `sobelow`, `mix deps.audit`, `mix hex.audit`, dialyzer, and the test suite with
its coverage floor. `mix precommit` formats the
code and then runs `mix check`; it passes locally before a pull request is opened.

CI runs the code jobs only for a change of code, and the cluster tests only once a pull request is
ready: a pull request still being pushed to is opened as a draft
([D-74](docs/adr/0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md)).
CI also lints the Markdown (`markdownlint-cli2`), checks every link and anchor in it (`lychee`), and
checks the workflows (`actionlint`, `zizmor`).

## Commits and pull requests

- Commit messages follow the existing history: a short imperative sentence that says what changes
  for a reader ("Describe how EHOS is delivered"), with a body explaining why when it is not obvious.
- One logical change per pull request. The description says what changed, why, how it was tested
  and which decision or requirement it serves (`D-xx`, `REQ-xx`, `FM-xx`).
- The author reviews the change before opening the pull request: two reviews of
  `origin/main..HEAD` run in parallel, `/code-review` for correctness and
  `engineering:code-review` for security and performance, every finding fixed or answered, then
  `mix ehos.review record` (`.claude/skills/pre-pr-review`). In Claude Code a hook refuses `gh pr create` until the
  checked-out commit is recorded as reviewed; commits pushed to an open pull request are reviewed
  the same way, though no hook checks them.
- A pull request gets **at most two rounds** of those reviews: one of the change, and one of the
  commits that fix what the first found. What the second round finds beyond a defect in those
  fixes is filed as a follow-up, not fixed in a third round.
- A finding is settled by its weight. One in the change's own code, or one that breaks a decision
  or a requirement, is fixed in the pull request. One that is real but outside the change, or of
  low weight (it needs a crafted request, gains nobody anything, and at worst ends in an error or a
  missing row), gets no branch of its own: it is filed as a GitHub issue labelled `follow-up`,
  naming the pull request whose review found it, and follow-ups are taken up together, by
  priority.
- Before starting work a review asked for, look for an open pull request or issue about the same
  fault or the same code. Work that touches what an open pull request touches starts from that
  branch, or waits for it to be merged, never from `main` beside it.
- `main` is always releasable. Work happens on branches.
- Pull requests are merged with a merge commit, never rebased or squashed on merge: evidence records
  cite commits, and rewriting them breaks the citation.

## Versions and releases

- Versions follow [Semantic Versioning](https://semver.org/).
- User-visible changes are recorded in `CHANGELOG.md` in the
  [Keep a Changelog](https://keepachangelog.com/) format.
- Elixir and Erlang versions are pinned in `.tool-versions` and in CI, and dependencies are locked in
  `mix.lock`.
