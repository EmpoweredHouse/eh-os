---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [docs/architecture/glossary.md; the audits recorded on #519]
---

# D-109 · The person who runs an installation is its installation administrator, and "operator" names only EHOS's role

Amends [D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)
and [D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
in their words, not their decisions.

## Context and problem statement

"Operator" has two meanings in EHOS's documents:

- **EHOS's role** that turns EHOS's cluster objects into the cluster's own ([D-26](0026-one-image-two-roles.md)).
- **The person** who makes an installation's server and installs and upgrades EHOS. D-79 and D-87 use the word this way: "the operator's workstation", "the tool the operator runs".

The glossary already chose. The person is the **installation administrator**. The operator is never a person, and `ehos.platform_operator` is a role a person is bound, called "the platform operator role".

The glossary noted that D-79 and D-87 still say otherwise. The audits on #519 found the person-meaning spreading into ARCHITECTURE.md ("`ehosctl` is also the operator's tool"). A reader of a diagram labelled "Operator" could not tell which one it meant.

## Decision drivers

1. One word, one meaning: the console, `ehosctl`, the pages and the diagrams print the glossary's words ([D-106](0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
2. An accepted record is not rewritten; what it decided stands.

## Considered options

1. **The glossary wins**: "operator" is EHOS's role only, and the person is the installation administrator. D-79 and D-87 are read with that word.
2. **The records win**: "operator" also names the person, and the role is always written "the operator role".

## Decision outcome

Chosen option: **"The glossary wins"**, the direction the user chose on #519. The role is what the code, the chart, the diagrams and most records already call the operator. The person already has a name in the glossary that nothing else uses.

- Wherever D-79 and D-87 say "operator" for a person, read **installation administrator**. Their decisions do not change.
- New documents, pages, the console and `ehosctl` say "installation administrator" for the person. The governance plane, the operator, and the platform operator role keep their names.
- D-79 and D-87 each get one line under their title that points here. Nothing else in them is edited.

### Consequences

- Good, because a diagram or a page that says "Operator" means one thing.
- Bad, because D-79 and D-87 still read "operator" for the person, and a reader has to follow the line under their titles. Accepted, so that records are not rewritten.
- Neutral: D-87's title keeps "the developer and the operator", for the same reason.

### Confirmation

- `docs/architecture/glossary.md` defines "Operator" and "Installation administrator" as above.
- `mix ehos.gen.diagrams --check` refuses a diagram whose part name is not a glossary word.
- The concept pages written in steps 3 to 8 of [the plan](../plans/architecture-documentation.md) use "installation administrator" for the person. Their review checks this.

## More information

The direction was chosen by the user under #519 on 16 October 2026. The record was written under #528 and accepted by the user on #529 the same day.
