# Testing and evidence

**Status: proposed, not run.** No check described here has been executed against an EHOS build. Every
status in this document reads *not run* until a milestone produces evidence tied to a tested build.

This document defines how we know something works: what is checked automatically, what is checked
with users, what counts as evidence, and what a milestone gate means. It serves
[REQ-10](REQUIREMENTS.md#req-10) and is the operational half of
[ADR.md D-05, D-06 and D-13](ADR.md#decisions).

Every `D-xx`, `G-xx` and `C-x` below links to its entry in
[ARCHITECTURE.md](ADR.md#decisions).

## 1. The rule this document exists to enforce

> A capability is not delivered because code exists. It is delivered when a named person completed a
> named job through a supported interface, and the evidence is attached to the build that did it.

Two consequences:

- **Failed, blocked and unrun stay visible.** A check that could not run is not a check that passed.
  A milestone report lists all three.
- **Thresholds are not lowered to make a build pass.** If a target is wrong, it is changed
  deliberately, in writing, with the reason, and not at the moment it fails.

## 2. Six layers

Each layer answers a question the others cannot. A gap in one is not covered by strength in another.
They are listed in the order they run.

| # | Layer | Question | Runs | Fails the build |
| --- | --- | --- | --- | --- |
| T0 | Approval | Is this what we agreed? | Before implementation, with the process owner | Gates the work |
| T1 | Contract gates | Does the declared agreement hold together, and does the code contradict it? | Compile time and CI | Yes |
| T2 | Unit and property tests | Does this piece work, and which piece is broken? | CI | Yes |
| T3 | Integration and failure-mode tests | Do two applications cooperate correctly when things go wrong? | CI, against real Postgres and real transport | Yes |
| T4 | Composition checks | Can these surfaces coexist with everything already in force? | Build time, in an ephemeral environment | Blocks the deployment |
| T5 | Conformance on the event log | Is the running system still doing what was agreed? | Continuously, in every environment | No, it reports |
| T6 | Product evals | Can a named user complete a named job? | Per milestone, with real users | Gates the milestone |

T5 is the only layer that does not gate anything, deliberately. It reports on a running system, and a
conformance breach is a finding for a named person rather than a red CI job. The moment it becomes a
build gate, people start shaping the log to keep the build green.

### T0 · Approval

The one mandatory human gate, and the only place a contract that is coherent, compiling and *wrong*
gets caught. The process owner reads a rendering of the contract, a graph of the declared process or
a brief, and either corrects it or approves it.

Two rules make this a check rather than a signature. The rendering is read-only
([D-17](ADR.md#d-17)): a correction goes into the contract and the rendering is
regenerated, never the other way round, because a hand-adjusted picture is a second editable
representation of the agreement. And approval attaches to a contract version, so what was approved
stays identifiable after the contract changes.

The measurable output of this gate is not an approval. It is the number of corrections: thirty
examples and zero corrections means nobody read them, and the product's authority rests on nothing
([bet 1](ADR.md#bets)).

### T1 · Contract gates

The contract is read at compile time, and code that contradicts it does not compile. The gate
includes: a rule with no example, an event with no process, a process with no run identity, a
declaration nothing references, competing handlers for one fact, a backward edge in the event graph,
and documentation generated from the contract that has drifted from it.

Three gates follow from decisions in this architecture and do not exist in the prototype yet: a
command declared outside its application's namespace (conflict class [C-2](ADR.md#c-2)), a process with no
accountable owner ([D-18](ADR.md#d-18)), and a generated denial test per command,
where issuing it without its capability must be refused. The denial test is mechanical and therefore
generated. The granularity of a command is a workshop judgement and is deliberately not checked, for
the same reason the harness has no opinion about whether something should be an event.

One further gate follows from [D-20](ADR.md#d-20): Community must build and pass its
own suite in isolation, with no Enterprise code present. The edition line is binding from the first
commit, and a line nobody checks is not a line. The check is cheap and belongs in CI from the start;
without it, the first accidental dependency from Community on Enterprise code is discovered when
someone tries to ship the free edition.

Two properties matter more than the specific list. Knowledge is pushed as far up the ladder as it
goes, from compiler error to CI check to generator default to written guidance. And the harness stays
out of modelling judgement: whether something should be an event, or whether a module should split,
is a workshop decision. A linter with opinions about judgement calls gets disabled within a month,
and takes the checks that were right with it.

### T2 · Unit and property tests

Generated from the contract where the contract knows the answer: every `example` becomes an
executable test of the rule it pins, and every structural declaration becomes a test of the
structure. Hand-written where it does not: the business behaviour a developer implemented.

The split matters for [REQ-12](REQUIREMENTS.md#req-12), which requires a developer to see which tests
came from the model and which they owe.

### T3 · Integration and failure-mode tests

[examples/bounded-contexts.md](examples/bounded-contexts.md) is the acceptance specification for this
layer, not an illustration. Its failure table is the required suite; each row is a test that must
exist before the two-application milestone can close:

| Failure | Asserted behaviour |
| --- | --- |
| Crash before the producing commit | No state change, no event, retry permitted |
| Crash after commit, before relay | Pending outbox event survives restart and is delivered |
| Crash during the consuming transaction | No partial state, no orphan receipt |
| Crash after commit, before acknowledgement | Redelivery returns the prior outcome; exactly one result remains |
| Business rejection (unsupported currency) | Durable rejection, no infinite retry, operator can investigate |
| Permission revoked while queued | Execution denied or blocked; no domain effect |
| Same event id, different payload | Conflict raised; altered content never silently accepted |
| New event id for an already accepted fact | Business key prevents a second result |
| Unsupported schema version | Quarantine with a reason; never discarded, never guessed |
| Telemetry exporter unavailable | Domain work completes; durable evidence survives |

Two rules for this layer. It runs against real infrastructure, a real database and a real transport,
because every failure in that table is a failure of the seam between the application and something it
does not control. And it includes a second, contract-compatible implementation of one consumer,
selected by configuration, to prove no hardcoded assumption about the consumer leaked into the
platform. That replacement is a fixture, not a product.

### T4 · Composition checks

Runs in an ephemeral environment created for the candidate ([D-16](ADR.md#d-16)):
boot, migrate, generate the event and command specifications from the contract, extract the query
interface from the running server, then check the result against every contract already in force. The
five conflict classes and what each is detectable from are in
[ADR.md, decisions group E](ADR.md#decisions).

Three properties of this layer are easy to lose:

- **It runs nowhere near the target environment.** A candidate exercised against production bindings
  can write production data, and a candidate that fails after migrating has made the deployment
  harder to reverse than it was before.
- **What it produces is a digest, not a verdict that decays.** The deployment then checks that the
  artifact and the running instance report the same digests. "Verified" refers to a specific
  artifact, never to a version number.
- **[C-5](ADR.md#c-5) is not a check.** Two contexts claiming the same business fact is surfaced as a candidate
  pair for a human. Reporting it as a failure would be wrong often enough to get the whole layer
  ignored.

What this layer does not prove is that the migration will behave the same on production volume. That
risk belongs to expand/contract discipline, and today that discipline is a convention rather than a
check ([G-5](ADR.md#g-5)).

### T5 · Conformance on the event log

The product's own output, checked against itself. Four questions, and not a fifth:

1. Which declared paths were never exercised in this period?
2. Which transitions occurred that were never declared?
3. Which assertions are being violated, and how often?
4. Which contract version is deployed, and since when?

The correctness criterion for this layer is not that it finds things. It is that no answer is never
reported as a negative answer ([D-13](ADR.md#d-13)). Four states are distinct and are
tested as distinct: a process with zero runs, work still queued, a path never attempted, and a path
attempted and failing. Collapsing any pair of them produces a report that sends a developer's defect
to a process owner as a question about their process, and the report loses its credibility.

The false-positive rate is itself a measured quantity, reported per milestone. Bet 2 in
[ADR.md, bets](ADR.md#bets) fails on this number.

### T6 · Product evals

The fourteen product evals in [REQUIREMENTS.md](REQUIREMENTS.md) are the milestone gates. They are
not automated and are not a substitute for T0–T5.

**Protocol for running one.** Before: name the user and their role from
[VISION.md](VISION.md#users-and-jobs), a real person in that role rather than a team member playing
it where the eval names a business user; write the task in the user's words, not the system's; record
the baseline. During: no interventions, no hints, no fixing the environment mid-run; record every
point where the user stopped, asked, or did something other than what the design expected. After:
record time to completion, whether the job was completed unaided, what was confusing, what evidence
the platform produced, and what the eval did not cover.

**A product eval reports what was not verified.** A run that demonstrates only the happy path says so.
[PE-04](REQUIREMENTS.md#pe-04) makes this explicit for consistency checking: distinguishing verified
consistency from checks the platform cannot perform is part of the deliverable, and the same standard
applies to every eval.

## 3. Evidence

Each milestone produces an evidence record in the repository containing:

| Item | Detail |
| --- | --- |
| Build identity | Commit, and the artifact identity if one was produced |
| Contract versions | Which contracts were in force, and since when |
| T1–T4 results | Pass, fail, blocked, unrun, with the unrun ones named and explained |
| T5 output | The conformance report for the period, and the measured false-positive rate |
| T6 results | Which product evals ran, with whom, what was learned, what was not verified |
| Deviations | Any threshold changed, with the reason and who decided |

Evidence is cited by build, never by date. "It worked in the demo" is not evidence; "PE-03 completed
unaided by a business operator on build `abc1234`, contract version `d4e5f6a`" is.

### Measurement does not stop when a milestone closes

Two of the measures that matter most cannot be taken at a milestone gate, because the product's value
appears at change time rather than at build time. Someone changes code six months later, deploys,
tests are green, monitoring is green, and the contract says the process is broken. Nothing about that
is observable on the day the application first runs.

| Measure | When | What it tells us |
| --- | --- | --- |
| Share of the application the developer did not have to write | at the M1 gate | whether generation buys adoption of the contract |
| Corrections the process owner made to the examples | at the T0 gate, per workshop | bet 1, whether anyone actually read them |
| Times the contract caught a change that silently broke the process | continuously, from M1 onward | the product itself |
| False-positive rate of the conformance report | continuously, from M1 onward | bet 2 |

The third row is the one to protect. It accumulates slowly, it is the honest evidence that the product
is worth what it costs, and it is also the demo: take the pilot application, make a plausible change,
deploy it, show the report catching it. Five minutes.

## 4. Per-requirement approach

Which layers prove which requirement, and where the honest weaknesses are. Status is *not run*
throughout; the column records the largest known obstacle rather than a schedule.

| Req | Automated (T1–T5) | User (T6) | Largest obstacle |
| --- | --- | --- | --- |
| [REQ-01](REQUIREMENTS.md#req-01) | Generated denial test per command; agent-principal denial; audit record on permit and deny | [PE-01](REQUIREMENTS.md#pe-01) | [G-1](ADR.md#g-1), [G-2](ADR.md#g-2), [G-9](ADR.md#g-9) unresolved. A passing eval would overstate the guarantee, and [G-9](ADR.md#g-9) is where reads leak |
| [REQ-02](REQUIREMENTS.md#req-02) | T1 gates; examples as tests; T5 conformance; responsibility classification derived, not declared | [PE-02](REQUIREMENTS.md#pe-02) | Bet 1, measured at T0 as corrections per workshop rather than as an approval |
| [REQ-03](REQUIREMENTS.md#req-03) | T3 full failure table; T4 conflict classes [C-1](ADR.md#c-1)…[C-4](ADR.md#c-4) | [PE-03](REQUIREMENTS.md#pe-03) | Needs two real applications, not one split in two; [C-5](ADR.md#c-5) is not a check ([G-10](ADR.md#g-10)) |
| [REQ-04](REQUIREMENTS.md#req-04) | T4 composition checks; contract diff against dependents; impact analysis | [PE-04](REQUIREMENTS.md#pe-04) | Impact analysis unbuilt; [C-5](ADR.md#c-5) and the limits of checking must be reported, not implied |
| [REQ-05](REQUIREMENTS.md#req-05) | Install of an adapted subsystem in a clean instance | [PE-05](REQUIREMENTS.md#pe-05) | Unfalsifiable before a second company exists |
| [REQ-06](REQUIREMENTS.md#req-06) | T3 duplicate-delivery and retry rows | [PE-06](REQUIREMENTS.md#pe-06) | Proven at prototype volume only |
| [REQ-07](REQUIREMENTS.md#req-07) | One obligation bound to check, control and query from a fixed catalogue; uncovered list generated | [PE-07](REQUIREMENTS.md#pe-07) | No mechanism exists yet in any prior work. The mapping of ISO 13485 clauses onto controls needs confirming with an auditor, not with us |
| [REQ-08](REQUIREMENTS.md#req-08) | The same job driven through the frontend and the CLI, both over the generated client; plus an assertion that no surface has a back door | [PE-08](REQUIREMENTS.md#pe-08) | The generated client is unbuilt. Until it exists, parity is hand-maintained and the eval measures the team's discipline rather than the platform |
| [REQ-09](REQUIREMENTS.md#req-09) | Each seam exercised by a second implementation | [PE-09](REQUIREMENTS.md#pe-09) | A seam with one implementation is unproven by definition |
| [REQ-10](REQUIREMENTS.md#req-10) | Decision records present and linked from code | [PE-10](REQUIREMENTS.md#pe-10) | Tested by someone who was not in the room: a genuine test, easily faked |
| [REQ-11](REQUIREMENTS.md#req-11) | Instance creation, isolation assertions, teardown; ephemeral environment as the T4 substrate | [PE-11](REQUIREMENTS.md#pe-11) | [G-5](ADR.md#g-5), migration behaviour at production volume, which no environment reproduces |
| [REQ-12](REQUIREMENTS.md#req-12) | Generated versus hand-written split is machine-visible | [PE-12](REQUIREMENTS.md#pe-12) | Measured as effort, which needs a baseline nobody has |
| [REQ-13](REQUIREMENTS.md#req-13) | — | [PE-13](REQUIREMENTS.md#pe-13) | Unpassable as written and possibly unwanted. There is no stream-as-data-product to rebuild from ([D-03](ADR.md#d-03)); the requirement needs a user need behind it before a test is designed |
| [REQ-14](REQUIREMENTS.md#req-14) | Console uses platform identity and permissions; an application frontend runs as a declared workload over the generated client ([D-22](ADR.md#d-22)) | [PE-14](REQUIREMENTS.md#pe-14) | [G-8](ADR.md#g-8). The shared design system is now a dependency of the first frontend, not only of the console, and it does not exist here |

## 5. What we deliberately do not test yet

Named so their absence is a decision rather than an oversight.

- **Performance and capacity.** No throughput, latency or concurrency targets exist, because no pilot
  volume is known. This must change before the first production deployment, not before the first
  milestone.
- **Runtime isolation between modules.** Not tested because it is not claimed
  ([ADR.md, non-claims](ADR.md#non-claims)).
- **Adversarial security testing.** Meaningless before [G-1](ADR.md#g-1), [G-2](ADR.md#g-2) and [G-3](ADR.md#g-3) are designed; a penetration
  test against a system with a known unguarded path measures nothing.
- **Upgrade and rollback of the platform itself.** Distinct from application rollback, and owed
  before anything is installed at a client.
- **Query authorization.** Row-, tenant- and field-level read authorization is the application's, and
  the platform provides no mechanism to test against ([G-9](ADR.md#g-9)). This is
  the largest untested surface in the plan, and it is untested because it is undesigned.
- **Freshness of workshop material.** It is the second input to generation
  ([D-11](ADR.md#d-11)) and nothing verifies it, so it goes stale and generation
  quality degrades with no signal ([G-11](ADR.md#g-11)). The only mitigation
  available today is procedural: refresh the material at each workshop rather than appending to it.
- **Quality of generated code.** Out of scope by premise, not by omission.
