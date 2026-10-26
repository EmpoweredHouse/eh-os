---
status: accepted
date: 2026-10-19
decision-makers: [Emil]
consulted: [D-36, D-72, "#663"]
---

# D-122 · EHOS's mail is written in HEEx, inlined by premailex, styled from `ehos_design`'s tokens, and sent with a plain-text part

*Amended on 26 October 2026 ([ehos-tools#488](https://github.com/EmpoweredHouse/ehos-tools/issues/488)):*
the layout lives in `ehos_design` as `EhosDesign.Mail`, from release 0.4.0
([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)), so an application
that mails through EHOS (D-140) renders in it too. A message's body is a list of blocks given as
data (`:paragraph`, `:rows`, `:action`, `:notice`), from which the package renders both parts, so
they cannot say different things. The package reads its own tokens when it compiles: the copy in
`priv/mail/` and the test that held it equal are gone, and a raised `ehos_design` changes EHOS's
mail with the console, which is read for both. `Ehos.Mailer.Message` builds the Swoosh email
around the package's two parts, and `Ehos.Accounts.PersonNotifier` gives `brand: "EHOS"` and the
installation as its `context`. What follows is read with this.

## Context and problem statement

An installation mails a person three things: an invitation, a sign-in link, and a link that
confirms a new address ([D-35](0035-people-join-by-invitation.md),
[D-36](0036-mail-over-verified-smtp.md)). Each was the plain text `phx.gen.auth` generated: a rule
of `=` signs, "Hi" and the address, a bare link, and a subject such as "Confirmation instructions"
that names neither EHOS nor the installation. Mail was turned on for the installations taxvision and
rehmed on 19 October 2026, through Google Workspace's relay as `no-reply@empowered.house`, and the
messages reached the inbox looking like phishing.

A designed message needs HTML, and HTML mail is its own medium. Mail programs ignore custom
properties, external stylesheets and web fonts, strip `<style>` blocks or parts of them (Gmail
keeps only some, Outlook for Windows renders with Word's engine), and lay out reliably only with
nested tables and inline styles. The console's look comes from `ehos_design`'s tokens
([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)) as custom
properties and Tailwind utilities, none of which reach a mail program. So the question is how EHOS
writes markup that survives those programs, and how the tokens get into it.

## Decision drivers

1. The message reads well in the programs people use: Gmail on the web and on phones, Apple Mail,
   Outlook, including Outlook for Windows.
2. A standard, community-proven library rather than code of our own (AGENTS.md, CONTRIBUTING.md
   "Code"), and nothing native that runs in EHOS's VM or is fetched when EHOS compiles.
3. The look comes from `ehos_design`'s tokens and cannot drift from them unnoticed.
4. Every message has a plain-text part with the same words and the same link, for programs that
   show no HTML and for people who prefer text.
5. Nothing in the message reaches another server when it is opened: no remote images, fonts or
   stylesheets, and no tracking.
6. Values a person supplies (a name, an address, the installation's name) cannot change the
   markup.
7. The words can be handed to Gettext later without restructuring the templates.

## Considered options

1. **HEEx with `premailex`**: the HTML written by hand as table markup in a HEEx function component,
   a `<style>` block of token values, and `premailex` (1.0) moving that block into inline `style`
   attributes, reading the HTML with Floki (0.38), which is plain Elixir.
2. **MJML, rendered by mrml**: the hex package `mjml` (6.0, NIF bindings to the Rust MJML
   implementation `mrml`, precompiled through `rustler_precompiled`).
3. **Plain text only**, with better words.

`phoenix_swoosh` was weighed beside `premailex` and left out: it renders Phoenix view templates into
a Swoosh email, and a HEEx function component renders to a string through `Phoenix.HTML.Safe`
without it.

## Decision outcome

Chosen option: **"HEEx with `premailex`"**, because it keeps the mail in Elixir and HEEx, which
EHOS's console is already written in and which escapes every value by itself, with no native code
and nothing fetched when EHOS compiles. Emil chose it over MJML on 19 October 2026, under #663,
after weighing MJML's native code and its download from GitHub, and accepted this record the same
day; MJML was the assistant's first proposal.

- One layout, `Ehos.Mailer.Message`, wraps every message: a header with the wordmark as text and the
  installation's name, a panel with a heading, paragraphs, one lime button and the link written out
  under it, a notice about the link, and a footer. It is tables, with `bgcolor` beside
  `background-color` and a fixed width for Outlook in its conditional comments.
- Its stylesheet is made from the tokens when EHOS compiles, and `premailex` writes each rule into
  the elements it selects, so a program that drops `<style>` keeps the look; the narrow screen's
  rules stay in `<style>` for the programs that read it. `premailex` is told to read only `<style>`,
  so it never fetches a `<link>`, and to parse with Floki, so the tests and production use the
  same parser.
- Each message's words are data handed to the layout, one place per message
  (`Ehos.Accounts.PersonNotifier`), in whole sentences that read the same with and without the
  button, so a `gettext` call can replace each literal later. The same data renders the text part,
  so the two parts say the same thing; only the small label above the heading, the preview line
  and the line offering the link written out under the button are the HTML's alone.
- The tokens come from a copy of `ehos_design`'s `priv/css/colors_and_type.css` in
  `priv/mail/`, resolved when EHOS compiles (`Ehos.Mailer.Stylesheet`, `Ehos.Mailer.Theme`), so a
  stylesheet it cannot read fails the build rather than a message: the light theme's colours, the
  brand's lime and its ink, the type stacks, sizes and tracking, the radii. The translucent
  hairline becomes two solid colours, which Outlook needs: the panel's border laid over the
  canvas, and the divider inside the panel laid over its surface. A test holds the copy equal to
  the package's file, as the chart's copy for the page shown when EHOS is unavailable is held. EHOS
  could read the package's file from its dependencies instead; the copy is kept so that a raised
  `ehos_design` changes the mail only when someone replaces the copy, and so looks at a message
  again. The light theme only: mail programs that darken messages do so themselves.
- Every message is multipart: `html_body` and `text_body` through Swoosh, sent by `Ehos.Mailer`
  as D-36 says.

### Consequences

- Good, because everything that renders a message is Elixir: a failure is an ordinary exception
  in one process, and the build fetches nothing beyond Hex.
- Good, because HEEx escapes every value, so a person's name or address shows as text. Floki,
  which reads the HTML for `premailex` and writes it out again, keeps it escaped as long as its
  `encode_raw_html` setting keeps its default; a test of a value with markup in it fails
  otherwise.
- Good, because the look is the design system's, and a raised `ehos_design` that changes a token
  fails a test until the mail's copy is replaced, as it already does for the chart.
- Good, because a message opened offline is complete, and opening it tells nobody anything.
- Bad, because the markup that survives Outlook and Gmail is ours to write and keep: nested tables,
  `bgcolor`, Outlook's conditional width, the button's padding. Nothing in EHOS tests how a mail
  program renders it. Mitigation: the layout is one column with one button, the oldest and best
  understood shape of HTML mail, and it is checked by eye in the development mailbox and in a real
  inbox when it changes.
- Bad, because two dependencies are added, `premailex` and Floki. Both are pure Elixir, maintained
  and widely used.
- Bad, because the copy of the tokens is one more file to replace when `ehos_design` is raised;
  the failing test says which, and a file the reader cannot resolve fails compilation.
- Neutral: the mail does not use the brand's fonts. Albert Sans and JetBrains Mono are named first
  in the stacks the tokens give, so a reader who has them installed sees them, and everyone else
  gets the system font the stack names next.

### Confirmation

- `test/ehos/accounts/person_notifier_test.exs`: each of the three messages has an HTML part and
  a text part, each carrying the link and the installation's name; the text part never mentions
  the button; the stated lifetimes are `Ehos.Accounts.PersonToken`'s; an inviter's name with
  markup in it shows as text.
- `test/ehos/mailer/message_test.exs`: an email carries the layout's two parts, and each of
  EHOS's three messages links only to its own link and names no image, stylesheet or script.
- Since the amendment, the layout's own properties are held by `ehos_design`'s tests
  ([ehos-tools](https://github.com/EmpoweredHouse/ehos-tools/tree/ehos_design-v0.4.1/packages/ehos_design/test/ehos_design)):
  `mail_test.exs`, every block in both parts, nothing but an action's link named, the stylesheet
  inlined with the narrow screen's rules left in `<style>`, Outlook's conditional width kept, every
  value escaped; `mail/theme_test.exs`, the tokens the light theme's and safe in a stylesheet, and
  a stylesheet missing what the mail uses refused; `mail/floki_config_test.exs`, values escaped
  whatever a host configures for Floki. They replace `theme_test.exs`, which held the copy.
- Reviewed by eye in the development mailbox, `/dev/mailbox`.

## Pros and cons of the options

### HEEx with `premailex`

- Good, because it is pure Elixir, and HEEx escapes values by itself.
- Good, because `premailex` is maintained (1.0.1 in September 2026) and widely used (about 26
  million downloads), and Floki too (0.38.4 in June 2026, about 54 million).
- Bad, because the markup mail programs need is ours, as above.

### MJML, rendered by mrml

- Good, because MJML is the most widely used markup language for responsive mail, and its output
  is tested by its maintainers across the mail programs of driver 1.
- Bad, because the HTML comes from native code: a precompiled NIF runs in EHOS's VM, and a hard
  fault in it takes the node down rather than one process.
- Bad, because `rustler_precompiled` downloads the NIF from the package's GitHub releases when EHOS
  compiles, in CI and in the image's build; the package's checksums refuse a changed file, but
  the build depends on GitHub and on the author's build of the binary.
- Bad, because escaping is ours: EEx does not escape.

### Plain text only

- Good, because it adds nothing and every program shows it.
- Bad, because a message that names nothing EHOS's readers recognise and shows a long bare link is
  what drew the complaint, and better words alone do not give it a button, the installation's
  look or a clear warning.

## More information

Decided under #663.

- [premailex](https://github.com/danschultzer/premailex), [Floki](https://github.com/philss/floki).
- Which language a message is in, and a company's own look for its sign-in pages and mail, are
  open on #665.
- Revisit if messages grow beyond one column, or if a mail program people use renders the layout
  badly; MJML is then the option to weigh again.
