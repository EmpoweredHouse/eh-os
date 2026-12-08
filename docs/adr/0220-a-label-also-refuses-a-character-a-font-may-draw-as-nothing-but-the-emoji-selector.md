---
status: proposed
date: 2026-12-08
decision-makers: [Emil Wojtaszek]
consulted: []
---

# D-220 · A label also refuses a character a font may draw as nothing, but the emoji selector

## Context and problem statement

[D-75](0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md) holds a
label to one line of at most 256 characters, with no character of the Unicode categories Cc, Cf,
Zl, Zp or Co. [D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)
holds a person's name to the same rule, and an assistant document's labels, field titles and enum
members are checked with it too
([D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)).

Those categories leave out characters Unicode calls *default ignorable*, which a font may draw as
nothing, but which are in no refused category: the variation selectors U+FE00–U+FE0F and
U+E0100–U+E01EF, the combining grapheme joiner U+034F, the Mongolian and Khmer selectors, and the
Hangul fillers U+3164 and U+FFA0. The 256 variation selectors can carry any bytes after one visible
character, one byte per selector. A person who approves a promotion reads the label and sees less
than it holds, while the model of an assistant reads all of it (#2240).

The review of #2153, which refused these characters in an assistant document's guidance and
descriptions, found that labels still allow them.

## Decision drivers

- What a person reads before granting authority, or what an assistant reads under a label, is what
  the text holds.
- Whether a manifest is accepted does not change with an upgrade of Erlang/OTP, as D-75 requires.
- A label stays free text that can hold an emoji.

## Considered options

1. Refuse the default ignorable characters (`\p{DI}`), but U+FE0F
2. Refuse the default ignorable characters, but U+FE0F, and the unassigned code points (`\p{Cn}`)
3. Leave labels as D-75 holds them

## Decision outcome

Chosen option: **"Refuse the default ignorable characters, but U+FE0F"**, chosen by the user on
8 December 2026. It closes the channel that the variation selectors open, and keeps D-75's reason
to accept an unassigned code point: the runtime's regular expressions classify code points by an
older Unicode version than Elixir's, so a newly assigned emoji would be refused until Erlang/OTP
caught up.

U+FE0F stays accepted. It draws the character before it as an emoji, so a person sees what it does,
and it carries no byte that a person does not see, since there is one of it. An assistant
document's guidance accepts it for the same reason.

The rule is `Ehos.Text`'s, so a manifest's labels, a person's name and an assistant document's
labels, field titles and enum members change together.

### Consequences

- Good, because a label, a name or a field's title can no longer carry text that a person does not
  see.
- Bad, because a manifest, an assistant document or a name that EHOS accepts today can be refused
  when it is submitted again. Versions already stored stay as they are. We know of none affected.
- Bad, because a label in an ideographic variant (U+E0100–U+E01EF after a CJK ideograph) is
  refused. The ideograph without its selector is accepted, and draws in the font's default form.
- Neutral: an unassigned code point is still accepted, as D-75 says. Its glyph, where a font has
  none, is a visible box.

### Confirmation

- `test/ehos/applications/manifest_test.exs` and `manifest_v2_test.exs`, "a label holding a control
  or format character is refused": U+FE00, U+E0100, U+034F and U+3164 are refused; "a label in any
  script, with an emoji, its selector or a code point not yet assigned, is kept": U+FE0F after an
  emoji and U+0378 are accepted.
- `test/ehos/assistants/document_test.exs`: an assistant document's label with a variation selector
  is refused.
- `test/ehos/accounts_test.exs`: a person's name with a variation selector is refused.

Each fails if `\p{DI}` is taken out of `Ehos.Text`'s rule.

## Pros and cons of the options

### Refuse the default ignorable characters, but U+FE0F

- Good, because it closes the channel of the variation selectors and of the fillers.
- Good, because what is accepted does not change with the runtime's Unicode version, beyond the
  rare code point that Unicode newly makes default ignorable.
- Bad, because ideographic variants are refused.

### Refuse the default ignorable characters, but U+FE0F, and the unassigned code points

- Good, because a label holds only what Unicode has given a meaning.
- Bad, because a newly assigned emoji is refused until Erlang/OTP catches up, and whether a document
  is accepted changes with an upgrade: what D-75 decided against.

### Leave labels as D-75 holds them

- Good, because nothing that EHOS accepts today is refused.
- Bad, because 256 variation selectors after one letter carry 256 bytes that no reviewer sees.

## More information

Decided under #2240. It amends D-75 and does not replace it. An assistant document's guidance and
descriptions have a stricter rule of their own, which also refuses unassigned code points, in
`Ehos.Assistants.Document` (#2153).

Revisit if a process owner needs an ideographic variant in a label.
