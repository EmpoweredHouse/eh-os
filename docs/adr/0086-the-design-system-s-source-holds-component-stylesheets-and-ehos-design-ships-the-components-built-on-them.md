---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-86 · The design system's source holds the look of its application components as stylesheets, which `ehos_design` copies as it copies the tokens, and `ehos_design` ships the components built on them, keyboard included

## Context and problem statement

[D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md) made the design system
the package `ehos_design`: the tokens copied from Claude Design, a layer for Tailwind and daisyUI,
and the fonts. It has "no code to call". Components stay with each consumer, in the
`core_components.ex` Phoenix generates, which the layer brings to the design system's rules.

Stage 11 built two controls no consumer had before, each on its own page:

- the console's role picker on the bindings page (`EhosWeb.BindingComponents.role_picker/1`, #295):
  a button that opens a list of roles, each a title and a subtitle, in groups;
- appunite-equipment's person field (`command_form.ex`, `people_picker.ex`): a text field whose
  list shows the people EHOS found, with a colocated hook so Enter does not submit the form.

Neither can be used with arrow keys, and neither tells a screen reader which option is active.
The role picker's list has a drop shadow, which the design system forbids. The next application to
need either would write a third. They are application components, which the design system's source
in Claude Design did not have: it held tokens, brand cards and two marketing UI kits.

On 2026-10-08 the user asked for the look to be defined at the source, then taken into
`ehos_design`, then into the applications. That day, at the user's request, the source received
`components/listbox.css` and two preview cards, `preview/31-listbox.html` and
`preview/32-light-listbox.html`. This record says how such a file reaches the package and what the
package adds to it.

## Decision drivers

