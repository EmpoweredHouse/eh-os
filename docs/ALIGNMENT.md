# Alignment: vision, requirements and the technical research

**Status: working document.** Three bodies of work were produced in parallel and in the wrong order,
and they did not agree. This file names every place they disagreed, records what was decided, and
marks what is still open.

It does not restate the decisions themselves. Each divergence ends with a pointer to the decision in
[ARCHITECTURE.md](ARCHITECTURE.md) that now carries it; that is where the reasoning and the
consequences live. Once the remaining founder decisions are settled, this file can be archived.

Every `D-xx`, `G-xx` and `C-x` below links to its entry in
[ARCHITECTURE.md](ADR.md#decisions).

## The three inputs

| Input | Asks / answers | Status |
| --- | --- | --- |
| [VISION.md](VISION.md), [REQUIREMENTS.md](REQUIREMENTS.md) | *Does the deployed software still do what the company agreed it should do?* Product framing, users, 14 requirements, 14 product evals. | Delivered by the founder |
| `ehos-knowledge` (research repository, ~90 topic files over 22 iterations of an architecture-direction document) | *How do independent teams deploy and run independent workloads safely on one platform?* Workload boundaries, OCI, NATS/JetStream, OpenAPI/AsyncAPI, requested-vs-granted permissions, service bindings, environments, on-prem agent. | Research, no code |
| `pns_prototype` | *Is the running system still doing what was agreed?* Contract as an Elixir module, event log, declared-versus-observed conformance, 18 numbered starting decisions, working prototype with CI. | Working prototype, not shipped. A proposal under validation: its decisions are inputs to the architecture, not constraints on it, and [D-15](ADR.md#d-15) through [D-21](ADR.md#d-21) already require it to change |

They overlap at exactly one word, *contract*, and mean three different things by it. That is the root
of most of what follows.

## Divergences

### A-01 · "Contract" means three different artifacts

- **Vision:** a business agreement (language, responsibilities, rules, exceptions, expected
  outcomes) approved by a process owner (REQ-02).
- **Research:** a technical interface, OpenAPI for HTTP and AsyncAPI for events, verified against a
  running container before activation.
- **PNS:** an Elixir module declaring events, processes, traces, rules and examples.

**Collision.** Three artifacts, three owners, three lifecycles, and none of them answers on its own
which one is the agreement. Nothing here assumes a hand-written specification: in Elixir an OpenAPI
document is generated from the router on every build, and the running application can serve it for
EHOS to check. That removes one drift risk and leaves the harder one untouched. A generated interface
describes the shape of an API; it cannot say that an invoice which should have been issued was never
issued. If the interface is the contract, verification checks shapes and the business rule has no
representation at all.

**Resolved.** The line runs between commands and queries, not between events and HTTP. Commands and
events are declared in the contract and their specifications are generated from it. Queries are not
in the contract at all: generating every interface from one source stretches the contract into an
interface definition language with worse tooling. → **[D-01](ADR.md#d-01)**, **[D-15](ADR.md#d-15)**.

**Cost accepted.** The contract needs a command declaration it does not have today, and the interface
story becomes asymmetric: part declaration, part observation. In exchange, capability naming stops
being an open question (closes **[G-4](ADR.md#g-4)**) and the three-way responsibility classification
[REQ-02](REQUIREMENTS.md#req-02) asks for becomes derivable rather than declared (**[D-18](ADR.md#d-18)**).

### A-02 · The unit of isolation

- **Vision:** applications are installed, configured and retired; enterprise administrators approve
  installation; each bounded context owns its authoritative data (REQ-01, REQ-04).
- **Research:** one OCI container per workload, one BEAM per workload, container as the security
  boundary; a shared BEAM explicitly rejected.
- **PNS §5–6:** one Phoenix application, one Postgres, one module per process, ownership enforced in
  CI rather than at runtime, and explicitly no isolation guarantee.

**Collision.** Direct. The research rejects the shared runtime for reasons that are correct
(dependency graph, failure domain, no IAM enforcement point). PNS chooses it for a reason that is
also correct: a state change and its event must commit in one transaction, and that is impossible
across services.

**Resolved, 2026-09-21.** The team boundary and the deployment boundary are different things. Four
levels, where levels 1 and 2 are allowed to differ:

| # | Level | Rehmed | Appunite |
| --- | --- | --- | --- |
| 1 | Deployment unit — one artifact, one container, one runtime | the whole project | two projects |
| 2 | Ownership unit — what one team owns | one | Payroll, Delivery |
| 3 | Process — one OTP application, one contract, own tables | registration, clinical visit, visit settlement, payer settlement | onboarding, offboarding, payment preparation, transfers |
| 4 | Module — implementation detail inside a process |  |  |

The data boundary is the project, table ownership is a convention enforced only on the idiomatic
path, cross-schema access is ruled out, and a deployment unit divides on one of three named triggers.
→ **[D-02](ADR.md#d-02)**, which carries the rules, the enforcement limits and the split triggers.

**Cost accepted.** Inside a project, isolation between processes is a convention, not a
database-enforced control. Acceptable while a project is one team's; it is the third split trigger
when it stops being.

### A-03 · Where the event log lives, and what it is for

- **Vision (REQ-13):** platform-provided event streams carry retained business history; developers
  build and rebuild shared views from them.
- **Research:** transactional outbox in the application database, JetStream as the platform bus,
  retention as a platform policy with explicit limits.
- **PNS §7–8:** an append-only log written in the state change's transaction, living with the client,
  and the substrate conformance is evaluated against.

**Collision.** If conformance reads the broker, evidence depends on broker retention. If views
rebuild from the application log, the platform has no stream product.

**Resolved, 2026-09-21.** Two scopes, one bridge: an application-owned
domain log and a platform-owned integration stream. The stream is not a data product. An integration
event carries enough for the consumer's normal reaction; historical and current data come from the
owner's API. No archive tier, no queryable history, no rebuild-from-the-beginning promise. At
back-office volume a query to the owner is sufficient, and projections answer a volume problem nobody
here has. → **[D-03](ADR.md#d-03)**.

**Still open, and it is a founder question rather than a gap.** No user job in
[VISION.md](VISION.md#users-and-jobs) requires stream history. Either someone asked for
[REQ-13](REQUIREMENTS.md#req-13) and needed something specific, or "EDA 2.0" is positioning that
should be reworded rather than built. See [`DECISIONS.md` Q-3](archive/DECISIONS.md#q-3).

### A-04 · Tenant, environment and organization are conflated

- **Vision (REQ-11):** separate platform instances for development, testing and production.
- **[examples/bounded-contexts.md](examples/bounded-contexts.md):** `tenant_id` on every event, every
  table and every uniqueness constraint.
- **Research:** `organization` appears in secret scope and broker isolation and is never defined;
  multi-tenancy is left undecided throughout.

**Collision.** Three isolation mechanisms with no stated relationship. Row-level `tenant_id` and
instance-level environments answer different questions and neither substitutes for the other.

**Resolved, 2026-09-21.** One installation serves one company, which closes the multi-tenancy
question the research left open. The platform has no notion of tenant. Environments are objects
inside one control plane, so there is one console and one upgrade. Production data services sit on a
different instance from non-production ones: the threat is not access, which roles handle, but
resources. → **[D-08](ADR.md#d-08)**.

### A-05 · Code generation is required by the vision and absent from the research

REQ-02, REQ-05 and REQ-12 require turning a semantic model into working application code, and
identifying which behaviour came from the model and which needs a developer. The research repository
covers this nowhere; its closest artifacts are a project template and a generated SDK client, both
much narrower. PNS §3–4 answers it directly and is adopted unchanged. → **[D-11](ADR.md#d-11)**.

No divergence to resolve here, only a gap to acknowledge: this is a requirement the platform research
never addressed.

### A-06 · Agents are first-class in the vision and bolted on in the research

Vision principle 8 and REQ-01 require agents to act through the same governed operations within
assigned authority, and PE-01 requires demonstrating a denied agent action. The research treats agent
access as a read-only, documentation-first MCP surface and models four identity types (human,
deployment, runtime service, end-user), none of which is an agent.

**Resolved, 2026-09-21.** An agent is a principal type with its own credential and its own grants,
and its grants may never exceed its owner's. Delegation is deferred until a pilot asks for it
([G-3](ADR.md#g-3)); in v1 an agent acts in its own name and the surface is built
to the minimum [PE-01](REQUIREMENTS.md#pe-01) requires. Something that runs on a schedule and does
what it was told is not an agent; it is a command issued by the application. → **[D-07](ADR.md#d-07)**.

**Worth carrying into sales material.** The differentiator is not that an agent has keys, since
everyone's does. It is that conformance catches an agent that did seven permitted things and left the
process broken, which no permission model can see.

### A-07 · Policy and compliance have no mechanism anywhere

REQ-07 names NIS2, SOC and ISO 13485, and PE-07 requires turning one company requirement into an
enforced control and listing what remains uncovered. The research has permissions and admission
control but no notion of an obligation, a control, or coverage. PNS has none. This was new design
work, not a reconciliation.

**Resolved in the founder review, 2026-09-21.** Certify the environment and show that applications
running inside it inherit the standard, because rules forcing the required behaviour are attached to
the contract where code is produced. NIS2 is the lead argument, and it is what kept an investor
conversation going. The technical review earlier the same day had recommended the opposite, keeping
NIS2 out of sales material; the founder review overrode it.

Two points from the technical review survive and matter more under the larger claim. A certificate is
issued by a certification body, not by us: the platform produces evidence, and "we hold a certificate
covering this" is a document while "we are compliant" is only a claim. And the uncovered list is what
bounds the claim. → **[D-09](ADR.md#d-09)**, **[D-21](ADR.md#d-21)**, architecture bet 4.

**Staged, because the second step is unproven.** Step one, the platform makes certification easier,
is what the contract and the report already do. Step two, an application inherits from a certified
bundle, is something nobody in the team knows to be achievable. If step two is unreachable, step one
still sells. The first task is an hour with someone who certifies professionally, and it belongs in
M0: it stands in front of the plan's largest commercial promise and costs almost nothing.

### A-08 · Reuse across companies conflicts with the prototype's sequencing

REQ-05 requires pulling a subsystem repository such as a CRM, adapting its model and installing it
for a second company. PNS explicitly defers a project generator until something has been copied
twice, at a second real client.

**Resolved, 2026-09-21.** The proposal is fork and edit, not install and configure, so PNS's argument
against metadata-driven configurable products does not reach it. Fork works better in this
architecture than anywhere else: you fork a few hundred lines of contract rather than fifty thousand lines of code, the compiler lists everything
that stopped fitting, and conformance keeps working afterwards because your modified contract is your
contract.

Three things survive the correction. There is no upstream after a fork, so a reference is a starting
point rather than a product to maintain at a client, and it is priced that way. The reference is
deliberately incomplete, because one good enough to keep unexamined produces exactly the generic
software this product is an alternative to. And the unit is a process, not an application: individual
processes resemble each other between companies, their combination almost never does. → **[D-19](ADR.md#d-19)**.

### A-09 · Two different first customers

The vision's initial customer is "a company building an internal operating system across several
teams and systems". PNS has a concrete pilot path already in motion and a workshop method that
produced a measured result: roughly 40% of a contract came out of the workshop, and the missing part
is exactly the part that needs the client.

**Resolved, 2026-09-21.** M1 runs at a real client with a real process owner, someone who is not on
the team and has no reason to read examples out of politeness, while the mechanism is developed
internally in parallel where the loop is short and the risk zero. Which client is a commercial
decision, not an architectural one, and no client is named in the plan. One process, not two;
cooperation between applications is M3.

The reason the client cannot be skipped: bet 1, *a real process owner reads examples and corrects
them*, decides whether any of this is a product, and it cannot be tested internally. If your own
colleague reads the examples, it is because you asked them to.

### A-10 · Three vocabularies collide on four words

| Word | Vision | Research | PNS |
| --- | --- | --- | --- |
| contract | business agreement | OpenAPI / AsyncAPI | Elixir module |
| capability | a platform feature | a permission string | — |
| application | installable unit | OCI workload | the client's Phoenix app |
| component | bounded context | — | module |

**Resolved.** A normative glossary in [the glossary](architecture/glossary.md), binding on
all three repositories. Words that cannot be rescued get renamed rather than overloaded.

### A-11 · The research has structural gaps the vision depends on

Carried over from the review of `ehos-knowledge` and unresolved there. Each blocks a requirement:

| Gap | Blocks |
| --- | --- |
| No egress control: outbound traffic from a workload has no constrained destination set — narrowed by **[D-55](adr/0055-operator-realises-environments-and-deployments.md)**, which denies it by default, and **[D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)**, which lets through only the hosts outside an application names, through a proxy of its own; the cluster's DNS stays open ([G-1](ADR.md#g-1)) | REQ-01, REQ-07 |
| No mechanism for how runtime identity reaches a target API | REQ-01, REQ-09 |
| Shared Postgres puts production and staging in one instance, contradicting the stated environment isolation | REQ-11 |
| ~~Capability names have no defined source, granularity or namespace ownership~~ — closed by deriving them from declared commands (**[D-15](ADR.md#d-15)**) | — |
| ~~Migrations appear nowhere in the deployment lifecycle~~ — placed by two-stage verification (**[D-16](ADR.md#d-16)**); what remains is migration behaviour at production volume, which no environment reproduces | REQ-04, REQ-11 |
| End-user identity propagation is named and never designed | REQ-01, REQ-08 |

These are carried into [ADR.md, known gaps](ADR.md#known-gaps) as known gaps with
owners, not silently resolved.

### A-12 · What PNS is to EHOS

**Resolved, 2026-09-21.** The original question, core or separate product, was wrongly framed. Nobody
proposes building a second contract engine. The real question is whether PNS keeps its narrow scope
while EHOS wraps it, or whether PNS's scope grows until it is EHOS.

They are different kinds of thing and cannot merge. PNS is a library running inside the client's own
runtime. EHOS is a separate system running beside it, with its own lifecycle, release and database.
Business applications are independent workloads deployed to EHOS, not layers of it.
→ [the parts, across the ecosystem](ARCHITECTURE.md#the-parts-across-the-ecosystem).

**The reason the separation holds is technical, not commercial.** A library inside the client's
runtime and a system running beside it have different lifecycles and different upgrade paths, and
could not merge even if commercial logic wanted them to. The commercial version of the argument does
not work: nobody buys PNS, they buy EHOS (founder review, 21 September 2026). The distinction matters
because a structure held by consensus without a reason erodes at the first *„łatwiej
byłoby wrzucić to do PNS-a"*.

**Three of PNS's five stated non-goals must be lifted on the EHOS side, deliberately:**

| PNS non-goal | Collides with |
| --- | --- |
| No opinion on the API layer | [REQ-08](REQUIREMENTS.md#req-08) — a frontend needs an API |
| No project generator until something is copied twice | [REQ-05](REQUIREMENTS.md#req-05) |
| No real identity provider, a behaviour plus a fake | [REQ-01](REQUIREMENTS.md#req-01), [REQ-09](REQUIREMENTS.md#req-09) |

PNS keeps its non-goals. EHOS answers those requirements itself.

**Where the paid line falls.** Conformance within one application is Community and free. Enterprise
begins where the registry is needed: consistency across applications, impact analysis of a change,
many repositories. → **[D-20](ADR.md#d-20)**.

**Conformance data crosses the boundary by API.** EHOS must not read a client's database, because
that is the cross-schema access A-02 rules out. Each application exposes its conformance data through
an endpoint generated by PNS rather than written by each team.

**Two workload categories,** business application and utility service, separated by one rule:
publishing an integration event requires a contract, serving requests does not. → **[D-19](ADR.md#d-19)**, which
carries the third category (external systems) and the consequences.

**Two items this left open.**

|  | Open question | Why it matters |
| --- | --- | --- |
| 1 | The engine version is part of the answer, not just of the API. A client's conformance report is a calculation, and the prototype's own record contains several corrections to what counts as drift: zero runs, queued work, never-attempted versus attempted-and-failing. Each changed the result. Backward compatibility of the interface does not make two clients on two engine versions get the same answer to the same question. | The report is evidence for an auditor, and *„naprawiliśmy błąd w liczeniu"* is a hard conversation to have about evidence. Cheapest fix: the report states which engine version computed it, beside the contract version it evaluated. See [G-12](ADR.md#g-12) |
| 2 | How PNS is maintained inside client repositories. It ships with the scaffold, so every client carries a version of it. EHOS can declare which versions it supports, which turns this into a compatibility matrix, manageable and the same shape every platform with a client SDK has. But it sits beside [D-19](ADR.md#d-19), where a forked reference process has no upstream. | Two maintenance models in one client repository. Upgrading the engine at a client is a different operation from upgrading a forked reference, and the difference has to be visible before the first client has both |

### A-13 · Three things the founder review opened that no document covered

They arrived after every other section was written, and none of them has a mechanism anywhere in the
prior work.

|  | What | Where it lands |
| --- | --- | --- |
| Organization rules above contracts | A company sets a standard once and every contract inherits it, rather than each contract restating it. This is also what makes the certification ambition mechanically possible: an environment can only guarantee behaviour attached to every contract in it | **[D-21](ADR.md#d-21)**, [G-15](ADR.md#g-15) |
| Outward authentication | EHOS extends a client's existing landscape rather than standing alone, so it must authenticate to their SCADA, ERP or line-of-business systems. Every identity decision so far governs traffic coming in | [G-13](ADR.md#g-13) |
| Where the event log lives | The prototype keeps events in the application's database. Moving them to a shared log makes cross-application history possible and immediately raises per-event read permissions: an event carrying an amount cannot be readable by an application that may not see amounts | [G-14](ADR.md#g-14) |

One further option was raised and deliberately kept open rather than decided: a language-neutral
intermediate representation, generating a specification file from which contracts in languages other
than Elixir could be produced. The decision was to stay with the Elixir contract for now and not
close the door, on the grounds that converting one structured text file into another is not the hard
part.

## Where the vision is stronger than the research

Recorded so the correction does not run one way only.

- **Business outcome as the success criterion.** The research optimises for safe deployment; the
  vision asks whether the process improved. Every product eval is written against a user's job, and
  that is a better acceptance standard than any technical gate in the research.
- **The process owner as an accountable role.** The research has no such person. Without them,
  contracts are written by developers for developers, which is the failure mode PNS names as the bet
  that decides whether any of this is a product.
- **Uncovered requirements as a deliverable** (PE-07) and **limits of automated checking as a
  deliverable** (PE-04). Both are honesty mechanisms the research never proposed.

## Decisions that are not ours

These change the architecture and belong to the founder.

| # | Decision | Why it cannot wait | Consequence of each option |
| --- | --- | --- | --- |
| ~~F-1~~ | ~~Is PNS the core, or a separate product behind a seam?~~ Resolved: the question was wrongly framed. |  | See A-12 |
| F-2 | **Scope of v1: target model, minimal implementation.** | Determines whether the first release is one application on one Postgres or a container platform. | Minimal: first working process at a client in months, platform layers added when the pilot demands them. Full platform: no client-visible result until the runtime is done. *Proceeding on: minimal.* |
| ~~F-3~~ | ~~What "EDA 2.0" promises about retained history.~~ Resolved: no data product, no archive; see A-03. What remains is why [REQ-13](REQUIREMENTS.md#req-13) exists at all → [`DECISIONS.md` Q-3](archive/DECISIONS.md#q-3) |  |  |
| ~~F-4~~ | ~~The Shugyo UX dependency.~~ Wrongly framed: Shugyo is a sibling product, not an external vendor. What remains is whether it is the business-facing surface → [`DECISIONS.md` Q-2](archive/DECISIONS.md#q-2), and a CLI question → [`DECISIONS.md` Q-4](archive/DECISIONS.md#q-4) |  |  |
| ~~F-5~~ | ~~Open-source boundary; product business or services differentiator.~~ Resolved in the founder review against the proposal. It is a product business: Community open, Enterprise paid and a fork of Community, subscription revenue, delivery through a partner network. The line runs through cross-application consistency, see [D-20](ADR.md#d-20). Enterprise customers receive source, which is not open source and needs its own licence. |  |  |
| F-6 | **Licence, trademark, and first of all the name.** Apache 2.0 suits Community; Enterprise needs a source-available licence forbidding redistribution. Undecided beneath that: whether generated code belongs to the client (yes, per the founder review), the reference catalogue's terms, contributor provenance, and the product's name. EHOS, EHS, e-HOS and HOST are all in circulation, and nothing can be registered before one is chosen. `EmpoweredHouse/eh-os` still has no LICENSE file. | Needs a lawyer before the first client contract. |  |

## Repository housekeeping

Small, non-blocking, noted so they do not get lost: [README.md](../README.md) links to
`architecture.md`, `roadmap.md` and `vision.md` in lowercase while the files are uppercase, which
breaks on case-sensitive filesystems, and links to `codex-prompt.md`, which does not exist in this
checkout.

## Sentences for the founder to accept or reject

Collected in [DECISIONS.md](archive/DECISIONS.md), one page for the review meeting, now archived:
what it decided is in the decision records, and the questions it left open, Q-2 and Q-3, are
still only there.
