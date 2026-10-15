---
status: proposed
date: 2026-10-16
decision-makers: []
consulted: [six read-only audits of docs/ARCHITECTURE.md, D-01–D-105, the rest of docs/, the plans and ROADMAP, ehos-tools and eh-os-contract, recorded in docs/plans/architecture-documentation.md]
---

# D-106 · The architecture is described in three levels, as its parts and how real each one is, and everything else it touches is linked, not repeated

## Context and problem statement

[ARCHITECTURE.md](../ARCHITECTURE.md) is 1505 lines in one file and does five jobs at once:

- **Mechanism**, about 45%.
- **Reference** that other documents already own, about 22%. Examples are the `ehos.yaml` example,
  the cluster objects' fields and the chart's contents.
- **Status**, about 11%. Its opening lists stage closures and releases before it says what EHOS is
  for, and 15 "Stage N" mentions follow in the body.
- **Reasons** the records already hold, about 10%.
- **How-to**, the rest.

A reader meets P-x, FM-xx, G-xx, relay, inbox and admission long before any of them is defined.

Each job changes at a different pace, so the file is never current as a whole, and the audits
behind [the plan](../plans/architecture-documentation.md) found that it now misleads:

- It says a compromised console cannot reach a secret's value, where
  [D-104](0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)
  says it can.
- It calls open what [D-55](0055-operator-realises-environments-and-deployments.md),
  [D-56](0056-what-a-workload-is-given-at-start.md) and
  [D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)
  decided.
- It describes `ehos.yaml/v1` and an install by `mix ehos.cluster up`.
- 24 of the 41 records from D-64 to D-104 are never cited.
- It never names `ehos-tools`, `ehos_platform` or `ehos_design`, although EHOS is delivered,
  installed and styled through them.

The plans hold architecture that exists nowhere else, such as Stage 8's deployment identity, and
the file has no way to say that something is planned rather than built except by naming a stage,
which goes stale.

A person reading it to decide whether to trust EHOS cannot absorb it, and an engineer cannot keep
it current. Both come from the same cause: nothing says what the architecture document is for, and
what it is not.

## Decision drivers

1. **A reader who was not in the room**, a non-technical one included, grasps the whole in one
   sitting and can go as deep as they need without reading the rest.
2. **Every fact has one home.** A fact stated twice is two versions, and one of them goes stale.
3. **The architecture says how real each part is** without becoming a status report that ages
   every week.
4. **It covers the system EHOS is**, eh-os and the repositories it is delivered, installed and
   used through, without taking over their own documentation.
5. **It can be kept current by the same sessions that change EHOS**, with a test that notices drift
   where one can.

## Considered options

1. **Patch the current file**: correct what is stale, add the missing topics, and keep one
   document.
2. **arc42's fixed template**: twelve sections (goals, constraints, context, solution strategy,
   building blocks, runtime, deployment, cross-cutting concepts, decisions, quality, risks,
   glossary), in one document or one per section.
3. **Three levels after C4, bounded by Diátaxis**, with the architecture defined, maturity as a
   badge, and everything else linked.
4. **One page per record**: let the records be the architecture, with an index.

## Decision outcome

Chosen option: **"Three levels after C4, bounded by Diátaxis"**, because it answers each driver
with a rule that can be checked. The other options keep the size (option 1), impose sections EHOS
has no use for and split the six areas across them (option 2), or give a reader 105 reasons and no
picture (option 4).

**What the architecture is.** The approach EHOS takes to its problem, and its dots:

- the parts, and what each is responsible for;
- the boundaries between them, and what crosses each;
- how the parts connect;
- the mechanisms that make them work;
- the properties that hold everywhere;
- for each dot, how real it is.

A sentence belongs in the architecture if it would still be true, and still worth saying, were
every command, field name and number around it to change.

Not in it:

| Kind | Where it goes |
| --- | --- |
| Commands and flags | [ehosctl.md](../ehosctl.md), ehos-tools |
| Fields and schemas | [ehos-yaml.md](../ehos-yaml.md), [manifest.md](../manifest.md), the `*-api.md` pages, the CRDs, the chart's README |
| The numbers that tune a mechanism | The record that set them, or the reference page |
| Install and run steps | [INSTALLING.md](../INSTALLING.md), [DEVELOPMENT.md](../DEVELOPMENT.md) |
| Reasons and the options they beat | The records |
| Status, stage and step numbers, issues, versions | [ROADMAP.md](../ROADMAP.md), the plans, the CHANGELOG |

**Three levels**, each a different zoom, after the C4 model:

| Level | Page | Holds | Size |
| --- | --- | --- | --- |
| 1 | `docs/ARCHITECTURE.md` | The whole, for anyone: the problem, the approach, the six areas, the parts across the ecosystem, the life of a change, who may do what, what survives failure, the properties, how to read maturity, where the rest is | ~200 lines |
| 2 | `docs/architecture/<area>.md` | One area: its parts, boundaries and mechanisms, and its concepts | 150–250 lines |
| 3 | `docs/architecture/<area>/<concept>.md` | One concept or mechanism, complete | 80–200 lines |

The areas are:

- the six of today's document: agreement, application, system of applications, authority,
  operation, evidence;
