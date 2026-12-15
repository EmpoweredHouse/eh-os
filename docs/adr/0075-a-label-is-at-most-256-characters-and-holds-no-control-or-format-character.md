---
status: accepted
date: 2026-10-05
decision-makers: [Emil Wojtaszek]
consulted: []
---

# D-75 · A manifest's label is at most 256 characters and holds no control or format character

*Amended by [D-220](0220-a-label-also-refuses-a-character-a-font-may-draw-as-nothing-but-the-emoji-selector.md) (accepted, 8 December 2026):* a label also refuses a character that Unicode says a font may draw as nothing, such as a variation selector, but one U+FE0F right after a character that is not a space; an unassigned code point stays accepted outside the ranges Unicode keeps for such characters.

## Context and problem statement

A capability's `label` is "what a person reads before binding a role that holds it", and a role's
is what they read when they bind it ([docs/manifest.md](../manifest.md)). Until #177 the console
showed neither. Since then a label is the main text wherever a role is reviewed, bound or carried:
the application's page, the activation review, the deploy preview, the bindings page and an issued
credential. The name stays beside it, small.

The manifest requires a label and bounds nothing else about it ([D-32](0032-application-manifest.md),
[D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md)): only the document's 1 MiB
limit stands. The security review of #177 found two ways that text can now work against the person
reading it (#182):

- a registrant can give labels of hundreds of kilobytes, which every administrator's bindings page
  then carries, and holds in its LiveView for as long as it is open;
- a bidirectional override or a zero-width character can make a label read as something else: in
  "name: *old* becomes *new*", an override in the old label can reorder how the new one reads, and
  a capability that deletes records can be made to look like one that lists them.

HEEx escapes every label, so neither is an injection. Both are about what a person believes they
grant.

## Decision drivers

- What a person reads before granting authority is what the manifest says, shown as it says it.
- A label stays free text in the process owner's language: diacritics, a descriptive phrase, an
  emoji.
- A bound refuses documents today's EHOS accepts, so it is stated in the contract and checked in one
  place.

## Considered options

1. At most 256 characters, and no character of the Unicode categories Cc (control) or Cf (format)
2. At most 128 characters, and no Cc or Cf
3. No Cc or Cf, and no length bound beyond the document's

## Decision outcome

Chosen option: **"At most 256 characters, and no Cc or Cf"**, chosen by the user on 5 October 2026,
and made complete by the reviews of this change: a bound in bytes as well, and the separators and
private-use code points refused with Cc and Cf. It closes both findings and keeps room for a label
that describes rather than names. The
longest label in our own manifests and fixtures is 35 characters, and 256 is also the number the
manifest keeps for a refusal's messages (there in code points).

A label is counted in grapheme clusters, as Elixir's `String.length/1` counts, so a character a
person sees counts once. One such character can be built of any number of combining marks, so a
label is also at most 2048 bytes: eight for each of 256 characters. A flag or an emoji with a skin
tone is eight bytes; Devanagari runs at about five per character; Latin, Cyrillic and Polish at one
or two. Text built mostly of longer sequences reaches the bytes bound before 256 characters, and is
told so.

The refused characters, found by the reviews of this change to need more than Cc and Cf:

- Cc, the C0 and C1 controls, line breaks and tabs included;
- Cf: the bidirectional marks, embeddings, overrides and isolates (U+200E, U+200F, U+202A–U+202E,
  U+2066–U+2069), the zero-width space, joiner and non-joiner, the soft hyphen, the byte-order mark
  and the tag characters;
- Zl and Zp, the line and paragraph separators (U+2028, U+2029), so a label is one line wherever it
  is read, not only in HTML;
- Co, private-use code points, which draw as whatever a font makes of them.

Unassigned code points (Cn) are not refused: the runtime's regular expressions classify them by
their own Unicode version, older than Elixir's, so a newly assigned emoji would be refused until
Erlang/OTP caught up, and whether a manifest is accepted would change with an upgrade.

The console isolates each label in `<bdi>`, so right-to-left letters, which the rule must allow,
do not reorder the text around them.

The bound applies to `ehos.manifest/v1` and `/v2`, to capabilities and to roles. It is checked where
every other rule of the document is, in `Ehos.Applications.Manifest`, with a reason naming the
field.

### Consequences

- Good, because a label can no longer reorder or hide the text around it, and no page carries more
  than 2048 bytes of it per capability or role.
- Good, because the rule is the document's, so the API, the console's checking page and a deployment
  refuse alike, before anything is stored.
- Bad, because a manifest EHOS accepts today can be refused tomorrow. Versions already stored stay as
  they are, in force or not, with their digests; only a document submitted again is checked. We
  know of no manifest affected.
- Bad, because the zero-width joiner and the tag characters are Cf, so an emoji joined from several
  (a family, a profession) and the flags of England, Scotland and Wales are refused. A single emoji,
  one with a skin tone, a keycap and a national flag are not. A label is read before granting
  authority, and we accept that loss.
- Neutral: letters that look alike in two scripts (a Cyrillic "і" for a Latin "i") and letters that
  draw blank (a Hangul filler) still pass. The registrant writes both the label and what the
  capability does, so a look-alike gains nothing over a label that simply lies; the name beside it
  is the record.
- Neutral: `eh-os-contract`, which writes manifests from an application's code, should refuse the
  same labels before EHOS does. Until it does, EHOS's refusal names the field.

### Confirmation

`test/ehos/applications/manifest_test.exs` and `test/ehos/applications/manifest_v2_test.exs`:

- a label of 256 characters is accepted and one of 257 refused, for a capability and a role, in v1
  and v2; 256 characters of two code points each, and 256 emoji with a skin tone, are accepted, and
  one character of 1100 combining marks is refused for its bytes;
- a label holding a bidirectional override, a zero-width space, a line break, a line separator or a
  private-use code point is refused, with a reason naming its path.

Either fails if the bound is removed.

## Pros and cons of the options

### At most 256 characters, and no Cc or Cf

- Good, because it closes both findings.
- Good, because 256 leaves room for a sentence, and matches a bound the manifest already keeps.
- Bad, because a label longer than 256 characters, if anyone writes one, is refused.

### At most 128 characters, and no Cc or Cf

- Good, because a label is meant to be a short name for an action, and the pages stay tighter.
- Bad, because it refuses descriptive labels a process owner may reasonably write, for little gain
  over 256.

### No Cc or Cf, and no length bound beyond the document's

- Good, because it refuses nothing anyone writes in practice.
- Bad, because it leaves the first finding open: a page carrying hundreds of kilobytes of labels.

## More information

The findings are in #182, from the security review of #177's change. Revisit if a process owner needs
a label longer than 256 characters, or a joined emoji, for a reason a reviewer can accept.
