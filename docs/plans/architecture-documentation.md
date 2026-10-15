# Architecture documentation, rewritten top-down

**Draft for the user's review. Nothing here is decided until the user accepts it; the two records in
step 0 are written as `proposed`: [D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md) and [D-107](../adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md).**

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, and the records that decide the method (D-106, D-107) | ☐ | — |
| 1 · The diagram pipeline: `mix ehos.gen.diagrams` | ☐ | — |
| 2 · The top page, the glossary, the maturity legend, the area skeleton | ☐ | — |
| 3 · Platform and ecosystem (area page + concept pages) | ☐ | — |
| 4 · Authority | ☐ | — |
| 5 · Operation | ☐ | — |
| 6 · Agreement and Evidence | ☐ | — |
| 7 · Application and System of applications | ☐ | — |
| 8 · Cross-cutting: state, lifecycles, seams, rules, the governance plane's trust boundary | ☐ | — |
| 9 · Retire the old document, clean up the rest of `docs/`, the other repositories' links | ☐ | — |
| 10 · A reading test with people who were not in the room | ☐ | — |
| 11 · A skill that keeps the architecture current | ☐ | — |

**Current:** nothing started. The audit this plan rests on is summarised under "What we found".

## Why

`docs/ARCHITECTURE.md` is 1505 lines in one file. It answers the right question (line 65), but a
reader meets 34 lines of stage and release history before the purpose, 15 more "Stage N" mentions in
the body, and terms (P-x, FM-xx, G-xx, relay, inbox, admission) long before they are defined. About
45% of it is mechanism, 22% reference that other documents already own, 11% status, 10% reasons that
records already hold. It is also about one stage behind: 24 of the 41 records from D-64 to D-104 are
never cited, and some sections now contradict accepted records.

Nobody can absorb it, and nobody can keep it current. Both come from one cause: it is one document
doing five jobs.

## What architecture is, for this documentation

The owner's definition, which the records in step 0 make binding:

> The architecture is the approach to the problem and its dots: the parts, what each is responsible
> for, the boundaries between them, how they connect, the mechanisms that make them work, and the
> properties that hold everywhere. And for each dot, how real it is today.

| In the architecture | Not in the architecture, and where it goes instead |
| --- | --- |
| A part and its responsibility: "the operator turns desired state into cluster objects" | Its module names, ClusterRole names, env-var names → code, reference pages |
| A boundary and what crosses it: "the platform plane never reaches application data" | The commands on each plane and their flags → `ehosctl.md`, ehos-tools |
| A mechanism: "an ephemeral environment expires, and the governance plane enforces it" | The numbers that tune it (24 h, 7 days, caps 3 and 6, 5 s poll) → reference, the record |
| A connection: "an application verifies credentials itself against published keys" | Field lists and schemas → `ehos-yaml.md`, `manifest.md`, `*-api.md` |
| An invariant: "production is reached only by promotion of the same digest" | How a person approves an image in `ehosctl` → how-to |
| Maturity of each dot: built, being built, decided, planned, open | Stage numbers, step numbers, issue numbers, versions, dates → ROADMAP, plans, CHANGELOG |
| What is planned and what is only an idea, marked as such | Why it was chosen and what it beat → the record (D-xx, T-xx), linked |
| What the other repositories are and how they connect to EHOS | Their internals → their own READMEs and docs |

A test of any sentence: *would it still be true, and still worth saying, if every command, field
name and number around it changed?* If yes, it is architecture.

## What we found

Six read-only audits, run in this session (architecture, records D-01–D-63, records D-64–D-104, the
rest of `docs/`, the other repositories, the plans and ROADMAP). The findings that shape the plan:

**The document is stale in ways that mislead, not only in ways that are incomplete.**

- It says a compromised console cannot reach a secret's value (lines 1095–1097). D-104 says it can,
  and D-55 that its writes bypass EHOS's own record.
- It says what a workload is given at start is open (1003–1005), that a running application has no
  credential (427–431), and that exposure has no mechanism (396–397). D-56, D-81 and D-55 decided
  all three.
- It describes `ehos.yaml/v1` only, with an example that contradicts it (685–723), and an install
  that is `mix ehos.cluster up` (1132–1134), not `ehosctl install` through `ehos_platform` (D-79,
  D-92).
