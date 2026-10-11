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
| EHOS | TODO(step 14): `main` at the commit whose Cluster job ran the closing test, and its run |
| `ehosctl` | 0.3.0, tag `v0.3.0` on ehos-tools `a602b96`. Its release run, [38167911222](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38167911222), passed `e2e` on four platforms, `release`, `publish`, and `install` through mise on four platforms. The closing test pins its binaries by the SHA-256 the release published (`Ehos.Ehosctl`, PR #384) |
| `ehos_app` | TODO(step 15): 0.8.0, its tag, and the run of its workflow on ehos-ledger |
| eh-os-contract | 0.3.0, released in step 13 (eh-os-contract#277); `ehos_app` 0.7.0 and 0.8.0 pin it by its commit (ehos-tools' T-11) |
| The application | [EmpoweredHouse/ehos-ledger](https://github.com/EmpoweredHouse/ehos-ledger) `main` at `e21697c`: its image, deployed by the closing test, and its checkout, which `verify` checks |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 7.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| P-4 for the CLI and the API, for every action of the console | pass | `8cd8ec8` (PR #377), `2bf4349`, `114566c`, `40ea29a`, `e551acc`; ehos-tools `766133c` | Every action the audit record names (`Ehos.Audit.actions/0`) has a row in [docs/ehosctl.md](../ehosctl.md), "The console's actions": the route of `/api/v1` that does it, or why there is none (signing in, a password and an email address stay in the browser). `test/ehos_web/console_actions_test.exs` fails on an action without a row, a row without an action, or a route the router lacks. The four gaps it found are closed: a deployment's preview (#373, PR #379), the agreements (#374, PR #380), signing terminals out (#375, PR #381), and a credential's refusal through `/oauth/token` recorded as the console records it (#376, PR #378), each route with its command (ehos-tools PRs #112, #114, #115). Every route of `/api/v1` names the `ehosctl` command that calls it, held by `test/ehos_web/ehosctl_routes_test.exs` (#365). TODO(step 14): the console-against-API refusal tests |
| The `ehos.yaml` corpus in A.3 | pass | `7818e21` | Each known-bad file of `test/support/fixtures/ehos_yaml/refused/` (a hostname, a connection string, a secret value, a claim of a grant, and D-51's) is refused with its path and line (`test/ehos/applications/ehos_yaml_test.exs`, "holds the refusals D-51 and A.3 name"). `POST /api/v1/ehos-yaml/check`, which `ehosctl verify` asks, answers the same reasons (`test/ehos_web/controllers/ehos_yaml_controller_test.exs`), and `verify` prints each with its path and line (ehos-tools #94, #355) |
| A refusal through the CLI leaves the same record as through the API (FM-21) | TODO(step 14) | | The closing test's fifth part: the colleague's `ehosctl call` to ledger, which no role of theirs grants, is refused, and its audit row is the one the same call through `/api/v1` leaves (`test/cluster/ehosctl_test.exs`). `call` asks EHOS for a capability no role grants rather than refusing it itself, so the refusal is EHOS's or the application's and is recorded (ehos-tools' T-12, ehos-tools PR #116) |
| `installation` refused and recorded without a platform capability (D-82) | TODO(step 14) | `c73c22e` (PR #352) | The closing test's sixth part: `installation` answers a holder of a platform capability, and refuses the colleague, recorded as the console records it. In Check, `test/ehos_web/controllers/installation_controller_test.exs` and the page's tests (#349) |
| The confirmations of [D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md) | pass | as the rows above; ehos-tools `a763457` | Its first and third are the rows above. Its second: `Ehosctl.CommandTest` lists every command with its plane and fails on one not listed, or on a governed command that names `kubectl`, `helm`, `tofu` or `ssh` (ehos-tools PR #74, #315) |

## The roadmap's "done when"

From [ROADMAP.md, Stage 7](../ROADMAP.md#stage-7--ehosctl).

| Part | Result | Notes |
| --- | --- | --- |
| A developer signs in, sees their roles and calls a command on a running application from the terminal | TODO(step 14) | The closing test, in CI's Cluster job, with the released binary: `login` through EHOS's log-in page, `roles`, `deploy` of ehos-ledger's image by digest, and `call`, accepted and decided as the developer's (`test/cluster/ehosctl_test.exs`, its first four parts) |
| Every action of the console has a route in the API and a command | pass | The table of the console's actions and the table of routes in [docs/ehosctl.md](../ehosctl.md), each held to the code by a test, as under P-4 above |
| A refusal is recorded as carefully as a success, the same through each surface | TODO(step 14) | FM-21 and D-82 above. Each route calls the function the console calls, so one decision is made and recorded, with `via: api` (steps 5 to 11) |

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
- **A credential refused through `/oauth/token`** was recorded as `invalid_target` in platform
  scope, where the console records `no_capability` in the application's (#376, PR #378).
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
ehos-tools#80 (no cap on the size of an answer `ehosctl` reads), ehos-tools#71 (the template's
CI as one reusable workflow) and ehos-tools#63 (`init` into an existing repository).

## Deviations

- **`ehosctl` was released once, in step 14**, not at the end of each step, by the user's choice
  (9 to 11 October 2026): steps 2 to 13 were checked by hand on the local cluster with binaries
  built from ehos-tools `main`, and their issues say so.
- **The browser in the closing test** is played over HTTP with a cookie jar, as Stage 9's closing
  test does, not by a real browser (#371).
- **Step 3's conformance gate** ran on a workstation, because CI's Conformance job could not pull
  from Docker Hub that day (#319).
