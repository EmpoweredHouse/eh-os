# How the console looks

The console follows the conventions of Empowered Intelligence
([REQ-14](REQUIREMENTS.md#req-14)), and is styled from the EmpoweredHouse design system, which
Empowered Intelligence is built on. The design system is made in Claude Design,
which most contributors cannot open. This page is what they need instead: where the pieces are, the
rules the tokens alone do not carry, and the patterns the console takes from Empowered Intelligence. The design
system reaches the console as the package `ehos_design`, from
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_design); why it
works this way is [D-72](adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md).

## Where things are

| What | Where | Who changes it |
| --- | --- | --- |
| The design system's tokens: colour, type, radii, motion, both themes | `ehos_design`'s `priv/css/colors_and_type.css` | Nobody here. A refresh in ehos-tools, released as a new version of the package |
| Tokens as Tailwind utilities, the daisyUI theme, the fonts' declarations, daisyUI's components brought to the rules | `ehos_design`'s `priv/css/ehos_design.css` | A pull request to ehos-tools, released as a new version |
| Fonts, with their licence | `ehos_design`'s `priv/static/ehos_design/fonts/`, served by `EhosWeb.Endpoint` at `/ehos_design/fonts/` | The package |
| Which version of the package the console uses | `mix.exs`, pinned to the commit of its release tag | Anyone, with the chart's copy below |
| The emails EHOS sends | `lib/ehos/mailer/message.ex` (`Ehos.Mailer.Message`) around `ehos_design`'s mail layout, `EhosDesign.Mail`, which reads the package's own tokens; the words of each message in `Ehos.Accounts.PersonNotifier` ([D-122](adr/0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)) | Anyone; the layout in ehos-tools |
| The console's shell around the package: Tailwind's sources, heroicons, daisyUI, LiveView's variants | `assets/css/app.css` | Anyone |
| Components | `lib/ehos_web/components/core_components.ex`, the shell in `layouts.ex`; the design system's own, such as the listbox, in `ehos_design`'s `EhosDesign.Components` ([D-86](adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md)), their look from the design system's source | Anyone here; the design system's in ehos-tools, their look in Claude Design |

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
- `<.section>` for a section of a page: its heading, the sentence that says what it shows
  (`:description`, required), and `:actions` beside the heading.
- `<.table>` for anything tabular; `<.list>` for one item's properties. A table says what it lacks
  in its `:empty` slot rather than in a paragraph under it, shows placeholder rows with `loading`
  while what fills it is still being read, and takes `align="middle"` when a row holds a control.
  What is too long for a cell, such as the roles of a version, goes in its `:detail` slot: a row
  under the row, the width of the table, which `<.detail_toggle>` in the row opens and closes.
- `<.object_header>` and `<.object_tabs>` for the frame of an object: the path, the title, the
  actions, and one row of tabs. `<.level_header>` for the line of a level under a tab: a link
  back, the level's name with its switcher, and its actions. `EhosWeb.ObjectHooks` reads the
  object and gives the tabs that the reader may open as `@object.tabs`. The design system `ehos_design` gives both
  components, and the console's stylesheet runs the row of tabs to the edges of the page.
- `<.table_card>` for a list: the head with the title, one sentence and the actions, a search past 8
  rows, the table, the sentence when it is empty, and a link in the foot. The design system
  `ehos_design` gives it.
- `<.disclosure>` for what a reader looks up rather than reads every time, such as what the roles
  grant: a panel that opens on its title, with a chevron, never the browser's own marker.
- `<.badge>` for a short state; `kind={:accent}` only for the one that matters, `:error` for one that
  failed or no longer holds.
- `<.capability>` (`EhosWeb.CapabilityComponents`) for an application's capability wherever a role
  that holds it is reviewed or bound: the label its manifest gives the person who binds it, its
  kind (command, query or record) as a badge, and its name in small mono. Several of them, as a
  role's, line up in `<.capability_grid>`, each part in its own column.
- `<.picker>` (`EhosDesign.Components`) to choose one item from a list offered, each a title and
  what it means, as the bindings page chooses a role; `<.combobox>` from the same module to choose
  from what a search found. Both work from the keyboard, and send the choice with the form's
  `phx-change`.
- `<.notice>` for text to read before going on, such as a link to pass on or a warning about what an
  action will do.
- `<.icon>` for icons: heroicons, outline (D-42). The design system suggests Lucide; the console
  keeps heroicons.

## Patterns from Empowered Intelligence

- **The shell.** A sidebar on the left, 228px, with the console's name at the top and the signed-in
  person at the foot. Under the console's name, a line in mono gives the name of the installation,
  which also starts the title of each browser tab: a person with several installations open tells
  their consoles apart by it. The links are the menu of "The console's layout" below. Under them, a
  group with the mono uppercase label "More" holds the pages whose object does not hold them yet.
  The link of the page being viewed is raised onto `surface-2` with a hairline and carries a lime
  dot. Only the pages the person may open are shown (`EhosWeb.Navigation`). On a phone, the menu
  and the account box open under the button "Menu".
- **The account menu** opens upward from the person's card, with two items: "Account", which
  opens the account, and, in the error colour, "Sign out". The account shows its own row of
  tabs, so the menu does not repeat them.
- **The colour theme** is a three-way segmented control: the system's, light, dark. The system's is
  the default. It belongs to the browser, not the account (it is kept in `localStorage`), so it is
  on System settings rather than Account settings; someone signed out finds it in the top bar.
- **A page** starts with its title at 21px, weight 500, and a subtitle in tertiary text: what the
  page is for, what is done there and by whom, in a sentence or three, then `<.docs_link>` to its
  part of the documentation, which opens on GitHub at the version that runs (`EhosWeb.Docs`).
  Content follows on the canvas, and anything grouped sits in a panel: `surface-1`, a faint
  hairline, 12px radius.
- **A section says what it shows**, in a sentence under its heading, in the words of the person's
  task rather than the record's: "the deployments before the current one, and how each ended", not
  only "Before". A sentence that names a decision (`D-105`) says its consequence first (#758).
  `<.section>` takes the sentence as a required slot, so a new section cannot leave it out (#760).
- **A button that changes something says what changes**, on it, beside it, or in its confirmation:
  that setting a secret restarts the deployments that use it, that deleting one is refused while a
  deployment uses it, that refusing a promotion is the approver's decision and withdrawing it the
  requester's. A reader learns what will happen before it does, not from the flash after (#758).
- **What belongs to the page sits above its tabs**, once; a tab holds only what is the tab's. A
  second way to the same place, in a tab, is left out (#758).
- **A sentence about a tab sits under the row of tabs**, at the top of what the tab shows. Above
  the tabs are only the path, the title and the actions of the object. The row of tabs then stays
  in one place when a person moves to another tab. Each tab says what it shows in a sentence of its
  own, never a sentence of another tab.
- **A table** sits in a panel. Its column heads are mono uppercase labels in tertiary text, its rows
  are separated by faint hairlines and brighten on hover, and actions sit at the right end of a row.
  A row whose actions differ from row to row, such as a version's, puts them in one menu,
  **Actions**, which opens under its button. A row with no action for the reader has no menu.
- **A list and its forms.** A page that lists things keeps to the list: creating one is a primary
  button at the right of the page's header, which opens the form in the list's place and comes
  back to it once it creates, and changing one is a button at the end of its row (**Edit**, **Set
  its class**), which opens its own form. A form never opens inside a table's row.
- **A page about one thing** (an application, an environment) keeps a section's form apart too: a
  secondary button beside the section's heading opens it in place of the page's content, and the
  page comes back once it is done. Its address says so (`?new`, `?set=…`), so Back and a reload
  keep it, and the page's lists are read again whenever they are shown. A form's address opened by
  someone it is not offered to, and a form whose right went before it was sent, go back to the
  page's own address (#688, #699).
- **A decision is made on the page of what is decided**, at an address of its own, never below a
  list: a list links each row's page, and asking for something lands on its page (#764).
- **Decisions side by side** (approve, refuse, withdraw) are buttons in one row. One that needs
  a reason opens a form for it in place of the row, with the reason labelled above the action and
  **Cancel** beside it. Its address says so, as a section's form does.
- **A long list in a table's cell** folds by its groups: a role shows its label, its name and
  how many capabilities it grants, and opens (`<details>`) to list them.
- **A form in a row with its action**, such as a filter and its button, levels the button with its
  `<.input>` fields: the form is `class="form-row"` (`assets/css/app.css`). It tells a refusal in a
  flash, a notice, or a line under the whole row (`<.field_errors>` with `basis-full`), not under
  a field, since an error under a field would lift the button with it. The field that the refusal
  is about gets its error border. A form that needs errors at each of several fields stacks its
  fields and puts the action below them.
- **A button that removes something for good** (an environment, a template, a secret, a trust) is
  `variant="danger"`: a secondary button in the error colour, as signing out is in the account
  menu. One that only undoes a binding, which can be bound again, stays secondary.
- **A choice that belongs to one of several actions is made with its button.** On the log-in page,
  which offers several ways in, the password and the passkey each ask whether the person stays
  signed in with two buttons: a primary one that stays and a secondary one, "only this time". A
  checkbox apart from its button read there as a choice for the whole page (#3084). A form with
  one action, such as the invitation's, keeps a checkbox above its button.
- **Forms** put the label above the field and the action below it. A field is `surface-2` with a
  soft hairline; focus turns the hairline lime and adds the ring.
- **Density.** 13–14px for interface text, 28px of page padding, 24px between blocks.

## The console's layout

The console is organised around its objects
([D-223](adr/0223-the-console-is-organised-around-its-objects-a-menu-of-4-links-and-one-row-of-tabs-for-each-object.md)).
The plan [console-around-objects.md](plans/console-around-objects.md) moves the pages
to this layout one object at a time. On a page that has moved, these rules replace the patterns
above where the two differ. They differ on 2 patterns: the form in the place of a list, and the
form of a section in the place of a page.
[console-map.md](console-map.md) gives the place of each page, action and section.

### The menu and the objects

- **The menu has at most 4 links**: Home, Applications, People and Installation. A link shows
  when its page lets the person in. Installation shows when the person may open one of its tabs,
  and each tab shows by the capability of its page. A tab or a card that takes parts from several
  pages of today shows each part only to a person whom that part's page lets in. On a phone, the
  menu opens under one button.
- **The account box** at the bottom of the menu opens the account, and its menu holds "Sign out".
  The account holds each setting of a person. The theme is a row of Account › Profile, not a
  page of the system.
- **An object has a frame.** The path is above its title, the actions of the object are at the
  right, and one row of tabs is under it. The application, the installation and the account are
  objects. `<.object_header>` and `<.object_tabs>` from `ehos_design` draw the frame.
- **A level under a tab shows inside its tab**, with its own address, such as one environment of
  an application. A row of a list opens it. The header and the tabs of its object stay as they
  are on the tab's list, and the tab it is under is active. Under the tabs, one line holds a link
  back to the page above, the level's name, and the level's actions. Where the level has
  siblings, its name is a switcher to them. The switcher lists the siblings the reader may see,
  in sections, production first, each row with its state where the page has one, and ends with a
  row to the full list. The level's sentence follows the line. An action that leaves the level,
  such as one that opens another tab, says where it goes. The browser's title names the level
  and its object, such as "production · books".
- **One row of tabs.** Never a second row of tabs, and never a tab "N more".

### Lists

- **A card only for a fixed count.** A thing whose count cannot grow, such as the 3 status panels
  of the installation, may be a card. Anything that can grow is a row in a table.
- **A list is a table card** (`<.table_card>`). Its head holds the title, one sentence and the
  actions. Its body holds the table, and its foot holds a link.
- **The head of a table card keeps the sentence wide.** The title and the sentence take the space
  at the left, and the actions stay at the right, on the line of the title. In a card narrower than
  56rem, a search field takes a line of its own under the sentence, so that the sentence keeps
  about 40 characters on a line. In a card narrower than 28rem, as on a phone, the actions take a
  line of their own under the sentence too.
- **An overview shows 5 rows.** Home shows the first 5 rows, and "Show all (N)" in the foot of the
  card, with no search. A tab shows the full list.
- **The overview of an object is a summary.** It says the state of the object and what waits for a
  person. Each card leads to the tab that holds the whole of it. It repeats no list of another
  tab. The overview of an application shows what runs in production, what waits for a decision,
  and each ephemeral environment in one line.
- **A row opens its object.** When a row of a list stands for something with a page of its own,
  such as a person, a promotion or an environment, a click or a tap anywhere on the row opens it.
  A chevron at the right of the row shows that it opens. The row has no "Open" or "Review" link,
  and its name is not a link of its own. A button in the row, such as "Remove", still does its own
  action. `<.table row_link={…} row_label={…}>` draws such a row: the label is the name a
  screen reader gives the row's link, and it tells the row from the others.
- **A search only past 8 rows.** A list gets a search field in the head of its card only when it has
  more than 8 rows. There is no filter bar above a table. A column, such as "Role", takes the place
  of groups of rows. A list that is read only on request, such as the logs, has its filters in the
  form band of its card, under the head.
- **A form to add a row opens from the head of its table card**, under the head and above the
  table. The list stays on the page, and the form does not take its place.
- **Each list says why it is empty**, in one sentence: what would be here, and how an item gets
  here. Where the reader can act, the button that starts it follows the sentence.

### Reviews and states

- **A review shows only what changes.** The details of a promotion list each change as before and
  after, and end with one sentence that names what does not change.
- **A card keeps each state it has today.** The rebuild keeps each state, notice and sentence that
  the code of a card shows, and puts it in one of these places:
  - A notice that holds for the whole card goes under the head of the card. Examples: the store is
    full, the values are not known, the database is outside the installation, four eyes are off.
  - A state is a badge in the column "State". What the state means shows on hover. What to do goes
    on the second line of the row.
  - What a row says about itself goes on the second line of the row. Examples: who gave it, until
    when, why, from which environment template.
  - A list with nothing in it says why, in one sentence.

  The column "States" of the sections table in [console-map.md](console-map.md) lists them for each
  section.
- **One thing reads the same on every page.** One component draws a thing wherever it shows,
  filtered to what the reader may see. Examples: the queue of events, on the environment of an
  application and on a shared environment; the row of a role binding, on a person and in the
  account. A count says only what the reader may see.

### Code

- **One LiveView for each object, and one module for each tab**, as `EhosWeb.ApplicationLive.Builds`
  is a tab of `EhosWeb.ApplicationLive`. The LiveView reads the object, checks access and moves
  between tabs. The module of a tab draws the tab and holds its events.
- **A page with an address of its own stays a LiveView**, such as the page of a promotion. It has the
  same frame as its object, and reads the object through the same `on_mount` hook.
- **Each section has an id and a row.** A section is a `<.section>`, a `<.table_card>` or a
  `<section>` with an id.
  `test/ehos_web/console_map_test.exs` fails on a section, an event or a `live` route that has no row
  in [console-map.md](console-map.md).

## Email

Mail programs ignore custom properties, external stylesheets, Tailwind and web fonts, and Outlook
for Windows lays out with Word's engine. So the design system's mail layout, `ehos_design`'s
`EhosDesign.Mail`, is written in HEEx as tables, with a stylesheet made from the tokens' values,
not `var(…)`, which `premailex` writes into each element's `style` before the message is sent. EHOS
renders its messages in it, and so can an application that mails through EHOS
([D-122](adr/0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)).
The rules above hold, with these for mail:

- **One layout.** Every message is rendered by `EhosDesign.Mail`, through `Ehos.Mailer.Message`:
  the brand as text ("EHOS") with the installation's name in a mono label beside it, one panel on
  the canvas, a mono label, a heading, and the body as blocks: paragraphs, one lime button with the
  link written out under it, and, after a hairline, what the reader must know of the link; then a
  footer saying who sent it. A new message is new words and blocks for this layout, not new
  markup; a block it lacks is added to the package.
- **Light theme only.** `canvas`, `surface-3` for the panel, `border-soft` as a solid colour (laid
  over the canvas for the panel's border, over the panel for the divider inside it),
  `text-primary`, `-secondary` and `-tertiary`, `accent-ink` for the written-out link, and `lime`
  with `on-accent` for the button. Mail programs that darken messages do it themselves.
- **No remote content.** No image, font, stylesheet or tracking pixel; the wordmark is text. The
  only link the HTML makes is the message's own, and tests here and in the package hold that; the console's address in
  the footer, and the sign-in page an invitation names, are written as text.
- **Every message has a plain-text part** with the same words and the same link, rendered from the
  same data as the HTML; only the small label, the preview line and the hint above the written-out
  link are the HTML's alone.
- **Borders stay separate.** A table whose borders collapse draws a cell's border square around its
  rounded background, so the panel's table keeps `border-collapse: separate`.
- **Values are escaped.** HEEx escapes every value the layout is given, so a name or an address
  shows as text. Only the stylesheet, made from the tokens, is written as it is.
- **Tables, not boxes.** Outlook for Windows ignores `max-width`, margins on many elements and
  padding on links, so the layout is nested tables with `bgcolor` beside `background-color`, and a
  fixed width inside Outlook's conditional comments. A change to the layout is looked at in a real
  inbox, not only in the development mailbox.
- **The brand's families come first in the stacks.** Albert Sans and JetBrains Mono are named first,
  as the tokens give them, and shown only where the reader has them installed; the system font next
  in the stack stands in for them elsewhere. The weights stay 400 and 500.
- **The words are whole sentences** that read the same with and without the button, one function
  per message in `Ehos.Accounts.PersonNotifier`, so a translation can take them over. They are
  English for now.

To see a message, send it in development and open `/dev/mailbox`.

## Changing the design system

Nothing of the design system is edited here. The tokens are refreshed from Claude Design in
ehos-tools, by a maintainer who has access, with that repository's `sync-design-system` skill, and
the layer for Tailwind and daisyUI is changed there in a pull request; either reaches the console
as a new release of `ehos_design`. If the console needs a token changed, say so in an issue: a
maintainer takes it to the design system, and it arrives with the next refresh.

To move the console to a new release, change the `ref:` of `ehos_design` in `mix.exs` to the commit
its tag `ehos_design-vX.Y.Z` points to, and the version requirement with it, then run
`mix deps.get`. The mail follows the release's tokens too. Read the package's changelog for
removed or renamed tokens, and look at the console in both themes and at a message in the
development mailbox, `/dev/mailbox`.

The browser icon of the console is the EmpoweredHouse icon. It comes from `ehos_design`, as the
fonts do, and the root layout links its three files
([D-157](adr/0157-the-empoweredhouse-icon-is-in-ehos-design-and-the-console-and-generated-applications-show-it-as-their-browser-icon.md)).
The other marks are still open: whether they may be committed is for the founders, so the console
shows its name as text.
