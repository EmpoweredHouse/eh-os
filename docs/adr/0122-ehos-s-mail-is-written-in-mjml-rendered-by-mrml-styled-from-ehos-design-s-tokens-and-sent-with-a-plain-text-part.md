---
status: proposed
date: 2026-10-19
decision-makers: []
consulted: [D-36, D-72, "#663"]
---

# D-122 · EHOS's mail is written in MJML, rendered by mrml, styled from `ehos_design`'s tokens, and sent with a plain-text part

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
2. A standard, community-proven library rather than hand-written workarounds for mail programs
   (AGENTS.md, CONTRIBUTING.md "Code").
3. The look comes from `ehos_design`'s tokens and cannot drift from them unnoticed.
4. Every message has a plain-text part with the same words and the same link, for programs that
   show no HTML and for people who prefer text.
5. Nothing in the message reaches another server when it is opened: no remote images, fonts or
   stylesheets, and no tracking.
6. Values a person supplies (a name, an address, the installation's name) cannot change the
   markup.
7. The words can be handed to Gettext later without restructuring the templates.

## Considered options

1. **MJML, rendered by mrml**: the hex package `mjml` (6.0, NIF bindings to the Rust MJML
   implementation `mrml`, precompiled through `rustler_precompiled`).
2. **`phoenix_swoosh` with `premailex`**: the HTML written by hand as table markup in HEEx
   templates, a `<style>` block of token values, and `premailex` (1.0) moving that block into
   inline `style` attributes.
3. **Plain text only**, with better words.

## Decision outcome

Chosen option: **"MJML, rendered by mrml"**, because it is the established markup for responsive
mail, and the table layouts, Outlook conditional comments and mobile breakpoints that drivers 1
and 2 ask for come from the library instead of from us. Proposed by the assistant under #663; it
waits for Emil.

- One MJML layout, `Ehos.Mailer.Message`, wraps every message: a header with the wordmark as text
  and the installation's name, a card with a heading, paragraphs, one lime button and the link
  written out under it, a notice about the link, and a footer. Its MJML is built from EEx with
  every value HTML-escaped, then rendered by `Mjml.to_html/2` with no default fonts, so the output
  names no other origin.
- Each message's words are data handed to the layout, one place per message
  (`Ehos.Accounts.PersonNotifier`), in whole sentences that read the same with and without the
  button, so a `gettext` call can replace each literal later. The same data renders the text part,
  so the two parts say the same thing; only the line offering the link written out under the
  button is the HTML's alone.
- A message mrml cannot render, as one with a control character in a value, is an error the
  caller sees and the log records, as a relay's refusal is (D-36), not a crash.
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

- Good, because the layout techniques mail programs need are MJML's, kept current by its
  maintainers, and EHOS's templates say what a message is, not how Outlook must be tricked.
- Good, because the look is the design system's and a raised `ehos_design` that changes a token
  fails a test until the mail's copy is replaced, as it already does for the chart.
- Good, because a message opened offline is complete, and opening it tells nobody anything.
- Bad, because the HTML comes from native code. A precompiled NIF runs in EHOS's VM, and a crash
  in it would take the node down. Mitigation: mrml is Rust, and what it cannot render it returns
  as `{:error, message}`, which the notifier logs and returns; the input is EHOS's own layout with
  escaped values, not a person's markup.
- Bad, because `rustler_precompiled` downloads the NIF from the package's GitHub releases when
  EHOS compiles. Mitigation: the package carries the SHA-256 of every artefact and refuses one
  that differs; the image's targets, `x86_64-unknown-linux-gnu` and `aarch64-unknown-linux-gnu`
  ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)),
  and the developers' `aarch64-apple-darwin` are among those it publishes.
- Bad, because mrml reimplements MJML and may lag the JavaScript original. What EHOS uses (a
  section, a column, text, a button, a divider) is MJML's oldest core.
- Bad, because the copy of the tokens is one more file to replace when `ehos_design` is raised;
  the failing test says which, and a file the reader cannot resolve fails compilation.
- Bad, because the NIF is downloaded from GitHub whenever EHOS compiles without it, in CI and in
  the image's build. `lazy_html`'s NIF is fetched the same way for the tests already, and CI runs
  on GitHub.
- Neutral: the mail does not use the brand's fonts. Albert Sans and JetBrains Mono are named first
  in the stacks the tokens give, so a reader who has them installed sees them, and everyone else
  gets the system font the stack names next.

### Confirmation

- `test/ehos/accounts/person_notifier_test.exs`: each of the three messages has an HTML part and
  a text part, each carrying the link and the installation's name; the text part never mentions
  the button; the stated lifetimes are `Ehos.Accounts.PersonToken`'s; an inviter's name with
  markup in it shows as text; a message that cannot be rendered is logged and not sent.
- `test/ehos/mailer/message_test.exs`: the layout puts every line in both parts; the HTML links
  only to the message's link and names no image, stylesheet or other origin; it uses the light
  theme's tokens inline; any value with markup in it is escaped.
- `test/ehos/mailer/theme_test.exs`: the mail's copy of the tokens is `ehos_design`'s file, the
  values the layout uses are the light theme's, and a stylesheet missing what the mail uses is
  refused.
- Reviewed by eye in the development mailbox, `/dev/mailbox`.

## Pros and cons of the options

### MJML, rendered by mrml

- Good, because MJML is the most widely used markup language for responsive mail, and its output
  is tested by its maintainers across the mail programs of driver 1.
- Good, because the attributes it is given become inline styles, so no separate inliner is needed.
- Good, because it is maintained (6.0.0 in May 2026) and used (over 1.6 million downloads).
- Bad, because it is native code fetched at compile time, as above.
- Bad, because escaping is ours: EEx does not escape, so the layout escapes every value it is given.

### `phoenix_swoosh` with `premailex`

- Good, because it is pure Elixir, and HEEx escapes values by itself.
- Good, because `premailex` is maintained (1.0.1 in September 2026) and widely used (about 26
  million downloads, many of them through other libraries).
- Bad, because the markup that survives Outlook and Gmail is ours to write and keep: nested
  tables, `bgcolor` beside `background-color`, conditional comments for Outlook's button, a mobile
  breakpoint. Nothing in EHOS could test that it renders.
- Bad, because it adds two dependencies, and an HTML parser (`premailex` needs `floki`,
  `lazy_html` or `meeseeks` at run time; EHOS has `lazy_html` only in tests).

### Plain text only

- Good, because it adds nothing and every program shows it.
- Bad, because a message that names nothing EHOS's readers recognise and shows a long bare link is
  what drew the complaint, and better words alone do not give it a button, the installation's
  look or a clear warning.

## More information

Decided under #663.

- [MJML's documentation](https://documentation.mjml.io/), [mrml](https://github.com/jdrouet/mrml),
  [the `mjml` package](https://github.com/adoptoposs/mjml_nif).
- Which language a message is in, per installation or per person, is open on #663.
- Revisit if mrml stops being maintained, if a precompiled target EHOS's image needs is dropped, or
  if messages grow beyond one column.
