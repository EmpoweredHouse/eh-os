# Architecture documentation, rewritten top-down

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). A step's issue is
opened when the step starts. Everything the track opens goes under the
[Architecture documentation milestone](https://github.com/EmpoweredHouse/eh-os/milestone/10).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, and the records that decide the method | ☑ D-106 and D-107 accepted by the user on 16 October 2026; the track's milestone opened | [#519](https://github.com/EmpoweredHouse/eh-os/issues/519); PR #521 |
| 1 · The diagram pipeline | ☑ merged on 16 October 2026 (`e08a2aa0`) | [#522](https://github.com/EmpoweredHouse/eh-os/issues/522); PR #525; follow-up #526 |
| 2 · The top page, the glossary, the maturity file, the area skeleton | ☑ merged on 16 October 2026 (`d34914ea`, `acfeba81`, `3be4fd91`) | [#528](https://github.com/EmpoweredHouse/eh-os/issues/528); PRs #529, #531, #535; follow-ups #532, #534 |
| 3 · Platform and ecosystem | ☑ merged on 16 October 2026 (`23cc4f1d`); D-111 accepted | [#542](https://github.com/EmpoweredHouse/eh-os/issues/542); PR #545; follow-up #543 |
| 4 · Authority | ☑ merged on 16 October 2026 (`5038762d`) | [#549](https://github.com/EmpoweredHouse/eh-os/issues/549); PR #552; follow-ups #551, EmpoweredHouse/eh-os-contract#323 |
| 5 · Operation | ☑ merged on 16 October 2026 (`367b8724`) | [#558](https://github.com/EmpoweredHouse/eh-os/issues/558); PR #565; follow-ups #559, #560, #561, #562, #563 |
| 6 · Agreement and Evidence | ☑ merged on 17 October 2026 (`ed78bbff`) | [#568](https://github.com/EmpoweredHouse/eh-os/issues/568); PR #572; follow-ups #569, #570, #571, EmpoweredHouse/eh-os-contract#334, EmpoweredHouse/eh-os-contract#335, EmpoweredHouse/eh-os-contract#336 |
| 7 · Application and System of applications | ☑ merged on 17 October 2026 (`cc17c5f4`) | [#573](https://github.com/EmpoweredHouse/eh-os/issues/573); PR #580; follow-ups #574, #575, #576, #577, #578, #579, EmpoweredHouse/ehos-tools#259 |
| 8 · Cross-cutting | ☑ merged on 17 October 2026 (`72af84c8`) | [#581](https://github.com/EmpoweredHouse/eh-os/issues/581); PR #589; follow-ups #582, #583, #584, #586 |
| 9 · Retire the old document, clean up the rest of `docs/`, the other repositories' links | ☑ merged on 17 October 2026 (`47fbf03b`, `97ee9e68`, `8788d356`); D-115 accepted | [#590](https://github.com/EmpoweredHouse/eh-os/issues/590); PRs #591, #592, #595; follow-ups #596, EmpoweredHouse/ehos-tools#263, EmpoweredHouse/ehos-tools#264, EmpoweredHouse/eh-os-contract#344, EmpoweredHouse/eh-os-contract#345 |
| 10 · A reading test with people who were not in the room | ☐ | — |
| 11 · A skill that keeps the architecture current | ☑ the skill merged and tagged `ehos-dev-v0.5.0` on 17 October 2026; its first record, D-123, merged with its pages on 19 October 2026 (`88912a3d`) | [#598](https://github.com/EmpoweredHouse/eh-os/issues/598); PRs #599, #600, #666, EmpoweredHouse/ehos-tools#269, EmpoweredHouse/ehos-tools#270, EmpoweredHouse/eh-os-contract#350 |
| 12 · The checks hold more of the pages: generated concept lines, coverage both ways, what fails | ☑ merged on 17 October 2026 (`28c4dccb`); closes #601 | [#603](https://github.com/EmpoweredHouse/eh-os/issues/603); PR #608; follow-ups #605, #606, #607, EmpoweredHouse/ehos-tools#272 |
| 13 · Materials for the website: how EHOS works as a whole | ☑ merged on 22 December 2026 (`13161f5c`) | [#2803](https://github.com/EmpoweredHouse/eh-os/issues/2803); PR #2813; follow-up #2812 |

**Current:** step 12 is done: each concept's badge, records and gaps are written once, in
`maturity.yml`, and generated onto its page and its area's table; `mix ehos.gen.diagrams --check`
fails an accepted record or an open gap that no concept cites, unless the index marks the record
`Not architecture`; and `CONTRIBUTING.md` says, per kind of change, what to write and what fails
without it.

**Next:** the track's follow-ups, each a small pull request. Step 12's review left five, now
merged: #605 and #606 in #610, #607 in #613, #612 in #618, #614 in #626. #602 (`graph.v1` in
EHOS's console) is merged in #666 as D-123, accepted on 19 October 2026, with its eh-os-contract
half in EmpoweredHouse/eh-os-contract#371; building it is #674. Open: #621 (the deployment poller killed mid-pass when
stopped), and the security ones. Of those, six are merged: #559 in #629, #553 in #643, #554
in #645, #584 in #627, #578 in #628, #586 in #641, #583 in #669, and #576 in #646 with D-118
accepted (its template half, EmpoweredHouse/ehos-tools#286, is open). D-117 (for #579) is
accepted, in #636. Phase 1, in the cluster, is started: #582 merged in #694 with D-125 accepted;
then the implementation of #579 after D-117, planned in
[confining-the-ingress-controller.md](confining-the-ingress-controller.md); #577; and #560 with the
TLS of #562. The rest wait for the
user to start them: personal data, #570 and #574, each a record
first; containing the governance plane, #513, #569 with #571, and #561, perhaps a stage of its
own; and #575, #563, #555. `ehos-dev` 0.5.1, whose architecture skill knows the lines are
generated, is tagged and named by all three repositories (#616). Step 11 (#598) is done: D-123 is
the first record written with `ehos-dev:architecture`. Step 10, the reading test, needs two readers who were
not in the room, one of them not technical, whom the user brings.

## Context

`docs/ARCHITECTURE.md` does five jobs in one file: mechanism, reference, status, reasons and
how-to. Nobody can absorb it, and it has fallen behind what was decided and built. The audits on
[#519](https://github.com/EmpoweredHouse/eh-os/issues/519) say where.

Two records decide the method. Read them for what this plan builds:

- **[D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)**:
  - what the architecture is and is not;
  - the three levels;
  - the areas;
  - maturity as a badge;
  - the glossary;
  - the ecosystem.
- **[D-107](../adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)**:
  - how diagrams are made, skinned and checked;
  - the twelve types;
  - what CI runs.
- **[D-153](../adr/0153-the-diagram-generator-is-ehos-tools-ehos-diagrams-package-and-eh-os-gives-it-its-vocabulary-and-keeps-maturity.md)**, which amends D-107:
  - the generator is ehos-tools' `ehos_diagrams` package;
  - eh-os gives it its vocabulary and keeps maturity.

## The pages

Level 2 and 3, from the audits' concept inventory. Small concepts are merged, which leaves eight
area pages and about 35 concept pages:

- **Platform and ecosystem** (`platform.md`):
  - components and interfaces;
  - releases and compatibility;
  - installation and upgrade;
  - `ehosctl`'s two planes;
  - the application template.
- **Agreement** (`agreement.md`):
  - where a contract comes from;
  - what a contract declares;
  - what is generated from it;
  - the application manifest;
  - the contract version and its lifecycle.
- **Application** (`application.md`):
  - kinds of workload;
  - what a workload owns, and its schema;
  - how a command runs;
  - what a workload is given at start;
  - reachability and exposure.
- **System of applications** (`system.md`):
  - command, fact, query;
  - how a fact crosses a boundary;
  - the stream;
  - dependencies and collisions.
- **Authority** (`authority.md`):
  - principals;
  - roles, capabilities and role bindings;
  - credentials and keys;
  - signing in to applications;
  - the people directory;
  - where a permission stops something.
- **Operation** (`operation.md`):
  - `ehos.yaml` as intent;
  - environments, templates and teardown;
  - ephemeral environments;
  - resources, resource bindings and schemas;
  - secrets;
  - promotion to production;
  - the deployment identity;
  - deployment and its lifecycle;
  - the operator and the cluster objects;
  - logs and telemetry;
  - certificates inside an installation.
- **Evidence** (`evidence.md`):
  - what is recorded;
  - conformance;
  - who gets told;
  - when something breaks.
- **Cross-cutting** (`cross-cutting.md`):
  - where state lives;
  - the four lifecycles;
  - the properties and where each is enforced;
  - what must stay replaceable;
  - the governance plane's trust boundary.
- **Glossary** (`glossary.md`).

## Steps

### 0 · This plan and the two records

D-106 and D-107, proposed, reviewed in their pull request. The five questions are answered on #519.

If the answer to question 5 is a track of its own, the step also opens its milestone, and ROADMAP's
status line names the track; each step's issue is opened when the step starts. Everything the track opens goes under the
[Architecture documentation milestone](https://github.com/EmpoweredHouse/eh-os/milestone/10).

**Done when:** the user has accepted D-106 and D-107, and the track or the stage it joins is
recorded.

### 1 · The diagram pipeline

What D-107 says is built:

- `Ehos.Dev.Diagrams` and `mix ehos.gen.diagrams [--check]` (since D-153, the generator is
  ehos-tools' `ehos_diagrams`, and `Ehos.Dev.Diagrams` gives it eh-os's paths and vocabulary);
- the checks;
- the Docs job;
- the sources' line in `.claude/review.md`.

The pilot from #519 becomes the first source.

**Done when:**

- the context diagram is generated;
- it renders in both themes on GitHub through `<img>`;
- a hand edit to its output, or a refused construct in its source, fails the check.

### 2 · The top page, the glossary, the maturity file, the skeleton

Two pull requests under one issue. It depends on step 1's pipeline.

**2a · The structure.**

- `docs/architecture/glossary.md` holds the words: those of "The words it uses", reconciled by the
  answers on #519, plus the missing ones (template, interface, secret, agreement, workload
  principal, ephemeral environment, governed and platform plane, candidate, promotion).
  - "Operator" is EHOS's role only. A short record amends D-79 and D-87, which use the word for the
    installation administrator.
- `docs/architecture/maturity.yml` holds each concept's badge, its links and its records.
  - A test holds it to D-106's checks.
  - The diagram checks read the glossary and the badges from these two files (#526).
  - `.claude/review.md` reviews `maturity.yml` like code.
- The eight area pages and their concept stubs: each stub links its records and the old document's
  section.
- The old document stays where it is, with a note linking the glossary and the areas: 136 links
  across the repository, accepted records among them, point into its sections.

**2b · The top page.** Written from scratch, not by cutting the old one, with three diagrams: the
loop of the six areas, the context (step 1's), and the life of a change. The old document moves to
`docs/architecture/ARCHITECTURE-legacy.md`, with a banner listing the claims the audits found wrong
that are still in it, and the links into it are repointed; how links in accepted records are
repointed is the user's call.

**Done when:** a reader can get from the top page to every concept, and every concept is written
or says where its material still is.

### 3 – 8 · One area per pull request

The order follows what is most wrong or missing today:

1. Platform and ecosystem, which is missing entirely.
2. Authority.
3. Operation.
4. Agreement and Evidence.
5. Application and System.
6. Cross-cutting, which summarises the others.

Each page is written from the records, the plans and the code, not from the old text:

- Its badge is set by checking the code.
- It describes the target first, then what runs today where that differs.
- It draws its diagram, with words from the glossary.
- It links the reference and how-to it hands off to.
- A contradiction with a record goes on the step's issue. One that needs a decision goes to the
  user.

Step 3, Platform and ecosystem, writes `platform.md` and its five concepts from D-72, D-77 to D-79,
D-83, D-84, D-87, D-89, D-91, D-92 and D-95, ehos-tools' records and code, with a diagram of the
components across the repositories and the interfaces between them. It ends when no platform
concept sends a reader to the old document.

Step 4, Authority, writes `authority.md` and its six concepts (principals; roles, capabilities and
role bindings; credentials and keys; signing in to an application; the people directory; where a
permission stops something) from D-07, D-15, D-24, D-31, D-33, D-34, D-37, D-39, D-43, D-44, D-47,
D-64 to D-71, D-73, D-80 to D-82, D-88, D-89, D-102 to D-104 and D-110, eh-os-contract's verifier
and ehosctl's sign-in, with a diagram of who presents what to whom and where each refusal happens.
Every security claim is checked against the records and the code, since this is where a page saying
more than holds does harm. It ends when no authority concept sends a reader to the old document.

Step 5, Operation, writes `operation.md` and its eleven concepts from D-23, D-26, D-28, D-30,
D-45, D-51 to D-63, D-65, D-67, D-69, D-90, D-93 to D-105, D-108, D-110, D-111 and D-114, and from
the operator's and the governance plane's code, with a diagram of what the operator makes of an
environment and a deployment. It first corrects what Authority says of the deployment identity,
whose credential EHOS's API now admits (D-114). Every claim about secrets, the operator, admission
and the network is checked against the code before it is written. It ends when no operation concept
sends a reader to the old document.

Step 6, Agreement and Evidence, writes `agreement.md` and `evidence.md` and their nine concepts
from D-03, D-05, D-06, D-11 to D-15, D-17, D-18, D-32, D-34, D-38, D-39, D-46, D-52, D-65, D-73,
D-75, D-76 and D-105, eh-os-contract's contract, generator and log, and EHOS's audit record, with a
diagram of how a contract becomes what EHOS and the application hold and what each records. Every
claim about the audit record and what it proves is checked against the code. It ends when no
agreement or evidence concept sends a reader to the old document.

Step 7, Application and System of applications, writes `application.md` and `system.md` and their
nine concepts from D-02, D-03, D-19, D-22, D-34, D-41 (proposed), D-43, D-54 to D-56, D-60, D-62,
D-63, D-68, D-69, D-73, D-81 and D-99, eh-os-contract's engine and verifier and the operator's
workload, with a diagram of how a command runs inside an application and what crosses to another.
Every claim about what a workload is given, what it reaches and how a call is authorised is checked
against the code. It ends when no application or system concept sends a reader to the old document.

Step 8, Cross-cutting, writes `cross-cutting.md` and its five concepts. They summarise the seven
written areas and link them rather than repeat them, so every sentence is checked against the area
pages as well as the records and the code, and a contradiction an area page or the top page turns
out to hold is fixed in the same pull request:

- where the state lives: each store, who writes and reads it, and what is lost with a pod or a
  server, from D-02, D-30, D-33, D-39, D-54, D-60, D-93, D-94 and D-99;
- the lifecycles of a contract version, a deployment and its promotion, an environment and a role
  binding, from D-58, D-65, D-67, D-100 and D-105;
- the nine properties, and the mechanism and the test behind each, from D-14, D-55 and TESTING.md;
- what must stay replaceable: each seam, its one implementation and what would prove a second, from
  D-23 and the records that chose each implementation;
- the governance plane's trust boundary, which states both halves of D-104: what no interface
  returns, and what a compromised governance plane reaches, with what steps 5 to 7 found it reaches
  beyond that (#560, #561, #569, #571, #576, #579). Containing that plane (#513) gets its own badge.

It draws at least one diagram, and ends when no concept of the track sends a reader to the old
document.

**Done when:** each area's concepts are written, their diagrams generated, and the audits' findings
for it are fixed or filed.

### 9 · Retire and clean up

One issue, in pull requests that can each be merged alone. It depends on step 8: every concept is
written, so nothing sends a reader to the old document for material.

- **9a · The old document goes** (#532). Every link into it, from the code, the chart, CI, the tests,
  the records and the plans, points at the page that now holds its material. In an accepted record
  only the address changes, as on #528; D-106 and D-107, which describe the old document, link it in
  git history. The checks drop the old document's exemptions and the `legacy` key, and refuse a
  Mermaid block anywhere in `docs/`.
- **9b · The rest of `docs/` says what holds** (#543):
  - `adr/README.md` becomes the only index of records, with an area column, and `DECISIONS.md` is
    archived;
  - one "where things are" table, in the top page, and status only in ROADMAP's status line;
  - what the audits and steps 3 to 8 found stale in `BUILDING.md`, `INSTALLING.md`, `releases.md`,
    `TESTING.md` (B.1, FM-12) and `manifest.md`.
- **9c · The old `/api` paths go**, which D-91 said EHOS 0.6 removes, with a changelog line (#543).
- **Accepted records that say more than holds** (D-55, D-90, D-99, D-104; listed on #543) get dated
  notes or new records, as the user decides; D-41's `consumes` is corrected while it is proposed.
- **In the other repositories, as their own issues:**
  - the text `ehos_app` writes into every application links the architecture instead of copying it;
  - `ehos_design`'s README;
  - eh-os-contract's premise documents, linked from the records they implement;
  - `EhosPlatform.Install`'s mention of `mix ehos.install`.

**Done when:** no file links the old document, the Mermaid check covers all of `docs/`, and #532
and #543 are closed.

### 10 · A reading test

Two readers who were not in the room, one of them not technical, read the top page and one area.
They say back what EHOS is and how a change reaches production, and what they get wrong is fixed.

### 11 · A skill that keeps the architecture current

An `ehos-dev:architecture` skill in ehos-tools' `ehos-dev` plugin, which the three repositories
share. It depends on steps 1 to 9: the pages, the glossary, the badges and the checks it keeps are
those they built.

- **Where it lives.** The procedure is the skill's. eh-os's half, where the pages, the badges, the
  glossary and the diagrams are and which checks hold them, is a section of eh-os's
  `CONTRIBUTING.md`, "Keeping the architecture current", which the skill reads first, as
  `ehos-dev:write-adr` reads `docs/adr/README.md`. ehos-tools and eh-os-contract keep no
  architecture of their own: there, a change that touches what eh-os's architecture names gets an
  eh-os pull request or issue.
- **When it runs:**
  - `ehos-dev:write-adr` calls it when a record is written or its status changes;
  - `ehos-dev:stage-issue` calls it when a step or a stage closes;
  - `ehos-dev:pre-pr-review` asks for it on a pull request that touches what the architecture names.
- **What it does:**
  1. Finds the pages, concepts and diagrams the change touches.
  2. Applies D-106's definition, so only architecture goes in.
  3. Changes the pages, generates the diagrams again, and moves the badges.
  4. Adds a glossary word before a page uses it.
  5. Says what it left unchanged and why.
- **How it ships.** `ehos-dev` 0.5.0, tagged once merged; then each repository moves its marketplace
  `ref` to that tag in a pull request of its own. The tests from steps 1 and 2 refuse a page that
  drifted.

**Done when:** a record written with `ehos-dev:write-adr` ends with the pages it touches updated in
the same pull request, shown on one real record.

### 12 · The checks hold more of the pages

Three patterns from eh-os-contract's documentation (`dev/eh_os_contract/docs/prose.ex`,
`test/docs_test.exs`, `MAINTAINING-DOCS.md`), compared with this track's method on #598. One pull
request, under an issue of its own; it closes #601.

1. **Generated concept lines.** A concept's badge is written three times, in `maturity.yml`, the
   page's Maturity line and the area page's table, and its records twice, with the page's Records
   line checked by nothing (#601). The Maturity, Records and Known gaps lines of each concept page,
   and each area page's table of concepts, become regions between
   `<!-- generated: concept <id> -->` and `<!-- /generated -->`, written from `maturity.yml` by
   `mix ehos.gen.diagrams` and refused by `--check` when stale. A malformed region is refused, not
   skipped; the prose around a region is never touched. `Ehos.Dev.Maturity` already parses those
   lines; `CONTRIBUTING.md`'s table and the `ehos-dev:architecture` skill say they are generated.
2. **Coverage both ways.** The check also fails:
   - an open gap in `docs/ADR.md` that no concept cites;
   - an accepted record that no concept cites, unless its row in `docs/adr/README.md` marks it as
     not architecture (the development process: D-25, D-27, D-74 and the like), so the exemption is
     reviewed where the index is.

   Measured on 17 October 2026: G-5, G-8, G-13 and G-15 are cited by no concept, and 21 accepted
   records by no concept, D-113 among them. Each is either cited where it belongs, by a concept
   page written or corrected under the architecture skill's rules, or marked exempt. That list of
   pages is the pull request's main work.
3. **What fails if you skip it.** `CONTRIBUTING.md`'s table in "Keeping the architecture current"
   gains rows per kind of change (a record accepted or superseded, a gap opened or closed, a new
   concept, a new word, a new diagram part), each with what to write, what to run, and the check
   that fails without it, as eh-os-contract's `MAINTAINING-DOCS.md` does, and one line on what no
   check sees, which a review reads for. The skill's steps point to it.

Not taken from eh-os-contract, and why (#598): dated corrections on the pages, since D-106 keeps
history in the records and issues; checked code examples, since the pages hold no code; generated
owner-facing pages, since the top page is written for that reader and step 10 tests it.

**Done when:** `mix ehos.gen.diagrams --check` refuses a stale generated line, an uncited open gap
and an uncited accepted record that is not exempt, each shown by a test that fails on the old code;
the pages pass it; #601 is closed.

### 13 · Materials for the website

The team that owns the website gets one package, `docs/website/`: 5 pages that tell the owner of a
company the story of one process, 6 short pages for a technical partner, and a file that names the
source of each statement. The pages say only what runs today. It depends on the pages of steps 2 to 9.
It ends when a reader with no context answers the fixed questions correctly from the pages alone, and
each statement was compared with its source. Its issue holds the outcome, the judge and the phases.

## Not in this plan

- Rewriting VISION.md, REQUIREMENTS.md and TESTING.md beyond their links.
- The reference pages themselves.
- The documentation of ehos-tools and eh-os-contract beyond the links in step 9.