- **platform and ecosystem**, new: the components across repositories and the interfaces between
  them, delivery, installation, `ehosctl`, the template, the design system;
- **cross-cutting**: state, lifecycles, properties, seams, the governance plane's trust boundary.

Below level 3 there is no more architecture. A page links the reference, how-to or record it
touches and never restates it.

**Maturity is a badge on a concept, not prose.** The badges and what makes each one true:

| Badge | Means | Made true by |
| --- | --- | --- |
| Built | Runs today | A closed stage's evidence |
| Building | Under way | A plan's step in progress |
| Decided | Not built yet | An accepted record |
| Planned | Not decided yet | A plan or ROADMAP, with no record |
| Idea | Only mentioned | ROADMAP's "After that", or a plan's open questions |
| Open | A known gap | A G-xx |

`Interim` qualifies a built deviation from the target and links the record that names it. A page
describes the target first; under any badge but Built, one line says what runs today instead. The
badge links the stage or the record, and the text never names a stage. Badges are kept in one file,
`docs/architecture/maturity.yml`.

**The glossary is normative** and moves to `docs/architecture/glossary.md`. A word is added there
before a page uses it.

**The ecosystem is described from here.** The level-1 and platform pages say what each component
is, who uses it and which interface joins it to the others, and link the component's own
documentation for its internals. ehos-tools and eh-os-contract keep theirs.

### Consequences

- Good, because a reader stops at the level they need, and the top page can be read by someone
  deciding whether to trust EHOS, not only by someone building it (driver 1).
- Good, because reference, how-to, reasons and status each keep one home, and the architecture
  links them (driver 2).
- Good, because planned work and ideas can be described as architecture, marked as such, without
  a stage number to go stale (driver 3).
- Bad, because about 45 pages replace one file, and a reader who wants everything in one place no
  longer has it. Mitigated by the top page linking every area and every area linking every concept,
  and by the old file staying in git history.
- Bad, because a fact now needs a decision about its home before it is written, which is slower
  than appending a paragraph. Mitigated by the definition's one-sentence test, and by a skill that
  applies it when a record is written (step 11 of the plan).
- Bad, because the badges are one more thing to keep true. Mitigated by the test below, which turns
  a stale badge into a failing check.
- Neutral: VISION.md, REQUIREMENTS.md and TESTING.md keep their jobs; only their links change.

### Confirmation

What must be written: a test (step 2 of the plan) that fails when any of these holds:

- a concept marked Built names a stage with no `docs/evidence/` record;
- a concept marked Decided cites a record that is not accepted;
- a page shows a badge `maturity.yml` does not hold;
- a page under `docs/architecture/` names a stage outside a link;
- a page links an image or page that does not exist.

`lychee` in CI's Docs job already checks the links. The reading test in step 10 checks driver 1: two
readers who were not in the room, one of them not technical, say back what EHOS is and how a change
reaches production.

## Pros and cons of the options

### Patch the current file

- Good, because it is the least work, and nothing moves.
- Bad, because the five jobs stay in one file, so the size stays and the next stage makes it stale
  again.
- Bad, because a non-technical reader still meets the whole thing.

### arc42's fixed template

- Good, because it is a known shape, and its "cross-cutting concepts", "deployment view" and
  "glossary" sections match what EHOS needs.
- Bad, because its twelve sections cut across the six areas, so an area's mechanism, its runtime
  view and its deployment end up in three sections.
- Bad, because it has no levels, and sections EHOS has no use for (quality scenarios, risks) would
  be filled to satisfy the template.

### Three levels after C4, bounded by Diátaxis

- Good, because each level has one reader and one size, and each kind of content has one home.
- Good, because maturity is checkable rather than written.
- Bad, because many pages, and the cost of choosing a home for each fact.

### One page per record

- Good, because nothing is written twice: the records are the source.
- Bad, because a record holds one decision and its reasons, not the whole; a reader would need to
  read 105 to see the shape, and superseded records would sit beside current ones.

## More information

No issue yet: the issue is opened with the plan's milestone, step 0 of
[the plan](../plans/architecture-documentation.md), which holds the audits' findings.

Raised with this record, to be answered in its review:

1. Is the definition of architecture above the one to bind?
2. [D-23](../ADR.md#d-23), [D-40](0040-queries-in-the-contract-with-scope.md) and
   [D-41](0041-integration-events-publish-consumes-and-inbox.md) are `proposed`, but the
   architecture rests on them, and D-23 is built. Is D-23 accepted, and are D-40's scope field and
   D-41's integration events the target or ideas?
3. "Operator" for the person who runs an installation: [D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)
   and [D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
   use it; the glossary bans it.
4. Is a contract generated from workshop material, as ARCHITECTURE.md §1 says, or written by
   developers and approved, as eh-os-contract's README says, or both, in which order?
5. Is this a track of its own with a milestone, or steps folded into the current stage?

Related: [D-107](0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)
decides how the pages' diagrams are made. C4 model: <https://c4model.com>. Diátaxis:
<https://diataxis.fr>. arc42: <https://arc42.org>.

Revisit if the top page stops fitting in one sitting, or a level-3 page needs a level below it.
