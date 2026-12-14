# Handoff: EHOS licensing, the line between CE and EE

The founders are deciding how EHOS is licensed and how its two editions differ: Community (CE),
free, and Enterprise (EE), paid. Three proposed decision records hold the design. They are in pull
request [EmpoweredHouse/eh-os#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970), which is
open and not merged:

- D-211: eh-os under ELv2, ehos-tools and ehos_contract under Apache-2.0, contributions under a CLA.
- D-212: a signed licence, checked offline, turns on EE features. A weekly report renews it.
- D-213: the key that signs licences stays in OpenBao.

A research session then compared how 30 open-core companies split their editions. It wrote a draft
of 10 changes to D-211 and D-212. The user and that session started to go through the draft one
change at a time. They stopped at change 1 because the context ran out, and the work moves to
another computer.

This file is a working note for the next session. It is not documentation, and it must not reach
`main`.

## State of the repository

Read on 14 December 2026.

| Branch | HEAD | Holds | State |
| --- | --- | --- | --- |
| `claude/ehos-licensing-ce-ee-260ea9` | `053dafebe` (merge of `main`, 8 December 2026) | PR #1970: D-211, D-212, D-213, `TRADEMARKS.md`, 3 rows in `docs/adr/README.md` | Clean and pushed. 26 commits ahead and 637 behind `origin/main` |
| `claude/relaxed-noether-04eee2` | two commits on `c070b8472`: the research, then this handoff | `docs/research/open-core-editions.md` (the report), `docs/research/d-211-d-212-proposed-changes.md` (the draft), this handoff | Pushed. Has no pull request |

- The records are numbered D-211 to D-213. On `origin/main`, the records go up to D-230, and 211
  to 213 are still free. If a new record on `main` takes one of these numbers, renumber the
  records in PR #1970 before it merges.
- On the old computer, two sessions held this work. The research session wrote the draft and the
  report. The session "EHOS licencjonowanie CE/EE" owns PR #1970. It was idle from 8 December
  2026, and its worktree was clean. Nothing in either session is lost if they stay closed.

## What is left, and whose it is

1. **The user decides, with the founders:** which changes of the draft go into the records. Go
   through them one at a time, in the order of "Open questions" below. The user asked for that
   order.
2. **The assistant applies** each accepted change to the records on the PR's branch, `claude/ehos-licensing-ce-ee-260ea9`,
   commits it and pushes it. First, check that the "Old text" of the change is still in the
   record (see "Commands").
3. **The user decides** whether the report goes into PR #1970. Changes 4 and 8 of the draft link
   it, so without the report those links must go. If the report goes in, copy
   `docs/research/open-core-editions.md` from the research branch to the PR's branch.
4. **The assistant updates** the PR's description after the changes, following the
   `ehos-dev:pull-request` skill.
5. **The user and the founders** accept each record. A record stays `proposed` until they say so.
   Acceptance runs the `ehos-dev:architecture` skill and the steps of `ehos-dev:write-adr`.
6. **The user** decides what to do with the research branch after the changes are in PR #1970.
   It can be deleted.

These points come from PR #1970's description, not from this session. They are open and belong to
the founders:

- A lawyer confirms D-211's reading that operating EHOS for others counts as a managed service.
- The founders decide whether EmpoweredHouse's sandbox shows the EE features.

## Read first

1. `AGENTS.md`, for the rules of the repository, in particular decision records and the merge
   rules.
2. The description of PR #1970 (`gh pr view 1970`), for what the three records decide and what a
   reviewer must look at.
3. D-212 and D-211 on the PR's branch, for the text that the draft changes.
4. `docs/research/d-211-d-212-proposed-changes.md` on the research branch: each change, its reason,
   and its exact old and new text.
5. `docs/research/open-core-editions.md` on the research branch, for the evidence behind each
   change: tables for 30 companies, the patterns and the criticism.
6. D-20 in `docs/ADR.md` (search for `id="d-20"`), the first split of the editions. D-211 and D-212
   amend it.
7. `docs/adr/README.md`, section "Writing a record", for how a record is changed and indexed.

## Commands

Get both branches into worktrees:

```bash
git fetch origin claude/ehos-licensing-ce-ee-260ea9 claude/relaxed-noether-04eee2
```

```bash
git worktree add -B claude/ehos-licensing-ce-ee-260ea9 .claude/worktrees/ehos-licensing origin/claude/ehos-licensing-ce-ee-260ea9
```

Read the draft and the report without a second worktree:

```bash
git show origin/claude/relaxed-noether-04eee2:docs/research/d-211-d-212-proposed-changes.md
```

```bash
git show origin/claude/relaxed-noether-04eee2:docs/research/open-core-editions.md
```

Before you apply a change, check that its "Old text" is still in the record. Open both files, or
search for the first line of the old text:

```bash
grep -n "The line keeps a control that protects one team in CE" docs/adr/0212-*.md
```

The checks that the PR's description names for these records:

```bash
mix ehos.docs.check
```

```bash
mix ehos.gen.diagrams --check
```

## Last verification

On 14 December 2026, in the research session:

- `gh pr view 1970`: open, 26 commits, last update 8 December 2026.
- `gh pr checks 1970`: Check, Docs, Changelog, Changes, Pins, Workflows, Links an issue, Cluster plan and Cluster gate
  passed. The Cluster jobs and Conformance were skipped, because the gate found that the change
  touches nothing that Cluster installs or runs. Only the status of each job was read, not the logs.
- All 6 "Old text" blocks of the draft matched the records at `053dafebe`. A script compared each
  block with the two files.
- On 5 December 2026, `markdownlint-cli2` found 0 issues in the report and the draft. It was not
  run again after that.
- `mix ehos.docs.check` was not run in this session.

## Open questions

The draft has 10 changes. Six of them are decisions for the founders. The user asked to go
through them one at a time, then take the four editorial changes (4, 6, 8, 9) together. Each
question below gives the recommendation that the research session made.

1. **Change 1: two published promises in D-212.**
   - (a) CE never gets a count limit: applications, domains, environments, repositories, people or
     utility services.
   - (b) A feature that CE has never moves to EE. A feature may move from EE to CE.

   The question was asked, and the user has not answered yet. The recommendation: accept both, with
   one refinement that the draft does not have yet. The promises cover "an installation of CE that
   a company runs itself". A future hosted EHOS that EmpoweredHouse runs may then have usage limits,
   as GitLab excludes GitLab.com from its own promises.

   If change 3 is rejected, "repositories" must leave promise (a).

2. **Change 2: when the line is not clear, a feature starts in EE.** A later record may move it to
   CE. A control that protects one team stays in CE in any case. The recommendation: accept. A move
   from paid to free earns goodwill (Elastic 2019, Tailscale, Cloudflare). A move from free to paid
   caused every protest in the report.
3. **Change 3: remove "many repositories" from EE.** Each application keeps its contracts in its
   own repository, so a limit on repositories is a limit on applications. The recommendation:
   accept. The alternative: name a feature that "many repositories" means, in words that do not
   count repositories.
4. **Change 5: the price of EE never counts applications or domains.** The recommendation: accept
   the prohibition. Whether the record also names the metric (people bound to a role, or the
   installation) or leaves it to the price list is open.
5. **Change 7: build `Ehos.Licensing` when it has a use.** That is the first EE feature, or the
   first installation that EmpoweredHouse does not run, whichever comes first. Until then, EE is an
   agreement alone. The recommendation: accept. The alternative: keep the current text, which
   builds the licence and the report first, to learn early who runs CE.
6. **Change 10, the option: promise in the licensing FAQ that a later release never comes under a
   licence that allows less than ELv2.** This lowers the fear of the CLA, and costs the freedom to
   tighten the licence later. The research session gave no recommendation.
7. **Changes 4, 6, 8 and 9 together.**
   - 4: name OIDC through one identity provider as the first candidate to move to CE.
   - 6: name support as part of an EE agreement.
   - 8: add revisit triggers and the evidence.
   - 9: the licensing FAQ publishes the promises.

   They depend on change 1 and on whether the report goes into the PR.
8. **Points that no record covers yet.** Raise these after the draft is settled:
   - high availability and disaster recovery;
   - the price and its metric;
   - a hosted EHOS run by EmpoweredHouse;
   - three questions to ask companies' IT before the first customers. They are in the draft,
     section "What this draft does not decide".

## Standing permissions

Delete this section to withdraw these permissions.

- On 14 December 2026, the user asked to push all work to the remote, so that it can go on on
  another computer. Push commits to `claude/ehos-licensing-ce-ee-260ea9` and
  `claude/relaxed-noether-04eee2`.
- This does not permit applying a change of the draft before the user accepts it. It also does not
  permit marking a record `accepted`, or merging PR #1970: the founders accept the records first.

## Conversation language and repository language

The user writes in Polish, so answer in Polish. Everything written to the repository is in English:
records, commit messages, the PR's description.

## First, before any change

Read this prompt and the files under "Read first", and check the state they describe. Then,
before changing anything, write me a short brief in Polish:

1. **What you found.** The state as you read it now, and every place where it differs from this
   prompt.
2. **What is to be done.** The next piece of work, and its scope: what is in it and what is
   deliberately left out.
3. **The plan.** The steps, in order, and the decisions you will take along the way.
4. **The intended effect.** What will be true when it is done, for a user or for the system, and
   how it will be shown: which test, command or page.
5. **What needs me.** Decisions, credentials or merges that are mine, if any.

Then carry on with the work. Stop and wait only if point 5 names something you cannot go on
without.
