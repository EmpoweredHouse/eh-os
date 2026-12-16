# The images an environment runs

Status: done · 2026-12-16 · target branch `main`

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). The plan
runs beside the stages and builds [D-237](../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md) (accepted).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-237, accepted 15 December 2026, lands with phase 1 |
| 1 · EHOS refuses an image the installation would not run | ☑ | [#2557](https://github.com/EmpoweredHouse/eh-os/issues/2557), [#2580](https://github.com/EmpoweredHouse/eh-os/pull/2580) |
| 2 · A pipeline is narrowed to its own repository | ☑ | [#2558](https://github.com/EmpoweredHouse/eh-os/issues/2558), [#2590](https://github.com/EmpoweredHouse/eh-os/pull/2590) |
| 3 · The chart allows the GitHub App owner's organization | ☑ | [#2559](https://github.com/EmpoweredHouse/eh-os/issues/2559), [#2585](https://github.com/EmpoweredHouse/eh-os/pull/2585) |
| 4 · ehosctl writes and keeps the owner | ☑ | [#2559](https://github.com/EmpoweredHouse/eh-os/issues/2559), [ehos-tools#1662](https://github.com/EmpoweredHouse/ehos-tools/issues/1662), [ehos-tools#1663](https://github.com/EmpoweredHouse/ehos-tools/pull/1663) |

**Current:** all four steps are merged.

**Next:** nothing in this plan. EHOS 0.42.0 and `ehosctl` 0.72.0 carry all four steps, with
[ehos-tools#1664](https://github.com/EmpoweredHouse/ehos-tools/issues/1664) (the removal of a moved prefix), and
[#2603](https://github.com/EmpoweredHouse/eh-os/issues/2603) put them in the architecture and `INSTALLING.md`. Left as a
follow-up: [ehos-tools#1670](https://github.com/EmpoweredHouse/ehos-tools/issues/1670).

## In short

An installation runs only images from the registry paths that its operator allows. A company
outside EmpoweredHouse deployed an application whose image was under its own path. EHOS accepted
the deployment, and no pod started. After ten minutes the deployment failed with no reason, and
someone had to change the cluster by hand. After this work, EHOS refuses such an image at once, and
the refusal names the allowed paths and the command that adds one. The path of the company's
organization is allowed by default when the operator names it. A pipeline can only register or
deploy images of its own repository. The operator's list stays the limit.

## Outcome

A developer whose image the installation will not run is refused in seconds, when CI registers the
build, when they deploy or when a promotion is decided, with the allowed prefixes and the command
that adds one, never a ten-minute timeout. An installation whose GitHub App was registered for a
company's organization runs that organization's template-built applications with no prefix given by
hand. A pipeline can register or deploy only `ghcr.io` images of the repository it runs in.

## Judge

- `mix test` on the tests each phase names (build registration, deployment, promotion, the
  console's deployment form, `Ehos.Installation`), and the one table of images held to both the
  chart's pattern and the governance plane's match;
- `helm unittest deploy/charts/ehos` for the chart;
- ehos-tools' tests of `ehosctl install` and `ehosctl upgrade`;
- `mix precommit` and green CI on each pull request. Started by the assistant.

## Expected

- Registering or deploying `ghcr.io/client-org/demo@sha256:…` on an installation that allows
  only `ghcr.io/empoweredhouse/` answers 422 `image_not_allowed` with the prefixes, recorded in
  the audit record; the console's preview says the same before the confirm; an image under an
  allowed prefix is accepted as before.
- A pipeline of `client-org/demo` registering `ghcr.io/client-org/other@sha256:…` is refused,
  naming `ghcr.io/client-org/demo`; `ghcr.io/client-org/demo/worker@sha256:…` is accepted.
- `helm template` with `governance.github.app.owner=Client-Org` puts `ghcr.io/client-org/` in
  the policy's pattern, its message and `EHOS_IMAGES_ALLOWED`.
- `ehosctl install --github-app --github-app-owner client-org` writes the owner and prints that
  the organization's images run in every environment; without `--github-app-owner` it writes none.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | What an application's own repository does to the policy | Narrows within the operator's list, never widens | Widening hands the bound to whoever sets a trust and to a compromised governance plane; not building it leaves any image of an organization to any of its pipelines |
| 2 | Where the narrowing is enforced | In the governance plane only | Admission too: its parameters come from the governance plane, and an environment's namespace is shared by its applications, for two or three pull requests more |
| 3 | An application with no trust | Not narrowed (superseded by red-team decision 1: people are not narrowed) | Nothing deploys without a trust: breaks every person-only application and the tests |
| 4 | A promotion | Checked again, at request and approval | Carried unchecked: a removed prefix fails as a timeout in production |
| 5 | Where the owner's prefix lives | In the chart, `governance.github.app.owner` | In ehosctl only: once written, it cannot be told from an operator's |
| R1 | What a pipeline is narrowed to | The repository of GitHub's token, pipelines only | The trusts' names, typed and never checked, for everyone: a typo or rename turns CI red |
| R2 | When the owner's prefix is added | Only when `--github-app-owner` named the organization | Any owner: a person's account, or the winner of a race, allowed everywhere |
| R3 | A new app under another owner | ehosctl moves the old prefix into the operator's list and prints it | Refuse while it is in use (more ehosctl work); drop it (production stalls on the next drain) |
| R4 | Images outside `ghcr.io` | Not narrowed; the operator's list bounds them | Always `ghcr.io`: breaks every other registry; matching names elsewhere: a guess |

### Red team

The red team attacked D-237 as first written: early refusal, narrowing of an application with a trust to its trusted repositories' names, and the GitHub App owner's prefix in the chart. It changed the record. Narrowing now applies to a pipeline only, by the repository GitHub's token names, on `ghcr.io` only. The owner prefix is added only for an organization the operator named. An old owner's prefix is kept when the app is replaced. The check sits in the decision that deployments and promotions share, and the consequences say what stays open.

**High and medium findings**

- **R1 (high): the GitHub App's owner is by default the installer's personal account.** Evidence: ehos-tools `packages/ehosctl/lib/ehosctl/install.ex:63-66`, `:144-145` (`--yes` accepts any account) and `:668-670` (a race). **Changes the plan:** `governance.github.app.owner` is written only when `--github-app-owner` named the organization (Emil).
- **R2 (high): replacing the app under another owner removes the old prefix under running pods.** Evidence: the policy matches pod `CREATE` (`deploy/charts/ehos/templates/operator-admission.yaml:969-975`). The operator's restore runs the same image (`lib/ehos/operator/rollout.ex:8-13`). **Changes the plan:** ehosctl moves the old `ghcr.io/<owner>/` into the operator's list and prints it with the command that removes it (Emil). **Risk accepted and recorded:** the moved prefix, and an organization renamed on GitHub, stay allowed until the operator removes them.
- **R3 (medium): a trust's repository is a typed name, never checked against GitHub's.** Evidence: `lib/ehos/deployment_identities/deployment_identity.ex:6-7`, `lib/ehos/deployment_identities/exchange.ex:162-171`, `lib/ehos_web/live/deployment_trusts_live.ex:153-161`. A pipeline's token repository is on hand (`lib/ehos/builds.ex:265-286`, `lib/ehos/builds/source.ex:43`). Round 2 found that a pipeline's direct deployment needs the check too (`lib/ehos_web/controllers/deployment_controller.ex:137-149`). **Changes the plan:** a pipeline is narrowed by its token's repository, at registration and at a deployment it asks for; a person is not narrowed (Emil). **Risk accepted and recorded:** a person who may deploy can still run any image under the installation's prefixes.
- **R4 (medium): rotations and template copies make deployments without the check.** Evidence: `lib/ehos/deployments/rotation.ex:4-5, 280-281`, `lib/ehos/deployments.ex:1102-1129`. Blue showed that no new image enters this way. Red showed in round 2 that the operator's restore does not help after a prefix is removed. **Risk accepted and recorded** as a "Bad, because" line.
- **R5 (medium): checking in the operator at realisation was not considered.** **Changes the plan:** it was added as option 5. It is rejected as a replacement, because realisation follows the committed decision (`lib/ehos/deployments.ex:311-318`), and kept as a possible addition.
- **R6 (medium-low): applications that share a repository share its images.** **Changes the plan:** the consequence was reworded.
- **R7 (medium): behaviour when `EHOS_IMAGES_ALLOWED` is unset was undecided.** **Changes the plan:** the chart always sets it. A governance plane started without it checks no prefix and logs so at start. The repository narrowing does not depend on it. Tests set the list through `Ehos.Installation.Settings` (D-160).
- **B1 (medium): promotion approval skips the image check of `deploy/5`.** Evidence: `lib/ehos/deployments.ex:1302-1324` against `:380`, and `lib/ehos/promotions.ex:663-673`. **Changes the plan:** the check sits in the decision that deployments and promotions share, and in the promotion request.
- **B2 (medium): the console's deployment form previews with `pinned?` alone.** Evidence: `lib/ehos_web/live/deploy_live.ex:1165-1183`. **Changes the plan:** the preview runs the same check.
- **B3 (medium): a refusal that names prefixes needs more than an atom.** Evidence: `lib/ehos/deployments/refusal.ex:73, 104-108`. **Changes the plan:** `image_not_allowed` carries the prefixes or the repository through the API, the console, ehosctl and the docs.
- **B4 (medium): narrowing assumed `ghcr.io`.** Evidence: `tools/ehos_dev/lib/ehos/dev/cluster.ex:866-869`. **Changes the plan:** narrowing applies to `ghcr.io` images only, and other registries are bounded by the operator's list (Emil). **Risk accepted and recorded.**
- **B5 (medium): applications already narrowed at the upgrade can turn their CI red.** Evidence: `ci.yml.eex:342-345`. **Risk accepted and recorded.** With R3's change, this hits only `ghcr.io` pipelines that publish under another name than their repository.

**Low findings**

| Finding | Outcome |
| --- | --- |
| R8: the policy's message names only the operator's prefixes, and nothing holds the two matchers together | Changes the plan: one helper makes the message, the pattern and the variable, and one table of images is held to both matchers |
| B6: item 4's wording was inexact | Changes the plan: reworded, and the promotion re-check now concerns prefixes only |
| B7: `ghcr.io/empoweredhouse/` lets any deployer run EHOS's images | Risk accepted and recorded: a Neutral line, as it was before |
| B8: no boundary test | Changes the plan: `ghcr.io/r` and `ghcr.io/r/x` are accepted, `ghcr.io/r-x` and `ghcr.io/rx` are refused |

**Scorecard**

```text
Finding                              Red          Blue                 Check                    Outcome
--------------------------------------------------------------------------------------------------------------------
R1 owner is a personal account        high         conceded             install.ex read          changes the plan
R2 new owner drops old prefix         high         conceded             policy, rollout read     changes the plan + risk
R3 trust name typed, not GitHub's     medium-high  conceded medium      exchange.ex, source.ex   changes the plan + risk
R4 rotations and copies unchecked     medium       partly defended      rollout.ex read          risk accepted and recorded
R5 operator check not considered      medium       conceded as option   deployments.ex:311       changes the plan
R6 shared repository                  medium-low   conceded             migration read           changes the plan
R7 variable unset undecided           medium       conceded             installation.ex read     changes the plan
R8 message and matchers drift         low          conceded             policy read              changes the plan
B1 promotion skips the check          medium       (Blue's)             deployments.ex read      changes the plan
B2 console preview                    medium       (Blue's)             deploy_live.ex read      changes the plan
B3 refusal shape                      medium       (Blue's)             refusal.ex read          changes the plan
B4 ghcr.io hard-coded                 medium       (Blue's)             ehos_dev cluster read    changes the plan + risk
B5 CI red at upgrade                  medium       (Blue's)             ci.yml.eex read          risk accepted and recorded
B6 promotion wording                  low          (Blue's)             —                        changes the plan
B7 EHOS's images for anyone           low          (Blue's)             values.yaml read         risk accepted and recorded
B8 boundary test                      low          (Blue's)             —                        changes the plan
```

**What ran**

- Two `ehos-core:reader` subagents (Red and Blue) ran for two rounds.
- The moderator read each high or still-open claim in the code:
  - the direct deployment path, `deployment_controller.ex:137-149`;
  - the restore of the last available spec, `rollout.ex:1-22`;
  - the owner flags in ehos-tools, `install.ex:60-68, 140-146, 514-522`;
  - the local registry, `ehos_dev/.../cluster.ex:860-870`;
  - the token's repository on a deployment, `builds/source.ex:43`.
- Emil settled four findings: the narrowing source, the organization-only owner, the old owner's prefix, and `ghcr.io` only.

## Current state

- The policy `ehos-environment-images` and its pattern: `deploy/charts/ehos/templates/operator-admission.yaml`,
  `deploy/charts/ehos/templates/_helpers.tpl` (`ehos.allowedImagesPattern`), values in
  `deploy/charts/ehos/values.yaml` (`environments.allowedImagePrefixes`, `governance.github.app`),
  tests in `deploy/charts/ehos/tests/operator_admission_test.yaml`.
- What the chart gives the governance plane: `deploy/charts/ehos/templates/_governance_env.tpl`,
  read by `lib/ehos/installation.ex` (`from_env!/1`) and `lib/ehos/installation/settings.ex`.
- The image's only check today, pinned by digest: `Ehos.Cluster.pinned?/1` in `lib/ehos/cluster.ex`,
  called by `lib/ehos/builds.ex` (`register/4`) and `lib/ehos/deployments.ex` (`deploy/5`), not by
  `decide_promoted/8`; the console's `lib/ehos_web/live/deploy_live.ex`; the refusals in
  `lib/ehos_web/controllers/build_controller.ex` and `deployment_controller.ex`; their words in
  `docs/refusals.md`, `docs/builds-api.md`, `docs/manifest.md`.
- A pipeline's repository from GitHub's token: `lib/ehos/builds/source.ex` (`token/2`, `of/2`).
- ehosctl: `packages/ehosctl/lib/ehosctl/install.ex`, `upgrade.ex`, `refusal.ex`, and
  `packages/ehos_platform/lib/ehos_platform/image_prefixes.ex` (ehos-tools#1647, merged).

## Out of scope

- Narrowing in admission, and narrowing people or registries other than `ghcr.io` (D-237).
- A check in the operator at realisation, which would cover rotations and template copies: a
  follow-up if they stall in practice.
- `ehosctl upgrade` warning when a prefix it drops is used by a deployment in force: a follow-up in
  ehos-tools.
- The appunite installation: its hand-patched policy is replaced by `--allowed-image-prefix` on its
  next `ehosctl upgrade`, which its operator runs.

## Phase 1: EHOS refuses an image the installation would not run (#2557)

The governance plane learns the installation's prefixes and refuses any image outside them, in the
request that asks, with the reason.

Done when: the tests below pass, `helm unittest` and `mix precommit` are green, CI is green. Stop
after: yes

- Tests first:
  - `deploy/charts/ehos/tests/governance_test.yaml` (modified) — `EHOS_IMAGES_ALLOWED` is the JSON
    list of `environments.allowedImagePrefixes`; `operator_admission_test.yaml` (modified) — the
    policy's message comes from the same list.
  - `test/ehos/images_test.exs` (new) — one table of images, accepted or refused by prefix,
    including the boundary cases, the same table a chart test renders against the pattern.
  - `lib/ehos/installation.ex` doctests — `from_env!/1` reads `EHOS_IMAGES_ALLOWED`, nil when unset.
  - `test/ehos/builds/*`, `test/ehos/deployment_decisions_test.exs`, `test/ehos/promotions*_test.exs`
    (modified) — `image_not_allowed` at registration, deployment, promotion request and approval,
    with the Settings mock giving the list; `test/ehos_web/controllers/build_controller_test.exs`,
    `deployment_controller_test.exs`, `test/ehos_web/live/deploy_live_test.exs` (modified) — the
    422 and the console's preview.
- `deploy/charts/ehos/templates/_helpers.tpl` (modified) — one helper gives the list; the pattern,
  the policy's message and the variable use it.
- `deploy/charts/ehos/templates/_governance_env.tpl`, `operator-admission.yaml` (modified).
- `lib/ehos/installation.ex`, `lib/ehos/installation/settings.ex` (modified) —
  `allowed_image_prefixes/0`, nil when unset, logged at start; `test/support/mocks.ex` stub.
- `lib/ehos/images.ex` (new) — the match, as the chart's pattern makes it.
- `lib/ehos/builds.ex`, `lib/ehos/deployments.ex` (the shared decision), `lib/ehos/promotions.ex`,
  `lib/ehos/deployments/refusal.ex`, the controllers and `deploy_live.ex` (modified).
- `docs/refusals.md`, `docs/builds-api.md`, `docs/manifest.md`, `docs/architecture/` (the
  `ehos-dev:architecture` skill), the record and its index row, a changelog fragment.
- [ ] `mix test` on the files above
- [ ] `helm unittest deploy/charts/ehos`
- [ ] `mix precommit`

## Phase 2: a pipeline is narrowed to its own repository (#2558)

Done when: the tests below pass and CI is green. Stop after: yes

- Tests first: `test/ehos/builds/*` and `test/ehos/deployment_decisions_test.exs` (modified) — a
  pipeline of `o/r` is accepted with `ghcr.io/o/r` and `ghcr.io/o/r/x`, refused with
  `ghcr.io/o/r-x`, `ghcr.io/o/rx` and `ghcr.io/o/other`, naming `ghcr.io/o/r`; an image on another
  allowed registry and a person's deployment are not narrowed; a person's deployment of a pipeline's
  build is not checked again.
- `lib/ehos/images.ex`, `lib/ehos/builds.ex` (`register/4`), `lib/ehos/deployments.ex`
  (`deploy/5`, a pipeline's scope) (modified); the docs and a changelog fragment.
- [ ] `mix test` on the files above
- [ ] `mix precommit`

## Phase 3: the chart allows the GitHub App owner's organization (#2559)

Done when: the chart tests pass and CI is green. Stop after: yes

- Tests first: `deploy/charts/ehos/tests/operator_admission_test.yaml` and `governance_test.yaml`
  (modified) — `governance.github.app.owner=Client-Org` adds `ghcr.io/client-org/` to the pattern,
  the message and `EHOS_IMAGES_ALLOWED`; a malformed owner fails the render.
- `deploy/charts/ehos/values.yaml`, `_helpers.tpl`, `README.md.gotmpl` and `README.md` (modified);
  a changelog fragment.
- [ ] `helm unittest deploy/charts/ehos`
- [ ] `mix precommit`

## Phase 4: ehosctl writes and keeps the owner (ehos-tools)

Done when: ehos-tools' tests pass and CI is green; #2559 is closed by hand with a comment linking
both pull requests. Stop after: yes

- Tests first: ehosctl's install and upgrade tests — `--github-app --github-app-owner o` writes
  `governance.github.app.owner`, the summary says the organization's images run in every
  environment, an app under a person writes none, an upgrade keeps it, a new app of another owner
  moves the old prefix into `environments.allowedImagePrefixes` and prints its removal;
  `Ehosctl.Refusal.kind("image_not_allowed")` is `:invalid`.
- `packages/ehosctl/lib/ehosctl/install.ex`, `upgrade.ex`, `refusal.ex`,
  `packages/ehos_platform/lib/ehos_platform/install.ex` (modified); the EHOS version it needs; a
  changelog fragment.
- [ ] ehos-tools' `mix test` on those packages, and its precommit

## Docs

`docs/refusals.md`, `docs/builds-api.md`, `docs/manifest.md`, the chart's README, the pages under
`docs/architecture/` that name the image policy, `docs/INSTALLING.md` where it describes
`--github-app-owner`, and D-237 with its index row.
