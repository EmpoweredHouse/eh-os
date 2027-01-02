# Where a contract comes from

<!-- generated: concept contract-origin -->

**Maturity:** [Open](../../ADR.md#g-11) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-06](../../ADR.md#d-06), [D-11](../../ADR.md#d-11), [D-17](../../ADR.md#d-17)

**Known gaps:** [G-11](../../ADR.md#g-11)

<!-- /generated -->

A **contract** starts as what the business said in a workshop: how a visit is booked, who may cancel
it, what must never happen. The target is that this material is kept with the application, the
contract is drafted from it, a developer corrects the draft, and the process owner approves it
before anything is built ([D-06](../../ADR.md#d-06), [D-11](../../ADR.md#d-11)). That approval is the gate on what the contract means,
and the contract is then the artifact everything else is generated from ([D-17](../../ADR.md#d-17)).

What runs today: the material is distilled into a document with help from ehos_contract's skills,
and a person writes the contract from it; nothing records that the process owner approved it.

## From the workshop to a contract

1. **The workshop material** is notes, transcripts and examples, in the words of the business.
2. **A distillation**: ehos_contract's skills turn the material into a reviewed document, domain
   first and then each process. Every claim in it names where it came from, or is marked as not yet
   confirmed, and the candidates it rejected are listed.
3. **The contract**: a person, usually a developer helped by the same skills, writes the contract
   in the application's repository from that document. A declaration can say where it came
   from, and a process's promise or deadline the process owner has not confirmed is marked so; the
   contract's own check lists those.
4. **The process owner reads it** in their own words: ehos_contract renders a view of the contract
   for them, generated and never edited.

The application template enables these skills in every application it makes
([the application template](../platform/application-template.md)).

## What is not there yet

- **No home for the workshop material.** Nothing gives it a place in an application's repository,
  and nothing checks that the contract still matches it after the next workshop ([G-11](../../ADR.md#g-11)).
- **No recorded approval.** That the process owner agreed is a convention the application
  template's instructions state for the developer, not a gate: a contract can change and be merged
  with no sign-off, and nothing records who confirmed what. Where an approval would be kept is
  [a contract's versions and their approval](contract-version.md).
- **No contract drafted end to end.** No skill drafts a contract from the document, and the
  distillation skill has not been run on a real engagement in its present form.
- **A process owner does not see the contract they approve.** The console draws a deployment's
  contracts only for a person who may deploy or register the application
  ([`DeploymentGraphLive`](../../../lib/ehos_web/live/deployment_graph_live.ex)). A promotion's
  review does not show them
  ([#567](https://github.com/EmpoweredHouse/eh-os/issues/567)).

## Where the detail is

The skills and the contract's language: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). Why a contract is the
artifact and not its renderings: [D-17](../../ADR.md#d-17).

Part of [The agreement](../agreement.md).
