# Bugs before features

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. Each step is an issue
that exists already, so the reasons, decisions and evidence go on that issue (`CONTRIBUTING.md`,
"Where the work is recorded"). The issues of eh-os are under the
[Hardening milestone](https://github.com/EmpoweredHouse/eh-os/milestone/13); two steps are issues of
ehos-tools and eh-os-contract, which have no milestone here. The plan runs beside the stages, as the
user decided on 23 November 2026: these are defects in what is built, not new features, and each one
either loses work without a word or lets someone in who should not be.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · A generated project runs the queue of its effects and timers | ☑ | [EmpoweredHouse/ehos-tools#424](https://github.com/EmpoweredHouse/ehos-tools/issues/424); [EmpoweredHouse/ehos-tools#1104](https://github.com/EmpoweredHouse/ehos-tools/pull/1104) |
| 2 · The log-in form limits failed attempts | ☑ | [#1385](https://github.com/EmpoweredHouse/eh-os/issues/1385); [#1833](https://github.com/EmpoweredHouse/eh-os/pull/1833) |
| 3 · The keeper pulls a private image and sweeps every instance | ☑ | [#1604](https://github.com/EmpoweredHouse/eh-os/issues/1604); [#1830](https://github.com/EmpoweredHouse/eh-os/pull/1830) |
| 4 · A branch cannot read the key of the CI GitHub App | ◐ | [#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394); [#1841](https://github.com/EmpoweredHouse/eh-os/pull/1841), [#1842](https://github.com/EmpoweredHouse/eh-os/pull/1842), [#1844](https://github.com/EmpoweredHouse/eh-os/pull/1844), [#1849](https://github.com/EmpoweredHouse/eh-os/pull/1849); waits for an administrator to revoke the old keys and narrow the App |
| 5 · A published release cannot change | ☐ | [#1392](https://github.com/EmpoweredHouse/eh-os/issues/1392) |
| 6 · No one person puts unreviewed code into a release | Parked | [#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393) |
| 7 · A console invitation does not end an application's invitation without a word | ☑ | [#1470](https://github.com/EmpoweredHouse/eh-os/issues/1470); [#1899](https://github.com/EmpoweredHouse/eh-os/pull/1899), [EmpoweredHouse/ehos-tools#1190](https://github.com/EmpoweredHouse/ehos-tools/pull/1190) |
| 8 · OpenAPI describes no query the Plug cannot read | ☑ | [EmpoweredHouse/eh-os-contract#618](https://github.com/EmpoweredHouse/eh-os-contract/issues/618); [EmpoweredHouse/ehos_contract#695](https://github.com/EmpoweredHouse/ehos_contract/pull/695) |

**Current:** steps 1, 2, 3, 7 and 8 are done. Step 1's two parts are done too: `eh_os_contract` warns at
boot when no `events` queue runs ([EmpoweredHouse/eh-os-contract#672](https://github.com/EmpoweredHouse/eh-os-contract/pull/672)), released in
eh-os-contract 0.16.0, and the change reached applications in `ehos_app` 0.38.0. Step 4's code is on
`main` in eh-os, ehos-tools, eh-os-contract and ehos-ledger, D-197 is accepted, and no repository
secret holds the key any more; the key is only in eh-os's `ci-app` environment.

**Next:** step 4 closes when an administrator of the organization revokes the three old keys of the
App and narrows the App to the repositories that CI still reads, as #1394 lists. On 27 November
2026 the user chose not to turn on immutable releases yet (#1392). Step 6 stays parked.

**To continue in a new session**, on 27 November 2026 every change of this plan is on `main` in its
repository, and no branch holds unmerged work. Do these in order:

1. Read this table, then #1394's last comment for the administrator's steps of step 4. When they
   are done, close #1394, mark step 4 ☑ here, and archive the sessions of step 4.
2. Ask the user for step 5's decision when they take it up again (#1392).
3. Three things are left outside the table. Steps 2, 3 and 7 reach installations only with the
   next release of EHOS. It is 0.33.0, since the tag `v0.32.0` exists without a release, and on 27
   November 2026 the user held it until the production data access plan and
   [EmpoweredHouse/ehos-tools#1164](https://github.com/EmpoweredHouse/ehos-tools/issues/1164) are
   done. Step 7's side of `ehosctl` is in `ehosctl` 0.51.0 already. Step 8's refusal reaches
   applications only with the next release of `eh_os_contract`, after 0.16.0. Nobody saw the
   keeper's pod pull EHOS's image from GHCR on a real installation yet.

The plan closes when steps 1 to 5, 7 and 8 are ☑, or when the user drops one of them.

The steps fall in four groups:

- Steps 1 to 3 are code only, and start now.
- Step 4 is code in CI and a change to the GitHub App. The key is rotated last, by an administrator
  of the organization.
- Steps 5 and 7 wait for a decision of the user. Step 7 gets a decision record first.
- Step 6 is parked, as the user decided on 23 November 2026. It starts again only when the user
  says so.
- Step 8 starts after step 1. Its narrow outcome, a refusal at compile time, needs no other
  decision.

## Context

The roadmap names no stage in progress. Before the next one, eight open issues are defects that a
user of EHOS, or a client's application, meets now:

- An application generated from the template never runs its contracts' effects or timers, and
  nothing says so.
- Anyone on the internet can guess a person's password on the console's log-in form, with no limit.
- Data sessions reach people since Stage 14 closed, and the keeper that ends their connections
  cannot start on a node that does not hold EHOS's private image.
- Three issues let one person, or one stolen token, change what an installation installs.
- An administrator who sends an invitation again ends the application's invitation and makes the
  person a console user, as happened on TaxVision's production.
- The OpenAPI document of an application can describe a request that the application refuses.

Other issues on the Hardening milestone stay there. This plan takes only these eight.

## Steps

### 1 · A generated project runs the queue of its effects and timers

In ehos-tools, `ehos_app.install` writes `queues: [default: 10, events: 10]`, with a comment that
`eh_os_contract` runs effects and timers in `events`. The upgrade adds the queue to a project
generated earlier. A generated project's CI holds it with a test that the configured queues include
`events`. In eh-os-contract, the engine logs a warning at boot when a contract declares an effect or
a timer and the host's Oban runs no `events` queue; whether it refuses to boot instead is decided on
the issue. Released in `ehos_app`, `ehosctl` and, for the warning, `eh_os_contract`. Afterwards the
applications that exist (`ehos_taxvision`, `ehos_rehmed` and the demo with waiting jobs) get the
queue by the upgrade. Depends on nothing. Ends when a project generated by the released `ehosctl`
runs an effect in its own test that does not call `EhOsContract.Testing.drain/1`.

### 2 · The log-in form limits failed attempts

A limit on failed password attempts, counted per email address given and per client where
`PersonSessionController.create/3` decides the log-in, built on `Ehos.RateLimit`. The refusal says
when to try again. The audit record gets one row per window, not one per attempt. The step checks
whether the terminal's sign-in with a password (D-89) posts to another route, and limits it the same
way if it does. Depends on nothing. Ends with a test that makes one attempt more than the limit and
is refused, and a test that a correct password after the window signs the person in.

### 3 · The keeper pulls a private image and sweeps every instance

The operator copies the installation's pull credential into `ehos-data`, as
`Ehos.Operator.EnvironmentController` copies it into an environment's namespace, under the name the
admission policy admits. The keeper sweeps every `Cluster` that has an `ehos-pods-` Service, so an
instance taken out of the chart's list keeps its keeper while a session is open there. The Cluster
job loads the image locally and cannot show the first part, so a test on the operator and the
rendered chart holds it. Depends on nothing. Ends with those tests, and with the keeper's pod
started on an installation that pulls from GHCR.

### 4 · A branch cannot read the key of the CI GitHub App

`EHOS_CI_APP_PRIVATE_KEY` moves to a GitHub environment that only `main` and tags may use. A job
that a pull request runs gets no token minted from the key, or a token minted by a job it cannot
change. The App's permissions narrow to `contents: read` and `packages: read` on the repositories
CI reads. An administrator of the organization rotates the key after the change merges. Depends on
nothing. Ends when a pull request's run has no access to the key, shown by a job that is refused the
environment, and the old key is revoked.

### 5 · A published release cannot change

Immutable releases on in eh-os, ehos-tools and eh-os-contract. The user decides: after the change, a
release is corrected only by a new version, and `docs/releases.md` says so. Optionally, the
installer checks that the chart's registry is EHOS's own; signed releases stay with #360. Depends on
the user's decision. Ends when `gh api repos/EmpoweredHouse/<repo>/immutable-releases` answers
`enabled: true` for the three repositories.

### 6 · No one person puts unreviewed code into a release

Parked by the user on 23 November 2026. #1393 stays open on the Hardening milestone.

The user chooses from the directions on the issue. The proposal is all three: a ruleset on `main`
that requires a pull request and the required checks, with a bypass for the commits AGENTS.md sends
straight to `main`; a required reviewer on the `release` environment who is not the person who
tagged; and a CI check that a direct push to `main` changes only the paths AGENTS.md allows. It
changes how people and agents work, so a decision record comes first (`ehos-dev:write-adr`), and
AGENTS.md, `CONTRIBUTING.md` and `docs/releases.md` change with it. The same rules apply in
ehos-tools and eh-os-contract. Depends on the user's decision. Ends when a push to `main` that is
not a permitted path is refused, and a tag waits for the reviewer.

### 7 · A console invitation does not end an application's invitation without a word

The issue asks two questions that the user answers in a decision record beside D-131 and D-163. The
proposal: when the console or `ehosctl people invite` names a person who is invited or bound only
through an application's role, EHOS says that the invitation binds `ehos.member` and ends the
application's link, and asks before it does so; and a separate action mails the application's link
again, with its landing, and binds nothing. The console, EHOS's API and `ehosctl` change together,
with the route's row in `docs/ehosctl.md`. Depends on the user's decision. Ends with a test of each
path: the warning, a confirmed invitation, and a resend that keeps the landing and binds nothing.

### 8 · OpenAPI describes no query the Plug cannot read

In eh-os-contract, the compiler refuses a query param that is a list of values made of fields, with
a code and a message that names the param, listed in `docs/refusals.md`. A query asked with a body
stays with #612 and #548. Depends on step 1 only for a release of `eh_os_contract`. Ends with the
test the issue names: for every query param type the compiler accepts, the request the OpenAPI
document describes decodes through `EhOsContract.Plug` to the params that `call/3` gets, and
`mix check` in `sandbox/` passes.