- It presents D-40 and D-41 as settled and D-23 as the foundation. All three records are still
  `proposed`.

**Whole topics have no section:** installation and release (D-77–D-79, D-83, D-84, D-91, D-92),
versioned interfaces, browser sign-in and EHOS as an OIDC provider (D-64–D-71, D-88, D-89), the
people directory and workload principals (D-80–D-82), secrets end to end (D-99, D-103, D-104),
ephemeral environments and teardown (D-98, D-100, D-101), the logs pipeline as one picture (D-93,
D-94, D-96, D-97, D-102), certificates inside an installation (D-59), and the ecosystem: `ehos-tools`,
`ehos_platform`, `ehos_design`, `eh_os_contract_web`, `eh_os_contract_graph` and the plugins are
mentioned zero times.

**The plans carry architecture that exists nowhere else.** Promotion with four eyes and a process
owner per application, and the deployment identity from GitHub's OIDC token (Stage 8, planned). A
database session decided by EHOS (Stage 14, an idea). The "After that" list. These belong in the
architecture, marked as planned or as ideas.

**Terms drift.** "Operator" is banned for a person and used for one (112, 119, 978, 1250).
"Binding" alone is banned and used seven times. The library is `ehos-contract`, `eh-os-contract`
and `eh_os_contract`. VISION's users do not match the glossary's.

**The same fact is stated two to five times** in the file, and again in other documents: thirteen
facts inside the file, and status in four places, three of them stale (README, ARCHITECTURE,
TESTING, ROADMAP).

**Two indexes of records** (`ADR.md` and `adr/README.md`) have already diverged. `DECISIONS.md` says
it expired after one meeting and is still cited.

## The shape

### Three levels, after C4, split by Diátaxis

| Level | What it is | Answers | Size | Diagram |
| --- | --- | --- | --- | --- |
| 1 · `docs/ARCHITECTURE.md` | The whole in one sitting, for anyone, a non-technical reader included | What problem, what approach, which parts, how a change lives, who may do what, what survives failure | ~200 lines, 10 minutes | 3: the loop, the context, the life of a change |
| 2 · `docs/architecture/<area>.md` | One area: its parts, boundaries, mechanisms, and its concept pages | How does this area work, and where are its edges? | 150–250 lines | 1 hero diagram |
| 3 · `docs/architecture/<area>/<concept>.md` | One concept or mechanism, complete | Exactly how does this one thing work, and what holds? | 80–200 lines | 1–2 |

Below level 3 there is no more architecture. A level-3 page hands off to reference
(`ehos-yaml.md`, `manifest.md`, `*-api.md`, `refusals.md`, the chart README, the CRDs), to how-to
(`INSTALLING.md`, `DEVELOPMENT.md`, ehos-tools' golden path) and to records. It never restates them.

### The pages

Level 1 carries, in this order: the problem (the question), the answer in three moves, the six areas
as a loop, the cast of parts across the ecosystem, the life of a change, who may do what, what
survives failure, the properties that never break, how to read maturity, where the rest is.

Level 2 and 3, from the audits' concept inventory (about 35 pages, merged where small):

- **Platform and ecosystem** (`platform.md`), new: the components and who uses each; the interfaces
  between them (`ehos.api`, `ehos.yaml`, `ehos.manifest`, `ehos.credential`, `eh_os_contract.api`,
  `graph.v1`, `release.json`); how EHOS is delivered and installed; `ehosctl` and its two planes; the
  template that an application keeps; the design system.
  Concepts: components and interfaces · releases and compatibility · installation and upgrade ·
  `ehosctl`'s two planes · the application template.
- **Agreement** (`agreement.md`). Concepts: where a contract comes from (workshop, distillation,
  approval) · what a contract declares · what is generated from it · the application manifest ·
  the contract version and its lifecycle.
- **Application** (`application.md`). Concepts: kinds of workload · what a workload owns, and its
  schema · how a command runs · what a workload is given at start · reachability and exposure.
- **System of applications** (`system.md`). Concepts: command, fact, query · how a fact crosses a
  boundary · the stream · dependencies and collisions.
- **Authority** (`authority.md`). Concepts: principals (people, agents, workloads, deployments) ·
  roles, capabilities and role bindings · credentials and keys · signing in to applications (EHOS
  as an OIDC provider) · the people directory · where a permission stops something.
- **Operation** (`operation.md`). Concepts: `ehos.yaml` as intent · environments, templates and
  teardown · ephemeral environments · resources, resource bindings and schemas · secrets ·
  promotion to production · deployment and its lifecycle · the operator and the cluster objects ·
  logs and telemetry · certificates inside an installation.
- **Evidence** (`evidence.md`). Concepts: what is recorded (log, audit) · conformance · who gets
  told · when something breaks.
- **Cross-cutting** (`cross-cutting.md`). Concepts: where state lives · the four lifecycles · the
  properties and where each is enforced · what must stay replaceable · the governance plane's trust
  boundary (one statement for D-26, D-55, D-90, D-99, D-104).
- **Glossary** (`glossary.md`): the normative words, moved out of the top page, reconciled with
  VISION's users, with the missing terms added (template, interface, secret, agreement, workload
  principal, ephemeral environment, governed and platform plane, candidate, promotion).