1. One definition of the look across the product family, made where the design system is made
   (D-72's driver 1, kept from D-42).
2. The controls are usable from the keyboard and by a screen reader, as the WAI-ARIA Authoring
   Practices' combobox patterns describe.
3. A consumer that takes only the styles, as `eh_os_contract_web` does, gains no dependency it does
   not use (D-72's driver 4).
4. Nothing in a build reaches Claude Design or another origin (D-72's driver 2).
5. A community-proven library over our own code, where one fits.

## Considered options

Where the look is defined:

1. **A stylesheet in the source**, `components/<name>.css`, on the tokens, with a preview card per
   theme, copied into the package byte for byte as the tokens are.
2. **A preview card in the source as the specification**, and the package's layer written from it by
   hand.
3. **In the package only**, in the layer for Tailwind and daisyUI.

Where the behaviour is:

1. **Function components and a colocated hook in `ehos_design`**, behind an optional dependency on
   Phoenix LiveView.
2. **A second package in ehos-tools**, `ehos_components`, beside a package that stays styles only.
3. **No shared behaviour**: the package ships the classes and documents the markup, and each
   consumer writes the component.
4. **[LiveSelect](https://hex.pm/packages/live_select)**, styled with the design system's classes.

## Decision outcome

Chosen: **a stylesheet in the source, copied as the tokens are, and function components with a
colocated hook in `ehos_design`**.

**The look.** A component's look is a stylesheet in the design system's project in Claude Design,
`components/<name>.css`, written on the tokens alone, with a preview card for each theme in
`preview/`. The first is `components/listbox.css`: the classes `eh-picker`, `eh-combobox`,
`eh-listbox`, `eh-option` and their parts, and states read from attributes the markup carries
anyway (`aria-expanded`, `aria-selected`, `aria-disabled`, `data-active` for the option the
keyboard is on).

**The copy.** `sync-design-system` and the package's README take every `components/*.css` as they
take `colors_and_type.css`: read twice and compared byte for byte, with the etag, date and hashes of
each file in `SOURCE.md`, and a test that fails if a copy differs from its hash. The layer
`ehos_design.css` imports them. The versions follow what a consumer can rely on:

| Change in the source | Version |
| --- | --- |
| A value changed | patch |
| A component, class or state added | minor |
| A class or state removed or renamed | major |

**The behaviour.** `ehos_design` gains `EhosDesign.Components`:

- `picker/1`, the select-only combobox: a button that opens the list, with hidden inputs for the
  choice.
- `combobox/1`, the editable combobox with a list: a text field, the list the consumer fills from
  its own search, a hidden input for the chosen id, and a slot for the message when the list holds
  nothing.

They share one colocated hook. Focus stays on the control, and `aria-activedescendant` names the
active option. The keys:

- ↑ and ↓ move through the options, skipping disabled ones; Home and End jump to either end;
- Enter chooses, and in the combobox does not submit the form;
- Escape closes the list, and in the combobox a second Escape clears the field;
- Tab closes the list.

Choosing sets the hidden input and dispatches `input`, so the consumer learns of it through its
form's `phx-change`. The consumer keeps its state: what is offered, what is chosen, what was
searched for.

The hook needs no library and nothing from npm. LiveView 1.1 collects a dependency's colocated
hooks under `phoenix-colocated/<app>`, and its documentation allows importing simple ones directly
into the host's bundle. A host adds one import to `app.js`:

```js
import {hooks as designHooks} from "phoenix-colocated/ehos_design"
```

`phoenix_live_view` is an optional dependency (`~> 1.1`), and the module compiles only when it is
present. A consumer that takes only the styles fetches nothing new.

*Clarification, 2026-10-08 (Emil, while implementing):* `phoenix_live_view` is a required
dependency, not an optional one: the colocated hook's manifest is written by LiveView's compiler,
which must be in the package's own `compilers`, and Mix cannot run a compiler a host lacks. Every
consumer that takes the package from Mix is a Phoenix application with LiveView. In the combobox,
Home and End are left to the text field, as the Authoring Practices give them for an editable
combobox.

**Writing to the source.** D-42 and D-72 said the repositories never write to Claude Design, which
the product family shares. That stays true of a refresh: `sync-design-system` reads only. A change
to the source is made in Claude Design by a maintainer, or by an agent at a maintainer's explicit
request for named files, as on 2026-10-08. It is never made as part of a refresh, and never by
overwriting a file that someone else changed. The agent passes the file's etag, so such a write is
refused rather than lost.

**The consumers.**

- **`ehos_design` 0.2.0** carries the listbox and both components.
- **The console** replaces `role_picker/1` with `picker/1`, and `docs/DESIGN.md` lists both
  components.
- **appunite-equipment** replaces `person/1` with `combobox/1`.
- **`ehos_app`** pins 0.2.0 and its installer adds the import to `app.js`.

Each is a pull request in its own repository, after the tag.

### Consequences

- Good, because the look of the two controls is defined once, where the rest of the design system
  is, and every product of the family can see it.
- Good, because keyboard and screen-reader behaviour is written and tested once, and the next
  application takes it by raising a dependency.
- Good, because the source's file is copied as the tokens are, so drift between source and package
  is caught by the same kind of test.
- Bad, because the package now has an API in Elixir, and a renamed attribute is a major version for
  every consumer. Mitigation: two components, a small set of attributes, and the component's tests
  in the package.
- Bad, because the look and the markup live in different places: a class renamed in the source
  breaks the component until the package changes with it. Mitigation: the package's tests render
  each component and check that every `eh-*` class it uses is defined in the copied stylesheet.
- Bad, because the keyboard is JavaScript, which `Phoenix.LiveViewTest` does not run. Mitigation: a
  browser test in the package, below, at the cost of a test-only dependency and a browser in
  ehos-tools' CI.
- Bad, because an agent may now write to a project the product family shares, if a maintainer asks.
  Mitigation: only named files, only on request, conditional on the etag read.
- Neutral: the page for when EHOS is unavailable keeps its inline copy of the tokens only. It shows
  no picker.

### Confirmation

- In `ehos_design`:
  - each `components/*.css` matches its SHA-256 in `SOURCE.md`;
  - none names another origin;
  - the layer imports it;
  - every `eh-*` class a component renders is defined in it;
  - each component renders the roles and states above (`role="combobox"`, `aria-controls`,
    `aria-expanded`, `role="listbox"`, `role="option"` with `aria-selected`);
  - a browser test with [`phoenix_test_playwright`](https://hex.pm/packages/phoenix_test_playwright),
    test-only, drives a test LiveView through ↑, ↓, Home, End, Enter and Escape, and checks
    `aria-activedescendant`, the hidden input and that Enter submits nothing.
- In the console: the bindings page's LiveView tests bind a role through `picker/1`, as they bind
  one through `role_picker/1` today.
- In appunite-equipment: its form tests choose a person through `combobox/1`.

## Pros and cons of the options

### A stylesheet in the source, copied byte for byte

- Good, because the source defines the look exactly, and the copy is checked by a hash, not
  reread by a person.
- Good, because a preview card in the source uses the same file, so the card cannot drift from it.
- Bad, because the stylesheet uses plain classes, not Tailwind utilities, so it sits beside the
  layer rather than in it.

### A preview card as the specification

- Good, because the source needs nothing new.
- Bad, because the package's version is a transcription by hand, which is what D-42 and D-72 exist
  to avoid.

### In the package only

- Good, because nothing outside ehos-tools changes.
- Bad, because the look of a family component would be defined outside the family's design system,
  and Shugyo or a website would not see it.

### Function components and a colocated hook in `ehos_design`

- Good, because a consumer pins one package and gets the look and the behaviour at matching
  versions.
- Good, because colocated hooks need no npm package and no bundling step in the package.
- Bad, because the package takes an optional dependency on LiveView and becomes code as well as
  files.

### A second package, `ehos_components`

- Good, because `ehos_design` stays files only, refreshed from the source.
- Bad, because the components are on the stylesheet's classes, so the two packages must be raised
  together, and every consumer pins two versions that only work in pairs.

### No shared behaviour

- Good, because the package stays as it is.
- Bad, because the hard part is the behaviour. Each consumer would write the keyboard and ARIA
  again, as Stage 11 did twice, and get it wrong in its own way.

### LiveSelect

- Good, because it is maintained and widely used (1.7.5, February 2026).
- Bad, because its markup carries no ARIA roles or states at all, so a screen reader is not told
  that it is a combobox or which option is active.
- Bad, because its arrow keys are handled on the server, one round trip per key press.
- Bad, because it is a LiveComponent with its own events and an `ecto` dependency, and it has no
  select-only form, so the role picker would still be ours.

## More information

No issue: decided in conversation on 2026-10-08, after Stage 11's step 9b (#295, PR #296). The
source's change is in the design-system project named in `ehos_design`'s `priv/css/SOURCE.md`
(`components/listbox.css`, `preview/31-listbox.html`, `preview/32-light-listbox.html`).

Revisit when a component needs a library of its own, which colocated hooks cannot import from a
dependency, or when the design system moves to a repository of its own (D-72).
