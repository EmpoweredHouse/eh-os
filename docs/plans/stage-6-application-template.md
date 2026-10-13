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
| 0 · This plan, the stage in ROADMAP.md and TESTING.md | ☑ merged on 12 October 2026 (`0e8bdd6`), with the milestone; the user's answers recorded ("Decided with the user"); the stage reshaped around the user's goals on 12 October 2026 | PRs [#393](https://github.com/EmpoweredHouse/eh-os/pull/393), [#394](https://github.com/EmpoweredHouse/eh-os/pull/394), this row's |
| 1 · `ehosctl`'s developer experience, from what TaxVision found (ehos-tools) | ☑ done on 12 October 2026: merged in ehos-tools (PRs #126, #130, #131, #132, #136); released `ehos_app` 0.8.1 (`d6f90c1`) and `ehosctl` 0.4.0 (`2e1131d`); TaxVision moved to 0.8.1 (`1af8888`), CI passed | [#396](https://github.com/EmpoweredHouse/eh-os/issues/396); ehos-tools [#122](https://github.com/EmpoweredHouse/ehos-tools/issues/122), [#123](https://github.com/EmpoweredHouse/ehos-tools/issues/123), [#124](https://github.com/EmpoweredHouse/ehos-tools/issues/124), [#125](https://github.com/EmpoweredHouse/ehos-tools/issues/125); releases PRs #133, #135, #139; follow-ups ehos-tools#67, #127 |
| 2 · Whether a deployment became active, from the terminal (both) | ☑ done on 12 October 2026: EHOS 0.6.0 (`bf493c6`) and `ehosctl` 0.5.0 (`ee4e43e`) released; the production cluster on 0.6.0, where `deploy` waited until active | [#413](https://github.com/EmpoweredHouse/eh-os/issues/413); PRs [#414](https://github.com/EmpoweredHouse/eh-os/pull/414) (#410), [#416](https://github.com/EmpoweredHouse/eh-os/pull/416) (the route), #417 and #420 (EHOS 0.6.0); ehos-tools [#150](https://github.com/EmpoweredHouse/ehos-tools/issues/150), PR #154; #148, PR #152; #159 and #160 (`ehosctl` 0.5.0); follow-ups #418, ehos-tools#80 |
| 3 · TaxVision on the production cluster | ☑ done on 12 October 2026: the server upgraded to EHOS 0.5.0; TaxVision deployed with `ehosctl` 0.4.0, used and refused | [#411](https://github.com/EmpoweredHouse/eh-os/issues/411); findings #410, ehos-tools#148 |
| 4 · The golden path, written down | ☑ merged on 12 October 2026: ehos-tools' `docs/golden-path.md` (`ee642da`) and INSTALLING.md §3–§7 (`6d06488`); every [doc] and [trap] finding of TaxVision's journal answered or open | [#439](https://github.com/EmpoweredHouse/eh-os/issues/439); PRs [#442](https://github.com/EmpoweredHouse/eh-os/pull/442), [#445](https://github.com/EmpoweredHouse/eh-os/pull/445), ehos-tools #193, #199; follow-ups #441, ehos-tools#190 |
| 5 · The closing test: the user makes Rehmed from the golden path | ☑ done on 13 October 2026: Rehmed generated with `ehosctl` 0.6.0, CI passed (run 38361652863), deployed to its own installation `rehmed` and used, every command the user's; one question the path did not answer, filed; no journal kept | [#447](https://github.com/EmpoweredHouse/eh-os/issues/447); finding ehos-tools#157 (its duplicate #208) |
| 6 · Close the stage | ◐ the evidence record, [stage-6.md](../evidence/stage-6.md), written; no release of EHOS; the milestone is closed with its merge | |

**Current:** steps 1 to 5 are done. On 13 October 2026 the user made Rehmed from the golden path:
generated, CI passing on `main`, deployed with `ehosctl` 0.6.0 to an installation of its own,
`rehmed` at `141.147.20.58`, and used (#447). TaxVision runs on its own installation, `taxvision`
at `92.5.3.194`, since the night before, and Stage 10's server is gone (decision 6). The closing
test passed in part: the user had walked the path once with the assistant, and its one question,
SSH from a network with two public addresses, is ehos-tools#157. The evidence record,
[stage-6.md](../evidence/stage-6.md), is written.

**Next:** step 6, the record's pull request; on its merge the stage is closed, the milestone with
it, and its open follow-ups (#418, #441, #446, ehos-tools#157 and the rest the record lists) are
taken up by priority.

## The user's goals

The stage is shaped around these (the user, 12 October 2026):

1. an empty TaxVision project made from the template;
2. `ehosctl` shown to work, with a developer experience that needs no one to explain it;
3. TaxVision deployed to the production cluster, Stage 10's server;
4. the golden path written down: the commands that take a developer from nothing to an application
   bootstrapped, deployed and running;
5. the user makes Rehmed by following that list alone.

TaxVision keeps the template's example contract: its own processes are the application's work after
the stage.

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
gaps TaxVision showed before this plan stand between a developer and that:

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
  `ehosctl`; the golden path in its README (step 4). Its own decisions are `T-xx` records there.
- **[ehos_taxvision](https://github.com/EmpoweredHouse/ehos_taxvision)**: step 3, recorded in its
  journal, entry by entry, as it happens; commits go to its `main`, as they have so far.
- **ehos_rehmed**: step 5, a new repository, made by the user, with a journal of what the golden
  path did not answer.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md and TESTING.md

This file, the stage's status in `docs/ROADMAP.md`, its row in `docs/TESTING.md`, and the
milestone. Reshaped on 12 October 2026 around the user's goals: TaxVision stays the template's
application, with its example contract, and the closing test is the user's.

### 1 · `ehosctl`'s developer experience, from what TaxVision found (ehos-tools)

What misled or stopped TaxVision in its first days, fixed in ehos-tools and released: the upgrade
command that names the version (#124), `versions` knowing a release by its tag (#122), a CA file
named when it holds no certificate (#123), the example contract with no notice (#125), and
`deploy --preview`, which was on `main` but not released. `ehos_app` 0.8.1 and `ehosctl` 0.4.0,
which pins it. Ends when 0.4.0 is tagged and TaxVision moves to what it pins by the documented
path, recorded in its journal.

### 2 · Whether a deployment became active, from the terminal (both)

A route of `/api/v1` that reads a deployment as the console's application page shows it (activating,
active, or what stopped it), and `ehosctl` saying it: `deploy` waits for the outcome unless told not
to, and `apps show` names each environment's state. Refused and recorded as the console is (P-4),
with its row in `docs/ehosctl.md`. With it, what step 3 found on the way in: `ehosctl login` keeps
the installation's CA, so `EHOSCTL_CA_FILE` is not needed on every command
([ehos-tools#148](https://github.com/EmpoweredHouse/ehos-tools/issues/148)), and the log-in page says
why a sign-in link does not count for the terminal instead of returning to itself
([#410](https://github.com/EmpoweredHouse/eh-os/issues/410)). A release of EHOS and of `ehosctl`.
Depends on nothing in this stage.

### 3 · TaxVision on the production cluster

TaxVision, the template as `ehosctl init` makes it, deployed with `ehosctl` to Stage 10's server:
the environment and its database binding, `deploy --preview` then `deploy`, roles bound to the
people who will use it, a command run through its page and through `ehosctl call`, and a refusal
for a person without the role. The pull credential
([#219](https://github.com/EmpoweredHouse/eh-os/issues/219)) is seen pulling a second application's
private image. Whatever the console or `kubectl` had to answer is a finding for step 2 or 4.

### 4 · The golden path, written down

In ehos-tools' `docs/golden-path.md`, linked from its README, one path with a command for each
step, for a developer, from an empty machine to an application running and used: install
`ehosctl`; `init`; the database and `mix precommit`; the repository and CI's secrets; sign in to
an installation; `verify`; the environment; `deploy --preview` and `deploy`; roles; open the application and `call` it; and
upgrading later. It starts where an installation and an account exist; for making them it names
the operator's `ehosctl` commands (`doctor`, `server up`, `server tunnel`, `install`, the first
invitation) and links eh-os's [INSTALLING.md](../INSTALLING.md), which walks them; what only an administrator may do (an
environment, its database, a role bound to someone else, an invitation, a new sign-in link) is in
the path, marked as theirs. Each step says what it prints when it works and what to do when it does
not, from the journals of appunite-equipment and TaxVision; a deployment that fails is described
from `ehosctl`'s tests, not run on a cluster. The generated `DEVELOPMENT.md` stays the everyday
guide, and the path links it rather than repeating it. Every command and its output is taken from
`ehosctl` 0.6.0 against Stage 10's server, reading only.

INSTALLING.md §5–§7 name the `ehosctl` command beside each console step and link the golden path;
§4 and "Looking after it" stop saying that people and applications are handled in the console only.
Ends when both are merged, and every finding tagged [doc] or [trap] in TaxVision's journal is
answered by them or by an issue still open, as the step's issue lists.

### 5 · The closing test: the user makes Rehmed from the golden path

The user makes Rehmed (`ehos_rehmed`) by following step 4's golden path alone, with the released
`ehosctl`: generated, its example contract checked, CI passing, deployed to an installation of its
own on Oracle Cloud (decision 6), from its server up, and used. Every question the golden path did not answer is written in Rehmed's journal and counts
against the test; each is fixed, or filed, before the stage closes.

The Stage 2 empty-project test, run from the template, is ehos-tools' `e2e` job (`ehosctl init`,
`mix ecto.setup`, `mix precommit`, on four platforms); P-2 for a generated project is decided on this
step's issue, from what the template generates and what it commits.

### 6 · Close the stage

`docs/evidence/stage-6.md` from each step's closing comment, the roadmap's status line, the
milestone closed.

## Decided with the user

1. **Who runs the closing test** (12 October 2026, revising the answer given with step 0): the user,
   making Rehmed from the golden path alone. A person who follows only the documentation is the
   test the "done when" asks for; the user wrote none of it, the assistant did.
2. **Where TaxVision is deployed:** Stage 10's server, the production cluster. The local cluster has
   already shown that the template deploys. Revised on 13 October 2026 by decision 6: an
   installation of its own.
3. **Step 2 is in this stage:** without it, the golden path's deploy ends in the console.
4. **The contract** (12 October 2026): the template's example contract is the "add a contract" of the
   "done when": it is generated, checked by CI, published in the manifest and called through EHOS.
   TaxVision's own processes come after the stage.
5. **Where the golden path lives** (12 October 2026, revising the answer given with step 0): in a
   file of its own in ehos-tools, `docs/golden-path.md`, which the README's "Getting started" links,
   where a developer starts by installing `ehosctl`; `INSTALLING.md` stays the operator's and links
   it.
6. **One installation for each client** (13 October 2026): TaxVision and Rehmed are each shown to
   a client of their own, so each runs on an installation of its own, with only that application:
   its own server, console, people and record. Stage 10's server is removed. On Oracle's free tier
   the two share its 2 OCPUs and 12 GB, so each takes `--ocpus 1 --memory-gb 6`. Not yet for a
   client's own data: a trial address and the installation's own CA (#248), no backups (#249), no
   mail (#250).

## Not in this stage

- TaxVision's own contract, from its domain material; [#91](https://github.com/EmpoweredHouse/eh-os/issues/91),
  EHOS's TaxVision fixture, waits for it.
- The generated CI as one reusable workflow
  ([ehos-tools#71](https://github.com/EmpoweredHouse/ehos-tools/issues/71)).
- `ehosctl init` into a repository that already exists
  ([ehos-tools#63](https://github.com/EmpoweredHouse/ehos-tools/issues/63)): generating beside it and
  pushing works, and the golden path says how.
- Events between applications: TaxVision's relay publishes to no bus yet.
- Environments other than production, and promotion (Stage 8).
- Making the repositories public, and with it the private-dependency tokens.

## Risks

- **Stage 9 changes the template at the same time.** Its step 7 is the template's sign-in. Each
  step here moves TaxVision only to a released `ehos_app`, so a change in progress there never
  reaches it half-done.
- **The closing test proves less than it says.** The user has watched the assistant bootstrap
  TaxVision, and knows answers a newcomer would not. Rehmed's journal records every place the user
  used what they knew rather than what the golden path says.
- **Private repositories.** Until they are public, a developer outside the organisation cannot
  install `ehosctl` or fetch the engine at all; the test runs inside the organisation.
- **Two installations on one free Oracle account** (#253) had not been run before. With both up,
  Stage 13's server check has no free capacity left, and a resize of either changes the other's
  share.
