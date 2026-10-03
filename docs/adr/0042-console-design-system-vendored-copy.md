---
status: superseded by D-72
date: 2026-09-25
decision-makers: [Emil]
consulted: []
---

# D-42 · The console is styled from a copy of the EmpoweredHouse design system kept in the repository, refreshed from Claude Design on request and in one direction only

Superseded by [D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md): the copy becomes the `ehos_design` library in ehos-tools.

## Context and problem statement

[REQ-14](../REQUIREMENTS.md#req-14) says the console follows Shugyo's conventions, visual design
included, and [G-8](../ADR.md#g-8) records that nothing in this repository makes that true. The
console today is the generated Phoenix look: daisyUI's two stock themes, the system font and
heroicons.

The design exists, but not in a form a build can use. Shugyo and the rest of the product family are
designed in Claude Design, on a design-system project named "EmpoweredHouse Design System [FINAL]".
Its foundation is one stylesheet, `colors_and_type.css`: colour, type, radii, motion and focus
tokens, with a dark and a light theme selected by `data-theme`. A README beside it holds the rules
the tokens alone do not carry, such as no drop shadows, one accent, and weights 400 and 500 only.
The Shugyo screens are a React prototype with fixture data, built on that stylesheet.

EHOS is meant to be opened ([VISION.md](../VISION.md#open-source-and-commercial-boundary)). Its
contributors will not have access to Claude Design, which is a private workspace behind a claude.ai
account and has no public API. Claude Design's own bridge to code, `/design-sync`, compiles a React
component library and cannot import a server-rendered HEEx console. So the repository cannot depend
on Claude Design, and a contributor must be able to build and change the console without it.

## Decision drivers

1. Anyone with the repository builds, runs and restyles the console. Nothing in the build or the
   tests reaches Claude Design or any other outside service.
2. The console looks like the product family ([REQ-14](../REQUIREMENTS.md#req-14)), and stays close
   to it as the design system changes.
3. There is one definition of each token. A copy edited in two places drifts, and generated code
   tends to keep both old and new definitions.
4. The browser loads nothing from outside the console's own origin. The Content-Security-Policy in
   `EhosWeb.Router` is `default-src 'self'`, and EHOS runs on a company's own infrastructure, which
   may have no internet access ([D-23](../ADR.md#d-23)).
5. Nothing is published that is not EHOS's to publish: the family's marks, Shugyo's screens and data,
   and the brand book's copy.

## Considered options

Where the design system lives:

1. **A copy in the repository, refreshed on request from Claude Design, in one direction.**
2. **The repository as the source, pushed to Claude Design.**
3. **A package** of the design system, published and pulled in as a dependency, as
   [D-22](../ADR.md#d-22) intends for application frontends.
4. **No copy.** The console's own stylesheet restates the tokens by hand.

Which file in Claude Design is the source:

1. **The design-system project's `colors_and_type.css`.**
2. **The copy inside the Shugyo design project** (`_ds/…/colors_and_type.css`), which is what the
   Shugyo screens actually use. On 2026-09-25 the two differ: the design-system project describes
   its light theme as warm off-white, and Shugyo's copy as cool grey.

## Decision outcome

Chosen: **a copy in the repository, refreshed on request in one direction, from the design-system
project**. The copy is a snapshot. Claude Design is where the design is made. The repository is where
the console is built, and it is complete without Claude Design.

Three layers:

- **The copy**, in `assets/vendor/empoweredhouse/`, beside the other vendored front-end files.
  - `colors_and_type.css`, as the design-system project has it, with one change: its Google Fonts
    `@import` is removed, because driver 4 forbids it.
  - `SOURCE.md` records the project's name and id, the file's path and etag in Claude Design, the
    date it was taken, the change above, and the SHA-256 of the file as committed.
  - Nobody edits the copy by hand. A change reaches it only by a refresh.
- **The console's layer**, which anyone may change.
  - `assets/css/app.css` imports the copy. It maps the tokens to Tailwind's `@theme` (utilities such
    as `bg-surface-1`, `text-secondary`, `border-faint`) and to one daisyUI theme per `data-theme`
    value. So `btn` and `input` take the design system's colours, radii and borders, with daisyUI's
    shadows and depth turned off.
  - This layer refers to the copy's tokens and never redefines one. It may add tokens the design
    system lacks, named for the console.
  - The components are HEEx function components in `core_components.ex` and in a module for the
    shell (sidebar, top bar). They follow Shugyo's navigation and interaction patterns. The React
    code is a reference and is not ported.
  - The existing theme switch already sets and removes `data-theme` on `<html>`, which is how the
    design system selects its themes.

  *Clarification, 2026-09-25 (Emil, while implementing):* there is one daisyUI theme, not one per
  `data-theme` value. Its values are the tokens themselves, which change with `data-theme` and the
  system's preference, so one theme follows both, and a second would restate the first. daisyUI
  emits its components in Tailwind's `utilities` layer, so the console's adjustments to them are in
  that layer too, after daisyUI's.
- **The rules, in words**: `docs/DESIGN.md`, in English, for a contributor who has never seen Claude
  Design. It holds the visual rules from the design system's README, and a description of Shugyo's
  navigation and interaction patterns, which is what [PE-14](../REQUIREMENTS.md#pe-14) tests. It
  does not hold the brand book's copy or claims.

Fonts are served by the console. Albert Sans and JetBrains Mono, weights 400 and 500, are committed
as WOFF2 under `priv/static/fonts/`, which `EhosWeb.static_paths/0` already serves, with their SIL
Open Font License beside them. The console's layer declares their `@font-face`.

A refresh is done by a maintainer with access to Claude Design, through the Claude Design MCP
server, and is described by a project skill in `.claude/skills/`. It takes the file, applies the
recorded change, rewrites `SOURCE.md`, shows the token diff, runs the tests and commits. Without
Claude Code, the same steps can be done by hand from Claude Design's export. It is not a Mix task,
because there is no API for one to call, and nothing in the build depends on it
([D-27](0027-local-toolchain-and-cluster.md) governs the build, which stays Mix only).

The repository never writes back to Claude Design. The design system is shared by the whole product
family and owned by its designer, so EHOS is one of its consumers. A contributor who needs a token
changed says so in a pull request. A maintainer takes it to the design system, and it arrives with
the next refresh. Meanwhile the console's layer may add a console-specific token.

The source is the design-system project, not Shugyo's copy. Shugyo is another consumer, and taking
its fork would make EHOS follow one product's local changes rather than the family's system. The
difference found on 2026-09-25 should be settled in the design-system project before the first
refresh. Until it is, the console follows the design-system project, and its light theme may not
match Shugyo's.

Heroicons stay until the shell is built. The design system's README names Lucide as a flagged
substitute for generic icons, and that choice is made when the shell is.
*Clarification, 2026-09-25 (Emil, when the shell was built):* the console keeps heroicons, outline,
through `<.icon>`. Lucide is not adopted.

**Open: the marks.** The EmpoweredHouse, Shugyo and EHOS marks are trademarks, and the repository
has no license yet ([README](../../README.md#open-contracts-and-licensing)). Whether they may be
committed, and under what notice, is for the founders. Until they decide, no mark is copied, and the
console shows its name as text.

### Consequences

- Good, because the console builds, runs and can be restyled from the repository alone, by someone
  who has never had a claude.ai account.
- Good, because each token has one definition, and a hand edit to the copy fails a test rather than
  drifting quietly.
- Good, because the console makes no request outside its origin, and works where the internet
  does not reach.
- Good, because a refresh is a reviewable commit with a diff of what changed in the design system.
- Bad, because the copy is as fresh as its last refresh, and only people with access to Claude Design
  can refresh it. `SOURCE.md` dates it, so staleness is visible, but nothing reports it.
- Bad, because a contributor cannot change a token themselves. The console's layer can add one,
  which relieves the pressure, and adds one more place to look.
- Bad, because Shugyo's patterns reach contributors as a description in `DESIGN.md`, not as
  screens. A description is less precise than a picture. Screens of EHOS's own console, designed
  in Claude Design on the same system, could be added once they exist, because they are EHOS's to
  publish.
- Bad, because until the design-system project and Shugyo's copy agree, the console's light theme
  may differ from Shugyo's, against [PE-14](../REQUIREMENTS.md#pe-14).
- Neutral: daisyUI stays, themed from the tokens. Removing it, so that every component is written
  against the tokens directly, stays possible and would be its own change.
- Neutral: this is the console's styling, not the package [D-22](../ADR.md#d-22) intends for
  application frontends. When that package exists, the console should use it, and this record is
  superseded.

### Confirmation

To be written with the first refresh:

- A test that computes the SHA-256 of `assets/vendor/empoweredhouse/colors_and_type.css` and
  compares it with `SOURCE.md`. It fails on a hand edit, and on a refresh that forgot to update
  `SOURCE.md`.
- A test that the copy and the console's layer contain no `url(` or `@import` naming another
  origin, which is driver 4.
- A test that the console's layer defines no custom property the copy defines, which is driver 3.
- A LiveView test that the layout renders with each `data-theme` value and without one, and that
  the page's stylesheet and fonts come from the console's own paths. The Content-Security-Policy
  already refuses anything else in a browser.

## Pros and cons of the options

### A copy, refreshed in one direction

- Good, because it satisfies drivers 1, 3 and 4, and a refresh is an ordinary reviewed commit.
- Bad, because freshness depends on someone with access doing the refresh.

### The repository as the source, pushed to Claude Design

- Good, because contributors could change tokens themselves.
- Bad, because the design system belongs to the whole family. EHOS pushing to it would let one
  consumer rewrite what Shugyo and the brand's surfaces use.
- Bad, because `/design-sync` pushes React components, and there is nothing of that kind to push.

### A package

- Good, because it is what [D-22](../ADR.md#d-22) intends, and versions come for free.
- Bad, because no such package exists, Claude Design publishes none, and building and publishing one
  is a project of its own. The copy is replaced by it once it exists.

### No copy, the tokens restated by hand

- Good, because nothing needs refreshing.
- Bad, because every change in the design system has to be spotted and retyped, and nothing shows
  that the two agree. That is driver 3 lost from the first day.

### The design-system project as the source

- Good, because it is the family's shared system, which every consumer follows.
- Bad, because today it differs from what Shugyo shows.

### Shugyo's copy as the source

- Good, because the console would match Shugyo exactly, as [PE-14](../REQUIREMENTS.md#pe-14) asks.
- Bad, because it is a product's fork, kept inside a prototype, and changes whenever Shugyo needs
  something. EHOS would inherit Shugyo's local decisions, and the two forks would move further
  apart.

## More information

- [G-8](../ADR.md#g-8): this record addresses the console-design part. Terminology and the shared
  design system for application frontends stay open there.
- Claude Design's `/design-sync` needs a React component library, compiled or in Storybook, and
  does not import server-rendered templates. For other stacks the documented path is to read the
  design through the MCP server and implement it against the repository's own components, which is
  what a refresh and the console's layer do.
- Revisit when a design-system package exists ([D-22](../ADR.md#d-22)), when Claude Design gains an
  API a Mix task could call, when the founders decide about the marks, or if the copy is found to
  be stale for long enough to matter.
