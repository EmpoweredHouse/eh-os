# Utility services in previews

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue, and those that span the plan on
[#1713](https://github.com/EmpoweredHouse/eh-os/issues/1713) (`CONTRIBUTING.md`, "Where the work is
recorded"). Everything this plan opens goes under the
[Utility services milestone](https://github.com/EmpoweredHouse/eh-os/milestone/27), where #1713
already is. The plan runs beside the stages, as the user decided on 19 November 2026. It builds
[D-188](../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md),
accepted on 18 November 2026 under [#1681](https://github.com/EmpoweredHouse/eh-os/issues/1681).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-188, accepted on 18 November 2026, in [#1710](https://github.com/EmpoweredHouse/eh-os/pull/1710) |
| 1 · An environment template holds service entries | ☑ | [#1744](https://github.com/EmpoweredHouse/eh-os/issues/1744); [#1748](https://github.com/EmpoweredHouse/eh-os/pull/1748), [EmpoweredHouse/ehos-tools#1011](https://github.com/EmpoweredHouse/ehos-tools/pull/1011) |
| 1a · The application's side removes a service entry too | ☑ | [#1762](https://github.com/EmpoweredHouse/eh-os/issues/1762); [#1765](https://github.com/EmpoweredHouse/eh-os/pull/1765), [EmpoweredHouse/ehos-tools#1021](https://github.com/EmpoweredHouse/ehos-tools/pull/1021) |
| 2 · A preview gets a copy of the service when the application is deployed | ☑ | [#1766](https://github.com/EmpoweredHouse/eh-os/issues/1766); [#1767](https://github.com/EmpoweredHouse/eh-os/pull/1767) |
| 3 · A copy is skipped, withdrawn and taken down | ☑ | [#1771](https://github.com/EmpoweredHouse/eh-os/issues/1771); [#1782](https://github.com/EmpoweredHouse/eh-os/pull/1782) |
| 4 · The console | ☑ | [#1784](https://github.com/EmpoweredHouse/eh-os/issues/1784); [#1785](https://github.com/EmpoweredHouse/eh-os/pull/1785), [#1788](https://github.com/EmpoweredHouse/eh-os/pull/1788) |
| 5 · The cluster end to end | ☑ | [#1790](https://github.com/EmpoweredHouse/eh-os/issues/1790); [#1797](https://github.com/EmpoweredHouse/eh-os/pull/1797), [#1800](https://github.com/EmpoweredHouse/eh-os/pull/1800) |
| 6 · The architecture, the pages and the changelog | ◐ | [#1804](https://github.com/EmpoweredHouse/eh-os/issues/1804) |

**Current:** steps 1 to 5 are done: a deployment of an application to a preview made from a
template copies the utility services the template names for it, with their service agreements, or
is refused naming the service; the next deployment withdraws a copy the template no longer gives,
before it counts the quota, and records each entry skipped and why. The console sets and removes
an entry on the service's page, agrees to its hosts and removes it on Approvals, and marks a copy on
the caller's preview. A cluster test shows the caller in a preview reaches its copy, and no pod of
another namespace reaches the copy or is reached by it. A copy made again while its old object is
still being deleted can stay without one
([#1781](https://github.com/EmpoweredHouse/eh-os/issues/1781)); a copy's own
deployments are listed nowhere yet ([#1786](https://github.com/EmpoweredHouse/eh-os/issues/1786)).

**Next:** step 6, under way. `ehosctl`'s service entry commands run against the cluster with
`ehosctl` 0.46.0 ([#1789](https://github.com/EmpoweredHouse/eh-os/issues/1789),
[#1803](https://github.com/EmpoweredHouse/eh-os/pull/1803)).

Steps 1, 1a, 2, 3 and 5 each depend on the one before. Step 4 needs step 1 for its controls and step 2
for the origin, and may run beside steps 3 and 5.

## Context

An application that calls a utility service runs in its pull request preview with no address for
the service: an ephemeral environment holds only its own application (D-98), and a service agreement
there is refused, since both sides must be of the environment. D-188 lets an environment template
name, for an application, the utility services to copy into each of its previews from a production
environment, so the reviewer of a pull request sees what the service does for the application.

What exists is reused. D-161's entries on an environment template (`Ehos.TemplateEntries`, built in
[role-entries-on-environment-templates.md](role-entries-on-environment-templates.md)) are the
pattern for an entry set by whoever could give what it gives and checked again at use. D-175's
service agreements (`Ehos.Services.Agreements`), its network rule and `Ehos.Deployments.Calling` give
the copy its callers and the application its address. D-100's teardown removes what an ephemeral
environment holds.

## Steps

### 1 · An environment template holds service entries

A table of service entries on the environment template: one application, one utility service it
may call, and one production environment, the source; at most one per application and service. A
source that is not a production environment is refused, and so is a service that is not a utility
service. The service's side, a person who holds `ehos.application.deploy` over the service at its
scope or the whole platform, sets and removes an entry; `ehos.environment.manage` is not enough.
Where the service's version in force in the source names a host outside, the application's side, a
person who holds `ehos.release.approve` over the application at its scope or the whole platform,
agrees to those hosts, which the entry keeps, and the agreement says that it covers builds no person
reviewed. Each change is a decision in the audit record, with its setter on the row. A template that
holds a service entry is refused removal, as with role entries. The API routes and their rows in
`docs/ehosctl.md`, and in ehos-tools in the same session `ehosctl`'s commands to list, set and
remove an entry and give the application's side. Depends on nothing. Ends with D-188's Confirmation
tests on who sets an entry, on the hosts, and on the refused source and service.

### 1a · The application's side removes a service entry too

[D-190](../adr/0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md): the removal route also takes a person who holds `ehos.release.approve` over the
application at its scope or the whole platform. The route asks the application's side first, with
nothing recorded, and decides any other caller, and any caller for an application that is none, as
the service's side, as step 1 does; a holder of `ehos.release.approve` at the whole platform is told
an application that is none as `not_found`. A person who holds both is recorded as the
application's side, and the audit record names the side. An agent is refused. The refusal message
and `docs/refusals.md`'s `not_a_person` row name removal too, and `ehosctl`'s page and messages say
that either side removes. Depends on step 1. Ends with D-190's Confirmation tests, except the
withdrawal at deployment, which is step 2's.

### 2 · A preview gets a copy of the service when the application is deployed

When a version of the application that asks for the service in `needs.services` is put in force in
an ephemeral environment of it made from the template, by a person or a pipeline, EHOS decides each
service entry for that application under the environment's lock (D-47). It puts the build of the
service in force in the source there, unless it is already there, with the template as its origin
and the entry's service-side setter named; then it gives the service agreement there, with the
template as its origin and the application's side given where the service names hosts. The
application's object then carries the service's address. What would refuse a deployment of the
service refuses the application's, naming the service: `no_room`, counting both workloads, and a
secret of the service with no value in the preview or as the template's default for the service,
never a production value (FM-23). D-98's check that only the environment's application is deployed
there admits the copy, and still refuses a person who deploys a utility service there by hand. A
promotion of the service in the source reaches a preview at the application's next deployment.
An entry that cannot be copied for a reason step 3 records (its setter lost the authority, the
source has no version in force, a host not agreed to) is passed over until step 3. The copy and
its service agreement keep the template as their origin. Depends on step 1a. Ends with D-188's
Confirmation tests on the copy, its address, its secrets, its refusals, the promotion, and the
deployment by hand.

### 3 · A copy is skipped, withdrawn and taken down

An entry is passed over, with nothing recorded, when the version does not ask for the service, and
a copy from the template already there is withdrawn, with its service agreement, when a version that
no longer asks is put in force. An entry is skipped, and the skip recorded, when a setter no longer
holds the authority that set it, when the source has no version of the service in force, or when
that version names a host the entry did not agree to; the application is then deployed with no
address. Before it counts the quota, the deployment withdraws each copy from the template, and its
service agreement, whose service the template no longer names for the application (D-190). Each
withdrawal of one deployment in a live environment is new: its state, its version in force, its
agreement and its object. D-100's teardown withdraws the copy and its service agreement with the
preview. The copy
and its service agreement are listed, withdrawn and logged as any other there. Depends on step 2.
Ends with D-188's Confirmation tests on the pass, the withdrawal, the skips and the teardown, and
D-190's on the withdrawal of a copy whose entry is gone.

### 4 · The console

The application's tab "Environment templates" lists, per environment template, the service entries
for the application, with the controls for the service's side and the application's side, the
hosts shown to the latter, beside the role entries. The template's page lists the applications that
hold them. A deployment and a service agreement from a template show it as their origin, in the
console and in the API's listings that `ehosctl` shows. Depends on step 1, and on step 2 for the
origin. Ends with LiveView tests for each control.

### 5 · The cluster end to end

A cluster test, in `test/cluster/utility_service_test.exs`: in a preview made from a template with
a service entry for the converter from `services`, the caller reaches the copy of the service at
the address it is given, and no pod of another namespace, production's included, reaches the copy
or is reached by it. Depends on steps 1 to 3. Ends with that D-188 Confirmation test passing in
CI's Cluster job. `ehosctl`'s commands against the cluster wait for an ehosctl release that holds
them ([#1789](https://github.com/EmpoweredHouse/eh-os/issues/1789)).

### 6 · The architecture, the pages and the changelog

`docs/architecture/application/workload-kinds.md` and the ephemeral environments' page describe the
copy as built, with its badge and records; `docs/ehos-yaml.md` and `docs/agreements-api.md` stop
saying that an application in its ephemeral environment gets no address; D-188's Confirmation names
its tests; the changelog lines of the steps are read together. A release is the user's decision.
Depends on steps 1 to 5. Ends with `mix ehos.gen.diagrams --check` passing and #1713 closed.
