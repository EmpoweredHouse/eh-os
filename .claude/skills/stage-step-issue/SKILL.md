---
name: stage-step-issue
description: Run a step of a roadmap stage through a GitHub issue — tighten the step in the stage's plan before it starts, open the issue under the stage's milestone, record each decision on it as it is made, link every pull request with `Closes #N` or `Part of #N`, and close it with what came of the step. Use when starting a step from a plan's "Status / handoff" table, when a decision about a step is made, when opening a step's pull request, when a step is merged, and when a new stage's plan is written. Not for follow-ups a review found, which have their own template, and not for writing a decision record, which is `write-adr`.
---

# A stage's step as a GitHub issue

A stage's plan in `docs/plans/` is what a session reads first: where the stage is, which step is next, what
that step changes. It cannot also hold every decision, CI run, follow-up and rejected option. When this skill
was written (6 October 2026), Stage 5's "Status / handoff" had grown to 920 of its plan's 1478 lines, and one
cell of Stage 9's table held fourteen issue and pull-request numbers. So the record of a step moves to its
issue, and the plan points there.

**One rule keeps the two from drifting: status lives in the plan, reasons live in the issue.** The plan's
table says ☐ / ◐ / ☑ and links the issue and its pull requests; the issue says what was decided, why, and
what showed it works. Copying either into the other makes two versions, and one of them goes stale.

## What goes where

`CONTRIBUTING.md`, "Where the work is recorded", has the one table of what `docs/ROADMAP.md`, a plan, an issue,
`docs/adr/`, `docs/evidence/`, a pull request and the code each hold. This skill does not repeat it; it says
what an assistant does at each step.

**A decision gets a record in `docs/adr/` by the rule `CONTRIBUTING.md` already has**: reversing it would
cost more than a day, or a reasonable engineer could have chosen differently. The `write-adr` skill writes
it. Every other decision about a step — the order of its parts, which module holds a check, what was left
to a follow-up — is a comment on the step's issue. The record links the issue it was decided under; the
issue lists the records under "Decision records".

## Milestones and labels

- **A milestone per stage**, named as `docs/ROADMAP.md` names it: `Stage 9 · Browser sign-in through EHOS`.
  It is created when the stage's plan is written, and closed with the stage. Its description links the plan.
- **The label `step`** on every step's issue. A follow-up keeps `follow-up`, and goes under the milestone
  of the stage whose review found it, so the milestone shows everything the stage left open.
- A step's issue is opened when the step starts, not all at once when the plan is written: a step not yet
  started may still be rewritten, split or dropped.

Steps finished before this skill existed keep their rows in the plan as they are: history is not rewritten,
and they get no issues after the fact. In Stage 9 that is steps 0 to 6.

## Steps

1. **Before the step starts, tighten it in the plan.** A step not yet started may be rewritten: say in a few
   lines what it changes, what it depends on and how it ends, and move anything that turned out to belong
   to another step there. Do not touch steps already done.
2. **Open the issue** from `.github/ISSUE_TEMPLATE/step.md`, under the stage's milestone, labelled `step`.
   The title names the change, not the step: "Applications generated from the template sign people in",
   not "Stage 9, step 7". The stage and step go in the first line of the body.
3. **Mark the start in the plan:** ◐ and the issue in the step's row of "Status / handoff", in the step's
   first commit. The branch keeps the stage's form, `stage-9/07-template-sign-in`. Every commit subject
   ends with the issue, as the history already does: `… (#201)`, or `… (D-75, #201)` with a record.
4. **Record each decision on the issue when it is made**, as a comment: what was decided, the options that
   lost and why, and who decided — the user, or the assistant on a mechanical question. Not at the end, from
   memory. A decision past `CONTRIBUTING.md`'s threshold gets its record first (`write-adr`), and the
   comment links it.
5. **Each pull request of the step says what it belongs to in its first line**: `Closes #N` on the one that
   finishes the step, `Part of #N` on any before it. When the review of the pull request is recorded
   (`pre-pr-review`), its findings and what happened to each go on the issue as a comment too, with the
   follow-ups it filed.
6. **When the step is merged:** ☑ and the pull requests in the plan's row, and a short "Current / Next"
   under the table; a closing comment on the issue with what came of the step — what changed for a person
   or an application using EHOS, what showed it (tests, CI runs, a command and its output), what was left
   and where (follow-ups by number). Check the issue is closed; a comment alone does not close it.
7. **When the stage closes**, `docs/evidence/stage-N.md` is written from its milestone: each step's closing
   comment says what showed it, and the evidence record cites those commits and runs. Then the milestone is
   closed, and `docs/ROADMAP.md`'s status line names the next stage.

## How an issue reads

An issue has two readers, and both read the same issue: someone who wants to know what changes and why,
without the code, and an engineer who will build or review it. Neither part is cut down for the other.

- **"In short" first, for anyone.** What goes wrong today or what is missing, for whom, with one example — an
  application, a person signing in, an operator deploying. What will be different once the step is done.
  No module names or codes in this section; a reader who stops here knows what the step is for.
- **The technical part has no such limit.** Modules, files, endpoints, records (`D-64`), requirements and
  failure modes (`REQ-xx`, `FM-xx`), the order of the work — whatever an engineer needs. A code still never
  stands alone: its meaning first, then the code, linked, "a sign-in lasts at most 12 hours
  ([D-66](https://github.com/EmpoweredHouse/eh-os/blob/main/docs/adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md))".
- **Scope as two short lists:** what is in, and what is deliberately out, with why for each "out".
  A step that gives the console or EHOS's API something a person or an operator does lists its
  `ehosctl` part in "In scope", or the ehos-tools issue that will do it (`docs/ehosctl.md`).
- **Done when, as something checkable:** a test that passes, a page that shows something, a command and
  what it prints, a CI job.
- **Plain writing.** The problem before the solution, a concrete example over an adjective, active voice, no
  filler ("leverage", "robust", "seamless", "it's worth noting"), no closing summary.
- **Decisions in the same plain form:** "We chose A. B would have meant …; C would have meant …."
