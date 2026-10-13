# Evidence · Stage 6 · Application template

The record that closes Stage 6, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, a run, an issue or a pull request.

**Status: closed** on the merge of this record, without a release of EHOS. The stage released
EHOS 0.6.0 in step 2 (#413, PR #417), which both of its installations run. Its developer's side is
in ehos-tools: `ehos_app` 0.8.1 and `ehosctl` 0.4.0 were released for step 1, `ehosctl` 0.5.0 for
step 2, and `ehos_app` 0.9.1 for what moving TaxVision to 0.9.0 found. The closing test ran on
`ehosctl` 0.6.0, released by Stage 13 (ehos-tools#179), and the `ehos_app` 0.9.0 it generates.
Each step's record of decisions and proof is its issue under the
[Stage 6 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/7), from step 1's (#396) to
step 5's (#447); the plan is
[stage-6-application-template.md](../plans/stage-6-application-template.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `3d1fd80b`, the merge of PR #445 (`INSTALLING.md` alone); its [run 38371078471](https://github.com/EmpoweredHouse/eh-os/actions/runs/38371078471) passed every job it ran, Cluster skipped since nothing it installs changed. The stage's last change to what EHOS does is PRs #416 (the deployments route) and #414 (#410), released in 0.6.0 |
| EHOS release | 0.6.0, tag `v0.6.0` on `bf493c65`, published by [run 38239383535](https://github.com/EmpoweredHouse/eh-os/actions/runs/38239383535) (PR #417); PR #420 moved `main` to `0.7.0-dev` |
| `ehosctl` | 0.4.0, tag `v0.4.0` on ehos-tools `2e1131d2`, published by [run 38225017366](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38225017366) (PR #139). 0.5.0, tag `v0.5.0` on `ee4e43e4`, published by [run 38245883303](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38245883303) (PR #159). 0.6.0, tag `v0.6.0` on `9c2f6ba5`, whose [run 38284840450](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38284840450) passed `e2e` on four platforms, `release`, `publish` and `install` on four (PR #179). 0.7.0 (`v0.7.0` on `287e876b`, generating `ehos_app` 0.10.0) was released before the closing test and not used by it |
| `ehos_app` | 0.8.1, tag `ehos_app-v0.8.1` on ehos-tools `d6f90c19`, [run 38221203432](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38221203432) (PR #133). 0.9.0 on `96775ad7`, [run 38274863806](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38274863806), what `ehosctl` 0.6.0's `init` generates. 0.9.1 on `47aad7cb`, [run 38287829125](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38287829125) |
| eh-os-contract | 0.3.0 (`v0.3.0`, `3304f355`), which `ehos_app` 0.9.0 pins by its commit (ehos-tools' T-11) |
| The golden path | ehos-tools' [`docs/golden-path.md`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/golden-path.md) at `ee642da8`, the merge of ehos-tools#193, written for `ehosctl` 0.6.0; eh-os's `docs/INSTALLING.md` §3–§7 at `6d064884` (PR #442), corrected at `3d1fd80b` (PR #445) |
| The installations | Oracle Cloud's free tier in two halves, each `--ocpus 1 --memory-gb 6`, each with EHOS 0.6.0 and one application: `taxvision` at `92.5.3.194` and `rehmed` at `141.147.20.58` (decision 6) |
| TaxVision | [EmpoweredHouse/ehos_taxvision](https://github.com/EmpoweredHouse/ehos_taxvision) `main` at `5bfcc40`, on `ehos_app` 0.9.0; [run 38287693166](https://github.com/EmpoweredHouse/ehos_taxvision/actions/runs/38287693166) passed `check`, both images and `publish`, and its image is what `taxvision` runs |
| Rehmed | [EmpoweredHouse/ehos_rehmed](https://github.com/EmpoweredHouse/ehos_rehmed) `main` at `7d18360f`, the one commit `ehosctl init rehmed` made, on `ehos_app` 0.9.0 (`96775ad7` in its `mix.lock`); [run 38361652863](https://github.com/EmpoweredHouse/ehos_rehmed/actions/runs/38361652863) passed `check`, both images and `publish`, and published `ghcr.io/empoweredhouse/ehos_rehmed@sha256:6ae8a68b2b4992f098c1ac22ed517ed5350ecce175a0f49899cbd291fee89b1c` with its manifest |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 6.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| The Stage 2 empty-project test, run from the template | pass | ehos-tools `9c2f6ba5`, run 38284840450; `251ddf0c`, run 38319584432 | ehos-tools' `e2e` job, on macOS arm64 and x64 and Linux x64 and arm64: the released binary alone on the path, with only mise installed, runs `ehosctl init shop`, which adds `eh_os_contract` as a dependency and declares the example contract; then `mix ecto.setup` and `mix precommit`, whose last step, `mix eh_os_contract.check`, gives the report. Nothing is copied by hand. It passed in `ehosctl` 0.6.0's release run, and in [run 38319584432](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38319584432), started by hand on ehos-tools#202's branch, which also checks that the project's first branch is `main` under a git whose default is `master` (ehos-tools#190) |
| P-2 | pass, by inspection | Rehmed `7d18360f` | Decided on #447 from what the template generates and what Rehmed commits (below); no test runs P-2's two checks in a generated project (Deviations) |
| A second application generated with its example contract | pass | Rehmed `7d18360f` | `ehosctl init rehmed`, pushed as one commit; the example contract is `lib/rehmed/contracts/entries.ex`. TaxVision was the first (#411) |
| … passing CI | pass | run 38361652863 | On `main`, from the push: `check` (`ehosctl verify`: the lock, the format, the compile, the tests, the contract check, the manifest), the image for each architecture, and `publish` |
| … deployed through EHOS | pass | `rehmed`, EHOS 0.6.0 | `ehosctl deploy rehmed --env production` printed `active`; `ehosctl apps show rehmed` says `production … active`; `role-bindings bind rehmed.clerk`, then a credential issued for `rehmed` in `production` for `call`. Rehmed answers at `https://rehmed.production.ehos.141-147-20-58.sslip.io` (#447) |
| … by a person following the golden path alone | in part | `ehosctl` 0.6.0; golden path `ee642da8` | The user ran every command, steps 0 to 10, in about fifteen minutes. They had walked the same path for TaxVision with the assistant the night before, and a script derived from the golden path was beside it (#447; Deviations) |
| … every question it had to ask recorded and answered | in part | — | One question: SSH from a network with two public addresses. It is ehos-tools#157, which Stage 13 had filed the day before on the same network and which is still open (ehos-tools#208, filed by the test, is closed as its duplicate), so recorded but not yet answered in the golden path or by `ehosctl`. Rehmed has no journal: the user said there was nothing else to write (#447) |

### P-2 for a generated project

From #447, the assistant's assessment:

| What the project has | Why P-2 holds |
| --- | --- |
| The manifest, the one artifact derived from the application's declarations | `mix eh_os_contract.manifest` writes it into `_build/` from the contracts; it is never committed (Rehmed's tree has none), CI's `ehosctl verify` makes it again on every run, and `publish` ships that run's manifest with its image |
| `ehos.yaml` | Written by hand and checked against EHOS's schema, by `verify` and by EHOS at `deploy` |
| The sections between `ehos_app:` markers in the docs | The template's own text, rewritten by the next `mix ehos_app.install`; not derived from the application's declarations, so outside P-2 |

## The roadmap's "done when"

From [ROADMAP.md, Stage 6](../ROADMAP.md#stage-6--application-template).

| Part | Result | Notes |
| --- | --- | --- |
| Someone outside the team | in part | The user, who wrote none of the golden path (the assistant did; decision 1), not someone outside the organisation. While the repositories are private, nobody outside it can install `ehosctl` or fetch the engine (the plan's risks) |
| … can create a new application from the template | pass | Rehmed, `ehosctl init rehmed` (`7d18360f`) |
| … add a contract | pass, by decision 4 | The template's example contract stands for it: generated, checked in CI, published in the manifest and called through EHOS. Neither application has a contract of its own yet |
| … see CI pass | pass | Rehmed's run 38361652863; TaxVision's run 38287693166 |
| … and deploy it through EHOS | pass | Rehmed on `rehmed`, TaxVision on `taxvision`, each with `ehosctl deploy`, which waited until `active` (#447; TaxVision's [journal](https://github.com/EmpoweredHouse/ehos_taxvision/blob/main/docs/journal.md), `ec8b23f`) |
| … without asking us | in part | Rehmed was stuck once (ehos-tools#157), and the path was walked with the assistant's help the night before |

## The plan's goals

The stage was shaped around five goals of the user's (the plan, 12 October 2026).

| Goal | Result |
| --- | --- |
| 1 · An empty TaxVision project made from the template | Kept, with its example contract, and moved by the documented path: to `ehos_app` 0.8.1 (`1af8888`, #396) and 0.9.0 (`4094da4`, `ed6dc84`) |
| 2 · `ehosctl` shown to work, with a developer experience that needs no one to explain it | Everything TaxVision tripped on in step 1 fixed and released (#396); `deploy` waits and says whether the deployment became active (#413); used with `ehosctl` alone on two installations. Not shown for a newcomer (Deviations) |
| 3 · TaxVision deployed to the production cluster | Done on Stage 10's server with `ehosctl` 0.4.0 (#411), and moved to an installation of its own, `taxvision`, by the golden path (decision 6; journal `ec8b23f`) |
| 4 · The golden path written down | ehos-tools#193 and PR #442 (#439); every [doc] and [trap] finding of TaxVision's journal answered or open, as #439 maps them |
| 5 · The user makes Rehmed by following it alone | In part, as above (#447) |

## Found by the stage and fixed in it

- **What TaxVision tripped on in its first days** (step 1, released in `ehos_app` 0.8.1 and
  `ehosctl` 0.4.0): mise hid a new release behind `minimum_release_age` (ehos-tools#124), `versions`
  named a project's template by a bare commit (ehos-tools#122), a CA file with no certificate flooded
  the terminal (ehos-tools#123), and the example contract raised a notice on day one
  (ehos-tools#125). On the way, 0.3.0's update notice named `mise upgrade ehosctl`, which matches
  no tool mise knows (ehos-tools PR #126).
- **Nothing in the terminal said whether a deployment became active.** EHOS 0.6.0 reads an
  application's deployments through `/api/v1`, and `ehosctl` 0.5.0's `deploy` waits for the outcome
  and `apps show` names each environment's state (#413, PR #416, ehos-tools#150).
- **Every command needed `EHOSCTL_CA_FILE`**: `ehosctl login` keeps the installation's CA since
  0.5.0 (ehos-tools#148, T-14).
- **A sign-in link after an interrupted `ehosctl login` returned to the log-in page without a word**
  (#410, PR #414, in EHOS 0.6.0).
- **`ehos_app` 0.9.0 kept a skill's `LICENSE` as the developer's**, since the file was released
  without its last newline; fixed in 0.9.1, found moving TaxVision.
- **Twenty-four points in the golden path and `INSTALLING.md`**, found by two rounds of two
  reviews and all fixed before the merge, among them PostgreSQL published on every interface, the
  CI App's key travelling to every developer, and a note after a pasted `rm -rf` read by zsh as
  more paths to remove (#439).
- **From the walk to TaxVision's own installation** (TaxVision's journal, `ec8b23f`), merged in
  ehos-tools and not yet released: platform commands took the signed-in installation's name, which
  names no server (ehos-tools#194), `versions` took any Mix project for an application
  (ehos-tools#195), and `init` left the first branch to git, `master` on Linux, where CI publishes
  nothing (ehos-tools#190), all in ehos-tools PR #202; a generated application opened on Phoenix's
  welcome page with no page that needs a person (ehos-tools#198, PR #207). `INSTALLING.md` §4 and
  §7 were corrected in PR #445.

## Left open

Under the milestone, each with why it waits:

- #418: the test that renewals are limited to sixty a minute fails when its requests cross a
  minute; seen once on `main`, and a re-run passed. The limit is right; the test needs a clock it
  sets, which nothing else in the stage needed;
- #441: without mail, only the operator gives a person who forgot their password a way back in;
  it waits for a decision on who may hand out such a link, or for mail (#250);
  ehos-tools#197 would make the operator's way one `ehosctl` command;
- #446: a new sign-in link leaves the person's earlier one valid for up to 15 minutes; found by
  ehos-tools PR #204 on the last day, and to be changed together with the console's invitation.

In ehos-tools, open at the time of writing:

- ehos-tools#157, the closing test's one question: `server up` admits one of a network's two
  public addresses and the wait for SSH never says why. Stage 13 filed it on the same network the
  day before; ehos-tools#208, filed again by the test, is closed as its duplicate;
- ehos-tools#197, `ehosctl server invite`, with its pull request ehos-tools#204 open: the first
  invitation and a new sign-in link are still a `kubectl exec` line;
- ehos-tools PR #199, still open, which corrects the golden path's step 10: on `main` it still
  says that opening an application's address sends a person to EHOS to sign in;
- ehos-tools#63, `init` into a repository that already exists (not in this stage; the golden path
  says how to generate beside it);
- ehos-tools#67, CI's deprecated `app-id`: moving to `client-id` needs a new secret in every
  application's repository, for no change a developer sees (#396);
- ehos-tools#71, one reusable CI workflow for generated applications (not in this stage);
- ehos-tools#80, no byte bound on an answer from EHOS or an application (#413);
- ehos-tools#127, `EHOSCTL_CA_FILE` decoded on every request (#396);
- the reviews' follow-ups: ehos-tools#200 and #201 (from PR #204), #203 (from PR #202), #205 and
  #206 (from PR #207).

What the stage merged in ehos-tools after `ehosctl` 0.7.0 (PRs #202 and #207) is in no release
yet, so a developer installing the newest `ehosctl` still meets ehos-tools#190, #194, #195 and #198.

Not in this stage, by the plan: TaxVision's own contract, and with it #91; events between
applications; environments other than production (Stage 8); a client's own data on an installation,
which waits for its own domain and certificates (#248), backups (#249) and mail (#250); the pull
credential that reads every package its owner sees (#219, Stage 10).

## Deviations

- **The closing test proves less than it says**, as the plan's risk foresaw (#447). The night
  before, the user walked the same path for TaxVision with the assistant explaining each step; a
  script derived from the golden path was open beside it during the test; and Rehmed kept no
  journal, so what a newcomer would have asked is not known. The test shows that the path works for
  someone who has walked it once.
- **Stage 10's server was removed** on the night of 12 to 13 October 2026, by the user, with
  appunite-equipment and the TaxVision step 3 deployed on it (decision 6, TaxVision's journal
  `ec8b23f`). Step 3's proof (#411) and step 4's commands, taken from that server, now describe an
  installation that no longer exists.
- **TaxVision and Rehmed each run on an installation of their own**, `taxvision` and `rehmed`, not
  on the shared production cluster the plan named (decision 2, revised by decision 6 on 13 October
  2026): each is to be shown to a client of its own. They split Oracle's free tier, so Stage 13's
  server check has no free capacity left while both are up.
- **The template's example contract stands for "add a contract"** (decision 4). Neither
  application has a contract of its own; TaxVision's waits for its domain material.
- **P-2 rests on inspection.** P-2's test regenerates what is committed and fails on a difference;
  a generated project commits nothing derived, so there is nothing for it to diff, and a hand edit
  of the manifest is lost when CI makes it again. No test in ehos-tools or in an application holds
  that a generated project keeps it so.
- **The closing test used `ehosctl` 0.6.0**, for which the golden path is written, while 0.7.0 was
  already released; Rehmed's `mix.lock` (`ehos_app` 0.9.0 at `96775ad7`) shows it.
- **Follow-up pull requests at the time of writing:** ehos-tools #202 (#190, #194, #195) and #207
  (#198) merged, not released; ehos-tools #199 (the golden path's sign-in) and #204 (`server invite`,
  #197) open; eh-os PR #445 (`INSTALLING.md` §4 and §7) merged.
- **A deployment that fails was not run on a cluster** (decided on #439): its exit 1 and output are
  shown by `ehosctl`'s tests, and the golden path describes them from there.
