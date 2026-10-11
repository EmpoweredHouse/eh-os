# Stage 6 · Application template

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 6 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/7); a step's issue is opened when the step
starts, in eh-os, also when its work is in ehos-tools or in an application's repository (then that
repository has an issue of its own, and the eh-os issue is closed by hand after its closing comment).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md and TESTING.md | ☑ merged on 12 October 2026 (`0e8bdd6`), with the milestone; the three questions answered by the user ("Decided with the user") | PRs [#393](https://github.com/EmpoweredHouse/eh-os/pull/393), this row's |
| 1 · What TaxVision found, fixed where it belongs (ehos-tools) | ◐ four pull requests open in ehos-tools, reviewed | [#396](https://github.com/EmpoweredHouse/eh-os/issues/396); ehos-tools [#122](https://github.com/EmpoweredHouse/ehos-tools/issues/122), PR #132; [#123](https://github.com/EmpoweredHouse/ehos-tools/issues/123), PR #130; [#124](https://github.com/EmpoweredHouse/ehos-tools/issues/124), PR #126; [#125](https://github.com/EmpoweredHouse/ehos-tools/issues/125), PR #131; follow-ups ehos-tools#67, #127 |
| 2 · Whether a deployment became active, from the terminal (both) | ☐ | |
| 3 · TaxVision's first contract | ☐ | |
| 4 · TaxVision deployed with its contract, and people let in | ☐ | |
| 5 · From `init` to a deployed application, written down | ☐ | |
| 6 · The closing test: Rehmed from the documentation alone | ☐ | |
| 7 · Close the stage | ☐ | |

**Current:** the plan is merged and its three questions answered; nothing of it is built. Before it, on 9–11 October 2026, TaxVision
was generated with `ehosctl init`, moved to `ehos_app` 0.8.0 by its documented upgrade, and its
template deployed to the local cluster with `ehosctl` alone; every finding is in its
[journal](https://github.com/EmpoweredHouse/ehos_taxvision/blob/main/docs/journal.md).

**Next:** step 1's four pull requests merged, then `ehos_app` 0.9.0 and `ehosctl` 0.4.0 pinning it, then TaxVision's move.

## Context

The roadmap put the template after the first deployment so that it would be extracted from a path
already walked, not guessed. That happened, but outside this stage: the template was built in
ehos-tools for Stages 5, 7, 9 and 11, as `ehos_app` (an Igniter installer an application keeps as a
dependency) and `ehosctl init`, which runs it. Of the four things the roadmap lists for this stage:

- **The engine and one example contract, producing a report out of the box**: a generated project
  has `eh_os_contract` pinned to its release (ehos-tools' T-11) and an example contract,
  `lib/<app>/contracts/entries.ex`; `mix eh_os_contract.check` reports on it from the first commit.
- **The generated and hand-written split**: contracts live in `lib/<app>/contracts/`, with their
  own `AGENTS.md`; the manifest is generated in CI and never committed; the template's own sections
  of a file are managed and rewritten by the next `mix ehos_app.install` (ehos-tools' T-02).
- **CI**: since `ehos_app` 0.8.0 the generated workflow runs `ehosctl verify` (the lock, the format,
  the compile with warnings as errors, the tests, the contract check, the manifest) and publishes
  one image index for both architectures, by digest, with the manifest (Stage 7's step 15).
- **`ehos.yaml` read and validated by EHOS**: since Stage 5 ([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md)); `ehosctl verify` asks EHOS for its check
  when signed in.

Three applications have been made from it: ehos-ledger (Stage 5's first deployment),
appunite-equipment (Stage 11, on Stage 10's server) and TaxVision (9 October 2026). Each was made by
the people who wrote the template, and each found something only a real application shows:
appunite-equipment's journal found gaps in the contract language and its docs (eh-os-contract
issues #129, #131, #132 and #136, still open), TaxVision's found the
toolchain picked from asdf instead of mise, CI failing without naming its missing secrets, and an
upgrade path that works but reports the version in use as a bare commit.

What has never been shown is the stage's "done when": that **someone outside the team** creates an
application, adds a contract, sees CI pass and deploys it through EHOS **without asking us**. The
gaps TaxVision has shown so far stand between a developer and that:

- `ehosctl` 0.3.0 lacks `deploy --preview`, which is on `main` and in eh-os's own route table, and
  reports a project on `ehos_app` 0.6.0 as a commit
  ([ehos-tools#122](https://github.com/EmpoweredHouse/ehos-tools/issues/122)); mise hides a release
  younger than its `minimum_release_age` from the README's upgrade command
  ([ehos-tools#124](https://github.com/EmpoweredHouse/ehos-tools/issues/124)).
- After `ehosctl deploy`, nothing in the terminal says whether the deployment became active: the
  command sends the developer to the console, `apps show` says which version is in force, and
  `/api/v1` has no route that reads a deployment.
- The path from `init` to a deployed application is in three places: ehos-tools' README (install,
  `init`, CI's secrets), `ehos_app`'s README (upgrading) and eh-os's [INSTALLING.md](../INSTALLING.md) §5–§7,
  which deploys through the console only and names no `ehosctl` command.
- The template's example contract raises a notice on day one (`word-without-term`) and does not say
  that a caller gives the entry's id.

## Work in other repositories

- **ehos-tools**: step 1 and the CLI's half of step 2, each with an issue there and a release of
  `ehosctl`; the README part of step 5. Its own decisions are `T-xx` records there.
- **[ehos_taxvision](https://github.com/EmpoweredHouse/ehos_taxvision)**: steps 3 and 4, recorded in
  its journal, entry by entry, as they happen; commits go to its `main`, as they have so far.
- **eh-os-contract**: what writing TaxVision's contract finds in the language and its docs, filed
  there as it is found; [#91](https://github.com/EmpoweredHouse/eh-os/issues/91), EHOS's TaxVision
  fixture, follows the manifest step 3 generates.
- **ehos_rehmed**: step 6, a new repository with a journal of its own.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md and TESTING.md

This file, the stage's status in `docs/ROADMAP.md`, its row in `docs/TESTING.md`, and the
milestone. The row adds to the Stage 2 empty-project test and P-2 what the "done when" asks for: a
second application made from the documentation alone (step 6).

### 1 · What TaxVision found, fixed where it belongs (ehos-tools)

`ehosctl` 0.4.0 and the `ehos_app` it pins:

- `deploy --preview` released; `init` creates from `ehos_app` 0.8.0 or later;
- `versions` knows a release by its tag when GitHub has no release for it, and names the `ehos_app`
  that already pins `eh_os_contract`'s release (#122);
- an `EHOSCTL_CA_FILE` with no certificate in it is named, without OTP's SSL notices (#123);
- the README says how to get a release mise still hides (#124);
- the example contract raises no notice, and says who gives an entry's id;
- the deprecated `app-id` in the generated CI (#67).

Ends when 0.4.0 is released and TaxVision moves to what it pins by the documented path, recorded in
its journal.

### 2 · Whether a deployment became active, from the terminal (both)

A route of `/api/v1` that reads a deployment as the console's application page shows it (activating,
active, or what stopped it), and `ehosctl` saying it: `deploy` waits for the outcome unless told not
to, and `apps show` names each environment's state. Refused and recorded as the console is (P-4),
with its row in `docs/ehosctl.md`. Depends on nothing in this stage.

### 3 · TaxVision's first contract

One process of TaxVision's, from the domain material (the process-native workspace's event catalog,
solution and wiki), replacing the template's example: its aggregate, commands, events, roles and
the queries its first page needs. What the language or its docs lack is filed in eh-os-contract as
it is found. Decided on the issue: whether TaxVision reads EHOS's people, which is `ehos.yaml/v3`
and `needs.people` (Stage 11). Ends when CI passes on it and `ehosctl verify` passes against an
installation.

### 4 · TaxVision deployed with its contract, and people let in

Deployed with `ehosctl` to Stage 10's server, roles bound to the people
who will use it, a command run through the application's page and through `ehosctl call`, and a
refusal for a person without the role. The pull credential
([#219](https://github.com/EmpoweredHouse/eh-os/issues/219)) is seen pulling a second application's
private image there.

### 5 · From `init` to a deployed application, written down

The journals of appunite-equipment and TaxVision turned into documentation:

- **ehos-tools' README**: one path from an empty machine to a deployed application, with what goes
  wrong on the way (toolchains, ports, the dev database, CI's secrets, upgrading) and the command
  for each step;
- **eh-os's INSTALLING.md §5–§7**: each console step with its `ehosctl` command beside it.

Ends when both are merged, and every finding tagged [doc] or [trap] in TaxVision's journal is
answered by one of them or by an issue still open.

### 6 · The closing test: Rehmed from the documentation alone

Rehmed (`ehos_rehmed`) is made by following step 5's documentation alone, with the released
`ehosctl`: generated, given its first contract, passing CI and deployed through EHOS. Every question
the documentation did not answer is written in Rehmed's journal and counts against the test; each
is fixed, or filed, before the stage closes. It is run by an assistant session given the
documentation alone, with no access to eh-os's history or to TaxVision's journal.

The Stage 2 empty-project test, run from the template, is ehos-tools' `e2e` job (`ehosctl init`,
`mix ecto.setup`, `mix precommit`, on four platforms); P-2 for a generated project is decided on this
step's issue, from what the template generates and what it commits.

### 7 · Close the stage

`docs/evidence/stage-6.md` from each step's closing comment, the roadmap's status line, the
milestone closed.

## Decided with the user

Answered on 12 October 2026, when step 0 was merged:

1. **Who runs the closing test:** an assistant session given the documentation alone, with no
   access to this repository's history, as the nearest the team can come to someone outside it. A
   person from outside would be the stronger test; none is part of this stage.
2. **Where TaxVision is deployed in step 4:** Stage 10's server, not the local cluster, which has
   already shown that the template deploys. The server also shows the pull credential and the
   address a person would really use.
3. **Step 2 is in this stage:** without it, "without asking us" holds only with the console open
   beside the terminal.

## Not in this stage

- The generated CI as one reusable workflow
  ([ehos-tools#71](https://github.com/EmpoweredHouse/ehos-tools/issues/71)).
- `ehosctl init` into a repository that already exists
  ([ehos-tools#63](https://github.com/EmpoweredHouse/ehos-tools/issues/63)): generating beside it and
  pushing works, and step 5 says how.
- Events between applications: TaxVision's relay publishes to no bus yet.
- Environments other than production, and promotion (Stage 8).
- Making the repositories public, and with it the private-dependency tokens.

## Risks

- **Stage 9 changes the template at the same time.** Its step 7 is the template's sign-in. Each
  step here moves TaxVision only to a released `ehos_app`, so a change in progress there never
  reaches it half-done.
- **The contract can swallow the stage.** TaxVision's domain material is large; step 3 takes one
  process, and the rest is the application's own work after the stage.
- **The closing test proves less than it says.** A session that wrote the documentation, or saw
  this conversation, would not stumble where a newcomer does. Step 6 starts from a session with
  only the documentation, and its journal records what it had to read besides.
- **Private repositories.** Until they are public, a developer outside the organisation cannot
  install `ehosctl` or fetch the engine at all; the test runs inside the organisation.
