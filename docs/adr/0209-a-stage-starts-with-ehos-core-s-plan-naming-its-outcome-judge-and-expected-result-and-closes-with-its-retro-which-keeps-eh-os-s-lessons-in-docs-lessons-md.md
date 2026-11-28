---
status: accepted
date: 2026-11-28
decision-makers: [Emil]
consulted: [ehos-tools T-33; ehos-tools plugins/ehos-core/skills/plan and retro at ehos-core-v0.1.0; CONTRIBUTING.md, "Where the work is recorded" and "From a step to `main`"; ehos_contract's step 2, EmpoweredHouse/ehos_contract#707]
---

# D-209 · A stage starts with ehos-core's `plan`, which names its outcome, its judge and what is expected, and closes with its `retro`, which keeps eh-os's lessons in `docs/lessons.md`

## Context and problem statement

ehos-tools'
[T-33](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0033-one-way-of-working-for-ehos-s-repositories-and-its-applications-a-method-plugin-they-pull-plugins-by-domain-and-lessons-sent-to-their-owner.md)
makes one method plugin, `ehos-core`, that every EHOS repository and application pulls beside the
plugin of its domain. Its first version, 0.1.0, has two skills. `plan` has a piece of work name its
outcome, the judge outside the assistant that shows it, and what the judge is expected to show.
`retro` looks back on finished work, checks it against those three, and sends each lesson to the
repository that can fix it. eh-os pulls it from `ehos-dev-v0.17.0` on. T-33 leaves to eh-os, in a
record of its own, what changes in how its stages run.

Both skills read their facts from the repository. `retro` needs four that eh-os does not state
today: when it runs, what it reads as the work's record, where it keeps its record of lessons, and
what may leave eh-os, which is private, for ehos-tools, which is public. `plan` finds the rest in
`CONTRIBUTING.md` ("Where the work is recorded", "From a step to `main`"): a stage's plan in
`docs/plans/`, a step's issue, `mix precommit`, and the threshold for a record.

Before this, nothing in eh-os looked back on a stage. A finding of a review became a line in
`.claude/review.md` or a follow-up, and a defect of a plugin was fixed, if at all, by whoever
noticed it in ehos-tools.

## Decision drivers

- What `retro` checks at the end is named at the start, in the place eh-os already keeps the
  stage's plan.
- A look back costs a session; it runs where a closing record already gathers the stage's work.
- A lesson filed in ehos-tools holds nothing of eh-os's code, paths or output (T-33).
- A draft that waits, and the state of each lesson sent, are kept where the next look back reads
  them, and nowhere public.
- Each place answers one question (`CONTRIBUTING.md`, "Where the work is recorded").

## Considered options

1. `plan` at the start of a stage or of a plan outside the roadmap, `retro` at its close, and the
   lessons in a file, `docs/lessons.md`.
2. `retro` at the close of every step, beside its closing comment.
3. As option 1, but the record of lessons is the issues `retro` files and comments on, found by a
   line they all hold, as ehos_contract does (ehos_contract#707).

## Decision outcome

Chosen option: **"`plan` at the start, `retro` at the close, the lessons in `docs/lessons.md`"**,
because the close of a stage already gathers its work into one record, and only a file here can
hold a draft that a private repository must not send.

- **The start.** When a stage's plan is written, `ehos-core:plan` names the stage's outcome, its
  judge and what is expected, at the top of the plan in `docs/plans/`, before the "Status /
  handoff" table. A plan outside the roadmap does the same. The stage's steps are its phases; a
  step keeps its issue as `ehos-dev:stage-issue` writes it, and its "Done when" is the step's
  judge.
- **The close.** When a stage closes, its evidence record is written first, then
  `ehos-core:retro` runs over the stage, then the milestone closes and the roadmap names the next
  stage. A plan outside the roadmap, which has no evidence record, gets its `retro` when its last
  step merges, and reads its "Status / handoff" instead.
- **What it reads.** The stage's plan (outcome, judge, expected), its evidence record, its
  milestone: the steps' issues with their decisions and closing comments, their pull requests and
  the findings of each review, and the follow-ups those reviews filed.
- **Where it sends.** A defect of a part of ehos-tools is an issue there, and one of ehos_contract
  an issue in ehos_contract; one about a plugin is a `lesson`. Each holds the class of defect and
  the step of the method that missed it, and nothing of eh-os beyond what `CONTRIBUTING.md`,
  "What leaves eh-os", lets cross. A defect that may be a security one goes through
  the private report of the public repository that owns it, which follows the same rule, or is an
  issue here when it is eh-os's. A defect of eh-os itself is a follow-up here, under the stage's
  milestone. A lesson about eh-os's own rules (`AGENTS.md`, `CONTRIBUTING.md`,
  `.claude/review.md`) is a pull request here. Each is shown to the user before it leaves.
- **Outside a retro.** The rule on what leaves eh-os is `CONTRIBUTING.md`'s, for every session: a
  step that meets a defect of a plugin and files it at once follows it as a retro does.
- **Its record of lessons** is `docs/lessons.md`: an "Open" table (the issue or the draft, what is
  wrong, what changes here once it is fixed) and a "Done" table. A draft not sent stays there, with
  why. Its rows say no more than the issues do, since a row can be quoted into a public issue.

### Consequences

- Good, because a stage has the end it is checked against written at its start, and `retro`
  reads it from the plan without asking.
- Good, because a defect of the method or of a plugin that eh-os meets reaches ehos-tools, where it
  is fixed for every repository and application, rather than staying a line in
  `.claude/review.md`.
- Good, because a draft eh-os must not send yet has a place that is private and that the next
  `retro` reads first.
- Bad, because each close of a stage costs one more session. Mitigation: it reads what the stage
  already recorded, and the evidence record is written before it, so the two do not wait on each
  other.
- Bad, because lessons are learned once a stage, which can be weeks after the step that met them.
  Mitigation: a step that meets a defect of a plugin can still file it then, under the same rule
  on what leaves eh-os; `retro` finds the issue and adds it to its record.
- Bad, because lessons from a private repository are filed in a public one. Mitigation:
  `CONTRIBUTING.md`, "What leaves eh-os", for every session, in a retro or not: the class of
  defect only, a private report for a security one in a public repository and an eh-os issue for
  one in eh-os, and the user reads each before it leaves.
- Bad, because `mix ehos.review plugins` compares the installed version of `ehos-dev` alone with
  the pinned tag; it does not see whether `ehos-core` is installed, or at which version. A session
  can lack `plan` and `retro` while the gate passes. T-33's Confirmation asks for that check; until
  it is written, a session that does not have the skill says so.
- Neutral: the first `retro` over stages already closed is T-33's step 3, with its own pull
  requests. Until the benchmark T-33 describes exists, a change to `plan` or `retro` is judged by
  the two reviews and the user (`.claude/review.md`, "The pull request").

### Confirmation

No test holds this. It shows in each stage closed from now on: its plan has an outcome, a judge
and an expected result above its table, and `docs/lessons.md` has a row for each lesson its
`retro` filed or held back. `mix ehos.docs.check` lints the file. A check that `ehos-core` is
installed at the version the pinned tag carries is yet to be written, in `Ehos.Dev.Plugins`.

## Pros and cons of the options

### `plan` at the start, `retro` at the close, the lessons in `docs/lessons.md`

- Good, because it adds one step to the close of a stage and changes nothing in how a step runs.
- Good, because a private file can hold drafts and the state of each lesson in one place.
- Bad, because the file is one more place to keep current, and its "Done" rows grow. Its oldest
  rows go, as `retro` says; git keeps them.

### `retro` at the close of every step

- Good, because a lesson is sent while the step is fresh.
- Bad, because eh-os's steps are many and often small: a session for each, most with nothing to
  send.
- Bad, because a step's closing comment would then repeat what its `retro` found, two records of
  one answer.

### The record of lessons is the issues, found by a line

- Good, because there is no file to keep, and ehos_contract does it this way.
- Bad, because a draft eh-os holds back would have nowhere to wait but the report to the user,
  which the next `retro` does not read. ehos_contract is public and must not keep one; eh-os may.

## More information

No issue: step 2 of ehos-tools' T-33, whose status ehos-tools tracks. ehos_contract's step 2 is
[EmpoweredHouse/ehos_contract#707](https://github.com/EmpoweredHouse/ehos_contract/pull/707).

Revisit when the benchmark T-33 describes holds cases for `plan` or `retro`, or when the first
`retro` over closed stages (T-33's step 3) shows the close of a stage is too late for its lessons.
