# Stage 7 · `ehosctl`

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens is under the [Stage 7 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/5); a step's issue is opened when the step starts, in
eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own, and the eh-os
issue is closed by hand after its closing comment).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, D-87, the stage in ROADMAP.md and TESTING.md | ☑ merged on 9 October 2026 (`aad84c1`) | PR [#313](https://github.com/EmpoweredHouse/eh-os/pull/313); D-87 accepted on 9 October 2026 |
| 1 · The words | ☑ merged on 9 October 2026 (`769501a`) | [#314](https://github.com/EmpoweredHouse/eh-os/issues/314); PR #318; follow-up #317 |
| 2 · The CLI's foundation (ehos-tools) | ☑ merged on 9 October 2026 (ehos-tools `a763457`), not released (the user's choice) | [#315](https://github.com/EmpoweredHouse/eh-os/issues/315); [ehos-tools#72](https://github.com/EmpoweredHouse/ehos-tools/issues/72), ehos-tools PR #74; T-06, T-07 |
| 3 · How `ehosctl` signs in (eh-os) | ☑ merged on 9 October 2026 (`f522761`, `79fda6b`); conformance gate passed at `79fda6b` | [#319](https://github.com/EmpoweredHouse/eh-os/issues/319); PRs #320, #321 (D-89), #324 (the provider), #326 (the console's list of terminals); follow-ups #322, #323 |
| 4 · `login`, `logout`, `whoami` (ehos-tools) | ☑ merged on 9 October 2026 (ehos-tools `8f7c9c4`), not released (the user's choice: more commands first); checked on the local cluster | [#325](https://github.com/EmpoweredHouse/eh-os/issues/325); [ehos-tools#75](https://github.com/EmpoweredHouse/ehos-tools/issues/75), ehos-tools PRs #77, #78 (its follow-up #76); T-08, T-09 |
| 5 · The API a person's terminal needs (eh-os) | ☑ merged on 10 October 2026 (`a118ab7`, `e6fcb9c`) | [#328](https://github.com/EmpoweredHouse/eh-os/issues/328); PRs #330, #332 (its follow-up #329); follow-up #331 |
| 6 · `roles`, `apps`, `credential`, `call` (ehos-tools) | ☑ merged on 10 October 2026 (ehos-tools `234ebb7`), not released (the user's choice); checked on the local cluster | [#333](https://github.com/EmpoweredHouse/eh-os/issues/333); [ehos-tools#79](https://github.com/EmpoweredHouse/ehos-tools/issues/79), ehos-tools PR #82; T-10; follow-ups ehos-tools#80, #81 |
| 7 · `people` and `deploy` (both) | ☑ merged on 10 October 2026 (eh-os `4b582d3`, ehos-tools `601a7b0`), not released; checked on the local cluster | [#335](https://github.com/EmpoweredHouse/eh-os/issues/335); PR #336; [ehos-tools#83](https://github.com/EmpoweredHouse/ehos-tools/issues/83), ehos-tools PR #84; eh-os-contract#274 |
| 8 · Environments and resources through the API and `ehosctl` (both) | ☑ merged on 10 October 2026 (eh-os `e4b8668`, `f1c1d6f`; ehos-tools `69da832`), not released; checked on the local cluster | [#337](https://github.com/EmpoweredHouse/eh-os/issues/337); PRs #338, #339 (the mix tasks' removal); [ehos-tools#85](https://github.com/EmpoweredHouse/ehos-tools/issues/85), ehos-tools PR #86 |
| 9 · Role bindings and a version's approval through the API and `ehosctl` (both) | ☑ merged on 10 October 2026 (eh-os `2cdc62c`; ehos-tools `70aad68`), not released; checked on the local cluster | [#340](https://github.com/EmpoweredHouse/eh-os/issues/340); PR #342; [ehos-tools#87](https://github.com/EmpoweredHouse/ehos-tools/issues/87), ehos-tools PR #88; follow-up #341 |
| 10 · The audit record, a person's activity and agents through the API and `ehosctl` (both) | ☑ merged on 10 October 2026 (eh-os `1ab3146`, `fc5df71`; ehos-tools `57666b8`), not released; checked on the local cluster | [#343](https://github.com/EmpoweredHouse/eh-os/issues/343); PRs #345, #347 (the cap of 200 agents, #344); [ehos-tools#89](https://github.com/EmpoweredHouse/ehos-tools/issues/89), ehos-tools PR #90; follow-up #346 |
| 11 · `installation`: where it runs and what it uses (both) | ☑ merged on 10 October 2026 (eh-os `c73c22e`; ehos-tools `4de46f5`), not released; D-90 accepted; checked on the local cluster | [#349](https://github.com/EmpoweredHouse/eh-os/issues/349); PR #352; [ehos-tools#91](https://github.com/EmpoweredHouse/ehos-tools/issues/91), ehos-tools PR #92; follow-ups #350, #351, #353 |
| 12 · `verify` (ehos-tools) | ☑ merged on 11 October 2026 (ehos-tools `ed03fb5`), not released; checked on ehos-ledger and an application `init` made, against the local cluster | [#355](https://github.com/EmpoweredHouse/eh-os/issues/355); PR #356 (the plan); [ehos-tools#93](https://github.com/EmpoweredHouse/ehos-tools/issues/93), ehos-tools PR #94 |
| 13 · Versions, and what changed (eh-os, ehos-tools, eh-os-contract) | ☑ merged on 11 October 2026 (eh-os `0316351`, `f334185`; ehos-tools `80ef7ec`, `72934f1`); D-91 and ehos-tools' T-11 accepted; released: eh-os-contract 0.3.0, `ehos_app` 0.7.0, the `ehos-dev` plugin 0.1.0; `ehosctl versions`, `changelog` and the notice checked on the local cluster | [#358](https://github.com/EmpoweredHouse/eh-os/issues/358); PRs #359 (the plan, D-91), #361 (releases, the changelog check), #362 (`/api/v1`), #363, #364 (the `ehos-dev` plugin), #365 (`ehosctl` kept in step with the API), #368 (a local cluster's commit, #366), #369, this row's; [ehos-tools#95](https://github.com/EmpoweredHouse/ehos-tools/issues/95), ehos-tools PR #96; [ehos-tools#97](https://github.com/EmpoweredHouse/ehos-tools/issues/97), ehos-tools PR #101; ehos-tools PRs #103 (T-11), #104 and #105 (`ehos_app` 0.7.0); [eh-os-contract#275](https://github.com/EmpoweredHouse/eh-os-contract/issues/275), eh-os-contract PRs #276, #277 (0.3.0), #278, #279, #280; follow-ups #360, #367, ehos-tools#99, #100, #102 |
| 14 · The closing test, after `ehosctl` 0.3.0's release (both) | ◐ started on 11 October 2026; `ehosctl` 0.3.0 released (ehos-tools `a602b96`, tag `v0.3.0`), with `call` asking for what no role grants (T-12, accepted); the console's actions held to the API by a table (eh-os `8cd8ec8`) and its four gaps closed (`2bf4349`, `114566c`, `40ea29a`, `e551acc`), each with its `ehosctl` command on ehos-tools `main`; the closing test in this row's pull request | [#371](https://github.com/EmpoweredHouse/eh-os/issues/371); PRs #372 (the step), #377 (the console's actions), #378 (#376), #379 (#373), #380 (#374), #381 (#375), this row's (the closing test); ehos-tools PRs #106, #107 (0.3.0), #108, #116 (`call`, T-12); the commands: ehos-tools PRs #112 (#109), #115 (#110), #114 (#111); follow-up ehos-tools#113 |
| 15 · Close the stage | ◐ started on 11 October 2026; the template's CI runs `ehosctl verify` (ehos-tools `dc293b4`), passed on ehos-ledger; `ehos_app` 0.8.0 released (tag `ehos_app-v0.8.0` on ehos-tools `6e30425`) | [#385](https://github.com/EmpoweredHouse/eh-os/issues/385); [ehos-tools#117](https://github.com/EmpoweredHouse/ehos-tools/issues/117), ehos-tools PRs #119, #120 (0.8.0), #121 (0.9.0-dev); follow-up ehos-tools#118 |

**Current:** steps 0 to 13 are merged, and `ehosctl` 0.3.0 is released. Every action a person takes
in the console is done through EHOS's API and `ehosctl`, refused and recorded alike (P-4). A
developer checks an application as its CI does with `ehosctl verify`, and sees what it and its
installation run, what is newer and whether it is accepted with `ehosctl versions` and `changelog`;
every component releases from its changelog with a `release.json` (D-91), and a generated project
pins eh-os-contract's release (ehos-tools' T-11) from the `ehos_app` that `ehosctl` pins with its
release (step 15).

**Next:** step 14, [#371](https://github.com/EmpoweredHouse/eh-os/issues/371): the closing test
(`test/cluster/ehosctl_test.exs`) passes in the Cluster job on `main`, with the released binary
pinned by its SHA-256; then step 15.

## Context

`ehosctl` exists in ehos-tools (0.2.0) with one command, `init`, which creates an application from
the `ehos_app` template and needs no EHOS. It is a Burrito binary for four platforms, installed
with mise, and its command line is read by hand (`Ehosctl.CLI`). It has no HTTP client, no
configuration and no notion of an installation.

EHOS has what the governed commands stand on: the credential (D-33) for an application × environment
or for EHOS's API, issued today only by the console's Credentials page; the provider of Stage 9
with `authorization_code` and PKCE, `refresh_token` and `client_credentials`, and no client for a
terminal; `/api` behind `EhosWeb.Plugs.APIAuth`, with manifests, the `ehos.yaml` check, deployments
and people, but no roles, no applications and no credentials. An application serves its commands,
recordings and queries at `/api/commands|records|queries/<app>.<name>` through `EhOsContract.Plug`,
and its `Authorizer` records every decision, refusals included.

[D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
makes `ehosctl` one tool with two planes. This stage builds the governed plane, the console's
actions included; the platform plane and governed access to an application's data are later stages
(ROADMAP.md).

The commands, as this stage leaves them:

```text
ehosctl init <name>                          # exists; needs no EHOS
ehosctl login <url> | logout | whoami
ehosctl roles [--app A] [--env E]
ehosctl apps
ehosctl call <app> <capability> [field=value … | --data @file.json] [--env E]
ehosctl credential <app> [--env E]
ehosctl people list | invite | rename | disable | enable
ehosctl deploy <app> --env E --image <repository>@sha256:… --manifest <file>
ehosctl env list | show | create | remove | bind | unbind
ehosctl resources list | classify
ehosctl role-bindings list | bind | unbind
ehosctl apps register | review | activate
ehosctl audit | activity
ehosctl agents list | create
ehosctl installation
ehosctl verify
ehosctl versions
ehosctl changelog <ehosctl | ehos | ehos_app | eh_os_contract> [--since <version>] [--web]
```

**Console parity is part of this stage** (the user's choice, 9 October 2026). The console's other
actions (environments, resources, role bindings, approving a version, the audit record, agents) have
no route in `/api` yet: their functions take the person's scope, decide and record through
`Audit.decide`, but only the console calls them. Steps 8 to 10 give each a route that calls the same
function, and a command. A check made only in a page (a `mount`, `EhosWeb.Authorize`) moves into
the function first, so the API is never wider than the console.

## Work in other repositories

- **`ehos-tools`**: steps 2, 4, 6, 7, 12 and the CLI's half of steps 8 to 11 and 13, each with an
  issue there and a release of `ehosctl`. Its own decisions (the parser and output libraries, where
  the token is kept, the configuration's shape) are `T-xx` records there (T-01). Also there:
  - the template's CI runs `ehosctl verify` (step 12);
  - release notes from each package's `CHANGELOG.md` instead of GitHub's list of pull requests
    (step 13);
  - [#62](https://github.com/EmpoweredHouse/ehos-tools/issues/62), a newer release going unnoticed,
    closed by step 13;
  - [#71](https://github.com/EmpoweredHouse/ehos-tools/issues/71), the template's CI as one reusable
    workflow, and [#63](https://github.com/EmpoweredHouse/ehos-tools/issues/63), `init` into an
    existing repository: neither is a step of this stage.
- **`eh-os-contract`**: its changelogs in one format, the release job, and release 0.3.0 of all its
  packages, which supersedes T-05 (step 13, D-91). If `call` needs a capability's fields in the manifest to validate before sending, that is a
  change to `eh_os_contract.manifest`, decided on step 6's issue.
- **eh-os's own release** (step 13): a tag publishes a GitHub release with its `CHANGELOG.md` section
  and the digest of the image index, which `versions`, `changelog` and Stage 13's `upgrade` read.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, D-87, the stage in ROADMAP.md and TESTING.md

This file, D-87, Stage 7 in `docs/ROADMAP.md` with the two stages D-87 moves out of it, its row in
`docs/TESTING.md`, §5.7 of `docs/ARCHITECTURE.md`, and the milestone.

### 1 · The words

The roadmap sets the terminal's words as the product's, and G-8 leaves terminology open. The
normative glossary already exists, [ARCHITECTURE.md, "The words it uses"](../ARCHITECTURE.md#the-words-it-uses);
this step brings it up to date and makes it what the CLI and the console print:

- Entries that decisions have overtaken: a query is declared and grants a capability (D-40, D-73),
  and a capability is a command, a query or a recording.
- Words a person reads and the table lacks: installation, application, deployment, resource,
  credential, person, agent, recording.
- Collisions, each settled: "operator" is EHOS's role in the cluster and, since D-87, the person
  who runs an installation; "binding" is a role binding and a resource binding (D-54).
- The refusals a person can be shown, each with the words it is shown in.

Ends with the glossary merged, G-8's terminology part closed, and a list on the issue of the
console's labels that disagree, each changed by the step that next touches its page. Depends on
nothing; steps 2 and 6 print its words.

### 2 · The CLI's foundation (ehos-tools)

- A parser library for commands, subcommands, options and help instead of `Ehosctl.CLI`'s `case`:
  Optimus is the first candidate; terminal output (tables, progress, prompts) from Owl. A `T-xx`
  record for both, with the options they beat (D-87 notes Go and cobra as the alternative to
  record).
- Every command declares its plane (D-87), and a test fails on a command without one.
- Installations as named contexts in the user's configuration directory, one current, as kubectl's
  contexts; `--installation` on every governed command.
- Output: words for a person by default, `--json` for scripts; errors on stderr, in the words of
  step 1, with a stable exit code per kind (refused, not signed in, unreachable, invalid).
- `init` moves onto it unchanged, and its tests pass as they are.

### 3 · How `ehosctl` signs in (eh-os)

D-89 first: `ehosctl` as one public client of D-64's provider, PKCE through a loopback redirect,
each credential a renewal naming its audience. Its limits (the user's choice): a fresh password at
`login`, seven days absolute, three idle, apart from the browser's session. Then the provider's
changes: the client, loopback matching, `max_age`, the client's own limits, a revocation endpoint,
discovery, and the console's list of a person's signed-in terminals, each revocable by them or by a
people manager. The conformance gate (D-66) runs again.

### 4 · `login`, `logout`, `whoami` (ehos-tools)

`login <url>` opens the browser, listens on the loopback address, and keeps the refresh token in the
system's keychain, else a file only the user reads (D-89; how is a `T-xx`), never on a process's
command line, with a lock around each renewal. `whoami` says
who, in which installation, until when. `logout` forgets the token and ends the session at EHOS.

### 5 · The API a person's terminal needs (eh-os)

Two reads in `/api`, for a person with a credential for EHOS's API, through the console's
functions:

- `GET /api/me/roles`: the roles bound to the caller and to their agents, by application and
  environment (what My roles shows);
- `GET /api/me/applications`: each application × environment where a role is bound to the caller,
  with the address the terminal names as `resource` to renew a credential for it (D-89) and calls
  it at, and the capabilities their roles grant there, each with its kind (D-73).

A credential for an application × environment comes by renewal (D-89), so there is no route that
issues one. `EhosWeb.Plugs.APIAuth`'s refusals answer `{"error", "message"}` in step 1's words, as
every route this stage adds does. Depends on steps 1 and 3; ends when both routes are merged and
documented, and step 6 can start.

### 6 · `roles`, `apps`, `credential`, `call` (ehos-tools)

`call` finds the capability's kind in what step 5 returns and sends a command or a recording as
`POST`, a query as `GET`, with a credential it asked EHOS for and keeps until it expires. Fields
come as `field=value` or `--data @file.json`; a command that creates its aggregate gets an
`idempotency-key` the CLI makes and prints. A refusal prints its reason in step 1's words and exits
with the refused code. `credential` prints a credential for curl and scripts. How this relates to
D-12's generated client is decided on the issue.

### 7 · `people` and `deploy` (both)

eh-os: the own refusals of `/api/people` and `POST /api/deployments`, and `RawBody`'s 413, answer
`{"error", "message"}` with step 1's codes and the sentences the console already shows. ehos-tools:
`people` over `/api/people` (D-80) and `deploy` over `POST /api/deployments` (D-52, D-53), each
refusal shown in step 1's words. `people invite` says whether the invitation was mailed and never
prints a link (D-80). Passwords stay in the browser: there is no command that sets or resets one.
Deploying from CI needs a deployment identity, which is Stage 8's.

### 8 · Environments and resources through the API and `ehosctl` (both)

eh-os: routes for listing, showing, creating and removing an environment, binding and unbinding its
default resources and an application's, and listing and classifying resources (D-54, D-57, D-82's
platform capabilities). ehos-tools: `env` and `resources`. Registering a resource stays a platform
operation (`mix ehos.resources.register` today) until its own decision. Once this step and step 7 are merged,
`mix ehos.environment.create` and `mix ehos.invite` are removed (D-87): a contributor's local
cluster is set up through `ehosctl`, except the first administrator, which stays a server-side
operation. `mix ehos.environment.write_objects` goes with them unless its issue finds a use the API
does not cover.

### 9 · Role bindings and a version's approval through the API and `ehosctl` (both)

eh-os: routes for listing, binding and unbinding a role and for whom a binding may name (D-31), and
for listing an application's versions, reviewing one and activating it in an environment (D-52), each
through the function the console calls. A read the Bindings and application pages check only in
`EhosWeb.Authorize` moves into its function, recorded when refused, as step 8's did. Registering
already has its route, `POST /api/applications/manifests`; its own refusals move to
`{"error", "message"}`. An activation names the version it replaces, so it is exactly what was
reviewed. ehos-tools: `role-bindings list | bind | unbind`, and `apps register | review | activate`.
Approval is a person's decision through either surface; the record says which. Gating a role's
growth on a second person (D-10) is not this step's: the console has no such gate either.

### 10 · The audit record, a person's activity and agents through the API and `ehosctl` (both)

eh-os: routes for the audit record (`ehos.audit.read`, in pages), a person's own activity (D-82), and
listing and creating their agents, each through the function the Audit, My activity and My roles
pages call. A page's start is an opaque cursor, as `/api/people` gives one, and a refused read of
the record is recorded, as step 9's are. Filtering the record is not this step's: the page has
none. ehos-tools: `audit`, `activity`, `agents list | create`.

### 11 · `installation`: where it runs and what it uses (both)

- **The decision first**: [D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)
  gives the governance plane one `ClusterRole`, `list` on nodes, quotas and the metrics API
  (metrics-server, which k3s runs), and nothing else; its writes stay EHOS objects. It amends the
  property "The governance plane touches no infrastructure" in ARCHITECTURE.md, in the same change.
- **The description** (name, provider, region, size in the provider's terms) is the chart's
  `installation` value, given by `mix ehos.install` from what `mix ehos.server` recorded and by
  `mix ehos.cluster` for k3d, and reaches the governance plane as one setting. The console's
  address is the one it already serves at.
- **One function**, `Ehos.Installation.read/1`, for the console's Installation page and
  `GET /api/installation`: the description, each node's capacity and current CPU and memory, and
  each environment's quota, what is requested against it, and its and each application's current
  use. It needs a platform capability (D-82); refused, it is recorded as `installation.read`. Without
  the metrics API, the usage says so and the rest is shown.
- ehos-tools: `ehosctl installation` prints it, once the route is merged.
- Ends with both merged and checked on the local cluster: an administrator's `ehosctl installation`
  and the page show the same numbers.

### 12 · `verify` (ehos-tools)

- In an application's directory, under the application's own pinned toolchain (its
  `.tool-versions`, through `mise exec`, as `init` runs Mix), `ehosctl verify` runs the gates its CI
  runs, in that order, and stops at the first that fails:
  - `mix format --check-formatted`;
  - `mix compile --warnings-as-errors`;
  - `mix test`, left out with `--no-test` for a check without a database;
  - `mix eh_os_contract.check`;
  - `mix eh_os_contract.manifest --output ehos.manifest.json`.
- Then, when signed in, EHOS checks the `ehos.yaml` and the manifest (`POST /api/ehos-yaml/check`,
  once for each). Not signed in, it says the check was left out. It submits nothing: a candidate in
  an ephemeral environment is Stage 8's.
- A governed command (D-87: "the contacting half of `verify`"), which chooses its installation
  itself, as `login` does, so it runs without one.
- The template's CI runs `ehosctl verify` instead of listing the gates, so the project checks itself
  the same way on a laptop and in CI (the user's choice, 9 October 2026). A generated project's CI
  can install `ehosctl` only once it is released, so that change is step 15's (the user's choice,
  11 October 2026). The template's jobs move into one reusable workflow in ehos-tools,
  [ehos-tools#71](https://github.com/EmpoweredHouse/ehos-tools/issues/71), which is not a step of
  this stage.
- Ends with it merged, and `ehosctl verify` passing on ehos-ledger's checkout and on an application
  `ehosctl init` made, signed in to the local cluster.

### 13 · Versions, and what changed (eh-os, ehos-tools, eh-os-contract)

What a developer runs against, and whether something newer exists: `ehosctl` itself, the EHOS the
installation runs, and in an application's directory its `ehos_app`, `eh_os_contract` and
`ehos_design`. Newer is not always better: a release the installation would not accept is shown as
such, not offered. The user widened the step on 11 October 2026: compatibility is tracked across
the three repositories, which release the same way, and eh-os-contract releases again.

- **The decision first**: [D-91](../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md), accepted on 11 October 2026. It makes five interfaces named and
  versioned (`ehos.api`, `ehos.yaml`, `ehos.manifest`, `ehos.credential`, `eh_os_contract.api`).
  Every release says in `release.json` which it produces and accepts, and EHOS's `GET /api/v1`
  says the same from the running code. Versions are `X.Y.Z-dev` between releases. Each repository
  has one release job, with notes from its hand-written changelog. `ehosctl` takes what is
  accepted from the installation and what is newer from the releases.
- **Changelogs and releases, in all three repositories** (after D-91 is accepted):
  - one rule, one format (Keep a Changelog as written), and a CI check that a pull request changing
    a package's code has a line or says `No changelog: <why>`;
  - what the audit on #358 found, fixed:
    - eh-os's two missing entries (#336, #352) and its stale link references;
    - `ehos_design`'s version raised without a release, and the skill that said to;
    - eh-os-contract's engine changelog, rewritten into the format;
  - `-dev` versions between releases;
  - the release job on each tag, its run by hand publishing nothing;
  - one skill for releasing, shared by the three.
- **eh-os-contract 0.3.0**: the engine at 0.3.0 and each other package at its own next version,
  released by the new job (the user pushes the tag). Then a T-xx in ehos-tools supersedes T-05, and `ehos_app` pins the release.
- **eh-os**:
  - EHOS's API moves to `/api/v1`, the old paths answering through 0.5;
  - `GET /api/v1` describes the installation: its version and commit, what it produces, accepts and
    requires, and its routes from the router;
  - the image carries its commit;
  - the Mix task that writes `release.json`.
- **ehos-tools**, once the route is merged (the rule in "Risks"):
  - `ehosctl` calls `/api/v1`;
  - `ehosctl versions` prints each component's version in use, the newest release, whether the
    installation accepts it, and the command that moves it: `mise upgrade ehosctl`, or moving
    `ehos_app` and running `mix ehos_app.install` again (T-02). `ehosctl upgrade` for the
    operator is Stage 13's;
  - `ehosctl changelog <component> [--since <version>] [--web]`;
  - the notice, once a day at most and never in CI. It closes
    [ehos-tools#62](https://github.com/EmpoweredHouse/ehos-tools/issues/62).
- **Keeping `ehosctl` in step with EHOS** (the user's choice, 11 October 2026, moved here from step
  15): `docs/ehosctl.md` names, for each route of `/api/v1`, the `ehosctl` command that calls it or
  the ehos-tools issue that will add one, and a test fails when the router and the table disagree;
  the rule is in `AGENTS.md`, `CONTRIBUTING.md`, `pre-pr-review`, `stage-step-issue` and the step's
  issue template.
- **Ends** with all of it merged. On the local cluster:
  - `ehosctl versions` prints the installation's answer beside the newest releases;
  - `ehosctl changelog ehosctl` prints the notes since the version in use;
  - a binary older than the newest release prints the notice once.

  Each release job's run by hand prints its notes and `release.json`.

### 14 · The closing test

**It starts with `ehosctl`'s release**, moved here from step 15 (the user's choice, 11 October 2026),
so that the test runs what a developer installs:

- `ehosctl` pins `ehos_app` 0.7.0, which pins eh-os-contract's release (ehos-tools' T-11);
- `versions` moves `eh_os_contract` through a release of `ehos_app` (ehos-tools#102);
- `ehosctl` 0.3.0 is released once `e2e` passes on its four platforms.

**The test**, `test/cluster/ehosctl_test.exs` in CI's Cluster job, runs that release's
`ehosctl_linux_x64` against the local cluster. CI's GitHub App downloads it from the release and the
test checks it against `SHA256SUMS`. In order:

1. a person signs in with `ehosctl login`. The browser's part is played by the test over HTTP with a
   cookie jar, as Stage 9's closing test does; an `xdg-open` of the test's own, first on `PATH`, hands
   it the address;
2. `roles` lists their roles;
3. `deploy` deploys ehos-ledger's image by digest;
4. `call` sends it a command, which is accepted;
5. a second person without the capability is refused, and the refusal's audit record is the one the
   same call through the API leaves (FM-21, P-4);
6. `installation` answers a holder of a platform capability, and refuses another, recorded (D-90);
7. `verify` passes on ehos-ledger's checkout.

Nothing it prints holds a credential, a code or a sign-in link: a failure message reaches CI's log.

**P-4 for every action of the console**, in the Check job rather than on the cluster:

- each action the audit record names (`Ehos.Audit.actions/0`) has a row in `docs/ehosctl.md`. The row
  names the route of `/api/v1` that does the same, or says why there is none: signing in and a
  password stay in the browser;
- a test fails on an action without a row, or a row without an action, as the table of routes
  already does (#365);
- for each action with a route, a test sends the same forbidden request through the console and
  through the API, and compares the two audit rows.

**It ends** when the Cluster job passes with the new test on `main`, and the parity tests pass in
Check.

### 15 · Close the stage

The template's part starts at once; the evidence waits for step 14's closing comment on #371,
which it cites.

- **The template's CI runs `ehosctl verify`** instead of listing the gates (step 12), in ehos-tools:
  - the check job installs the released `ehosctl`, 0.3.0, through mise, as a developer does, with a
    token of the GitHub App the workflow already uses. The version is pinned in the workflow, not
    in the project's `.tool-versions`, which mise installs without that token;
  - the dependencies are still fetched in a step of their own, the one that sees the token, so no
    gate runs the project's code with it; `verify`'s own `deps.get` then finds them fetched;
  - the manifest is uploaded from where `verify` writes it, `_build/ehos.manifest.json`;
  - `verify` in CI is not signed in, so EHOS's check of the files is left out, as `verify` says;
  - a workflow an earlier `ehos_app` wrote is replaced by the new one (T-02), and one the developer
    changed is left with the diff.
- **`ehos_app` 0.8.0**, released with it (`docs/releases.md`); the tag is the user's. `ehosctl`
  pins it in its next release, not in this step.
- **eh-os:** `docs/evidence/stage-7.md` from each step's closing comment, the roadmap's status line,
  and the milestone closed. `ehosctl` 0.3.0, released in step 14, is named in it.
- **Not in it:** the template's jobs as one reusable workflow
  ([ehos-tools#71](https://github.com/EmpoweredHouse/ehos-tools/issues/71)); a release of EHOS.
- **Ends** when the workflow `ehos_app` 0.8.0 writes passes in GitHub Actions with `ehosctl verify`
  on an application's checkout (ehos-ledger, on a branch not meant to merge), `ehos_app` 0.8.0 is
  released, the evidence is merged, and the milestone is closed.

The rule that keeps the parity this stage builds (the user's request, 10 October 2026) moved to
step 13 (the user's choice, 11 October 2026): `docs/ehosctl.md` and its test, and the rule in
`AGENTS.md`, `CONTRIBUTING.md`, `pre-pr-review` and `stage-step-issue`.

## Not in this stage

- The platform plane in `ehosctl`: `server`, `install`, `doctor` (D-87; its own stage).
- Reaching an application's database or port, `db connect` and `tunnel` (D-87; its own stage, after
  Stage 8's secrets).
- The device flow, for a terminal without a browser.
- Submitting a candidate, environments and promotion, and deploying from CI as a deployment identity
  (Stage 8).
- Setting or resetting a password from the terminal: passwords stay in the browser.
- MCP, and agents acting through `ehosctl`.
- A Homebrew tap, until ehos-tools is public.

## Risks

- **The stage is large.** Fifteen steps over two repositories. Steps 8 to 10 are independent of each
  other and of step 11, so they can run in parallel sessions once steps 2 and 5 are merged.
- **A public client in the provider.** A client with no secret is where a mistake hands someone
  else's session to a terminal. Step 3's record and its tests come before its code, and the
  conformance gate (D-66) runs again.
- **Two repositories, two releases.** A CLI released before its API is merged fails against a
  released EHOS. Each CLI step starts after its API step is merged, and `ehosctl` says which EHOS
  versions it speaks to.
- **A token on a laptop.** It is a person's access to every application they hold a role in until
  it expires. Its lifetime and where it is kept are step 3's and step 4's records, not defaults.
- **The closing test drives a browser sign-in from CI.** Stage 9's cluster tests already do; the
  test reuses their way rather than adding a back door for the CLI.
