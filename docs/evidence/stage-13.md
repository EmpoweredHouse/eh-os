# Evidence · Stage 13 · `ehosctl` for the operator

The record that closes Stage 13, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build.

**Status: closed** on the merge of this record, without a release of EHOS (#444). The stage released
EHOS 0.5.0 in step 1, the first GitHub release of eh-os and the first to carry its chart and
OpenTofu modules (#392). EHOS 0.6.0, the closing test's upgrade target, was released the same day
for Stage 6's step 2 (#413, PR #417) and carries this stage's step 2. `ehosctl` 0.6.0 is released
(step 7), the first release with `install` and `upgrade`. Each step's record of decisions and
proof is its issue under the [Stage 13 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/6),
from step 1's (#392) to step 8's (#437); the plan is
[stage-13-ehosctl-for-the-operator.md](../plans/stage-13-ehosctl-for-the-operator.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `aede477a`, the merge of PR #443, which adds D-95's test alone; `65c0cbc4`, the merge of PR #436, is the stage's last change to what EHOS and its tasks do. #436's own [run 38291525080](https://github.com/EmpoweredHouse/eh-os/actions/runs/38291525080) on `97f9899b` passed every job, Cluster's 123 tests included. `main`'s [run 38302796081](https://github.com/EmpoweredHouse/eh-os/actions/runs/38302796081) on `c0f12d91`, started by hand, passed every job, Cluster's 123 tests included |
| EHOS releases | 0.5.0, tag `v0.5.0` on `46016823`, published by [run 38224100258](https://github.com/EmpoweredHouse/eh-os/actions/runs/38224100258) (PRs #398, #400). 0.6.0, tag `v0.6.0` on `bf493c65`, published by [run 38239383535](https://github.com/EmpoweredHouse/eh-os/actions/runs/38239383535) (PR #417). Each `release.json` names the image and the chart by digest, the modules' archive by SHA-256, and `migrates` (`true` for 0.5.0, `false` for 0.6.0) |
| `ehosctl` | 0.6.0, tag `v0.6.0` on ehos-tools `9c2f6ba5` (ehos-tools#179). Its release run, [38284840450](https://github.com/EmpoweredHouse/ehos-tools/actions/runs/38284840450), passed `e2e` on four platforms, `release`, `publish`, and `install` on four platforms. eh-os pins its binaries by SHA-256 in `Ehos.Dev.Ehosctl` (#436) |
| `ehos_platform` | 0.3.0, tag `ehos_platform-v0.3.0` on ehos-tools `2e8cef2a`, pinned by that commit in eh-os's `mix.exs` (#436). 0.1.0 (`a0601930`, step 2) and 0.2.0 (`3887da30`, step 6) came before it |
| The server | Oracle Cloud, eu-frankfurt-1, installation `check`, 2 OCPUs and 12 GB, made and removed by the closing test on 12 October 2026, 20:25–20:38 UTC (#437) |
| The application | `ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89`, deployed by the closing test |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 13.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| [D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)'s confirmation | pass, one in part | as in the table below | Each item and its proof in the table below; the one in part is under Deviations |
| The server check ([D-85](../adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md)) driven by the released `ehosctl`, installing the previous release by version and upgrading to the newest | pass | `33a3039e`; `ehosctl` 0.6.0 | `mix ehos.server.check --version 0.5.0 --upgrade-to 0.6.0`, then `mix ehos.server.check down --version 0.5.0`, from the user's machine (Deviations). The pinned `ehosctl` 0.6.0, checked by its SHA-256, ran `doctor`, `server up`, `tunnel`, `status`, `install` (0.5.0), `upgrade --to 0.6.0 --yes` and `server down`. Every step `passed`: the check took 12 min 12 s, against no step started after 35 min and the step bounded at 60; `down` took 71 s, against 25 min. From nothing to the application serving: 6.8 min, against Stage 10's 23.4. After the upgrade, ledger's clerk credential from before the upgrade recorded an entry, so the signing keys came through the migrations. `server status` then said "The state has no server" (#437). On a fake `ehosctl`: `test/ehos/dev/server_check_test.exs`, "run/1 with an upgrade" |
| The Cluster job installing the newest release and upgrading to the build under test | pass | `97f9899b`, run 38291525080; run 38261966090 (#426); `c0f12d91`, run 38302796081 | `mix ehos.cluster up --from-release newest` installs EHOS 0.6.0 from GHCR by digest and invites `administrator@ledger.test` into it; the build is deployed over it. `test/cluster/upgrade_test.exs` reads the Helm history (the release's revision, then the build's) and finds that person still the administrator. Run 38291525080 logged "Installing EHOS 0.6.0, which the build will upgrade" and 123 cluster tests passed. Run 38302796081 on `main` (`c0f12d91`) logged the same and passed the same 123 |
| A downgrade refused | pass | `33a3039e`; ehos-tools `9c2f6ba5` | The closing test's last step: `upgrade --to 0.5.0 --yes` failed, its output said "is older", and 0.6.0 still ran (#437; the summary's note shows Burrito's notice instead, #440). By hand on Oracle Cloud in step 6, refused without `--allow-downgrade`, and asked with it (#422). In ehos-tools, `packages/ehosctl/test/ehosctl/upgrade_test.exs`; in eh-os, `server_check_test.exs`, "fails when the downgrade is not refused" |
| Every platform command listed with its plane and kept from the sign-in code ([D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)) | pass | ehos-tools `9c2f6ba5` | `packages/ehosctl/test/ehosctl/command_test.exs` lists `doctor`, `server`, `install` and `upgrade` as `:platform`, fails on a command not listed, and fails when a command outside the governed plane reaches the token store, the credentials or the sign-in code through `mix xref`. It caught `server` reaching `SignIn.request_opts`; the TLS options moved to `Ehosctl.TLS` (ehos-tools#156, #415) |
| `doctor` refusing a missing or wrong tool | pass | ehos-tools `9c2f6ba5` | `packages/ehosctl/test/ehosctl/doctor_test.exs`: a tool missing at its pin is not ready and names `mise install <tool>@<pin>`; without mise every tool is missing; no `ssh`, or no cloud account, is not ready; exit 1 then. A wrong version is a missing pin: `platform_runner_test.exs`, "a pin mise has not installed is a program not found, not another version" (T-13, ehos-tools#147). On the user's machine, exit 0 (#406, #437) |

### D-92's and D-95's *Confirmation*

| Item | Proof |
| --- | --- |
| D-92: the Cluster job passes on the moved code, with the chart from the checkout | #409's Cluster job, and `main`'s run 38234146970 after it (#404); every Cluster run since, on `ehos_platform`'s pinned commit |
| D-92: in Stage 13 it also installs the newest release, then upgrades to the build | As under the Cluster job above |
| D-92: a test in the package fails on a chart or an archive that does not match its digest | in part: `packages/ehos_platform/test/ehos_platform/source_test.exs`, "an archive whose SHA-256 is not the release's is refused, and nothing is unpacked", and "a chart not named by digest is refused" (Deviations) |
| D-92: `Ehosctl.CommandTest` lists `server`, `install`, `upgrade` and `doctor` as `:platform`, kept from sign-in | As under D-87 above |
| D-92: the closing test installs the previous release by version, upgrades to the newest, and is refused a downgrade | As above, #437 |
| D-92: eh-os's release job, run by hand, shows the three new fields, and what is published matches them | [Run 38220895612](https://github.com/EmpoweredHouse/eh-os/actions/runs/38220895612) on `a1fdd863` showed `chart`, `modules` and `migrates` and published nothing. After 0.5.0's tag, `helm pull` by its `chart` digest succeeded and `shasum -a 256 -c` accepted `ehos-modules.tar.gz` (#392) |
| D-95: the check runs on a fake `ehosctl`, and fails without `server up`, `install --version`, `upgrade --to`, `server down` or a downgrade refused | `test/ehos/dev/server_check_test.exs`, "run/1", "run/1 with an upgrade" and "down/1" |
| D-95: `ehos.server.check_test.exs` fails if the task takes `--digest` again | "refuses a digest when it reads its options, the first thing it does", PR #443; it fails with `digest: :string` added to the task's switches |
| D-95: the closing test is a run of this check | #437, above |

## The roadmap's "done when"

From [ROADMAP.md, Stage 13](../ROADMAP.md#stage-13--ehosctl-for-the-operator).

| Part | Result | Notes |
| --- | --- | --- |
| Someone with the cloud's credentials and no checkout of eh-os makes a server, installs EHOS on it and upgrades it with `ehosctl` | pass, on Oracle Cloud | The closing test, every step's work done by the released `ehosctl` 0.6.0 (#437). Each command also ran by hand with the binary alone: `server` (#415), `install` (#421), `upgrade` with the invited person kept (#422). `docs/INSTALLING.md` installs and upgrades with `ehosctl` alone (#436) |
| No Mix task does any of it any more | pass | `mix ehos.server` and `mix ehos.install` were removed with their tests in `6559767b` (#436). `mix ehos.cluster` keeps the local cluster, a developer's |
| CI's Cluster job still tests the same installation code through `mix ehos.cluster` | pass | `ehos_platform` is the code `ehosctl` compiles in and `mix ehos.cluster` calls, pinned by its tag's commit (D-92); Cluster passed on it in #409, #426 and #436 |

## Found by the stage and fixed in it

- **`mise exec` read the current directory's mise configuration**, so a repository's `mise.toml`
  could run its own `kubectl` with the operator's credentials. Reproduced; the runner now runs the
  binary `mise which` names from a private directory (ehos-tools#147, T-13, #406).
- **EHOS's chart was pulled with no credential.** `install` would have failed after the
  prerequisites and the CA; the fix (ehos-tools `fb964f3`) was checked against GHCR, and the fault
  itself shown there by a stale Burrito payload (#421, ehos-tools#158).
- **`install` read the last Helm revision whatever its status**, so a failed first install read as
  running its version. `installed/1` now reads the last deployed one (#421, #422).
- **The release job's Prepare could swap what is published.** The chart, modules and notes are
  made in a job that compiles nothing, and each publishing job checks them (#392, PR #398).
- **The Cluster job's one token read eh-os's private releases too**, and became the pull
  credential copied into every environment; releases are now read with `EHOS_RELEASE_TOKEN` (#426).
- **The server check would have failed at its third step in CI**: `tunnel` and `status` ran
  without `--ssh-key`. Found by #436's review.
- **Faults fixed on the way:** #220 and #291 in step 2 (ehos-tools#145); ehos-tools#165 (a tool's
  output printed unescaped) and ehos-tools#174 (a failed read of the pull credential taken as
  none) in step 7 (ehos-tools#178).

## Left open

Under the milestone, each with why it waits:

- #408: the chart values the installer sets are tested against nothing, and Boundary does not keep
  `ehos_platform` out of the product;
- #435: the server check's OpenTofu, Helm and kubectl are pinned by version, not by checksum;
- #438: the Server check workflow has never run, and its `server-check` environment does not
  exist;
- #440: the server check's summary shows `ehosctl`'s unpacking notice instead of what it said.

In ehos-tools: ehos-tools#144 (a wedged tunnel at `down`, a stale `Available`, `run_bounded`
without `kill`), #155 (two `server` commands on one installation at once), #157 (`server up` admits
one public address), #158 (`maintenance uninstall` removes other versions' payloads under a
running binary), #162 (the runner asks mise on every call) and #176 (`Refusal.shown/1` escapes with
`inspect`).

Not in this stage, by the plan: backups and a restore (#249), the runs on AWS and GCP (#273).

## Deviations

- **The closing test ran from the user's machine**, through `mix ehos.server.check`, not the
  Server check workflow, by the user's choice on 12 October 2026 (#437). The same task drives the
  same pinned `ehosctl`; what only the workflow shows (the environment's secrets, the App's token,
  a GitHub runner's timings) waits for its first run, #438. D-85 and D-95 are unchanged.
- **Oracle's console was not read after the run.** "Nothing left at the provider" rests on `down`'s
  exit 0 and `server status` reading an empty state (#437).
- **EHOS 0.6.0 is not this stage's release.** It was released for Stage 6's step 2 (#413, PR #417),
  and its `release.json` says `migrates: false`, so `upgrade`'s question before a release that
  migrates was never asked on a real cluster. `upgrade_test.exs` in ehos-tools covers it (#422).
- **`ehosctl` 0.5.0 went out with `server` alone**, released from Stage 6's session (ehos-tools#159),
  not with the whole platform plane as the plan said; 0.6.0 is the first with `install` and
  `upgrade`. Its tag was made by another session on its own release pull request, ehos-tools#179,
  which also pins `ehos_app` 0.9.0 (#429).
- **Steps 4 to 6 ran on Oracle Cloud by hand with binaries built from ehos-tools before a release:**
  `b5366b80` (#415), `bfa7e7d` (#421), `b13a151` (#422).
- **An EHOS made with `mix ehos.install`** is recognised by its image's digest. Step 6 expected
  Stage 10's `trial` to match no release; it ran 0.6.0's image and matched it. It was read and
  refused a downgrade, not upgraded, and `--allow-unrecorded` is shown by tests alone (#422).
- **The platform tools run through `mise which`, not `mise exec`** as D-92 and the plan say.
  T-13 says so since its review (ehos-tools#147, #406).
- **D-92's chart test:** a release's chart is refused unless named by digest, and Helm checks the
  digest when it pulls; no test in the package pulls a chart whose content differs.
