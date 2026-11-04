---
status: accepted
date: 2026-10-02
decision-makers: [Emil]
consulted: []
---

# D-72 · The EmpoweredHouse design system is a library, `ehos_design`, kept for now in ehos-tools, which generated applications use as their default look and which the console and the contract dashboard take from there

*Amended by [D-86](0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md) (accepted, 8 October 2026):* the design system's source also holds the look of its application components as stylesheets, which the package copies as it copies the tokens, and the package ships the components built on them, so it is code as well as files.

*Amended by [D-157](0157-the-empoweredhouse-icon-is-in-ehos-design-and-the-console-and-generated-applications-show-it-as-their-browser-icon.md) (accepted, 4 November 2026):* the EmpoweredHouse icon is committed to the package, which the console and generated applications show as their browser icon. The other marks are still not copied.

## Context and problem statement

[D-42](0042-console-design-system-vendored-copy.md) styled the console from a copy of the
EmpoweredHouse design system's `colors_and_type.css`, kept in `assets/vendor/empoweredhouse/` and
refreshed from Claude Design in one direction. It said this was the console's styling, not the
library [D-22](../ADR.md#d-22) intends for application frontends, and that the console should move to
that library once it exists.

Two things have changed since. First, the copy has been copied. On 2026-09-28 `eh_os_contract_web`,
the contract dashboard a host application mounts, took the same file from this repository into its
own `assets/css/vendor/empoweredhouse/`, with its own `SOURCE.md`. The two are byte for byte the
same today, and nothing keeps them so. Second, `ehosctl init` now creates applications from the
`ehos_app` template ([ehos-tools](https://github.com/EmpoweredHouse/ehos-tools)), and those
applications serve pages ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)).
They get the stock Phoenix look. [G-8](../ADR.md#g-8) names "the design system for application
frontends" as still open, needed by the first generated frontend, and that frontend is here.

Giving the template a third copy would make each generated application the owner of a snapshot
that only a new template release and a second run of the installer could refresh, and every
application created before a refresh would keep the old one. That is the drift D-42's driver 3
exists to prevent, multiplied by the number of applications.

## Decision drivers

1. Each token has one definition across everything that uses the design system: the console, the
   contract dashboard and every generated application. A change is made once and reaches the others
   as a version they choose to take.
2. Nothing in a build or a test reaches Claude Design or any other outside service, and a page loads
   nothing from outside its own origin (D-42's drivers 1 and 4, [D-23](../ADR.md#d-23)).
3. A generated application looks like the product family by default, and its team can change that
   look, partly or entirely, without asking anyone.
4. A consumer that ships prebuilt assets, as `eh_os_contract_web` does, gains no dependency its own
   hosts have to fetch.
5. Nothing is published that is not ours to publish: the family's marks, Shugyo's screens and data,
   the brand book's copy.

## Considered options

Where the design system lives:

1. **A Mix package, `ehos_design`, in ehos-tools** (`packages/ehos_design`), released with its own
   tags and taken as a Git dependency.
2. **A package in a repository of its own**, as D-22 describes ("kept in its own project").
3. **A copy in each consumer**: D-42 extended to the template, and the copy already in
   `eh_os_contract_web` kept.
4. **A package on Hex.**

How a generated application uses it:

1. **The installer adds the dependency and imports the package's styles** into the application's
   `assets/css/app.css`, above a layer that is the application's own.
2. **The installer copies the files** into the application.

## Decision outcome

Chosen: **a Mix package, `ehos_design`, in ehos-tools, imported by generated applications as their
default look**, and taken from there by the console and the contract dashboard. Claude Design stays
where the design is made, and the package becomes the one place the repositories take it from.

**The package.** `packages/ehos_design` holds what D-42 put in `assets/vendor/empoweredhouse/`, in
two layers:

- **The tokens and the fonts**, plain CSS that any build can read: `colors_and_type.css` with
  D-42's one recorded change (no Google Fonts `@import`), `SOURCE.md` with its project, etag, date
  and hashes, and Albert Sans and JetBrains Mono at 400 and 500 as WOFF2, with their SIL Open Font
  License texts. Nobody edits these by hand. A test fails if the CSS no longer matches `SOURCE.md`.
- **A layer for Tailwind and daisyUI**, taken out of the console's `app.css`: the `@font-face`
  rules, the mapping of the tokens to Tailwind's `@theme`, and the one daisyUI theme whose values are
  the tokens. It refers to the tokens and never redefines one. Because daisyUI then takes its colours,
  radii and borders from the tokens, the `core_components.ex` that `phx.new` generates follows the
  design system without being rewritten.

What is specific to one consumer stays with it: the console's shell and its adjustments to daisyUI's
components stay in the console's `app.css`, and `docs/DESIGN.md` stays the console's rules.

*Clarification, 2026-10-03 (Emil, while implementing):* the adjustments to daisyUI's buttons,
inputs and checkboxes, and the base rules for the body, weights and scrollbars, move into the
layer too. They restate the design system's rules (weight 500, hairline borders, no shadows, the
lime focus ring), not the console's, and a generated application needs them as much as the
console does. What stays in the console's `app.css` is its shell. The daisyUI theme is written
in the layer as the custom properties daisyUI's theme plugin emits, since a plugin is named by a
path in the host that the package cannot know.

The package is a Mix project with its files under `priv/`, so a release carries them and a host can
serve the fonts from its own origin. It is taken as a Git dependency with `sparse:` and a tag, the
way this repository already takes heroicons and the way `ehosctl` installs `ehos_app`. Its versions
follow Semantic Versioning: a removed or renamed token is a major version.

**The refresh** moves with the files. The `sync-design-system` skill moves to ehos-tools'
`.claude/skills/`, rewritten for the package's paths, and still never writes to Claude Design. The
package's README describes the same steps for doing it by hand from Claude Design's export, for a
maintainer without Claude Code. A refresh ends in a new tag of `ehos_design`. Consumers take it by
raising their dependency, as they would any other.

**The consumers.**

- **Generated applications.** `mix ehos_app.install` adds the dependency, imports the package's two
  layers into the application's `assets/css/app.css` above a section marked as the application's
  own, serves the fonts from the application's origin, and writes one example LiveView, over the
  template's `Entries`, that uses the design system. The design system is the default, not a rule:
  the application's section may override any token, and an application that wants another look
  removes the import and brings its own. The `AGENTS.md` section the installer writes says both.
- **The EHOS console** takes the package as a dependency and imports it in place of its copy, which
  is deleted. The chart's copy for the page shown when EHOS is unavailable stays, because a chart is
  packaged without the application's files, and the design-system test checks it against the
  package's file instead of against the vendored one.
- **`eh_os_contract_web`** takes the package as a dependency for its own asset build only
  (`only: :dev, runtime: false`). Its compiled stylesheet and fonts stay committed in its `priv/`, so
  its hosts fetch nothing new, and Hex leaves a dependency limited to `:dev` out of a published
  package's requirements, so the dependency does not stand in the way of its publication.

The two switches are done in their own repositories, each from an issue that says what to change,
once the first `ehos_design` tag exists.

**Licence and marks.** The package is published as part of ehos-tools, which is meant to be opened.
Making the design system public is intended: it is a sensible default, and the template shows how an
application defines its look and that the look is the application's to change. The licence of
ehos-tools, and with it of the package, is still open. Apache-2.0 is the likely choice, and it is the
founders' to make ([README](../../README.md#open-contracts-and-licensing)). The fonts keep their own
licence. The marks of EmpoweredHouse, Shugyo and EHOS are still not copied, as D-42 left them.

This supersedes D-42 for where the copy lives and who refreshes it. D-42's other choices hold: one
direction from Claude Design, the design-system project and not Shugyo's copy as the source, fonts
served from one's own origin, heroicons in the console.

### Consequences

- Good, because the tokens have one definition in one repository, and a refresh reaches the console,
  the dashboard and every application as an ordinary dependency bump with a changelog.
- Good, because a generated application starts with the family's look instead of the stock one, and
  its own section shows where its look is defined and how to change it.
- Good, because G-8's open part, the design system for application frontends, gets the mechanism
  D-22 describes.
- Bad, because the platform now depends on the repository of its tools. The console's build needs
  access to ehos-tools, which is private today, as it already needs access to `eh-os-contract`.
  Moving the package to a repository of its own later changes one line in each consumer.
- Bad, because the console's styling now depends on a released version. A token the console needs
  changed, or a mistake in the layer for Tailwind, takes a release of `ehos_design` first. The
  console's `app.css` may still add a console-specific token meanwhile, as D-42 allowed.
- Bad, because generated applications created before a change keep the version they pinned until
  their team raises it. That is the point of a version, and nothing reports that a newer one exists.
- Bad, because the layer for Tailwind assumes daisyUI, which `phx.new` installs. An application that
  removes daisyUI keeps the tokens and loses the theme mapping.
- Bad, because public source without a licence grants nobody the right to reuse it. The design
  system's CSS is open to read once ehos-tools is, but not to reuse until the licence of
  ehos-tools is chosen and covers the package. Opening ehos-tools and choosing its licence
  therefore go together. The fonts keep their own licence either way.

### Confirmation

To be written with the package:

- In `ehos_design`, the tests D-42's confirmation asked for, moved from
  `test/ehos_web/design_system_test.exs`: the CSS's SHA-256 equals the one in `SOURCE.md`; git keeps
  its bytes as they are; neither layer names another origin in `url(` or `@import`; the layer for
  Tailwind redefines no custom property the tokens define; every font the layer names is in the
  package.
- In `ehos_app`, a test that the installer adds the dependency and the import, that a second run
  changes nothing (the idempotence test the installer already has), and that the generated example
  LiveView renders.
- In a project generated by `ehosctl init`, `mix assets.deploy` builds a stylesheet that contains
  the tokens, and the page loads its stylesheet and fonts from its own origin.
- In this repository, once it switches, the design-system test compares the chart's copy with the
  package's file, and the console's LiveView tests of the themes stay as they are.

## Pros and cons of the options

### A Mix package in ehos-tools

- Good, because ehos-tools already releases packages from one repository with tags per package, and
  the template that needs the design system first lives there too.
- Good, because a Git dependency with `sparse:` needs nothing that is not already in use.
- Bad, because the platform depends on the tools' repository, which is the wrong way round in the
  long run.

### A package in a repository of its own

- Good, because it is what D-22 describes, and no consumer depends on another's repository.
- Bad, because it is one more repository with its own CI, releases and access, for a package that is
  one stylesheet and eight fonts today. It is where the package should go once that cost is worth
  paying; the consumers change one line each.

### A copy in each consumer

- Good, because nothing new has to be released.
- Bad, because there are already two copies kept equal by nothing, and the template would add one
  more per generated application, each refreshed by hand or not at all.

### A package on Hex

- Good, because versions, documentation and fetching come for free, and Hex is where Elixir
  developers look.
- Bad, because publishing is a public release under a licence that has not been chosen. Hex is
  possible later without any change to the package itself.

### The installer imports the package

- Good, because the application keeps one line that names the design system and a section that is
  its own, and the design system is refreshed by a dependency bump.
- Bad, because the application's build reads a file in `deps/`, which a reader may not expect. The
  console already does this for heroicons.

### The installer copies the files

- Good, because the application has every file it uses in its own tree.
- Bad, because it is the third copy, refreshed only by running the installer again.

## More information

- The copies today: `assets/vendor/empoweredhouse/` and
  `deploy/charts/ehos/files/unavailable/colors_and_type.css` in this repository, and
  `packages/eh_os_contract_web/assets/css/vendor/empoweredhouse/` in
  [eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract). All three have the SHA-256
  `704bbd4e…88888` recorded in D-42's `SOURCE.md`.
- Revisit where the package lives when a fourth consumer appears outside these repositories, or when
  the licence is chosen and publishing to Hex becomes possible.
