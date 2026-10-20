# Stage 8 · Environments and promotion

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 8 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/9); a step's issue is opened when the step starts, in
eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md, the milestone | ☑ merged on 13 October 2026 (`f81b35ba`) | PR #465; [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/9) |
| 1 · Ephemeral environments: who makes them, their expiry, their templates | ☑ merged on 15 October 2026 (`9becfb88`), started on 13 October 2026; [D-98](../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md) D-100 and D-101 accepted; the templates merged (`c4fe31c6`); ephemeral environments merged on 14 October 2026 (`0402590d`); the teardown merged on 14 October 2026 (`29a30b51`); the quota per template merged on 15 October 2026 (`7e96ff02`); the isolation test merged on 15 October 2026 (`e8f75586`); the seed merged on 15 October 2026 (`9becfb88`) | [#468](https://github.com/EmpoweredHouse/eh-os/issues/468); PR #472, PR #477, PR #484, PR #488, PR #497, PR #500 |
| 2 · OpenBao in the chart | ☑ chart merged on 14 October 2026 (`086a4e55`); run on a 6 GB server on 15 October 2026 (`taxvision`, upgraded to 0.8.0) | [#469](https://github.com/EmpoweredHouse/eh-os/issues/469); PR #475 |
| 3 · Secrets held by name and scope | ☑ merged on 15 October 2026 (`eaa31dc4`), started on 15 October 2026; D-103 accepted; part 1 (setting values) merged (`7fab0d87`); part 2 (values reach workloads) merged (`eaa31dc4`), after Bandit's advisory skip (PR #511, #510); D-104 amends D-99 | [#503](https://github.com/EmpoweredHouse/eh-os/issues/503); PR #507, PR #511, PR #512 |
| 4 · A candidate, its approval and its promotion | ☑ merged on 16 October 2026 (`307f1c5a`), started on 15 October 2026; D-105 accepted (PR #516), amended by D-108 (a second PostgreSQL instance, `trial`); 4a promotions and API merged (`737f2f8c`); 4b the console merged (`1b59fd30`); 4c production only by promotion merged (`307f1c5a`) | [#515](https://github.com/EmpoweredHouse/eh-os/issues/515); PR #516, PR #517, PR #520, PR #527 |
| 5 · A deployment identity for CI | ☑ closed on 17 October 2026 by its closing check, started on 16 October 2026; code merged (`cda07e5f`); D-110 accepted and merged (`221dd0d5`), amending D-39; 5a trusts merged (`72b42cf2`); 5b the exchange merged (`370846f2`); 5c GitHub accounts merged (`e9645bc3`); 5d what the credential may call merged (`cda07e5f`); #530 closed with the code; D-114 amends D-110 where the code settled it (PR #556, `9761d698`); `ehosctl`'s trusts, GitHub accounts and exchange in CI merged in EmpoweredHouse/ehos-tools#253 (`26ffa3c4`, T-18, renumbered since T-17 went to ehos-tools' review gate) and `env create --app`, `extend` and `remove --confirm` in EmpoweredHouse/ehos-tools#256 (`ccffd244`, part of EmpoweredHouse/ehos-tools#224), both run against the local cluster; `docs/ehosctl.md` names them (PR #564, `851bb85f`, and PR #566, `b501bd98`, merged). its closing check passed on taxvision, upgraded to EHOS 0.9.0 (released for it, with `ehosctl` 0.13.0): EmpoweredHouse/ehos_taxvision#10's `preview` job made `taxvision-pr-10`, deployed its candidate there with no stored secret, was refused production and removed it, recorded on #530 | [#530](https://github.com/EmpoweredHouse/eh-os/issues/530); PR #533, PR #539, PR #541, PR #546, PR #548, PR #556, PR #564, PR #566; EmpoweredHouse/ehos-tools#247, EmpoweredHouse/ehos-tools#253, EmpoweredHouse/ehos-tools#256 |
| 6 · The template deploys a pull request and removes it (ehos-tools) | ☑ closed on 18 October 2026 by its closing check, started on 17 October 2026: the generated CI's preview merged (EmpoweredHouse/ehos-tools#267, `2762aae`); the template's seed merged, on eh-os-contract 0.6.0 and `ehos.yaml/v4` (EmpoweredHouse/ehos-tools#273, `0a6616e`); a generated project's deploying as candidate then promotion merged (EmpoweredHouse/ehos-tools#275, `035cafee`); `ehos_app` 0.15.0 released (`ehos_app-v0.15.0`, EmpoweredHouse/ehos-tools#281) and `ehosctl` 0.14.0, which creates from it, released (`v0.14.0`, EmpoweredHouse/ehos-tools#282); its closing check passed on taxvision, raised to 2 OCPUs: `tryout`, made by `ehosctl init` 0.14.0 in EmpoweredHouse/tryout, got a seeded preview on its pull request, extended on a second push and removed on close, and its merge was promoted by its process owner, recorded on #594; registering before the first preview documented (EmpoweredHouse/ehos-tools#287, `468f699`); found and filed: #642, #647, #649, #650, EmpoweredHouse/ehos-tools#295 | [#594](https://github.com/EmpoweredHouse/eh-os/issues/594); EmpoweredHouse/ehos-tools#266, EmpoweredHouse/ehos-tools#267, EmpoweredHouse/ehos-tools#244, EmpoweredHouse/ehos-tools#273, EmpoweredHouse/ehos-tools#275, EmpoweredHouse/ehos-tools#281, EmpoweredHouse/ehos-tools#282, EmpoweredHouse/ehos-tools#287 |
| 7 · The closing test | ☑ closed on 20 October 2026, both runs recorded on #685: the Cluster job's on `main` (run 39390642609) and taxvision's with `tryout` (cases 1, 4, 5, 6 on EHOS 0.12.0, case 3 on 0.13.0), its promotion approved by Emil's second account (the deployer's refusal shown on the Cluster job only, as taxvision runs without four eyes); tightened on 19 October 2026; EHOS 0.12.0, which it needs, released on 19 October 2026 (`v0.12.0`, `68210f39`); `ehos_app` 0.17.0 released on 19 October 2026 (`ehos_app-v0.17.0`, EmpoweredHouse/ehos-tools#322) and `ehosctl` 0.18.0, which creates from it (`v0.18.0`, EmpoweredHouse/ehos-tools#323); taxvision upgraded to EHOS 0.12.0 and `tryout` moved to `ehos_app` 0.17.0 (EmpoweredHouse/tryout#2) on 19 October 2026, its preview served; #672 answered there: a merged pull request's preview is not removed (`ref_not_accepted`) and expires; on 20 October 2026: #672 decided (a merged pull request's preview expires; template in EmpoweredHouse/ehos-tools#328), FM-27 left to #725 (critical), the Cluster job's closing test `test/cluster/promotion_test.exs` merged (PR #727), #524 measured and `trial`'s `shared_buffers` sized (PR #735), cases 1, 4, 5 and 6 shown on taxvision with `tryout`; EHOS 0.13.0 released (`v0.13.0`, `14b7a36f`) and taxvision upgraded to it, its egress through the proxy checked there, found: #738 | [#685](https://github.com/EmpoweredHouse/eh-os/issues/685); PR #727, PR #735; EmpoweredHouse/ehos-tools#328; EmpoweredHouse/tryout#2, EmpoweredHouse/tryout#3 |
| 8 · Close the stage | ☑ closed on 20 October 2026: the evidence record [docs/evidence/stage-8.md](../evidence/stage-8.md), the roadmap's status line and the architecture's badges merged (PR #753, `f06d6390`); the stage closes against TESTING.md's row as it was set, FM-27 failing (#725) and FM-22 unrun, by Emil's decision; the follow-ups still open moved to *Hardening*; the milestone closed | [#685](https://github.com/EmpoweredHouse/eh-os/issues/685); PR #753 |

**Current:** the stage is closed, on 20 October 2026, its record [docs/evidence/stage-8.md](../evidence/stage-8.md). Step 6's findings and the milestone's triage are done. Every EHOS finding of step 6 is merged (#642, #649, #647, #650, #648, #597), and in ehos-tools `ehosctl`'s `branches` warning (EmpoweredHouse/ehos-tools#307), the generated guide on `ehos.registrar` (EmpoweredHouse/ehos-tools#297), the preview's comment after a close and the download under `_build` (EmpoweredHouse/ehos-tools#295) and `ehosctl secret` (EmpoweredHouse/ehos-tools#245, `docs/ehosctl.md`'s rows in PR #679). The triage was decided with Emil on 19 October 2026: 23 follow-ups moved to the new milestones *Safe change* and *Hardening*, each with its reason, and seven kept here. Of those, merged: the API's guard on setting a secret (#506, PR #680), the cluster test that an environment's type does not change (#482, PR #676), each instance's network rule (#523, PR #678, where narrowing the old rule in place rather than deleting it is recorded on #523 for Emil to object to), another application's preview answered as none wherever it is named (#654, PR #683), and a removal's grants Job, hold and waits (#652, PR #684), all three last released in EHOS 0.12.0; filed under this milestone since by another session: #687, #688, #689, to be fixed or moved before the stage closes; settled in step 7: `trial`'s memory with several candidates (#524) and whether a merged pull request's preview is removed (#672).

Step 2 (#469) is done: OpenBao is in the chart (PR #475, D-99) and ran on a 6 GB server, where it
came back unsealed after a restart and the application kept serving while it was stopped.

**Next:** nothing in this stage. Left to others: a release of `ehos_app` with EmpoweredHouse/ehos-tools#328 (Emil's go-ahead), #725 (critical, *Safe change*), and the follow-ups in *Hardening*. Stage 16 is the stage in progress.

Stage 15 is in progress beside this stage (see *Beside Stage 15*).

## Context

Every deployment goes straight to production today, a deviation from D-16 that
[D-53](../adr/0053-stage-5-deploys-to-production-without-a-trial.md) accepted until this stage.
What exists:

- **Environments** have a `name` and a `type`, `production` or `ephemeral`
  (`Ehos.Environments.Environment`), and nothing else: no expiry, template, creator or repository.
  Creating one needs `ehos.environment.manage` at platform scope (`Ehos.Environments.create/2`),
  which `ehos.application_administrator` does not hold; ARCHITECTURE's lifecycle says an ephemeral
  one is created "by any developer or by CI, with no review". The operator realises both types the
  same way (`ehos-env-<name>`, D-55) and never reads `spec.type`. A removed environment keeps its row
  and frees its name ([D-58](../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)).
- **Resources** serve production or non-production, and a binding across that line is refused
  ([D-57](../adr/0057-several-production-environments-and-resources-apart.md)); an ephemeral environment's
  data is a schema `ehos_<app>_<env>` on a non-production resource (D-54, D-63). Nothing seeds it.
- **Deployments** are `pending → activating → active`, or `failed` / `superseded`
  (`Ehos.Deployments`), decided in one transaction with the collision checks and FM-28; the deployer
  is always a person (`scope.person`). Nothing promotes, approves or is a candidate.
- **`ehos.release.approve`** ("Approve a permission expansion or a promotion") is in
  `Ehos.Authority`'s catalogue and used nowhere; only `ehos.administrator` holds it. No role stands
  for the process owner.
- **Secrets** a workload gets are the platform's own, made by the operator in the environment's
  namespace: `SECRET_KEY_BASE`, the sign-in key, the database role's `DATABASE_URL`, the pull
  credential ([D-56](../adr/0056-what-a-workload-is-given-at-start.md)). `ehos.yaml` (v1–v3) has no
  `secrets` key; [D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md) says one comes in a new
  schema version. The design agreed on 29 September 2026 is in Stage 5's plan, "Secrets, thought
  through for Stage 8".
- **Principals** are `person`, `agent` and `workload`. EHOS verifies only tokens it issued itself;
  no external token is trusted, and a machine never signs in (D-89: "a pipeline uses Stage 8's
  deployment identity").
- **`ehosctl`** has `env create --type` and `deploy`, authenticated only as a person (D-89). The
  template's CI builds the image, pushes it by digest and uploads `ehos-deployment`; deploying is
  a person running `ehosctl deploy --env production` by hand.

## Decided with the user on 13 October 2026

- **Promotion without D-16's build stage, as an interim.** A candidate is deployed to an ephemeral
  environment; promotion moves the same digest (FM-26), runs the collision check again (FM-27; not
  built in this stage, #725) and
  needs a recorded approval. D-16's build stage — booting in a throwaway environment, extracting the
  specifications and comparing their digests with the manifest (D-52), contract tests with real
  writes — is **not** in this stage. See *What this stage leaves temporary*.
- **A role per application for the process owner**, holding `ehos.release.approve`, bound on an
  application or on an application × production environment.
- **Four eyes by default.** Whoever deployed the candidate (a person, or the pipeline acting for
  one) may not approve its promotion. An installation may turn this off; every self-approval is then
  recorded as one.
- **OpenBao in the chart** holds the values of the secrets people supply. EHOS keeps names, scopes,
  versions and references, never a value (ARCHITECTURE §5.1).

## Decided with the user on 14 October 2026

- **A pull request from a fork gets no ephemeral environment.** GitHub gives a workflow run by a
  fork's pull request no OIDC token that could sign in to EHOS (step 5), and the generated CI
  (step 6) skips the preview there and says that previews are made only for branches of the
  application's own repository. Neither a maintainer's approval (a label or a `/deploy` comment)
  nor `pull_request_target`, which would run a fork's code with the repository's token, is offered.
  An approved preview may be added later; nothing in steps 5 and 6 rules it out.

## What this stage leaves temporary

Written here so it is not mistaken for the design:

- **Promotion trusts the trial, not a verification.** Until D-16's build stage exists, what is
  promoted has been seen running in an ephemeral environment and approved by a person, but EHOS has
  not checked that the running image serves the specifications its manifest names (D-52's
  mitigation stays the only one). The record that replaces D-53 says so, names D-16's build stage
  as owed, and the roadmap's "Safe change" line gets it.
- **Contract versions** follow the deployment and do not yet have their own
  `drafted → verified → trialled → approved → in_force` lifecycle (ARCHITECTURE §7); an approval is
  of a deployment's digest and the authority it carries.
- **FM-22** (an ephemeral workload on production's stream) cannot be tested: there is no stream yet
  (D-41 proposed, G-16 open). The closing test records it as not applicable, with the reason.

## The decisions first

Each is written with `ehos-dev:write-adr` at the start of the step that depends on it, and proposed
to the user; numbers are taken when they are written, since Stage 15 takes numbers beside this one.

| Record | Step | What it decides |
| --- | --- | --- |
| Ephemeral environments | 1 | Who may create one, its expiry and who enforces it, templates (resource bindings, seed profile, secrets' defaults), and how a seed runs |
| Secrets held by name and scope | 2, 3 | OpenBao as the backend, how its seal and storage work on one server, how a value reaches a workload, resolution in layers, versions and pinning; revisits D-56 |
| Promotion | 4 | The candidate, the states D-53 left out, the process owner's role, four eyes and its setting, what an approval binds to; supersedes D-53 and says what stays interim; answers D-57's question whether one approval may cover several production environments |
| The deployment identity | 5 | Trusting GitHub Actions' OIDC tokens per application, exchanging one for a deployment credential, what that credential may do, and FM-17 |

## Beside Stage 15

Stage 15 (logs) is in progress and its step 3 changes the operator's workload and network rules
(`Ehos.Operator.Workload`, `Ehos.Operator.Environment`). Steps 1 and 3 here touch the same modules;
each starts from `main` after Stage 15's step that touches them is merged, or rebases onto it. Logs
per environment are what make an ephemeral environment usable to the person who made it (D-93).

## Work in other repositories

- **`ehos-tools`**: `ehosctl` for every new route (`env create --ttl --template`, `secret`,
  `promote`, `approve`, a non-interactive sign-in for CI), each with an issue there and its row in
  `docs/ehosctl.md`; the template's CI and seeds (step 6); releases of `ehosctl` and `ehos_app`.
- **eh-os-contract**: the manifest generator writes `ehos.manifest/v4` for an `ehos.yaml/v4` (EmpoweredHouse/eh-os-contract#306), which the seed showed it needs.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md, the milestone

This file; the plan's link and the stage's start in `docs/ROADMAP.md`, its status line naming both
stages in progress; the milestone `Stage 8 · Environments and promotion`. `docs/TESTING.md`
already has the stage's row. Ends with it merged.

### 1 · Ephemeral environments: who makes them, their expiry, their templates

Decided with the user on 13 October 2026, on the step's issue: an ephemeral environment belongs to
one application and is made by whoever may deploy it; it lives 24 hours unless asked otherwise, 7
days at most; an installation caps them per application and in all, and gives them a smaller quota;
isolation from production rests on credentials bound to an application × environment, proven by a
test, with the network path through the ingress controller named in the record.

- The record first.
- An environment's fields: for an ephemeral one, the application it belongs to, its expiry, who
  made it and its template; production refuses them all.
- Whoever holds `ehos.application.deploy` on an application (D-31's scopes) creates, extends and
  removes its ephemeral environments, and deploys only that application there; production and
  `ehos.environment.manage` stay as they are.
- Expiry: 24 hours by default, extended by an action of its own to at most 7 days from then, both
  values the installation's; an environment past its expiry is removed with its namespace and
  schemas by the governance plane, recorded. While the governance plane is down, it lives longer
  (P-7); nothing it holds is production's.
- Limits: a cap per application and one for the installation (3 and 6 by default) refusing a
  creation past them, recorded; an ephemeral environment's quota and limits from their own values
  in the chart.
- Templates: an installation's named sets of default resource bindings, never production's (D-57),
  and a seed profile; secrets' defaults are added in step 3.
- The seed: the application's own, declared by it, run after migrations in an ephemeral environment
  and never in production, as the record decides.
- Isolation: a workload's credential in an ephemeral environment is refused by the same application
  in production, and the network path through the ingress controller is named as what remains.
- Console, `/api/v1` and `ehosctl env create <name> --app A --template T --ttl 24h` and
  `ehosctl env extend`, each route's row in `docs/ehosctl.md` and its issue in ehos-tools.
- Tests: an expired environment removed, and its name free again (D-58); production refused an
  expiry; the caps refused and recorded; a person bound on another application refused; a template's
  bindings never production's; a seed run in an ephemeral environment and refused in production;
  a cluster test in which an ephemeral workload's credential is refused by production.
- Depends on nothing in this stage. Ends with an ephemeral environment made by a developer from a
  template, seeded, and gone when it expires.

### 2 · OpenBao in the chart

- The record (with step 3's design) first; the measurements on the issue.
- OpenBao pinned by digest in `ehos-system`, one replica, integrated storage on a volume kept on
  uninstall; its seal on one server (a static key from a Secret, or the cloud's KMS where there is
  one) and its unsealing after a restart without a person; its audit device on.
- Only the governance plane writes values and only the operator reads them, each with a policy
  limited to EHOS's path, authenticated with its Kubernetes service account; no person reaches
  OpenBao through EHOS.
- Memory measured on the local cluster, beside Stage 15's collector and store, against a 6 GB
  server; the chart's limit set from it. A run on a real server waits for the user.
- Backup and restore of OpenBao's storage in `docs/INSTALLING.md`, with the database's.
- Tests: the chart's (the policies, the keep policy, the values); a cluster test in which OpenBao
  restarts and comes back unsealed; a cluster test in which OpenBao is stopped and running workloads
  keep serving.
- Depends on nothing in this stage. Ends with OpenBao running on the Cluster job and on a server.

### 3 · Secrets held by name and scope

D-99 decided where a value lives and how it reaches a workload; this step builds it on step 2's
OpenBao.

- The record first: who may set, rotate and list an application's secrets (a capability of its own,
  and the roles that hold it), and a template's defaults.
- `needs.secrets` in `ehos.yaml/v4`, which EHOS has not released yet, so the seed's v4 is extended
  rather than a v5 made (D-98): each a name and an optional pinned version (ARCHITECTURE §5.1); a
  name that would collide with D-56's variables refused.
- A secret's metadata in EHOS (environment or template, application, name, versions with when and by
  whom, the path) and its value in OpenBao, written by the governance plane alone (D-99). Set, rotate
  and list through the console, `/api/v1` and `ehosctl secret set|rotate|list`, none of which
  returns a value (FM-24); every action recorded without the value.
- Resolution at deployment: the environment's value, then its template's default, then nothing;
  production only ever its own (FM-23); a name that does not resolve refuses the deployment,
  recorded (as FM-28). The `EhosDeployment` carries references, never values.
- The operator reads the resolved versions into one immutable Secret in the environment's namespace
  and gives each to the workload as a variable; a rotation makes a new version, and a pinned workload
  keeps the old (FM-25). D-56 is amended.
- OpenBao down (FM-29): setting, rotating and deploying a workload that declares a secret are refused
  with a clear message; running workloads keep serving.
- Tests: FM-23, FM-24, FM-25, FM-29; a name the workload does not declare not given to it; a
  deployment refused for a name that does not resolve; a cluster test from setting a value to the
  workload reading it.
- Depends on steps 1 and 2. Ends with an application given an SMTP password in production and a
  sandbox key in an ephemeral environment from its template's default.

### 4 · A candidate, its approval and its promotion

Tightened on 15 October 2026, when it started.

- **The record first**, proposed to the user, superseding D-53. It answers:
  - how an application reaches production the first time, when no candidate has run anywhere;
  - where a promotion waiting for its approval lives, and how D-53's missing states (`trialled`,
    `approved`) join the deployment's lifecycle without renaming the states it has;
  - what an approval binds to: the candidate's image digest, its manifest's digest and the
    authority it carries (G-17's store, for a deployment);
  - who holds `ehos.release.approve`: a process owner's role per application, bound on an
    application or an application × production environment;
  - four eyes, and where an installation turns it off;
  - whether one approval may cover several production environments (D-57's question).
- **A candidate**: a deployment to an ephemeral environment that is running there. It is shown
  with its link.
- **Production only by promotion.** A deployment to a production environment is refused, except as
  the record allows the first time. Applications already in production keep running; their next
  version is promoted.
- **A promotion** takes a candidate's image digest and manifest as they are (FM-26). It runs the
  collision check (FM-27; not built in this stage, #725) and the bindings again against
  production, resolves production's own
  secrets, never the candidate's (FM-23), and waits for the process owner's approval, which is
  recorded with what it binds to. The candidate's deployer may not approve it unless the
  installation turned four eyes off, and then the self-approval is recorded as one.
- **Interfaces**: the console's application page, `/api/v1`, and `ehosctl promote` and
  `ehosctl approve`, through an issue in ehos-tools and each route's row in `docs/ehosctl.md`.
- **Tests**:
  - FM-26, and FM-27, which this stage leaves to #725 (decided with Emil on 20 October 2026);
  - P-6 across environments: a grant in an ephemeral environment is refused in production, and an
    expansion waits for approval;
  - a direct deployment to production refused;
  - a self-approval refused, and recorded when allowed;
  - the production deployment given production's secrets.
- **Depends on** steps 1 and 3, both merged.
- **Ends with** a version tried in an ephemeral environment, promoted to production with its process
  owner's approval, and a direct deployment to production refused.

### 5 · A deployment identity for CI

Tightened on 16 October 2026, when it started.

- **The record first**, proposed to the user (the roadmap asks for it). It answers:
  - what a trust is: an application, a GitHub repository named by its immutable owner and
    repository ids, and the refs or GitHub environments it accepts; who sets it, under which
    capability, and through which interfaces;
  - how GitHub Actions' OIDC token is verified: its issuer, GitHub's published keys and how they
    are fetched and cached, the audience EHOS requires, which claims are matched, and which events
    are refused whatever the trust says;
  - the exchange: RFC 8693 token exchange at EHOS's token endpoint, or another grant, and what the
    short-lived credential it returns may do — create, deploy to and remove an ephemeral
    environment of that application only; never approve, never deploy to production, never manage
    secrets (D-103);
  - the principal's kind, and FM-17: an audience no application accepts, and a workload's
    credential refused where the deployment credential is accepted;
  - who a deployment by it is attributed to: D-105 has four eyes exclude that person, and
    `Ehos.Promotions` compares `deployed_by` and `requested_by` today;
  - what is recorded for each exchange, accepted or refused.
- **The trust**, set by the application's administrator in the console, `/api/v1` and `ehosctl`,
  each change recorded.
- **The exchange**: GitHub's token verified and matched against the application's trusts, then a
  ten-minute credential of the new principal's kind (D-33).
- **What the credential may do**: create, extend and remove an ephemeral environment of its
  application, preview and deploy a candidate there, and read them; production, promotion,
  approval, secrets and every other application refused.
- **`ehosctl`** exchanges the job's token non-interactively in CI, and sets trusts and GitHub
  accounts: an issue in ehos-tools, and each route's row in `docs/ehosctl.md`.
- **Tests**:
  - FM-17 both ways;
  - a token from another repository, another ref, a forged one, an expired one and one for another
    audience refused, each recorded;
  - the credential refused production, promotion, approval and secrets;
  - a candidate deployed by it is not approved by the person it is attributed to.
- **A pull request from a fork gets no environment** (decided on 14 October 2026): its workflow has
  no token to exchange. EHOS cannot tell a fork's run from a token alone, so the record says what
  still holds when a private repository's settings give one a token, and the console warns.
- **Depends on** steps 1 and 4, both merged.
- **Ends with** a GitHub Actions job deploying a candidate to an ephemeral environment with no
  stored secret, and the same credential refused production.

### 6 · The template deploys a pull request and removes it (ehos-tools)

Tightened on 17 October 2026, when it started, from what step 5's closing check built by hand in
EmpoweredHouse/ehos_taxvision#10.

- **The generated CI** (`ehos_app`'s `ci.yml`) gives a pull request of the repository, not a fork's,
  a preview, as #10 does:
  - its image pushed and `ehos-deployment` published, as `main`'s are;
  - a `preview` job with `id-token: write` and `ehosctl` pinned by its SHA-256, which keeps one
    ephemeral environment per pull request, `<app>-pr-<n>`. It is made on the first push, and
    extended by `--ttl 8h` on each later one, which then deploys the candidate there. A preview
    nobody pushes to for a working day expires; the next push makes it again. This is the user's
    choice of a short TTL, on 17 October 2026; the other savings are EmpoweredHouse/ehos-tools#265;
  - the candidate's link commented on the pull request, one comment kept up to date;
  - the environment removed when the pull request closes;
  - the installation named by repository variables, `EHOSCTL_URL`, and `EHOSCTL_CA_PEM` for an
    installation with its own CA: not secrets. Without them the job says how to set them, and
    passes;
  - a fork's pull request skipping the preview and saying why;
  - production reached only by promotion, which the console does until `ehosctl promote`
    (EmpoweredHouse/ehos-tools#246).
- **The template's seed** (EmpoweredHouse/ehos-tools#244): `ehos.yaml/v4` with
  `needs.database.seed`, an idempotent seed, now that eh-os-contract writes `ehos.manifest/v4`
  (EmpoweredHouse/eh-os-contract#306, released in 0.5.0).
- **`ehosctl` and `ehos_app` released**, and the template's README and `docs/golden-path.md` saying
  how a repository gets its trust and its account linked.
- Depends on step 5, done. Ends with an application generated by `ehosctl init` whose pull request
  gets a link to its seeded preview, and whose merge is promoted by its process owner.

### 7 · The closing test

Runs once EHOS 0.11.0 and `ehos_app` and `ehosctl` 0.17.0 are released and taxvision is upgraded to
them (the user's approval), with `tryout`'s template moved to `ehos_app` 0.17.0. Each case runs on
the Cluster job (`test/cluster/promotion_test.exs` and the tests it names) and on taxvision with
`tryout`:

1. CI opens a pull request's ephemeral environment from a template, with no stored secret, and its
   link serves the change on seeded data, with the template's sandbox secret;
2. nothing in that environment reaches production's data, secrets or addresses (FM-23, P-3 across
   workloads, the ingress rule), nor another application's previews (#654), and `trial` reaches no
   pod of `shared` (#523);
3. the candidate is promoted by its process owner, bound `ehos.process_owner` and `ehos.registrar`
   in production as the generated guide says (D-119): the same digest (FM-26), the collision check
   run again (FM-27; not built, recorded as not met, #725), the approval recorded, and the
   requester's own approval refused; the deployer's is refused by `test/ehos/promotions_test.exs`
   and on taxvision, where the user approves, signed in as the second account;
4. a direct deployment to production is refused, and so is a deployment credential used as a
   runtime one (FM-17);
5. a secret is rotated with `ehosctl secret rotate` while a workload is pinned to the previous
   version, which keeps running (FM-25), and no principal reads a value back (FM-24);
6. the environment expires and is gone, and a merged pull request's preview is removed or the
   generated guide says it expires (#672); FM-22 recorded as not applicable, with the reason.

On taxvision, `trial`'s memory is measured with three candidates at once, and its `shared_buffers`
sized from it (#524).

**It ends** when both runs pass, each recorded on the step's issue, and the stage's row in
`docs/TESTING.md` holds.

### 8 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, and the
milestone closed.

## Not in this stage

- D-16's build stage: specification digests, contract tests with real writes, composition checks
  (see *What this stage leaves temporary*); the roadmap's "Safe change".
- A permanent non-production environment (staging), until a stage needs it.
- Another application in an ephemeral environment as a mock or a pointer (ARCHITECTURE §5.3): with
  the second application.
- Environments in another cluster (G-22), moving data between resources (D-54).
- EHOS's own secrets from a cloud's secret manager (#255).
- CI providers other than GitHub Actions.

## Risks

- **OpenBao on a small server.** A third component beside Stage 15's collector and store on a 6 GB
  server; step 2 measures before the chart commits to a limit.
- **Unsealing without a person.** A static seal key in a Secret is only as safe as the cluster's
  Secrets; the record says what that protects and what it does not.
- **A workflow in a client's repository can deploy.** The trust is per repository and ref, and the
  credential cannot reach production or approve; a pull request from a fork gets no OIDC token with
  write access, and such pull requests get no environment (decided on 14 October 2026).
- **Ephemeral environments by the dozen** on one server: the quota per environment and a cap per
  application or installation, decided in step 1's record.
- **The interim promotion is mistaken for verification.** The record that supersedes D-53, the
  console's approval page and this plan say what was not checked.

## Open questions, the user's

None open. Whether a pull request from a fork gets an ephemeral environment was decided on
14 October 2026: it does not (see *Decided with the user on 14 October 2026*).