### Maturity, without stage numbers

Each concept and each part in a diagram carries one badge:

| Badge | Means | Proven by |
| --- | --- | --- |
| Built | Runs today | A closed stage's evidence |
| Building | A plan's step is under way | The plan |
| Decided | An accepted record, not built | The record |
| Planned | Written in a plan or ROADMAP, no record | The plan |
| Idea | Only in ROADMAP's "After that" or a plan's open questions | ROADMAP |
| Open | A known gap | G-xx |

`Interim` qualifies a built deviation from the target (promotion without verification, until D-16's
build stage) and links the record that names it. Pages describe the target first; under a badge
other than Built, one line says what runs today instead. The badge links to the stage or record;
the text never says "Stage N".

The badges live in one file, `docs/architecture/maturity.yml` (concept → badge, links, records). A
test fails when a Built concept's stage has no evidence, a Decided concept cites a record that is
not accepted, or a page shows a badge the file does not.

### Infographics

Generated as SVG, one file per diagram, linked from Markdown with `![alt](…svg)`. **No Mermaid**: the
20 Mermaid blocks are redrawn, and a test refuses a new one under `docs/architecture/`.

**A deliberately small set of types**, each with one job, chosen from diagram-design's 44 so that
the same kind of question always looks the same:

| Question | Type | Where |
| --- | --- | --- |
| What runs beside what, and what crosses between them? | Architecture | L1 context; Platform; the trust boundary (as "secure paved road") |
| What contains what? | Nested | A workload with its processes and endpoints; an installation, its environments and namespaces |
| What depends on what, and how is it pinned? | Dependency graph | Components and interfaces across repositories |
| Where does it physically run? | Deployment | Server, k3s, namespaces, the chart's workloads |
| Who talks to whom, in what order? | Sequence | A command; a fact across a boundary; signing in; installing |
| Who does what, across roles? | Swimlane | The path to production with its approvals |
| What states does one thing pass through? | State machine | Contract version, deployment, environment, grant |
| Where does information flow and get transformed? | Data flow | Workshop to contract; logs from pod to reader; secrets from person to workload |
| Which entities relate, and how? | ER | Principal, role, role binding, capability, grant |
| Where is each control enforced? | Layer stack | Where a permission stops something |
| How does it judge? | Flowchart | Conformance: declared against observed, six outcomes |
| What is the whole loop? | Loop | The six areas, agreement to evidence and back |

