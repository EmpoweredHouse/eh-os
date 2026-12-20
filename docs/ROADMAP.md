# Roadmap

**Status: Stage 17 (events between applications) closed on the merge of its record, its code released in EHOS 0.33.0 to 0.36.0, with its closing test passing in CI's Cluster job and two applications exchanging an event on the Kestrow installation ([evidence](evidence/stage-17.md)); its plan is [stage-17-events-between-applications.md](plans/stage-17-events-between-applications.md). The user has not chosen the next stage yet; its first step will be to write its plan.** Beside the stages, a track rewrites the architecture documentation top-down ([D-106](adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md), [D-107](adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)); its plan is [architecture-documentation.md](plans/architecture-documentation.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/10) holds what it opens. Beside the stages, a plan builds [D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), a person granting a role through their application, which a client's application needs; its plan is [people-brought-in-by-a-process.md](plans/people-brought-in-by-a-process.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/15) holds what it opens. Beside the stages, a plan makes the console say what each of its sections shows and what its actions change, as the user decided on 20 October 2026; it was done on 21 October 2026, and its [plan](plans/console-clarity.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/16) say what it opened. Beside the stages, a plan let the console go from an application's box in the landscape down into its contracts, commands, events and queries ([D-134](adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)), as the user decided on 22 October 2026; it was done the same day, released in EHOS 0.18.0, `ehos_app` 0.19.0 and `ehosctl` 0.24.0, and its [plan](plans/inside-an-application.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/17) say what it opened. Beside the stages, a plan lets an application reach a host outside the installation by naming it in `ehos.yaml`, through a proxy of its own that checks the name ([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)), as the user decided on 22 October 2026; it was done on 31 October 2026, released in EHOS 0.19.0, eh_os_contract 0.9.1, `ehos_app` 0.20.0 and `ehosctl` 0.26.0, and its [plan](plans/reaching-hosts-outside-the-installation.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/18) say what it opened. Beside the stages, a plan lets an application send mail through EHOS as itself, to the company's people or to anyone, as far as an agreement for its environment allows ([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)), as the user decided on 24 October 2026; it was done on 26 October 2026, released in EHOS 0.20.0, eh_os_contract 0.10.0, `ehos_app` 0.21.0 and `ehosctl` 0.27.0, and its [plan](plans/mail-from-applications.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/19) say what it opened. Beside the stages, a plan lets a workload ask in `ehos.yaml` for the CPU and memory it needs, refuses a deployment that does not fit its environment's quota, and lets an environment's quota be set through EHOS within a ceiling the chart sets ([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)), as the user decided on 25 October 2026; it was done on 12 November 2026, released in EHOS 0.21.0 and 0.22.0, ehos_contract 0.12.0, `ehos_app` 0.22.0 and `ehosctl` 0.28.0 and 0.29.0, and its [plan](plans/workload-compute-and-environment-quota.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/20) say what it opened. Beside the stages, a plan makes a build a record of its own: CI registers each build it publishes with the bundle one `ehos_contract` command writes and the commit GitHub's token names, a deployment names a build, and a promotion's review links to what changed since production ([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)), as the user decided on 26 October 2026; it was done on 29 October 2026, released in EHOS 0.22.0 and 0.23.0, ehos_contract 0.12.0, `ehos_app` 0.22.0 and `ehosctl` 0.29.0, and its [plan](plans/builds-as-records.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/21) say what it opened. Beside the stages, a plan lets a person choose which build runs in an ephemeral environment, names what holds the count of them, and previews a pull request only when its repository turns previews on ([D-156](adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)), as the user decided on 4 November 2026; it was done on 5 November 2026, released in EHOS 0.25.0 and 0.26.0, `ehos_app` 0.32.0 and `ehosctl` 0.36.0, and its [plan](plans/choosing-what-runs-in-an-ephemeral-environment.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/22) say what it opened. Beside the stages, a plan puts an installation at a host of the company's own under certificates from Let's Encrypt, moving one on sslip.io there once ([D-158](adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)), and then lets a person map a domain of the company's own to an application's entry ([D-155](adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)), as the user decided on 4 November 2026; it was done on 23 November 2026, released in EHOS 0.26.0 to 0.28.0 and `ehosctl` up to 0.38.1, and its [plan](plans/an-installation-at-the-company-s-domain.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/23) say what it opened. Beside the stages, a plan gives eh-os's code the shape ehos-tools' code has, with a collaborator or a setting a test replaces as a behaviour mocked with Hammox ([D-160](adr/0160-eh-os-s-code-is-behaviour-driven-as-ehos-tools-is-a-collaborator-or-a-setting-a-test-replaces-is-a-behaviour-mocked-with-hammox.md)), and the developer tools as an application of their own that a production build does not contain ([D-159](adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)), as the user decided on 5 November 2026; it was done on 9 November 2026, and its [plan](plans/elixir-code-standards.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/24) say what it opened. Beside the stages, a plan lets an environment template hold, per application, role entries and a standing people agreement, each set by whoever could give it, which an ephemeral environment of that application gets when a version is first in force there ([D-161](adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)), as the user decided on 6 November 2026; it was done on 11 November 2026, released in EHOS 0.27.0 and 0.28.0 and `ehosctl` 0.37.0 and 0.38.0, and its [plan](plans/role-entries-on-environment-templates.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/25) say what it opened. Beside the stages, a plan lets a utility service, an application with no contract, be deployed to environments as any other and reached by another application only once the service's side agrees ([D-175](adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)), as the user decided on 13 November 2026; it was done on 17 November 2026, released in EHOS 0.29.0, eh_os_contract 0.14.3, `ehos_app` 0.35.0 and 0.36.0 and `ehosctl` 0.40.0 to 0.43.0, and its [plan](plans/utility-services.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/27) say what it opened. Beside the stages, a plan gives a pull request preview a copy of each utility service its environment template names for its application, from a production environment ([D-188](adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)), as the user decided on 19 November 2026; it was done on 22 November 2026, released in EHOS 0.31.0 and `ehosctl` 0.46.0, and its [plan](plans/utility-services-in-previews.md) and the same [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/27) say what it opened. Beside the stages, a plan makes a PostgreSQL database outside the installation, such as one on Cloud SQL, a resource ([D-170](adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)), as the user decided on 16 November 2026; it was done on 25 November 2026, released in EHOS 0.33.0 and `ehosctl` 0.50.0, with its run on RDS left to [#1859](https://github.com/EmpoweredHouse/eh-os/issues/1859), and its [plan](plans/a-database-outside-the-installation-as-a-resource.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/26) say what it opened. Beside the stages, a plan fixes eight defects in what is built before the next stage: effects and timers that a generated application never runs, a log-in form with no limit on attempts, a keeper that cannot pull a private image, three ways one person can change what an installation installs, a console invitation that ends an application's invitation, and an OpenAPI document that describes a request the application refuses, as the user decided on 23 November 2026; its plan is [bugs-before-features.md](plans/bugs-before-features.md), and its steps are issues on the [Hardening milestone](https://github.com/EmpoweredHouse/eh-os/milestone/13), in ehos-tools and in ehos_contract. Beside the stages, a plan gives a role binding that reaches a production environment's data an end and a reason, lets only the two data roles open that data, and keeps a data session within its role binding's end ([D-203](adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)), as the user decided on 26 November 2026; it was done on 28 November 2026, released in EHOS 0.33.0 and `ehosctl` 0.52.0, and its [plan](plans/production-data-access-ends.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/28) say what it opened. Beside the stages, a plan makes a release of eh-os, ehos-tools or ehos_contract one pull request that a workflow opens from changelog fragments and tags on its merge, keeps the last released version on `main`, and lets a component pin another by a commit between releases ([D-205](adr/0205-a-release-is-one-pull-request-a-workflow-opens-from-changelog-fragments-and-tags-on-its-merge-main-keeps-the-last-released-version-and-a-component-pins-another-by-a-commit.md)), as the user decided on 27 November 2026; its plan is [releases-through-one-pull-request.md](plans/releases-through-one-pull-request.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/29) holds what it opens. Beside the stages, a plan lets the company that owns an installation, with its cloud account and a recovery kit, get in and add an installation administrator when none is left, on GCP and Oracle Cloud, as the user decided on 28 November 2026; it was done on 30 November 2026, released in `ehosctl` 0.54.0 to 0.58.0, with its run on a real Oracle Cloud server left to [#2005](https://github.com/EmpoweredHouse/eh-os/issues/2005), and its [plan](plans/an-owner-recovers-an-installation.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/31) say what it opened. Beside the stages, a plan lets a person reach the company's applications from an AI assistant such as claude.ai, through one MCP server that EHOS runs, signed in as themselves ([D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)), as the user decided on 30 November 2026; its plan is [assistants-through-mcp.md](plans/assistants-through-mcp.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/32) holds what it opens. Beside the stages, a plan lets a person link their GitHub account by signing in with GitHub, through a GitHub App the installation registers, with no one to confirm it ([D-222](adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)), as the user decided on 11 December 2026; its plan is [github-sign-in-links-accounts.md](plans/github-sign-in-links-accounts.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/33) holds what it opens. Beside the stages, a plan rebuilds the console around its objects, with 4 links in its menu and each object behind one row of tabs, to the redesign the user accepted on 11 December 2026; it was done on 13 December 2026, released in EHOS 0.41.0, and its [plan](plans/console-around-objects.md) and [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/34) say what it opened. Beside the stages, a plan lets the company that owns an installation explain an incident from evidence it holds off the server: lines stop being lost without a trace, the missing security sources are collected, and the evidence and the audit record go over OTLP to a receiver the company holds ([D-225](adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)), as the user decided on 15 December 2026; its plan is [logs-and-audit-as-evidence.md](plans/logs-and-audit-as-evidence.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/36) holds what it opens. Beside the stages, a plan builds licenses for EHOS: eh-os under the Elastic License 2.0 ([D-211](adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)), and an installation that registers, holds a CE or EE license it checks offline, and reports to `get-license.empowered.house` ([D-212](adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)), as the user decided on 15 December 2026; its plan is [licensing.md](plans/licensing.md), and its [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/37) holds what it opens. Beside the stages, a plan builds what every Enterprise feature gets when it is off: the off state in the console, one refusal for the API and `ehosctl`, and the warnings before an EE license ends ([D-247](adr/0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)), as the user decided on 17 December 2026; its plan is [enterprise-features-off.md](plans/enterprise-features-off.md), and the same milestone holds what it opens. Two plans beside the stages wait: in [confining-the-ingress-controller.md](plans/confining-the-ingress-controller.md) ([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)), the last step, which upgrades an installation made before it, has not started; and [a-server-on-ovhcloud.md](plans/a-server-on-ovhcloud.md) ([D-127](adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md)) waits for its run on a real server in [#273](https://github.com/EmpoweredHouse/eh-os/issues/273). Stage 14 (reaching an application's data through EHOS) closed on the merge of its record, with its closing test passing in CI's Cluster job with the released `ehosctl` 0.44.0, its client released in `ehosctl` 0.42.0 to 0.44.0, and its code released in EHOS 0.30.0; a data session calls no routine of its schema, as the user decided under #1075 ([D-191](adr/0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md)) ([evidence](evidence/stage-14.md)). Stage 16 (the landscape of applications) closed on the merge of its record, its code released in EHOS 0.14.0 and 0.17.0, with what came after on `main` for the next release, and the template's part in `ehos_app` 0.18.0 and `ehosctl` 0.19.0, with its closing test passing in CI's Cluster job, the console's page checked by hand on the local cluster, and `tryout` drawn on the user's installation from its pipeline ([evidence](evidence/stage-16.md)). Stage 8 (environments and promotion) closed on the merge of its record, its code released in EHOS 0.12.0 and 0.13.0 and the template's part in `ehos_app` 0.17.0 and `ehosctl` 0.18.0, with its closing test passing in CI's Cluster job and on the user's installation with `tryout`, a candidate promoted there by its process owner, and FM-27, the collision check at promotion, left to #725 ([evidence](evidence/stage-8.md)). Stage 15 (logs and traces through EHOS) closed on the merge of its record, its code released in EHOS 0.8.0 after it, with its closing test passing on the local cluster and in CI's Cluster job, and the template's part released in `ehos_app` 0.14.0 and `ehosctl` 0.12.0 ([evidence](evidence/stage-15.md)). Stage 6 (application template) closed on the merge of its record, without a release of EHOS, with a client's application generated from the template, passing CI and deployed with `ehosctl` to an installation of its own by the user following the golden path, and its closing test passing in part ([evidence](evidence/stage-6.md)). Stage 13 (`ehosctl` for the operator) closed on the merge of its record, without a release of EHOS, with `ehosctl` 0.6.0 installing and upgrading EHOS on Oracle Cloud from nothing and its closing test passing there ([evidence](evidence/stage-13.md)). Stage 9 (browser sign-in) closed on the merge of its record, without a release of EHOS, with its closing test passing on the local cluster and D-88 carried by EHOS 0.5.0 ([evidence](evidence/stage-9.md)). Stage 7 (`ehosctl`) closed on the merge of its record, without a release of EHOS, with `ehosctl` 0.3.0 released and a generated project's CI running `ehosctl verify` ([evidence](evidence/stage-7.md)). Stage 11 closed with EHOS 0.4.0, with appunite-equipment offering EHOS's people on Stage 10's server ([evidence](evidence/stage-11.md)). Stage 12 closed on the merge of its record, without a release and with its runs on AWS and GCP open in #273 ([evidence](evidence/stage-12.md)). Stage 10 closed on the merge of its record, without a release ([evidence](evidence/stage-10.md)). Stage 5 closed with EHOS 0.3.0 ([evidence](evidence/stage-5.md)), Stage 4 with EHOS 0.2.0 ([evidence](evidence/stage-4.md)), Stage 3 with EHOS 0.1.0 ([evidence](evidence/stage-3.md)).
Stages are ordered by what each one needs from the one before, not by a calendar. A stage ends when
its "done when" is true and there is evidence for it, per [TESTING.md](TESTING.md). A stage that
takes longer than hoped is information, not failure.

This plan serves [ARCHITECTURE.md](ARCHITECTURE.md). Why things are shaped the way they are is in
[ADR.md](ADR.md) and [adr/](adr/README.md); this file only says what gets built when.

## Where we start

We do not start from zero. `ehos-contract` (formerly `pns_prototype`) is a working conformance
engine: the contract language with its compile gates, the event log written in the same transaction
as the state change, the conformance report as data with the engine version on it, specifications
with digests, declared commands, a dashboard, and a package that can be published. It carries four
contracts, three of them from a real engagement. It is a library: a client's application adds it as
a Mix dependency.

It is built, but it is not proven. Its own tests check what its author expected, and the first
end-to-end demo on seeded data found two defects that hundreds of tests had not. It has never run on
a real client's log, and no process owner has corrected its examples yet.

EHOS, the platform around it, does not exist at all, and that is now what blocks the engine: an
application built on it has nowhere to run.

## Why the order changed

The first version of this plan finished the engine, then built an application template, and only
then started EHOS. Two things changed that. Most of the engine's reshaping for integration is done
(Stage 2 below), so waiting on it no longer buys much. And a template built before anything has
been deployed would guess what deployment needs. So EHOS starts now, with the thinnest path that
takes one application from an image to a running workload a person can sign in to, and the template
is extracted from that path once it has been walked.

Stages 1 and 2 continue in the `ehos-contract` repository alongside. Stage 1 still has to close
before a report shown to a pilot is trusted.

## Three things from the first commit

These cannot be added later across repositories that already have data in them, so they exist from
the start of every stage:

- a correlation identifier that follows one piece of business work across applications,
- an event log that is only ever appended to,
- a clear split between generated code and code written by hand.

---

## Stage 1 · Prove the engine

*In `ehos-contract`, in parallel.*

**What it is for.** To know that when the report says "broken in 1 of 40 runs", that is true, and
when it says "all fine", that is true too.

- Hard tests of the engine, written against the behaviour the architecture promises rather than
  against what the code happens to do: every conformance outcome, every failure mode, old runs judged
  by the rule in force at the time, a dependency that was down, work still waiting.
- Tests that try to break it: malformed logs, volume, clock edges, contracts that change mid-period.
- Run it on a realistic log and count false alarms. A report that opens on noise is not read twice.
- Push what is unpushed and get CI green from a clean build.

**Done when** someone who did not write the engine can trust its report, and we can say what its
false-alarm rate is on a realistic log.

**Not yet:** new features in the engine.

## Stage 2 · Reshape the engine so it can be integrated

*In `ehos-contract`, mostly done.*

**What it is for.** To turn a standalone prototype into a library that lives inside a client's
application and talks to EHOS through clear, stable edges.

Done: the engine is separated from the example applications; conformance, specifications with their
digests and declared commands are exposed as data; the provisional login is replaced by a resolver
the host implements.

Remaining:

- Correlation across the application boundary, not only inside one application: an identifier
  arriving with a request is the one the events carry.
- An OpenAPI document for the declared commands and queries, generated from the model, beside the
  AsyncAPI one ([D-40](adr/0040-queries-in-the-contract-with-scope.md)).
- Where the prototype and the architecture disagree, the architecture wins.

**Done when** the engine is a dependency with a documented surface, and nothing in it assumes the
example applications it grew up next to.

---

## Stage 3 · EHOS skeleton

**What it is for.** To have EHOS exist as something that builds, tests and runs on the kind of
cluster it will run on in production, before any feature is added to it. → [D-25](adr/0025-one-repository-for-specification-and-code.md)

- The EHOS application in this repository: its own database, its own lifecycle, separate from any
  client's application.
- One image, started either as the governance plane or as the operator. → [D-26](adr/0026-one-image-two-roles.md)
- A local cluster running k3s, so a developer works against the same runtime as production.
- The first cut of the EHOS distribution: the definitions of EHOS's cluster objects, both roles with
  their own service accounts, and a database.
- CI from the first commit: formatting, compilation with warnings as errors, static analysis,
  security checks, the test suite with coverage, and the image built by digest.

**Done when** one command brings up a local cluster with EHOS installed from its distribution and
reachable in a browser, and CI builds the image from a clean checkout.

**Not yet:** any feature.

## Stage 4 · Identity and the console

**What it is for.** To answer "who is asking?", which almost everything later starts with.
→ [D-24](adr/0024-identity-issued-by-ehos.md)

- **People** sign in to the console.
- **Roles and bindings.** A role is a named set of an application's capabilities, shipped by the
  application; a binding gives it to a person in one application and one environment, and a
  credential carries the union ([D-31](adr/0031-roles-and-the-union-credential.md)). EHOS governs its
  own actions the same way. Agents and applications have identity records of their own and never
  sign in.
- **Grants** scoped to application × environment × capability, where the capabilities come from the
  commands an application declares, never typed in by hand ([D-15](ADR.md#d-15)).
- **Credentials an application verifies locally.** Short-lived signed tokens and published keys, and
  a package of `ehos-contract` that verifies the credential and authorizes the command, so an
  application checks a caller without asking EHOS on every request
  ([D-33](adr/0033-credential-format-and-keys.md), [D-34](adr/0034-verifier-in-ehos-contract.md)).
- **Audit** of every decision, refusals as carefully as grants.
- **The console:** sign-in, people, applications with their capabilities and roles, role bindings,
  the audit record.

**Done when** a person can sign in and receive a credential, and an application
built on `ehos-contract` accepts it when a grant exists and refuses it when not, while EHOS is
stopped, with both outcomes in the audit record.

**Not yet:** SSO with a client's identity provider, MFA, deployment identities for CI, agents acting
on anyone's behalf.

## Stage 5 · The first deployment

**What it is for.** To run a real application somewhere real, started by EHOS rather than by hand.

- **The first client application:** a small application in its own repository, as a client's would
  be, with `ehos-contract` as a dependency, one contract, a Docker image built by its CI and an
  `ehos.yaml` saying what it needs. It is created with `ehosctl init` from the template built ahead of
  Stages 6 and 7 in `ehos-tools`, corrected first (the user's choice, 29 September 2026).
- **`ehos.yaml` has one definition, EHOS's**, checked in the console, and extended at deploy into
  the application manifest by `ehos-contract`
  ([D-51](adr/0051-ehos-yaml-is-defined-by-ehos.md), [D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)).
- **Environment, application and deployment** as records in EHOS, written as cluster objects by the
  governance plane and realised by the operator: a namespace with a quota and default-deny network
  rules; a workload pinned to the image digest, with readiness checks from `ehos.yaml`; a stable
  address; a database schema with an owner and a runtime role, on a resource registered in the console, handed over as a binding ([D-54](adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-57](adr/0057-several-production-environments-and-resources-apart.md)).
- **Status reported back** from the operator to the console.
- Production only. Ephemeral environments come in Stage 8.

**Done when** someone creates the production environment in the console, deploys the application by
digest, signs in to it at the address EHOS gave it, and the application keeps serving when the
governance plane is stopped. A pod that is killed comes back, and a manual change made with
`kubectl` is undone.

*"Signs in to it", for Stage 5 (the user, 29 September 2026):* the application accepts a credential
EHOS issued, presented at the address EHOS gave it. Signing in to an application in a browser
through EHOS is a stage of its own, Stage 9.

**Not yet:** promotion, secrets beyond what a binding needs, exposure outside the installation
beyond the local cluster.

## Stage 6 · Application template

*Planned in [stage-6-application-template.md](plans/stage-6-application-template.md). Most of what it
lists was built ahead, in ehos-tools, for Stages 5, 7, 9 and 11; the stage walks its "done when" on
two real applications of a client, which the user makes from the golden path alone. The
template's example contract is the contract the "done when" adds.*

**What it is for.** To give every future client application the same starting point, extracted from
the one that has now been deployed rather than guessed before it.

- A template project with the engine as a dependency and one example contract, producing a report
  out of the box.
- The generated/hand-written split and the process boundaries already laid out, so a new process is
  added in the right place by default.
- CI in the template: the contract gates, the tests and the formatting check run on every change,
  and an image built by digest.
- `ehos.yaml` read and validated by EHOS: from Stage 5 ([D-51](adr/0051-ehos-yaml-is-defined-by-ehos.md)).

**Done when** someone outside the team can create a new application from the template, add a
contract, see CI pass and deploy it through EHOS, without asking us.

## Stage 7 · `ehosctl`

*Planned in [stage-7-ehosctl.md](plans/stage-7-ehosctl.md). `ehosctl` carries two planes
([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md));
this stage builds the governed one, and Stages 13 and 14 the rest.*

**What it is for.** To give developers and operators one way in from the terminal, through the same
API and the same authorization as the console.

- `login`, `roles`, the applications a person can reach, and calling a declared command of an
  application.
- Everything the console does, through the API and the CLI: people, deploying, environments and
  resources, role bindings, approving a version, the audit record, agents. A route calls the
  function the console calls, so there is one decision and one record.
- `status`: where the installation runs and what it uses, its nodes' and its applications'
  CPU and memory, for the people who run the platform.
- `verify`: the project checks itself against its own contract.
- Versions: what `ehosctl`, the installation and an application's EHOS libraries are at, what is
  newer and whether the installation accepts it, and each one's release notes, from GitHub's
  releases.
- The words the CLI prints are the product's words from now on: terminology is set here, not in a
  console later.

**Done when** a developer can sign in, see their roles and call a command on a running
application from the terminal, every action of the console has a route in the API and a command,
and a refusal is recorded as carefully as a success, the same through each surface.

## Stage 8 · Environments and promotion

*Planned in [stage-8-environments-and-promotion.md](plans/stage-8-environments-and-promotion.md),
started on 13 October 2026 beside Stage 15. Decided with the user that day: promotion moves the
trialled digest with the process owner's approval but without D-16's build stage, an interim the
plan names; a process owner's role per application; four eyes unless an installation turns it off,
which the user reversed on 20 October 2026 (D-128); and OpenBao in the chart for the values of
secrets people supply.*

**What it is for.** To try a change without touching production.

- A deployment identity for CI: a pipeline proves itself with the token its CI provider gives it
  (GitHub Actions' OIDC), which EHOS exchanges for a credential scoped to that repository and
  environment, so `ehosctl deploy` runs from CI without a stored secret. Its own record, first.
- Ephemeral environments with an expiry, each with its own data, credentials and space for events.
- Secrets held by name and scope, never by value in a repository.
- A candidate starts in an ephemeral environment and comes back as a link. Production is reached by
  promoting that same artifact, with the process owner's approval recorded.

**Done when** a developer can create an environment with one command, try a change there and promote
it, and nothing in the test environment could have reached production.

## Stage 9 · Browser sign-in through EHOS

*Numbered after Stage 8 because stage numbers already cited are never shifted; it needs only Stage
5, and closes before Stage 8 hands a client its first link.*

**What it is for.** To let a person sign in to an application's pages with the account and the
roles EHOS already holds, so the roles bound in EHOS are what every application enforces and
removing a person removes them everywhere
([D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)).

- EHOS as an OpenID Connect provider for the workloads it deploys that serve pages, and for nobody
  else: one client per workload × environment, proving itself with a key the operator generates.
- The access token is the credential that already exists, one per application the pages call,
  renewed behind the session by a rotated refresh token that EHOS decides again from the bindings
  in force.
- The provider library chosen by a spike against D-64's gates: attesto, or Ory Hydra if it fails.
- The relying party in `ehos_contract_auth`, on `oidcc`, and the template wired to it.

**Done when** an invited person opens an application EHOS deployed in a browser, is sent to EHOS,
signs in, comes back signed in and keeps working past one credential's lifetime; a binding removed
stops them within ten minutes; pages that call a second application get its credential only after
its side agreed; and the provider passes the OpenID Foundation's conformance suite as
[D-66](adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md) words it.

**Not yet:** end users who are not EHOS people (G-3), MFA, a client's own identity provider.

---

## Stage 10 · The first installation outside the local cluster

*Numbered after Stage 9 for the same reason; it needs only Stage 5 and runs beside Stage 9.*

**What it is for.** To run EHOS on a server, created and installed from the repository by commands
anyone with access can repeat, before a client's installation depends on it.

- The server described in OpenTofu, with k3s installed by cloud-init, first on Oracle Cloud's Always
  Free tier ([D-77](adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
- The EHOS image for amd64 and arm64 under one digest ([D-78](adr/0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)).
- EHOS installed into the server's cluster by the code that installs the local one
  ([D-79](adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).

**Done when** the server is created from nothing, EHOS installed on it, and an application deployed
through EHOS there serves while the governance plane is stopped; the server, EHOS and the
application are then removed and made again by the same commands, and the application serves again.

**Not yet:** public certificates and a client's domain, backups to object storage, mail, a shared
OpenTofu backend, a second provider.

---

## Stage 11 · The people directory

*Needs Stage 9's provider and client keys, which are on `main`, not Stage 9's close; its last step
deploys on Stage 10's server.*

**What it is for.** To let an application name the company's people as EHOS holds them, instead of
typing them, and to let the people who sign in only to applications use the console without seeing
the platform
([D-80](adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md),
[D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md),
[D-82](adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)).

- A person's name, `ehos.people.read`, and the people API: read for readers, invite, rename,
  disable and enable for managers.
- Sign-in's `email` and `profile` scopes.
- An application's workload as a principal that reads the directory with `client_credentials`,
  once a people manager agrees, decided at each call.
- The console narrowed for people without a platform capability, with their applications and
  their own activity.
- appunite-equipment choosing an employee from EHOS.

**Done when** appunite-equipment, deployed through EHOS, offers EHOS's people in its forms after a
people manager agreed, stores their ids, and is refused at the next call once the agreement is
withdrawn; with the governance plane stopped, its other pages and commands keep working and the list
says EHOS cannot be reached; a person invited with no role sees only their own access in the
console.

**Not yet:** filtering the directory by role or application, a name in parts, the rest of G-3.

---

## Stage 12 · Servers on AWS and GCP

*Needs Stage 10's `mix ehos.server`; runs beside Stages 9 and 11.*

**What it is for.** To make an installation's server on AWS or GCP by the same commands as on
Oracle, so a client on either can have EHOS without new work
([D-83](adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)).

- `mix ehos.server up --provider oci | aws | gcp`.
- An EC2 `t4g.large` with an Elastic IP, and a Compute Engine `e2-standard-2` with a static address,
  each in its own network, with k3s by the same cloud-init.
- The installation guide for each.

**Done when** both modules are validated in CI, `mix ehos.server` drives each in unit tests, and the
guide covers each, marked untested until an issue's real runs on both providers pass.

**Not yet:** running on either provider (an open issue), managed services, a shared state backend.

---

## Stage 13 · `ehosctl` for the operator

*Planned in [stage-13-ehosctl-for-the-operator.md](plans/stage-13-ehosctl-for-the-operator.md), with
[D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md). Needs Stage 7's foundation and Stage 10's installation code; numbered after
Stage 12 because stage numbers already cited are never shifted.*

**What it is for.** To make, reach, install and upgrade an installation without a checkout of eh-os
([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)'s
platform plane).

- `ehosctl server up | down | status | tunnel`, `ehosctl install`, `ehosctl doctor`, on the code
  `mix ehos.server` and `mix ehos.install` run today, moved rather than copied; those two tasks are
  removed, and the server check (D-85) drives `ehosctl`.
- `server status` reports the server, its provider and region, and its node's CPU and memory, with
  EHOS stopped.
- `ehosctl upgrade [--to <version>]`: the installation's running version, the versions after it and
  what changed, then the same installation with the newer image, waiting until the console answers.
  A version is resolved to its published index digest, so nobody copies a digest from a CI job's
  summary; a release of EHOS therefore names its digest. A downgrade is refused unless asked for,
  since migrations do not run backwards. Before an upgrade whose migrations change the governance
  database, it asks for a backup, or says plainly that there is none while backups are not yet
  built (Stage 10's "Not yet").

**Done when** someone with the cloud's credentials and no checkout of eh-os makes a server, installs
EHOS on it and upgrades it with `ehosctl`, no Mix task does any of it any more, and CI's Cluster job
still tests the same installation code through `mix ehos.cluster`.

**Not yet:** a partner's installation run without us, a GitOps controller (D-79's revisit).

---

## Stage 14 · Reaching an application's data through EHOS

*Planned in [stage-14-reaching-an-applications-data-through-ehos.md](plans/stage-14-reaching-an-applications-data-through-ehos.md).
Needs Stage 7 and Stage 8's secrets. Comes after Stage 16, as the user decided on 19 October 2026.
Closed; its [evidence](evidence/stage-14.md) says what shows each part and what is left. A tunnel to an
application's port is not in it: it waits for a decision of its own ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)).*

**What it is for.** To let a person open a session on an application's database, or a tunnel to its
port, as EHOS decides from their roles, instead of with whoever's kubeconfig
([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

- `ehosctl db connect <app> --env E` and `ehosctl tunnel`, each decided by EHOS, with a short-lived
  credential for that environment's schema, read-only unless a role grants more.
- The session's start, end and refusal in the audit record.

**Done when** a person bound the capability opens a database session on an application in an
environment and one without it is refused, both recorded, and the credential they were given stops
working when it expires.

**Not yet:** recording what a session ran, a break-glass path for the operator's kubeconfig.

---

## Stage 15 · Logs and traces through EHOS

*Planned in [stage-15-logs-and-traces-through-ehos.md](plans/stage-15-logs-and-traces-through-ehos.md).
Needs Stages 5 and 7, not Stage 8: an external destination's credential is the installation's, named
in the chart's values; started on 12 October 2026 and numbered after Stage 14 because stage numbers
already cited are never shifted. Its record is
[D-93](adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md).*

**What it is for.** To let the people who deploy and run an application see its logs, and follow one
piece of work across applications, as EHOS decides from their roles and without a kubeconfig
([REQ-01](REQUIREMENTS.md#req-01), the collector D-14 already puts in the distribution).

- The OpenTelemetry Collector in the chart: every EHOS workload's standard output collected with no
  library, traces over OTLP, each line attributed by the collector to its application, environment
  and deployment from the pod the operator made, never from what the workload says.
- VictoriaLogs in the installation, every query narrowed by the store to one application ×
  environment ([D-94](adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)); or an external destination bound by the installation, or both.
- `ehos.telemetry.read`, bindable for the whole platform, per application or per application ×
  environment, and one function behind the console's log page, `/api/v1` and `ehosctl logs <app>
  --env <env>`, which reads the store, with `--deployment`, `--since`, `--grep` and `--follow`
  within the one application × environment; EHOS's own logs (`ehosctl logs --platform`) need
  `ehos.platform_telemetry.read` at platform scope, which reads no application's
  ([D-102](adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)). Where the installation turns the store off, these say that logs are read at
  its external destination, which EHOS does not query.
- Traces are collected and kept if the chosen store holds them, sent on if a destination is bound,
  and dropped otherwise; reading them through EHOS is a later decision.
- The template sends traces with the OpenTelemetry SDK and puts the correlation identifier on its
  log lines.

**Done when** a developer bound on one application deploys it to an environment, sees why
it failed to start in the console and with `ehosctl logs`, and is refused another application's logs
with the refusal recorded; a workload that claims another application's name still lands in its own;
and with the collector and the store stopped, every application keeps serving and committing.

**Not yet:** metrics over time, dashboards and alerting, retention long enough for audit.

---

## Stage 16 · The landscape of applications

*Planned in [stage-16-the-landscape-of-applications.md](plans/stage-16-the-landscape-of-applications.md).
Needs Stage 8's deployments, promotions and rotations; comes before Stage 14, as the user decided on
19 October 2026, and numbered after Stage 15 because stage numbers already cited are never shifted.
Its record is [D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md).*

**What it is for.** To let the people who run a company's applications see them as one system: for
one environment, which domain publishes which event and which domains subscribe to it, drawn from
what each application declares, by the same component its own dashboard uses.

- Each domain's graph document sent with the deployment, from the commit the pipeline builds, bounded
  and checked as it arrives, and kept with the deployment; a document of a newer version of the
  format skipped, never a reason to refuse the deployment.
- The landscape joined when someone reads it, from each application's latest active deployment, for
  the applications the reader may see, and kept nowhere.
- A page of the console per environment, a route of `/api/v1`, and `ehosctl landscape`; the
  template's pipeline writing and sending the documents.

**Done when** two applications deployed by the template's pipeline to one environment are drawn
with the arrow between what one publishes and the other subscribes to; a reader bound on one sees
nothing of the other but the name it subscribes to; and a document published under another
application's name refuses its deployment, recorded.

**Not yet:** checking a change against the landscape, a landscape of an earlier moment, what a log
says over the graph.

---

## Stage 17 · Events between applications

*Planned in [stage-17-events-between-applications.md](plans/stage-17-events-between-applications.md).
Once "A second application" in [After that](#after-that-in-rough-order); the user chose it on
27 November 2026. Its records are
[D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) and
[D-206](adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md).*

**What it is for.** To let one application act on an event another records, a visit closed that
billing invoices, with each side deciding what is its own: the publisher's side approves what leaves
its application, the subscriber's side what its application takes in, per environment, and EHOS
holds both outside the applications.

- The manifest names each publication with its fields and each subscription, as authority, shown
  and approved as any other change of an application's authority.
- NATS JetStream installed by the chart, an account per environment, a stream per publisher, a
  durable consumer per granted engine consumer, all made by the operator from what is in force.
- A bus proxy of each application's own that holds its NATS user and checks each message's name and
  field names; the application's adapter reaches it over HTTP.
- The landscape and a promotion's reader check read what is in force.

**Done when** two applications made by `ehosctl init` in one environment exchange an event: A's
publication and B's subscription approved, B's inbox taking it once, an application without the
grant receiving nothing, A's proxy refusing a field A did not have approved, and delivery going on
with the governance plane and the operator stopped.

**Not yet:** restricted publications, the check of fields a reader reads, a run assembled across
applications.

---

## After that, in rough order

Less certain, and each will be planned properly when the stage before it is done.

- **Safe change.** Before deploying, see what a change breaks in applications that depend on it,
  and approve any widening of permissions separately. D-16's build stage, which Stage 8 leaves out, comes here:
  the running image's specifications checked against its manifest before it is promoted. This is also where EHOS can tell the engine
  which processes should have started, so that "nothing ever happened" becomes detectable.
- **The client's provider.** The server module for wherever the first client's installation runs,
  AWS or GCP beside Oracle Cloud, before that installation; scoped in
  [Stage 10's plan](plans/stage-10-first-installation-outside-the-local-cluster.md#the-next-provider).
- **Running without us.** Applications keep working when EHOS is down. A partner can install and
  onboard a client without us on the call.
- **Only when a pilot asks for it:** agents with their own grants, sign-in through a client's identity
  provider, the compliance list of what is and is not enforced, reusing a process at a second company.

## What would make us stop and rethink

- A process owner corrects none of the examples in a workshop: the contract has no authority behind it.
- The first report on a real log is mostly false alarms: the core signal does not hold.
- The engine cannot be integrated without the platform reading the client's database: the boundary
  between them is wrong.
- An application cannot verify a caller without asking EHOS on every request: the identity design
  in [D-24](adr/0024-identity-issued-by-ehos.md) does not hold.
- A second application cannot be expressed without extending the contract language twice.
- A partner cannot install EHOS without us: the delivery model does not work.
