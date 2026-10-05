# How the console looks

The console follows Shugyo's conventions ([REQ-14](REQUIREMENTS.md#req-14)) and is styled from the
EmpoweredHouse design system, which Shugyo is built on. The design system is made in Claude Design,
which most contributors cannot open. This page is what they need instead: where the pieces are, the
rules the tokens alone do not carry, and the patterns the console takes from Shugyo. Why it works
this way is [D-42](adr/0042-console-design-system-vendored-copy.md).

## Where things are

| What | Where | Who changes it |
| --- | --- | --- |
| The design system's tokens: colour, type, radii, motion, both themes | `assets/vendor/empoweredhouse/colors_and_type.css` | Nobody by hand. A refresh from Claude Design replaces it, and a test fails if it differs from `SOURCE.md` |
| Where the copy came from, and its hash | `assets/vendor/empoweredhouse/SOURCE.md` | The refresh |
| The page for when EHOS is unavailable, served by the chart beside the console, with the tokens inline | `deploy/charts/ehos/files/unavailable/`, its copy of the tokens kept equal to the one above by a test | Anyone, but its copy of the tokens only by the refresh |
| The console's styles: tokens as Tailwind utilities, the daisyUI theme, the fonts, adjustments to daisyUI's components | `assets/css/app.css` | Anyone |
| Components | `lib/ehos_web/components/core_components.ex`, the shell in `layouts.ex` | Anyone |
| Fonts, with their licence | `priv/static/fonts/` | Rarely: Albert Sans and JetBrains Mono, 400 and 500 |

`app.css` refers to the design system's custom properties and never defines one of the same name;
a test checks that. It may add a property the design system lacks, named for the console.

## The rules

The design system's rules, as they apply to the console.

- **Tokens, never raw colours.** Every colour comes from a token, through a utility or `var(…)`.
  Tailwind's own palette (`bg-gray-100`, `text-blue-600`) is not used.
- **One accent.** Lime is the signal: the active page, the one state a reader must notice. It stays
  under roughly 5% of what is on screen. Lime that is *read*, as text or a thin line, uses
  `text-accent-ink`, which deepens on the light theme; lime as a *fill* uses `bg-lime` with
  `text-on-accent`.
- **Coral means an error**, and nothing else: `text-error-ink`, `border-error-border`,
  `bg-error-soft`. There is no colour for success, warning or information. Those are said in words,
  in neutral text.
- **No drop shadows.** Depth comes from the three surfaces and from 1px hairlines. The only glow is
  the warm halo under the primary button and the lime focus ring.
- **Two weights.** Albert Sans at 400 for text and 500 for headings, buttons and emphasis. Never
  `font-semibold` or `font-bold`: more authority is more size, not more weight.
- **Mono is the record.** JetBrains Mono for identifiers, timestamps, digests, roles, and the small
  uppercase labels above columns and sections.
- **Sentence case** everywhere, except the mono uppercase labels. No exclamation marks, no emoji.
- **Focus is always visible**, as the lime ring. Never remove an outline without it.
- **Motion** uses the one curve (`ease-eh`, the token `--ease`) and 120ms for a press, 200ms for a
  hover. No bounce, no scale. `prefers-reduced-motion` turns transitions off.
- **No blur, no gradients as decoration, no stock imagery.**

## Tokens as utilities

| Utility | Token | Use |
| --- | --- | --- |
| `bg-canvas` | `--canvas` | The page |
| `bg-surface-1`, `-2`, `-3` | `--surface-1` … `-3` | Panels, then controls on them, then the raised or selected state. Three steps, no more |
| `text-fg` | `--text-primary` | Headings, values, what the reader came for |
| `text-fg-secondary` | `--text-secondary` | Body text, table cells |
| `text-fg-tertiary` | `--text-tertiary` | Labels, subtitles, metadata |
| `text-fg-muted` | `--text-muted` | Disabled and decorative only, never text to read |
| `border-line-faint`, `-soft`, `-strong` | `--border-faint` … `-strong` | Hairlines: at rest, on a control, on hover |
| `text-accent-ink`, `bg-accent-soft`, `border-accent-border` | `--accent-*` | The lime signal |
| `bg-lime`, `text-on-accent` | `--lime`, `--on-accent` | A lime fill and the text on it |
| `text-error-ink`, `bg-error-soft`, `border-error-border` | `--error-*` | Errors |
| `font-sans`, `font-mono` | `--sans`, `--mono` | The two families |
| `rounded-sm` 6px, `-md` 8px, `-lg` 12px, `-xl` 16px | `--radius-*` | Buttons, inputs, panels, large containers |

The design system's own classes can be used too: `eh-eyebrow` for a mono label, `eh-record` for mono
metadata, `eh-lime` for a lime word.

daisyUI's components (`btn`, `input`, `select`, `checkbox`) take their colours from one daisyUI theme
whose values are these tokens, so they follow both themes. A panel cannot switch theme on its own:
`data-theme` works on `<html>` only.

## Components

Use the component before writing markup: it already follows the rules.

- `<.button>` is secondary; `variant="primary"` is the one primary action on a view.
- `<.input>`, with its label above the field.
- `<.header>` for the page's title, with `:subtitle` and `:actions`.
- `<.table>` for anything tabular; `<.list>` for one item's properties.
- `<.badge>` for a short state; `kind={:accent}` only for the one that matters, `:error` for one that
  failed or no longer holds.
- `<.capability>` (`EhosWeb.CapabilityComponents`) for an application's capability wherever a role
  that holds it is reviewed or bound: the label its manifest gives the person who binds it, its
  kind (command, query or record) as a badge, and its name in small mono.
- `<.notice>` for text to read before going on, such as a link to pass on or a warning about what an
  action will do.
- `<.icon>` for icons: heroicons, outline (D-42). The design system suggests Lucide; the console
  keeps heroicons.

## Patterns from Shugyo

- **The shell.** A sidebar on the left, 228px, with the console's name at the top and the signed-in
  person at the foot. The links come in an unlabelled group, then groups under mono uppercase
  labels. The page being viewed is raised onto `surface-2` with a hairline and carries a lime dot.
  Only the pages the person may open are shown (`EhosWeb.Navigation`).
- **The account menu** opens upward from the person's card, with their settings and, last and in the
  error colour, signing out.
- **The top bar** holds the colour theme as a three-way segmented control: the system's, light,
  dark. The system's is the default.
- **A page** starts with its title at 21px, weight 500, and a one-line subtitle in tertiary text.
  Content follows on the canvas, and anything grouped sits in a panel: `surface-1`, a faint
  hairline, 12px radius.
- **A table** sits in a panel. Its column heads are mono uppercase labels in tertiary text, its rows
  are separated by faint hairlines and brighten on hover, and actions sit at the right end of a row.
- **Forms** put the label above the field and the action below it. A field is `surface-2` with a
  soft hairline; focus turns the hairline lime and adds the ring.
- **Density.** 13–14px for interface text, 28px of page padding, 24px between blocks.

## Changing the design system

The copy is refreshed from Claude Design by a maintainer who has access, never edited here. If the
console needs a token changed, say so in a pull request: a maintainer takes it to the design system,
and it arrives with the next refresh. A maintainer refreshes with the project skill
`.claude/skills/sync-design-system/`.

One thing is open: whether the family's marks may be committed is for the founders, so the console
shows its name as text.
