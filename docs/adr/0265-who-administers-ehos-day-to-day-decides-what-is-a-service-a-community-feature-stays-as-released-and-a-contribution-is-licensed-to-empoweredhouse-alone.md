---
status: accepted
date: 2026-12-27
decision-makers: [Emil]
consulted: [D-211, D-212, "the lawyer's answers of 23 December 2026"]
---

# D-265 · Who administers EHOS day to day decides what is a service, a Community feature stays as released, and a contribution is licensed to EmpoweredHouse alone

## In short

A lawyer read how EHOS explains its license, and found three rules that say too much or too little.
A partner with a monthly support contract could think that it needs an agreement, although the
license allows its work. The promise about the free edition had no room for a feature that must go
for a security reason. The contributor agreement also gave each contribution to every user,
outside the limits of the license of EHOS. This decision changes the three rules. A partner needs an
agreement only when it administers EHOS for the client. A free feature stays free as it was
released. A contributor gives rights to EmpoweredHouse alone. The public page then promises what
EmpoweredHouse can keep.

## Context and problem statement

[D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md) asks a lawyer to read the licensing FAQ before it is published. The answers came on
23 December 2026 ([#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622)). They confirm the
reading of ELv2: a managed service depends on what is provided, not on whose servers it runs on.
They also say that what the FAQ permits binds EmpoweredHouse, and that a ban wider than ELv2 cannot
be enforced. So the FAQ has to say exactly what is meant, and D-211 and
[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md) hold three rules that the lawyer corrected.

## Decision drivers

- The FAQ forbids nothing that ELv2 allows.
- A promise to a company that runs CE can be kept for as long as EHOS exists.
- A contribution gives a competitor no way around ELv2.
- A choice that can be widened later is better than one that cannot be taken back.

## Considered options

For the license that a contributor gives, the one question the lawyer left open:

1. A license to EmpoweredHouse alone
2. A license to EmpoweredHouse and to each recipient of its software, as the Apache ICLA has it

## Decision outcome

Chosen option: **"A license to EmpoweredHouse alone"**, because EmpoweredHouse can grant wider rights
later, and cannot take back rights that each recipient already holds.

- **What counts as a service** (amends D-211). One test: who holds the administration of EHOS day to
  day. A promise of the availability of EHOS as a whole, and a standing instruction to keep EHOS
  running, are signs that the provider does, not tests of their own. Paid support is allowed also
  under a contract with a fixed fee or agreed response times, while the client administers EHOS.
  Administrator access for the time of a piece of work changes nothing.
- **What the editions promise** (amends D-212). CE has no *license* limit on a count; a technical
  limit is not one. A feature in a release of CE stays in CE in later releases, as it was in that
  release, and a new capability of it may be an EE feature. EmpoweredHouse may remove a feature from
  all editions for a technical or security reason.
- **What a contributor grants** (amends D-211). The copyright license goes to EmpoweredHouse alone,
  which may sublicense it. If that license ends or has no effect, the contributor waives claims
  against EmpoweredHouse and against whoever received the contribution from it. The patent license
  still reaches the recipients. The laws of the State of Delaware govern the agreement, which names
  no court.

### Consequences

- Good, because a partner can sell a support contract without an agreement, which spreads EHOS.
- Good, because a module that a contributor writes reaches a competitor only under ELv2.
- Good, because a feature with a security problem can go without a broken promise.
- Bad, because a provider can hold the administration in fact and deny it. Mitigation: the two signs,
  and the FAQ asks a provider that is not sure to write first.
- Bad, because the promise about CE is weaker than the one of 15 December 2026: an improvement of a
  CE feature can be paid. Mitigation: nothing was published with the earlier words.
- Bad, because the agreement differs from Apache's, which the lawyer usually recommends for the sake
  of the community. Mitigation: the contributor keeps the copyright and gives EmpoweredHouse the same
  rights either way, and EmpoweredHouse can move to the wider license later.
- Bad, because the choice of Delaware's law can surprise a contributor in Poland, who may still
  invoke Polish law. The lawyer rates that risk as low.

### Confirmation

`docs/licensing.md` and `CLA.md` hold the lawyer's words, compared in the pull request that adds this
record. No test reads a promise: a record that moves a released CE feature to EE contradicts this one
and has to supersede it.

## Pros and cons of the options

### A license to EmpoweredHouse alone

- Good, because each recipient gets the contribution under the license that EmpoweredHouse chose.
- Good, because it can be widened later.
- Bad, because it is less usual than Apache's.

### A license to EmpoweredHouse and to each recipient

- Good, because contributors know it from Apache's agreement.
- Bad, because a recipient may use a contributed module without the limits of ELv2, and compete with
  EE with it.
- Bad, because it cannot be taken back for a contribution already made.

## More information

Decided under [#2622](https://github.com/EmpoweredHouse/eh-os/issues/2622). The user chose the first
option, and accepted the record, on 27 December 2026. The lawyer wrote the text of the three rules.
The record had no red team of its own: the lawyer's review was the outside reading.

Revisit if contributors decline to sign because of the grant.
