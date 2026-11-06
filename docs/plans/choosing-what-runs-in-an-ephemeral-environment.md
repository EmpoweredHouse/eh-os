# Choosing what runs in an ephemeral environment

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Choosing what runs in an ephemeral environment milestone](https://github.com/EmpoweredHouse/eh-os/milestone/22).
The plan runs beside the stages, as the user decided on 4 November 2026. It builds
[D-156](../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md),
accepted that day in [#1172](https://github.com/EmpoweredHouse/eh-os/pull/1172), which brings this plan.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-156, accepted on 4 November 2026, in [#1172](https://github.com/EmpoweredHouse/eh-os/pull/1172) |
| 1 · The count names what holds it | ☑ | [#1166](https://github.com/EmpoweredHouse/eh-os/issues/1166); [#1174](https://github.com/EmpoweredHouse/eh-os/pull/1174) |
| 2 · A person deploys a chosen build, and frees an environment, in the console | ☑ | [#1167](https://github.com/EmpoweredHouse/eh-os/issues/1167); [#1179](https://github.com/EmpoweredHouse/eh-os/pull/1179); also [#1177](https://github.com/EmpoweredHouse/eh-os/pull/1177), follow-up [#1178](https://github.com/EmpoweredHouse/eh-os/issues/1178) |
| 3 · The application template previews a pull request only when its repository turns previews on | ☑ | [#1168](https://github.com/EmpoweredHouse/eh-os/issues/1168), [ehos-tools#779](https://github.com/EmpoweredHouse/ehos-tools/issues/779); [ehos-tools#785](https://github.com/EmpoweredHouse/ehos-tools/pull/785), release [ehos-tools#788](https://github.com/EmpoweredHouse/ehos-tools/pull/788) and [ehos-tools#789](https://github.com/EmpoweredHouse/ehos-tools/pull/789), [#1180](https://github.com/EmpoweredHouse/eh-os/pull/1180); follow-up [ehos-tools#781](https://github.com/EmpoweredHouse/ehos-tools/issues/781) |
| 4 · `ehosctl` | ☑ | [ehos-tools#780](https://github.com/EmpoweredHouse/ehos-tools/issues/780), with [ehos-tools#781](https://github.com/EmpoweredHouse/ehos-tools/issues/781); [ehos-tools#799](https://github.com/EmpoweredHouse/ehos-tools/pull/799), [ehos-tools#801](https://github.com/EmpoweredHouse/ehos-tools/pull/801), [#1192](https://github.com/EmpoweredHouse/eh-os/pull/1192), release [ehos-tools#803](https://github.com/EmpoweredHouse/ehos-tools/pull/803) (`ehosctl` 0.36.0); [ehos-tools#804](https://github.com/EmpoweredHouse/ehos-tools/pull/804), release [ehos-tools#806](https://github.com/EmpoweredHouse/ehos-tools/pull/806) (`ehos_app` 0.32.0); follow-up [ehos-tools#807](https://github.com/EmpoweredHouse/ehos-tools/issues/807) |
| 5 · On a server: a pull request built, chosen, tried and freed | ☑ | [#1202](https://github.com/EmpoweredHouse/eh-os/issues/1202); [#1221](https://github.com/EmpoweredHouse/eh-os/pull/1221), release [#1235](https://github.com/EmpoweredHouse/eh-os/pull/1235) (EHOS 0.26.0), [#1241](https://github.com/EmpoweredHouse/eh-os/pull/1241); follow-ups [#1222](https://github.com/EmpoweredHouse/eh-os/issues/1222), [#1238](https://github.com/EmpoweredHouse/eh-os/issues/1238), [#1240](https://github.com/EmpoweredHouse/eh-os/issues/1240) in [#1245](https://github.com/EmpoweredHouse/eh-os/pull/1245), [#1244](https://github.com/EmpoweredHouse/eh-os/issues/1244) in [#1254](https://github.com/EmpoweredHouse/eh-os/pull/1254), [#1255](https://github.com/EmpoweredHouse/eh-os/issues/1255) in [#1264](https://github.com/EmpoweredHouse/eh-os/pull/1264), [ehos-tools#813](https://github.com/EmpoweredHouse/ehos-tools/issues/813), [ehos-tools#818](https://github.com/EmpoweredHouse/ehos-tools/issues/818) |

**Current:** the plan is done, on 5 November 2026. A person chooses which build runs in an
ephemeral environment, in the console or with `ehosctl`, and a refusal at the count names the
environments that hold it. `ehos_app` registers builds and previews a pull request only when its
repository turns previews on. It ran on a trial installation with a client application
([#1202](https://github.com/EmpoweredHouse/eh-os/issues/1202)), released in EHOS 0.25.0 and 0.26.0,
`ehos_app` 0.32.0 and `ehosctl` 0.36.0. A new project from `ehosctl` 0.36.0 gets `ehos_app` 0.31.0,
and gets 0.32.0 once an `ehosctl` release moves the pin.

**Next:** nothing in this plan. Its follow-ups are under the milestone.

## Context

The application template's pipeline deploys every pull request a person opens in the repository
itself to an ephemeral environment of its own, and an application may have 3 at once. The slots fill with previews nobody asked for, a
merged pull request holds its slot until it expires, and a full count fails the next pull request's
checks. The console can deploy a build and remove an environment, but the deploy page offers only
an environment that exists, and the refusal at the count names only the number. D-156 says what
changes; this plan builds it.

What is there to build on:

- `Ehos.Environments.create_ephemeral/2`, its count and its refusals `too_many_for_application` and
  `too_many_ephemeral`, and `Environments.remove/3` (D-98, D-100).
- The application's Builds tab and `EhosWeb.DeployLive` for a build (D-146).
- The application template's `preview` and `preview-remove` jobs in ehos-tools (D-110, D-121).

## Steps

### 1 · The count names what holds it

A refusal at the count lists the environments that count, at most 20: each name and expiry where
the caller may read the environment, and the build its active deployment runs, with the pull
request or ref, only where the caller may read that application's builds. A pipeline's credential
gets the limit and at most the environment it reaches, and any other pipeline's credential the
limit alone. The audit record keeps the limit and the listed environments' ids alone, and the list is read outside the lock that orders creations. The
context, the API and the console's Environments page give the same list, and the reference pages
say so. Ends with the tests in
[#1166](https://github.com/EmpoweredHouse/eh-os/issues/1166).

### 2 · A person deploys a chosen build, and frees an environment, in the console

The Builds tab shows where each build runs. The deploy page for a build makes a new ephemeral
environment first, through the API's existing create and deploy calls as two decisions, warns
before it replaces a candidate with a waiting promotion, and at the count shows step 1's list with
Remove where it applies. The Environments list has Remove too. Depends on step 1.
Ends with the LiveView tests in [#1167](https://github.com/EmpoweredHouse/eh-os/issues/1167).

### 3 · The application template previews a pull request only when its repository turns previews on

In ehos-tools: `preview` and `preview-remove` run only with `vars.EHOS_PREVIEWS == 'true'`; a
preview at the count warns and passes; `publish` says how to name an installation; the generated
`DEVELOPMENT.md` and the `ehos_app` changelog say what changed. Depends on nothing in eh-os. Ends
with `ehos_app` released and the line in `docs/INSTALLING.md` changed
([#1168](https://github.com/EmpoweredHouse/eh-os/issues/1168)).

### 4 · `ehosctl`

`ehosctl env create` and `ehosctl deploy` print step 1's list at the count, and `ehosctl deploy
--build` can make the ephemeral environment it deploys to. Each route's row in `docs/ehosctl.md`.
Depends on step 1. Its issue is in ehos-tools, linked from the row.

### 5 · On a server: a pull request built, chosen, tried and freed

On a trial installation with the releases of steps 1 to 4: a generated application's pull request
registers a build and deploys none; a person deploys it from the console to a new environment, fills
the count, sees what holds it, removes one and deploys again; a repository with `EHOS_PREVIEWS` set
gets its preview, and a full count leaves its checks green. The architecture pages then cite the
work as built.
