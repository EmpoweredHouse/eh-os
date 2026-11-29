# Role entries on environment templates

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue, and those that span the plan on
[#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048), the issue D-161 was decided under
(`CONTRIBUTING.md`, "Where the work is recorded"). Everything this plan opens goes under the
[Role entries on environment templates milestone](https://github.com/EmpoweredHouse/eh-os/milestone/25).
The plan runs beside the stages, as the user decided on 6 November 2026. It builds
[D-161](../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md),
accepted on 5 November 2026 in [#1204](https://github.com/EmpoweredHouse/eh-os/pull/1204).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-161, accepted on 5 November 2026, in [#1204](https://github.com/EmpoweredHouse/eh-os/pull/1204) |
| 1 · An environment template holds role entries and a standing people agreement | ☑ | [#1298](https://github.com/EmpoweredHouse/eh-os/issues/1298); [#1310](https://github.com/EmpoweredHouse/eh-os/pull/1310), [ehos-tools#836](https://github.com/EmpoweredHouse/ehos-tools/pull/836), [ehos-tools#835](https://github.com/EmpoweredHouse/ehos-tools/pull/835); follow-ups [#1304](https://github.com/EmpoweredHouse/eh-os/issues/1304), [ehos-tools#834](https://github.com/EmpoweredHouse/ehos-tools/issues/834) |
| 2 · An ephemeral environment gets the role bindings when a version is first in force | ☑ | [#1332](https://github.com/EmpoweredHouse/eh-os/issues/1332); [#1340](https://github.com/EmpoweredHouse/eh-os/pull/1340); follow-up [#1338](https://github.com/EmpoweredHouse/eh-os/issues/1338) |
| 3 · An ephemeral environment gets the people agreement when a person deploys | ☑ | [#1361](https://github.com/EmpoweredHouse/eh-os/issues/1361); [#1377](https://github.com/EmpoweredHouse/eh-os/pull/1377) |
| 4 · A role binding from an environment template is no rule to grant by | ☑ | [#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359); [#1360](https://github.com/EmpoweredHouse/eh-os/pull/1360) |
| 5 · The console | ☑ | [#1402](https://github.com/EmpoweredHouse/eh-os/issues/1402); [#1445](https://github.com/EmpoweredHouse/eh-os/pull/1445), [#1472](https://github.com/EmpoweredHouse/eh-os/pull/1472), [ehos-tools#879](https://github.com/EmpoweredHouse/ehos-tools/pull/879) |
| 6 · `ehosctl` end to end | ☑ | [#1474](https://github.com/EmpoweredHouse/eh-os/issues/1474); [#1475](https://github.com/EmpoweredHouse/eh-os/pull/1475) |
| 7 · The architecture, the changelog and the release | ☑ | [#1477](https://github.com/EmpoweredHouse/eh-os/issues/1477); [#1479](https://github.com/EmpoweredHouse/eh-os/pull/1479), [#1480](https://github.com/EmpoweredHouse/eh-os/pull/1480), [EHOS 0.28.0](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.28.0); follow-up [#1478](https://github.com/EmpoweredHouse/eh-os/issues/1478) |

**Current:** every step is done, by 11 November 2026: steps 1 to 4 in EHOS 0.27.0, steps 5 to 7 in EHOS
0.28.0, and `ehosctl`'s part in 0.37.0 and 0.38.0. A new ephemeral
environment made with its template's entries gets the role entries for its application as role
bindings when its first version is in force there, and the template's people agreement when a person
deploys a version that asks to read people. Such a role binding gives its role's capabilities and no
rule to grant by. Such a people agreement reads only while no deployment by a pipeline is in force
there, or failed after the active one. The console sets both on the application's tab "Environment
templates", and the console, the API and `ehosctl` name the template each one came from. A
cluster test shows that `ehosctl`'s `--no-role-bindings` gives a preview neither.

**Next:** nothing in this plan. Of its follow-ups, [#1304](https://github.com/EmpoweredHouse/eh-os/issues/1304),
[#1338](https://github.com/EmpoweredHouse/eh-os/issues/1338) and [#1516](https://github.com/EmpoweredHouse/eh-os/issues/1516)
are fixed, with D-145 amended, and [#1478](https://github.com/EmpoweredHouse/eh-os/issues/1478) is accepted.
[#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521) stays open under its milestone.

## Context

An application role is bound in one application × environment, and an application reads the people
directory only where a people manager agreed for that environment (D-81). An ephemeral environment
starts with neither, and it is made again often: a preview after eight hours without a push
(D-156), a hand-made environment after a day, any environment whose data must be reset (D-100). On a
pilot application with 19 human roles the same people bind the same roles and give the same
agreement every few days ([#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048)). D-161 moves
that list onto the environment template, set once by whoever could give it, and checked again when
an environment uses it.

What is there to build on:

- `Ehos.Environments.Templates` and `Ehos.Environments.TemplateBinding`: what a template holds, who
  manages it (`ehos.environment.manage`), and its removal, already refused while secret defaults
  hold it (D-103, #503).
- `Ehos.Environments.create_ephemeral/2` and its private `bind_from/2`, which copy the template's
  resource bindings when an environment is made (D-98).
- `Ehos.RoleBindings` and `Ehos.Authority.RoleBinding`: who may bind (`ehos.role_binding.manage`),
  the check that a role is declared by the version in force (D-32), and D-47's lock
  (`Ehos.Authority.lock_bindings/1`).
- `Ehos.Grants` and the `granted_under` column of a role binding, which D-112's grants rest on and
  refuse `beyond_rule` without.
- `Ehos.People.Agreements` (`agree/3`, `withdraw/3`, `reading?/2`) and the deployment's
  `deployed_by` identity (D-110), which tells a pipeline's deployment from a person's.

New code follows D-160: a collaborator or a setting a test replaces is a behaviour, mocked with
Hammox.

## Steps

### 1 · An environment template holds role entries and a standing people agreement

Two tables on the environment template, per application: role entries (a person and a role in the
application's namespace; a platform role and an agent are refused; at most 200 per application,
`too_many_entries` past it) and a standing people agreement. A person who holds
`ehos.role_binding.manage` over the application or the whole platform sets and removes a role
entry; `ehos.environment.manage` is not enough. A person who holds `ehos.people.manage` at the whole
platform sets and withdraws the agreement. Each change is a decision in the audit record, with its
setter on the row. A template that holds either is refused removal, as with secret defaults. An
environment keeps, from its creation, whether it was made without them (rule 8), and the API's
create request takes that choice. The API routes, and in ehos-tools in the same session
`ehosctl`'s commands to list, set and remove entries and the agreement and `--no-role-bindings` on
`ehosctl env create` and `ehosctl deploy --create-env`, with their rows in `docs/ehosctl.md`.
Depends on nothing. Ends with the Confirmation tests of D-161 on who may set
an entry or the agreement, on the limit and on removal.

### 2 · An ephemeral environment gets the role bindings when a version is first in force

When a version is first put in force in an ephemeral environment that was not made without them,
EHOS makes the template's role entries for that application into role bindings, as the template
stands then. A transaction of its own takes D-47's lock first and calls nothing outside the
database. It reads each setter's authority and each person's state once for all entries, skips and
records an undeclared role, a setter who lost the authority, and a person who is disabled or has not
joined, and writes the rows in one statement. Each role binding carries the template as its origin.
A mark on the environment makes it happen once. It runs once `Ehos.Deployments.deploy/5` has
committed its decision, before the cluster is written, and takes the environment's row after D-47's
lock, as step 1 takes the template's. Depends on step 1 and on the split of
`Ehos.Deployments`. Ends with the Confirmation tests of D-161 on the role bindings, including the
race with an unbinding of a setter's authority.

### 3 · An ephemeral environment gets the people agreement when a person deploys

When a person, not a deployment identity, puts in force a version that declares `needs.people` in
an ephemeral environment made with its template's entries, `Ehos.Deployments.deploy/5` gives the
template's agreement for that environment after step 2's role bindings, in a transaction of its
own: D-47's lock, then the environment's row, then a check that the setter still holds
`ehos.people.manage` at the whole platform. It gives none where any people agreement of that
application exists there, given or withdrawn. A withdrawal becomes a mark on the agreement's row
(`withdrawn_at`) instead of a deletion, as the user decided on 6 November 2026, and takes the
environment's row shared, so it is seen or waits. An agreement from the template carries the
template as its origin, and `reading?/2` refuses a read through it while the active deployment was
made by a pipeline. Ends with the Confirmation tests of D-161 on the agreement, including the race
with a withdrawal.

### 4 · A role binding from an environment template is no rule to grant by

`Ehos.Grants` reads the rule of a grant, and of a revocation, from the granting person's role
bindings there that have no template's origin: one that rests only on a role binding from a
template is refused `beyond_rule`. `Ehos.RoleBindings.bind/4`, asked to bind by hand a role that a
template's role binding holds for the same principal and scope, clears the origin and sets the
binder as `granted_by`, and its audit row names the template; today it refuses `already_bound`.
`Ehos.Grants` has no open work in [people-brought-in-by-a-process.md](people-brought-in-by-a-process.md)
(its step 7 is the release). Ends with the Confirmation test of D-161 on `beyond_rule`. Lands before
any release.

### 5 · The console

The application's tab for ephemeral environments lists, per environment template, the role entries
for a holder of `ehos.role_binding.manage` over the application and the standing people agreement
for a people manager, each with its controls, beside the secret defaults (the user's choice, on
[#1402](https://github.com/EmpoweredHouse/eh-os/issues/1402)). The template's page lists the
applications that hold them, linked there. Each place in the console that makes an ephemeral
environment has a checkbox to make it without them. Then the application's role bindings and its
people agreement show their origin, in the console and in the API's listings that `ehosctl` shows.
Two pull requests: the controls, then the origin. Depends on steps 1 to 3. Ends with LiveView
tests for each control.

### 6 · `ehosctl` end to end

The last two Confirmation tests of D-161, through `ehosctl`: an environment made with
`--no-role-bindings`, by `env create` or by `deploy --create-env`, gets no role binding and no
people agreement from the template, however often a person deploys there; the same person and
version without the flag get both. The flag itself comes with step 1. Depends on steps 2 and 3.

### 7 · The architecture, the changelog and the release

The architecture pages and `docs/architecture/maturity.yml` cite the merged pull requests as built,
and EHOS and `ehosctl` are released when the user asks. Each step's pull request already carries
its line in `CHANGELOG.md` and its change to `docs/architecture/`; this step checks that together
they say what a person who makes or uses an ephemeral environment now gets. Depends on steps 1
to 6.
