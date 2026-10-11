# Evidence · Stage 7 · `ehosctl`

The record that closes Stage 7, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build.

**Status: closed** on the merge of this record, without a release of EHOS. `ehosctl` 0.3.0 is
released (step 14), the first release with every command of the stage, and `ehos_app` 0.8.0 makes
a generated project's CI run it (step 15). Each step's record of decisions and proof is its issue
under the [Stage 7 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/5), from step 1's
(#314) to step 15's (#385); the plan is [stage-7-ehosctl.md](../plans/stage-7-ehosctl.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `7818e21`, the merge of PR #384, the stage's last code; `9b8327f` merged step 14's plan row (PR #386). `main`'s [run 38172116894](https://github.com/EmpoweredHouse/eh-os/actions/runs/38172116894) on `7818e21`, started by hand, passed every job, Cluster with the closing test included; #384's own [run 38169521945](https://github.com/EmpoweredHouse/eh-os/actions/runs/38169521945) passed Cluster's 119 tests |
| `ehosctl` | 0.3.0, tag `v0.3.0` on ehos-tools `a602b96`. Its release run, [38167911222](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38167911222), passed `e2e` on four platforms, `release`, `publish`, and `install` through mise on four platforms. The closing test pins its binaries by the SHA-256 the release published (`Ehos.Ehosctl`, PR #384) |
| `ehos_app` | 0.8.0, tag `ehos_app-v0.8.0` on ehos-tools `6e30425`, published by [run 38174168291](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38174168291) (PRs #119, #120). The workflow it writes passed on ehos-ledger in [run 38173292196](https://github.com/EmpoweredHouse/ehos-ledger/actions/runs/38173292196) (#385) |
| eh-os-contract | 0.3.0, released in step 13 (eh-os-contract#277); `ehos_app` 0.7.0 and 0.8.0 pin it by its commit (ehos-tools' T-11) |
| The application | [EmpoweredHouse/ehos-ledger](https://github.com/EmpoweredHouse/ehos-ledger) `main` at `e21697c`: its image, deployed by the closing test, and its checkout, which `verify` checks |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 7.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| P-4 for the CLI and the API, for every action of the console | pass | `8cd8ec8` (PR #377), `2bf4349`, `114566c`, `40ea29a`, `e551acc`; ehos-tools `766133c` | Every action the audit record names (`Ehos.Audit.actions/0`) has a row in [docs/ehosctl.md](../ehosctl.md), "The console's actions": the route of `/api/v1` that does it, or why there is none (signing in, a password and an email address stay in the browser). `test/ehos_web/console_actions_test.exs` fails on an action without a row, a row without an action, or a route the router lacks. The four gaps it found are closed: a deployment's preview (#373, PR #379), the agreements (#374, PR #380), signing terminals out (#375, PR #381), and a credential's refusal through `/oauth/token` recorded as the console records it (#376, PR #378), each route with its command (ehos-tools PRs #112, #114, #115). Every route of `/api/v1` names the `ehosctl` command that calls it, held by `test/ehos_web/ehosctl_routes_test.exs` (#365). The same forbidden request through the console and through the API leaves the same audit row, compared on its actor, action, capability, outcome, reason and scope (`via`, the surface, differs by design), for each of those four routes (`agreement_controller_test.exs`, `terminals_api_test.exs`, `deployment_controller_test.exs`, `sign_in/terminal_test.exs`). The routes of steps 5 to 11 call the console's own functions, which decide and record, and their tests check each refusal's record with `via: api` (see Deviations) |
| The `ehos.yaml` corpus in A.3 | pass | `7818e21` | Each known-bad file of `test/support/fixtures/ehos_yaml/refused/` (a hostname, a connection string, a secret value, a claim of a grant, and D-51's) is refused with its path and line (`test/ehos/applications/ehos_yaml_test.exs`, "holds the refusals D-51 and A.3 name"). `POST /api/v1/ehos-yaml/check`, which `ehosctl verify` asks, answers the same reasons (`test/ehos_web/controllers/ehos_yaml_controller_test.exs`), and `verify` prints each with its path and line (ehos-tools #94, #355) |
| A refusal through the CLI leaves the same record as through the API (FM-21) | pass | `7818e21`, Cluster in run 38172116894 | The closing test's fifth part: the colleague's `ehosctl call` to ledger, which no role of theirs grants, is refused, and its audit row is the one the same call through `/api/v1` leaves (`test/cluster/ehosctl_test.exs`). `call` asks EHOS for a capability no role grants rather than refusing it itself, so the refusal is EHOS's or the application's and is recorded (ehos-tools' T-12, ehos-tools PR #116). It passed on the released `ehosctl_linux_x64`, checked against its pinned SHA-256 (#371) |
| `installation` refused and recorded without a platform capability (D-82) | pass | `7818e21`, run 38172116894; `c73c22e` (PR #352) | The closing test's sixth part: `installation` answers a holder of a platform capability, and refuses the colleague, recorded as the console records it. In Check, `test/ehos_web/controllers/installation_controller_test.exs` and the page's tests (#349) |
| The confirmations of [D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md) | pass | as the rows above; ehos-tools `a763457` | Its first and third are the rows above. Its second: `Ehosctl.CommandTest` lists every command with its plane and fails on one not listed, or on a governed command that names `kubectl`, `helm`, `tofu` or `ssh` (ehos-tools PR #74, #315) |

## The roadmap's "done when"

From [ROADMAP.md, Stage 7](../ROADMAP.md#stage-7--ehosctl).

| Part | Result | Notes |
| --- | --- | --- |
| A developer signs in, sees their roles and calls a command on a running application from the terminal | pass, in CI on the local cluster | The closing test, in CI's Cluster job, with the released binary: `login` through EHOS's log-in page, `roles`, `deploy` of ehos-ledger's image by digest, and `call`, accepted and decided as the developer's (`test/cluster/ehosctl_test.exs`, its first four parts), in run 38172116894 on `7818e21`; the same seven parts passed locally on the released `ehosctl_macos_arm64` (#371) |
| Every action of the console has a route in the API and a command | pass | The table of the console's actions and the table of routes in [docs/ehosctl.md](../ehosctl.md), each held to the code by a test, as under P-4 above |
| A refusal is recorded as carefully as a success, the same through each surface | pass | FM-21 and D-82 above. Each route calls the function the console calls, so one decision is made and recorded, with `via: api` (steps 5 to 11) |

## Found by the stage and fixed in it

- **`ehosctl call` refused by itself what no role grants**, so EHOS never saw the refusal and
  recorded nothing, while the console's same request was recorded. `call` and `credential` now ask
  EHOS whenever the application is listed for the person (ehos-tools' T-12, ehos-tools PR #116,
  the user's choice before the tag; #371).
- **Four actions of the console had no route, or another record:** #373 to #376, above.
- **The closing test's review** (#384) found that an older unpacked Burrito build could run despite
  a correct checksum, that mise-action exported the job's token to every later step, that the
  release token reached every process the cluster tests start, and that the evidence tags were on
  the wrong tests. All were fixed before the merge.
- **EHOS's API refused in several shapes.** Every route now refuses as `{"error", "message"}`, in
  the console's sentences and [docs/refusals.md](../refusals.md)'s codes (steps 1, 5, 7 to 10).

## Left open

Under the milestone, each with why it waits:

- #317: the audit page shows a refusal's code instead of its sentence;
- #322: sign-in's public endpoints have no limit per address;
- #323: binding the terminal's log-in to the request the person saw, through the login form;
- #331: listing an agent's platform role asks once per capability;
- #341: listing an application's versions reads every version it ever had;
- #346: an agent cannot be removed, so a person at the cap of 200 can never create another;
- #350: every reading of the installation lists the whole cluster again;
- #351: a Kubernetes client error's message can put the service account's token in a log line;
- #353: a negative or overflowing amount in the installation's reading;
- #360: a release's image is trusted by a tag and an unsigned annotation; a signed provenance needs
  GitHub Enterprise Cloud or a public repository, the user's decision;
- #367: `mix ehos.cluster deploy` can leave the GitHub token's file behind.

In ehos-tools: ehos-tools#113 (`ehosctl login`, run again, leaves the sign-in it replaces live),
ehos-tools#80 (no cap on the size of an answer `ehosctl` reads), ehos-tools#118 (the template's
CI exports the job's token to every step, and pins neither mise nor its actions by SHA),
ehos-tools#71 (the template's
CI as one reusable workflow) and ehos-tools#63 (`init` into an existing repository).

## Deviations

- **`ehosctl` was released once, in step 14**, not at the end of each step, by the user's choice
  (9 to 11 October 2026): steps 2 to 13 were checked by hand on the local cluster with binaries
  built from ehos-tools `main`, and their issues say so.
- **The browser in the closing test** is played over HTTP with a cookie jar, as Stage 9's closing
  test does, not by a real browser (#371).
- **P-4's comparison of the console and the API** is row against row for the four routes step 14
  added, and for `call` and `installation` in the closing test. The plan asked for it on every
  action with a route. The routes of steps 5 to 11 are not compared that way: each calls the
  function the console calls, which makes the decision and writes the record, so one record is
  made either way, and each route's tests check its refusal is recorded with `via: api`.
- **The template's CI** needs the CI App's *Attestations: read*, which mise asks for even though
  ehos-tools' releases have no attestations while it is private (#360). The user granted it on
  11 October 2026. `ehosctl`'s binary is checked by its SHA-256 in the workflow instead (#385).
- **Step 3's conformance gate** ran on a workstation, because CI's Conformance job could not pull
  from Docker Hub that day (#319).
