---
status: accepted
date: 2026-11-04
decision-makers: [Emil]
consulted: [D-23, D-42, D-72, "#1169"]
---

# D-157 · The EmpoweredHouse icon is in `ehos_design`, and the console and generated applications show it as their browser icon

Amends [D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md) where it says "The marks of EmpoweredHouse, Shugyo and EHOS are still not
copied": the EmpoweredHouse icon now is. D-72 is accepted and is not rewritten. This answers, for the
icon alone, what [D-42](0042-console-design-system-vendored-copy.md) and D-72 left open: whether a
mark of the product family may be committed.

## Context and problem statement

The console has no icon of its own: its browser tab shows the icon a new Phoenix project ships with,
and an application `ehosctl init` generates shows the same. A person who keeps several consoles and
applications open in one browser cannot tell them apart from the tabs' icons, and none of them looks
like the product family that [REQ-14](../REQUIREMENTS.md#req-14) and
[D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md) make it part of.

The family's website, `empowered.house`, has an icon: a square inside a square, with a lime dot, as
an SVG, an ICO of 16, 32 and 48 pixels and a PNG of 180 pixels for a phone's home screen. It is a
mark of EmpoweredHouse. D-42 kept every mark out of the repositories until the founders decided, and
D-72 kept that rule for `ehos_design`, which ehos-tools publishes under Apache-2.0. A founder
decided on 4 November 2026 that this icon may be committed to eh-os and ehos-tools.

## Decision drivers

1. One copy of the icon, so that a change to it reaches the console and every application through a
   release, as the rest of the look does (D-72).
2. Nothing loaded from another origin (D-42's drivers, [D-23](../ADR.md#d-23)).
3. A generated application's look is its team's to change, the icon included (D-72's driver 3).
4. A licence that does not grant the mark: Apache-2.0 grants no right to a trademark (its section 6),
   so the mark goes out under a note that says whose it is.

## Considered options

1. The icon in `ehos_design`, under `priv/static/ehos_design/icons/`, served by the `Plug.Static`
   the console and every generated application already have for the fonts; each root layout links it.
2. A copy in each consumer: in eh-os's `priv/static/`, and written by `ehos_app` into each
   application's `priv/static/`.
3. A neutral icon that is no mark, drawn for EHOS.
4. The icon linked from `empowered.house`.

## Decision outcome

Chosen option: **"The icon in `ehos_design`"**, because it is one copy that reaches every consumer
through the path that already serves the design system's files, and it loads nothing from another
origin.

Only the icon is committed: the three files that `empowered.house` serves, unchanged. The wordmark,
and the marks of Shugyo and EHOS, stay out, as D-42 left them. The package's licence does not cover
the icon. EmpoweredHouse lets the EHOS console, and an application generated with `ehosctl init`, show it
as their browser icon; the package's README says so. Each consumer removes the icon Phoenix put in
its `priv/static/`, so that no address still serves that one.

### Consequences

- Good, because the console and each application show the family's icon in a tab, a bookmark and on
  a phone's home screen.
- Good, because a new icon is a release of `ehos_design`, which the console takes by its pin and an
  application through the upgrade of `ehos_app`, which moves its pin.
- Bad, because a client's application shows EmpoweredHouse's icon until its team gives it one of its
  own. Mitigation: the root layout names the icon in three lines that the team can point at its own
  files, and the README of `ehos_design` says how.
- Bad, because the mark is now in a repository that is meant to be opened. Mitigation: the note in
  the README, and the decision of a founder, which this record names.
- Neutral: the console's tab still needs the installation's name to tell several consoles apart; the
  icon tells EHOS from other sites, not one installation from another.

### Confirmation

- `ehos_design`'s tests check the icons against the hashes in its `SOURCE.md`, as they check the
  fonts, and that nothing but the fonts, their licences and the icons is where a host serves them.
- `ehos_app`'s tests check that a generated root layout links the three icons, once, also after an
  upgrade.
- eh-os's tests check that the console's root layout links them and that each answers.

The first holds once `ehos_design` has the icon. The second and third come with the pull requests
that link it, after the release of `ehos_design` that carries it (#1169).

## Pros and cons of the options

### The icon in `ehos_design`

- Good, because there is one copy, and the path that serves it exists in every consumer.
- Bad, because the console shows it only after a release of `ehos_design` and a new pin in eh-os.

### A copy in each consumer

- Good, because it needs no release of `ehos_design`.
- Bad, because there are as many copies as applications, and `ehos_app` must write binary files into
  each and decide when one may be replaced.

### A neutral icon

- Good, because no mark leaves the founders' hands.
- Bad, because it is a second look to keep, and the family has a mark for this.

### The icon from `empowered.house`

- Good, because no file is committed.
- Bad, because every page then loads from another origin, against D-42's drivers and D-23, and the
  icon changes when the website changes.

## More information

Decided under #1169, the issue that adds the installation's name to the console and to
`ehosctl`, at the request of a founder, who accepted it on 4 November 2026.

Revisit when the founders decide about the other marks, or when the licence of ehos-tools changes.
