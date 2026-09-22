# Implementation roadmap

**Status: proposed, not started.** No milestone below has begun. Dates are absent on purpose: each
milestone is gated by evidence rather than by a calendar, and a gate that slips is information rather
than a failure.

The roadmap serves [ARCHITECTURE.md](ARCHITECTURE.md) and is gated by [TESTING.md](TESTING.md). Every
milestone names four things: what ships, which product eval closes it, what it would falsify, and
what it deliberately defers.

Every `D-xx`, `G-xx` and `C-x` below links to its entry in
[ARCHITECTURE.md](ADR.md#decisions).

## Sequencing principle

Build the thing that answers the question first; build the platform around it only when a pilot
demands it. The order below follows dependency, with one exception marked where it is a choice.

Three things cannot be retrofitted across deployed client repositories and must exist from the first
commit: correlation identifiers, the append-only event log, and the generated-versus-hand-written
split. Everything else is reversible.

Delivery goes through a partner network ([D-20](ADR.md#d-20)), which changes what
"done" means for every milestone. Installation, onboarding and the developer's first hour have to
work for someone outside the team, who cannot ask the author what was meant. That is a standing
requirement on documentation and tooling, not a milestone of its own.

## What already exists

The roadmap does not start from zero, and it does not start from something fixed either.
`pns_prototype` is a working prototype with CI, a contract language with compile gates, an event log,
conformance evaluation, trace assertions, a graph overlay, a text evidence report and a mountable
dashboard, exercised against one fictional client application and a second, unrelated domain's
contracts. It has not shipped to a real client.

It is a proposal under validation, not a dependency to build around. Decisions `D-15` through `D-21`
in [ARCHITECTURE.md](ADR.md#decisions) already require it to change: `D-15` adds a command
declaration it does not have, `D-18` adds an owner to a process, `D-16` puts specification generation
inside an ephemeral environment, `D-17` makes the rendering contract explicit, `D-19` separates
workloads that need a contract from those that do not, and `D-21` adds organization rules above the
contract. More will follow as later milestones name problems it was not built against. Where the
architecture and the prototype disagree, the architecture wins and the prototype adapts.

Three things it proved carry weight for this plan: the transaction-boundary split and its failure
semantics; that a contract version separates legitimate history from drift; and that the workshop
produces roughly 40% of a contract, with the missing part being precisely the part that needs the
client rather than a developer.

One thing it proved negative, and the plan must respect it: the mechanisms that answer the product's
own question are the last things built, so it is entirely possible to ship working plumbing and no
product. Trace evaluation landed; stalled-process detection did not
([G-7](ADR.md#g-7)).

---

## Phase 1 — Prove the loop on one process

### M0 · Foundations

Decisions confirmed and the ground prepared. No product behaviour.

| --- | --- |
| --- | --- |
| **Ships** | Product name settled, which is unsettled today and blocks the trademark, the repositories and the certification claim · the Community/Enterprise line drawn per [D-20](ADR.md#d-20), with two repositories and two licences · one conversation with a certification professional ([D-09](ADR.md#d-09), bet 4) · normative glossary adopted across the repositories · repository layout and the generated/hand-written split fixed · dependencies pinned · CI running T1–T2 · the evidence record format from [TESTING.md §3](TESTING.md#3-evidence) in use |
| **Gate** | [PE-10](REQUIREMENTS.md#pe-10) dry run: someone who was not in the room explains a decision from its record alone |
| **Falsifies** | Bet 4, cheaply: whether a certification body will entertain an inherited claim at all. This is an hour of someone's time and it stands in front of the plan's largest commercial promise |
| **Defers** | Everything else |

Two decisions from the founder review are still missing and M1 cannot start without them: where the
first process runs, and who its process owner is. They are commercial decisions rather than
architectural ones, but nothing in phase 1 begins until they are made.

### M1 · One contract, one application, one process

The loop in [ARCHITECTURE.md §2](ARCHITECTURE.md#the-question-and-the-six-areas), end to end, for one real process at
a real client, with a real process owner: someone who is not on the team and has no reason to read
examples out of politeness. Which client is a commercial decision, not an architectural one. The
mechanism is developed internally in parallel, where the loop is short and the risk zero. This is
where the prototype becomes the product's core.

| --- | --- |
| --- | --- |
| **Ships** | Workshop → contract → generated structure and tests → running application → event log → conformance report · command as a declaration ([D-15](ADR.md#d-15)) · accountable owner per process ([D-18](ADR.md#d-18)) · read-only rendering for approval ([D-17](ADR.md#d-17)) · stalled-process detection ([G-7](ADR.md#g-7)) · contract version in force, visible in the report |
| **Gate** | [PE-02](REQUIREMENTS.md#pe-02) · [PE-12](REQUIREMENTS.md#pe-12) partial · false-positive rate measured on a real log · corrections per workshop recorded at the approval gate |
| **Falsifies** | Bet 1, that a process owner reads examples and corrects them. Bet 2, that the difference is signal. Both are measurable here and nowhere earlier |
| **Defers** | A second application, integration events, environments, policy, console |

M1 is the decision point for the whole plan. If a process owner does not correct a single example,
and if the first report opens on noise, the later phases are building on a premise that already
failed. Neither can be tested internally: if your own colleague reads the examples, it is because you
asked them to.

M1 does not close the measurement. The product's value appears at change time, when someone edits
code months later and the contract catches what tests and monitoring miss, so the count of caught
changes accumulates after the gate rather than before it. See [TESTING.md §3](TESTING.md#3-evidence).

### M2 · Governed operations

Everything that enters an application goes through one authorization decision, and a denial is
evidence.

| --- | --- |
| --- | --- |
| **Ships** | Identity seam with a second implementation behind it · five principal types including agents, whose grants may not exceed their owner's ([D-07](ADR.md#d-07)) · capabilities derived from declared commands, namespace ownership enforced ([D-15](ADR.md#d-15)) · generated denial test per command · identity propagation to the command entry point ([G-2](ADR.md#g-2)) · audit record on permit and on deny · generated client, with the CLI and MCP over it ([D-12](ADR.md#d-12)) · registration of a workload that is not deployed by EHOS ([D-19](ADR.md#d-19)) · egress control, with the allowlist derived from declared `external` dependencies and granted capabilities ([G-1](ADR.md#g-1)) |
| **Gate** | [PE-01](REQUIREMENTS.md#pe-01) for one application, including the denied agent action |
| **Falsifies** | That agents can be given useful authority that is also bounded. Built to the minimum `PE-01` requires: no pilot case for an agent exists yet, so anything beyond that is speculative |
| **Defers** | End-user delegation across applications ([G-3](ADR.md#g-3)). Not deferred so much as unowned: query authorization ([G-9](ADR.md#g-9)), which is the application's, and this milestone must at minimum decide what the platform offers it |

---

## Phase 2 — Prove cooperation

### M3 · Two applications

[examples/bounded-contexts.md](examples/bounded-contexts.md) is the specification for this milestone,
including its failure table in full.

| --- | --- |
| --- | --- |
| **Ships** | Transactional outbox, relay, inbox · integration event contract, separate from the domain log ([D-03](ADR.md#d-03)) · idempotency declared in the contract ([D-04](ADR.md#d-04)) · correlation spanning both applications · end-user delegation ([G-3](ADR.md#g-3)) · a second contract-compatible consumer as a fixture |
| **Gate** | [PE-03](REQUIREMENTS.md#pe-03) · [PE-06](REQUIREMENTS.md#pe-06) · every row of the T3 failure table · conflict classes [C-1](ADR.md#c-1) and [C-2](ADR.md#c-2) enforced, [C-3](ADR.md#c-3) and [C-4](ADR.md#c-4) reported |
| **Falsifies** | Bet 5, that one bounded process generalises. Two contracts written by different people is the first real test of the contract language |
| **Defers** | A durable external broker. The in-process relay sits behind the transport seam and is replaced when a pilot needs it, not before |

### M4 · Change safety

Knowing what a change breaks before it ships.

| --- | --- |
| --- | --- |
| **Ships** | Two-stage verification with an ephemeral environment as the substrate ([D-16](ADR.md#d-16)) · composition checks [C-3](ADR.md#c-3) and [C-4](ADR.md#c-4) blocking deployment · contract diff against dependents · impact analysis across applications and processes · requested-versus-granted diff blocking deployment until approved ([D-10](ADR.md#d-10)) · explicit reporting of the limits of automated checking, [C-5](ADR.md#c-5) among them |
| **Gate** | [PE-04](REQUIREMENTS.md#pe-04), including the deliverable that distinguishes verified consistency from checks the platform cannot perform |
| **Falsifies** | That impact can be derived from declarations rather than from reading code |
| **Defers** | Automatic remediation of a breaking change |

---

## Phase 3 — Make it operable

### M5 · Environments and lifecycle

| --- | --- |
| --- | --- |
| **Ships** | Environment as a separate instance ([D-08](ADR.md#d-08)) · install, configure, update, retire · migrations placed in the lifecycle ([G-5](ADR.md#g-5)) · teardown that revokes credentials and reports partial failure rather than hiding it · data plane surviving control-plane unavailability ([D-14](ADR.md#d-14)) |
| **Gate** | [PE-11](REQUIREMENTS.md#pe-11) · [PE-01](REQUIREMENTS.md#pe-01) in full, across two applications |
| **Falsifies** | That an environment can be created cheaply enough for a developer to use one per change |
| **Defers** | Container runtime providers, on-premises agent, cloud providers. The runtime seam exists from M1; implementations arrive when a client's deployment requires them |

### ~~M6 · Streams and shared views~~ — withdrawn

**Removed in review, 2026-09-21.** [D-03](ADR.md#d-03) settled that the stream is not
a data product: integration events carry what a consumer needs to react, and historical or current
data comes from the owner's API. There is no archive tier and no rebuild-from-the-beginning promise,
so there is nothing left for this milestone to build.

What remains is a question rather than work: whether [REQ-13](REQUIREMENTS.md#req-13) had a user need
behind it at all. No job in [VISION.md](VISION.md#users-and-jobs) requires stream history. If the
answer turns out to be that a customer genuinely needs to query business history, that is a separate
product and gets its own plan.

The event mechanics this milestone would have carried already ship in M3.

### M7 · Compliance

The founder review made certification the main commercial claim rather than a late capability
([D-09](ADR.md#d-09)). The work stays here in the sequence because it depends on
change safety, but its cheapest and most decisive part moves to M0: one conversation with someone who
certifies professionally, which either confirms or kills the inheritance claim for the price of an
hour.

| --- | --- |
| --- | --- |
| **Ships** | Step 1 of [D-09](ADR.md#d-09), the platform makes certification easier: an obligation bound to an admission check, a runtime control and an evidence query, from a fixed catalogue · the uncovered list as a first-class report · organization rules inherited by every contract ([D-21](ADR.md#d-21), [G-15](ADR.md#g-15)) |
| **Gate** | [PE-07](REQUIREMENTS.md#pe-07) |
| **Falsifies** | That a named regulatory obligation decomposes into mechanisms without a specialist in the loop for each one |
| **Defers** | Step 2, inheritance from a certified bundle. It is the ambition and it is unproven; if M0's conversation says it is unreachable, step 1 still sells |
| **Never** | Self-certification. A certificate is issued by a certification body; the platform produces evidence |

---

## Phase 4 — Make it somebody else's

### M8 · Console and client parity

| --- | --- |
| --- | --- |
| **Ships** | Console as an operator tool: deployments, grants, environments · one application's frontend, as a declared workload over the generated client, with the shared design system it pulls in ([D-22](ADR.md#d-22)) · the EHOS shell carrying notifications, settings and navigation across applications, which has nothing to compose before the second one · every surface on the same API and the same authorization ([D-12](ADR.md#d-12)) |
| **Gate** | [PE-08](REQUIREMENTS.md#pe-08) · [PE-14](REQUIREMENTS.md#pe-14) |
| **Blocked on** | Whether the sibling product is the business-facing surface. Terminology is agreed before this milestone, not during it: it sets in CLI output, error messages and documentation long before a console exists |
| **Sequencing note** | This is the one milestone placed by choice rather than dependency. It could run earlier if a pilot needs a business-operator interface before M5; it is late here because a console over an unstable capability surface is rebuilt twice. The single-application frontend is separable from the rest and can move earlier on its own; composing thirty or forty frontends is a question for after the evidence, not now |

### M9 · Reuse across companies

| --- | --- |
| --- | --- |
| **Ships** | A reference process forked: a working project with a contract, a few hundred lines to rework, the compiler listing what stopped fitting, adapted to a second company and installed · whatever generator the second copy justifies, and not before. Deliberately incomplete references, no upstream after a fork ([D-19](ADR.md#d-19)) |
| **Gate** | [PE-05](REQUIREMENTS.md#pe-05) |
| **Falsifies** | Bet 5 at its most expensive: that a contract written for one company survives adaptation to another |
| **Defers** | A marketplace, commercial settlement, and distribution of applications outside a deployment we operate |

---

## What v1 does not include

Named so their absence is a decision. Each is in the target model in
[ADR.md, blocks](ARCHITECTURE.md#where-the-pieces-physically-are) and behind a seam; none is in v1.

- A container runtime provider, an on-premises agent, or a cloud runtime provider.
- An external durable broker.
- A gateway as a separate network component.
- Multiple data-service types beyond PostgreSQL, or provisioning of external services.
- Supply-chain verification of deployment artifacts.
- High availability or upgrade of the platform itself, owed before a client production deployment
  rather than before M1.
- Autonomous application generation, a visual workflow designer, or a public marketplace: non-goals
  in [VISION.md](VISION.md#scope-and-non-goals), not deferrals.
- Fleet management across installations. The Enterprise line is about many applications in one
  installation, not many installations.

## Review triggers

What reopens a decision in this plan, so that a provisional choice has somewhere to be falsified.

| Trigger | Reopens |
| --- | --- |
| A process owner corrects zero examples across a whole workshop | M1 gate, and bet 1: the product's authority rests on nothing |
| The first conformance report opens on more false positives than findings | M1 gate, and bet 2 |
| A second application cannot be expressed in the contract language without extending it twice | [D-01](ADR.md#d-01), and the generated-interface premise |
| A module in a real client repository is found reading another module's tables | Compile-time-only boundary enforcement; build the runtime check |
| Commands start needing their parameters declared to be useful | [Bet 3](ADR.md#bets) and [D-15](ADR.md#d-15): the contract is becoming an interface definition language, and the reason to have a business contract needs restating |
| A prototype decision is contradicted by a client's real process | Nothing in the plan; this is expected. The prototype adapts, and the decision that failed is corrected in its record with the date rather than quietly rewritten |
| [C-5](ADR.md#c-5) candidate pairs are surfaced and humans dismiss nearly all of them | [G-10](ADR.md#g-10): surfacing is costing more attention than it returns; stop surfacing |
| A pilot requires more than one deployment artifact before M5 | Phase 3 sequencing; the runtime seam gets its second implementation early |
| A technical owner cannot operate the result without the core team | The whole plan. This is the falsification condition for the product, not for a milestone |
| A partner cannot install and onboard without us on the call | [D-20](ADR.md#d-20): the delivery model, and with it the revenue model |
| A certification professional says an inherited claim will not be accepted | [D-09](ADR.md#d-09) step 2 and bet 4. Step 1 survives; the sales narrative does not |
| Adding a second application turns out to be hard | [D-20](ADR.md#d-20): the conversion event is blocked, and the free edition stops being a funnel |