Rules: every level-1 and level-2 page has exactly one hero diagram; a level-3 page has at most two.
At most nine nodes and twelve connectors (the skill's budget); past that, an overview and a detail.
Numbered connectors with a key in sentences under the figure, so text and picture say the same
thing. Every label is a glossary word, which a test checks. One accent per diagram. Maturity shows
as a node treatment: solid for Built, dashed for Planned and Idea, grey for Open.

### The pipeline

Following the pattern `mix ehos.gen.crds` and `mix ehos.gen.ehos_yaml_doc` already use: a generated
file, a `--check` mode in `mix check`, a test that a hand edit fails.

- **Source:** `docs/architecture/diagrams/<id>.svg.eex`, hand-laid by the diagram-design method,
  using classes only (`n-focal`, `n-back`, `arr`, `lbl`, …), no colours, no fonts, plus a small
  front matter: title, description, the glossary words it uses, the badge of each node.
- **Output:** `docs/architecture/img/<id>.svg`, one file per diagram with a stable name, carrying
  "generated by `mix ehos.gen.diagrams`; do not edit".
- **`mix ehos.gen.diagrams [--check]`** (an `Ehos.Dev.Diagrams` module, classified to `Ehos.Dev`):
  - Reads the light and dark tokens from `ehos_design`'s `colors_and_type.css` in `deps/`, so the
    skin has one source and follows the design system's next release.
  - Writes both themes into the SVG under `prefers-color-scheme`, which works inside `<img>` on
    GitHub.
  - Embeds Albert Sans and JetBrains Mono from `ehos_design`'s fonts (OFL, latin subset) as data
    URIs, because an SVG in `<img>` loads nothing from outside.
  - Is byte-stable on macOS and Linux CI.
- **Checks, in ExUnit** (Mix is the only entry point, so the skill's Python checks are rewritten,
  not called):
  - the accessible-SVG contract (`role`, `<title>` first, `<desc>`, prefixed ids);
  - the connector rules that can be checked mechanically (orthogonal paths, a mask under every
    label, no label mask under a later node);
  - the complexity budget;
  - every label is a glossary word or listed as technical;
  - every generated SVG is linked from a page, and every image a page links exists.
- **CI:** the output paths are added to `read_by_tests` in `ci.yml`, so a docs-only pull request that
  hand-edits an SVG still runs Check; `ci_test.exs` learns to expand them.

## Steps

### 0 · This plan and the two records

- **D-106 · How EHOS's architecture is documented.** The definition above; three levels after C4;
  Diátaxis as the boundary (architecture is explanation, never reference or how-to); one fact, one
  place, everything else a link; maturity badges instead of status prose; the glossary is
  normative; the ecosystem is described from eh-os, each repository keeps its own internals.
  Options it beats: patching the current file; arc42's fixed template; one page per record.
- **D-107 · Architecture diagrams are SVG generated by Mix from hand-laid sources, skinned by
  `ehos_design`.** Options it beats: Mermaid (no editorial layout, no brand, unreadable at this
  size); Mermaid and SVG mixed (two grammars, the user rejected it); Structurizr or C4-PlantUML (a
  model, but a Java toolchain outside Mix and a look we cannot skin); hand-exported PNG (drifts).
  Costs it accepts: a diagram's diff is coordinates, so review reads the rendered SVG; the visual
  rules are ours to maintain.
- Open this plan's milestone and its step issues, by the `ehos-dev:stage-issue` skill. This work is
  not a ROADMAP stage; it is a track of its own, which ROADMAP's status line mentions.

**Done when:** the user has accepted D-106 and D-107.

### 1 · The diagram pipeline

`Ehos.Dev.Diagrams`, `mix ehos.gen.diagrams [--check]`, the checks above, the CI wiring. The pilot
context diagram from this session becomes the first source. **Done when:** the context diagram is
generated, renders in both themes on GitHub as `<img>`, and a hand edit to the SVG fails `mix check`.

### 2 · The top page, the glossary, the legend, the skeleton

Write the new level 1 from scratch (not by cutting the old one), with its three diagrams. Move the
glossary to `glossary.md` and reconcile it (operator, binding, the library's name, VISION's users).
Write `maturity.yml` and its test. Create the eight area pages with their sections and the concept
list, each concept a stub that links its records and the old document's section. The old
`ARCHITECTURE.md` moves to `docs/architecture/ARCHITECTURE-legacy.md` with a banner, so nothing is
lost while the areas are rewritten. **Done when:** a reader can get from the top page to every
concept, and every concept is either written or says where the material still is.

### 3 – 8 · One area per pull request

Order by what is most wrong or missing today, not by the document's order: Platform and ecosystem
(missing entirely), Authority (sign-in, people, secrets' threat model), Operation (environments,
secrets, promotion, logs, installation), then Agreement and Evidence, Application and System,
Cross-cutting last, because it summarises the others.

Each area is written **from the records, the plans and the code**, not from the old text. For
each page:

1. List the records (D-, T-, eh-os-contract premises) and plan sections that decide it.
2. Check what runs against the code (`lib/`, the chart, the CRDs) and set the badge.
3. Write the target, then the line on what runs today if it differs.
4. Draw its diagram; every label from the glossary.
5. Link the reference and how-to it hands off to; delete nothing that is not already elsewhere.
6. Note each contradiction with a record on the step's issue; a contradiction that needs a decision
   goes to the user, not into the page.

**Done when:** for each area, every concept page is written, its diagrams are generated, and the
area's audit findings are either fixed or filed.

### 9 · Retire and clean up

- Delete `ARCHITECTURE-legacy.md` (git keeps it).
- One "where things are" table, in the top page; README, AGENTS, CONTRIBUTING and DEVELOPMENT link
  it instead of keeping their own five versions.
- Status in one place: ROADMAP's status line. README, TESTING and the top page link it.
- `adr/README.md` becomes the only index of records, with an area column; `ADR.md` keeps D-01–D-23
  and the gaps. `DECISIONS.md` is archived after Q-2 and Q-3 move to ADR.md's gaps.
- `BUILDING.md`'s leftover text and the `VISION_<component>.md` promise are removed or answered.
- `INSTALLING.md`'s "reading logs is not built", `releases.md`'s components table (`ehos_platform`,
  the plugins) and `accepts` sample.
- In the other repositories, as their own issues: `ehos_app`'s generated `architecture_section` and
  `vision_section` link the architecture instead of copying it; `ehos_design`'s README;
  eh-os-contract's premise documents linked from the records they implement (D-34, D-43, D-52, D-64).

### 10 · A reading test

Two readers who were not in the room, one of them not technical, read the top page and one area,
and say back what EHOS is and how a change reaches production. What they get wrong is fixed in the
pages. **Done when:** both can say it back.

### 11 · A skill that keeps the architecture current

Last, once the tree exists, because the skill encodes its shape. An `ehos-dev:architecture` skill in
the `ehos-dev` plugin (ehos-tools), shared by the three repositories, that a session runs whenever
something may change the architecture:

- **When:** a record is written or its status changes (`ehos-dev:write-adr` calls it as its last
  step); a plan's step closes or a stage closes (`ehos-dev:stage-issue`); before a pull request
  whose diff touches what the architecture names: the chart, the CRDs, `ehos.yaml`'s schemas, the
  router, `Ehos.Authority`'s catalogue (`ehos-dev:pre-pr-review` asks).
- **What it does:**
  1. Finds every page, concept and diagram the change touches, from the records and glossary words
     they cite and from `maturity.yml`.
  2. Applies D-106's test to each fact, so only architecture goes in.
  3. Changes the pages, redraws the diagrams through `mix ehos.gen.diagrams`, and moves the badges:
     a record accepted makes a concept Decided, a closed stage makes it Built.
  4. Adds a word to the glossary before it is used.
  5. Reports what it did not change and why.
- **What holds it:** the tests from steps 1 and 2 (badges against evidence and record status,
  labels against the glossary, links both ways). The skill makes the change; the tests refuse a
  page that drifted.

**Done when:** writing a record with `ehos-dev:write-adr` ends with the architecture pages it
touches updated in the same pull request, shown on one real record.

## Decisions this plan needs from the user

1. Accept the definition of architecture above, which D-106 makes binding.
2. D-23, D-40 and D-41 are `proposed`, but the architecture rests on them, and D-23 is built. Accept
   D-23, and say whether D-40's scope field and D-41's integration events are the target or ideas.
3. "Operator" for the person who runs an installation: keep D-79 and D-87's usage, or the
   glossary's ban.
4. Whether a contract is generated from workshop material (the architecture) or written by
   developers and approved (eh-os-contract's README), or both, in which order.
5. A track of its own with a milestone, or steps folded into the current stage.

## Not in this plan

Rewriting VISION.md, REQUIREMENTS.md and TESTING.md beyond their links; the reference pages
themselves; the documentation of ehos-tools and eh-os-contract beyond the links listed in step 9.
