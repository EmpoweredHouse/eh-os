---
status: accepted
date: 2026-11-18
decision-makers: [Emil]
consulted: []
---

# D-188 · A pull request preview gets each utility service its environment template names for its application, as a copy of the build in force in a production environment

*Amends [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)
(only the owning application is deployed in its ephemeral environment) and
[D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)
("Not designed"), and extends
[D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)
(what an environment template gives an environment). Not built yet:
[#1713](https://github.com/EmpoweredHouse/eh-os/issues/1713).*

*Amended by [D-190](0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md) (accepted, 19 November 2026):* the application's side may also remove a service entry for its application, and the application's next deployment in a preview withdraws a copy whose entry is gone before it counts the quota.

## Context and problem statement

[D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)
made a utility service an application with no contract, deployed to environments as any other, and
reached by an application of the same environment only through a service agreement. The operator's
network rule for a service admits the pods of each agreed caller and names no namespace, so it
admits pods of the service's own environment only. While a service agreement holds, the
governance plane writes the service into the application's deployment object as `calls`, and the
operator gives the application the service's address as `EHOS_SERVICE_<NAME>_URL`
(`Ehos.Deployments.Calling`).

An ephemeral environment belongs to one application, and only that application is deployed there
([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).
A deployment of another application there is refused `not_its_environment`
(`Ehos.Deployments.Refusal`), and a service agreement there is refused `not_found`, since
`Ehos.Services.Agreements` checks that both the service and the caller are of the environment
(`Ehos.Environments.of_application?/2`). So an application that asks for a utility service runs in
its pull request preview with no address for it ([docs/ehos-yaml.md](../ehos-yaml.md)). D-175 lists
this as "Not designed" and says it needs a record of its own.

The first case is real. An invoicing application, `office.client`, moves its invoice renderer out
of its image into a utility service, `invoice-pdf`. After the move, every preview of `office.client`
shows "view unavailable" for an invoice, and a change to the invoice's view is seen only on a
developer's computer, never by the reviewer of the pull request
([#1681](https://github.com/EmpoweredHouse/eh-os/issues/1681)). Each next application that moves a
capability into a utility service loses the same part of its previews, so the record is needed
before the second one.

## Decision drivers

1. Test data from a preview never reaches a production workload, and production gains no network
   path between namespaces (D-98's isolation, [D-57](0057-several-production-environments-and-resources-apart.md),
   D-175's "production gains no path between namespaces").
2. Nobody gains, through a preview, authority over a utility service that they do not hold: who
   decides what runs of a service, and where, stays the service's side
   ([D-31](0031-roles-and-the-union-credential.md), D-175).
3. Where a service names hosts outside the installation, the application's side agrees before what
   the application sends can reach them, in a preview as in any environment (D-175,
   [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
4. A preview shows what production will do: the service's build is one that is in force in
   production, not one that a person chose for the preview.
5. A preview still starts with one command and no administrator for each pull request
   ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md),
   [D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)),
   and a pipeline's preview of a pull request
   ([D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md))
   gets the service too: that is the preview the reviewer opens.
6. What a preview costs is bounded by the quotas and caps a small server already relies on
   ([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
7. What exists is used, not built a second time: environment templates, D-161's entries checked
   again at use, service agreements, the teardown of
   [D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md).

## Considered options

1. The environment template names, for an application, utility services that EHOS deploys beside
   it in each of its ephemeral environments, each a copy of the build in force in a chosen
   production environment
2. A long-lived, non-production place for shared services, which previews reach (D-175's rejected
   option 2, with a new type of environment)
3. A preview reaches the copy in a production environment, through a service agreement for the
   ephemeral environment
4. Nothing changes: an application keeps a fallback for previews, or its previews lack the service

## Decision outcome

Chosen option: **"1. The environment template names the utility services to deploy beside the
application"**, because it is the only option that keeps every preview's data and traffic inside
the preview's own namespace (driver 1) while it shows the service as production runs it (driver 4).
It reuses D-161's mechanism, a template's entry set by whoever could give what it gives and checked
again at use, so it adds no new kind of authority (drivers 2, 7). Its cost is one copy of each
named service per preview, which the preview's quota already bounds (driver 6).

**1. What a template holds.** An environment template gets *service entries*: for one application,
one utility service it may call there, and one production environment, the *source*, whose version
in force of the service a preview copies. A template holds at most one entry per application and
service. A source that is not a production environment is refused, and so is a service that is not
a utility service.

**2. Who sets one.** Two sides, as in D-175, either of whom may be the same person:

- The service's side: a person who holds `ehos.application.deploy` over the service at the scope
  of the service or the whole platform, the scope that holds every environment of it. Holding
  `ehos.environment.manage`, which manages the rest of a template, is not enough, as in D-161.
- The application's side, only where the service's version in force in the source names a host
  outside the installation: a person who holds `ehos.release.approve` over the application at the
  scope of the application or the whole platform, shown the hosts, which the entry keeps as the
  hosts agreed to. The agreement says that it covers builds no person reviewed, since a pipeline
  makes most previews.

Each is set and removed through the console, the API and `ehosctl`, each change is recorded with
the person who made it, and the entry keeps each setter, whose authority is checked again at use.

**3. When a copy is made.** Each time a version of the application is put in force in an
ephemeral environment of it made from the template, by a person or by a pipeline, EHOS decides,
for each service entry of the template for that application, under the environment's lock:

1. the entry is passed over, with nothing recorded, unless the version being put in force asks for
   the service in `needs.services`. A service entry never puts a workload into a preview whose
   application does not call it, as a service agreement for a caller that does not ask is refused
   `not_requested` today ([service agreements](../agreements-api.md#service-agreements)). Where a
   copy from the template is already there and the new version no longer asks for the service,
   EHOS withdraws the copy and its service agreement;
2. the entry is skipped, and the skip recorded, when a setter no longer holds the authority that
   set it, when the source has no version of the service in force, or when that version names a
   host the application's side did not agree to. The application then runs without that service's
   address, as today;
3. otherwise, EHOS puts that build of the service in force in the preview, unless it is already
   there, with the template as its origin and the entry's service-side setter named in the record;
4. and gives the service agreement there, with the template as its origin, and with the
   application's side given where the service names hosts.

What would refuse a deployment of the service there refuses the application's deployment, with the
service named in the refusal: a quota with no room (`no_room`, counting both workloads, as D-143
counts every workload in force), or a secret of the service with no value there. The secrets
resolve as in any ephemeral environment, from a value for that environment or the template's default
for the service ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)),
never from production's (FM-23). A preview that is missing its service without saying why is the
problem this record solves, so it is not made silently.

**4. Which build.** The copy follows the source at each deployment of the application in the
preview: a promotion of the service in production reaches a preview at its next push, not before.
No person deploys a utility service by hand into an application's ephemeral environment, and no
person chooses another build for the copy. D-98's "only that application is deployed there" becomes
"that application, and the copies its template's service entries put there".

**5. The network and the hosts do not change.** The copy is a deployment of the service in the
preview's namespace. The operator writes D-175's rule for it, which names no namespace, so it
admits only the agreed applications of the preview. Its hosts are reached through its own proxy, as
D-135 says. No rule of production changes.

**6. Ordinary afterwards.** The copy and its service agreement are listed, withdrawn and logged as
any other in that environment: a person who may deploy the service there withdraws either. The
teardown of D-100 withdraws the copy with the application's deployment when the preview is removed
or expires. The copy's logs are the service's in that environment
([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)),
read by whoever may read the service's logs there. A later change to the template moves nothing in
an environment until the application's next deployment there.

**7. Not taken, and kept.** The choice that leaves out a template's role entries and people
agreement when an environment is made (D-161, rule 8) leaves out its service entries too. A template
that holds service entries is not removed until whoever may remove them does (D-161, rule 9).

**Not designed.** A preview that pairs a new build of an application with a new build of a utility
service, both under review; a utility service with data of its own in a preview (a later record of
D-175's, which would bind a non-production resource from the template, D-57, and have it dropped
with the preview, D-100); and an ephemeral environment of a utility service that holds callers.

### Consequences

- Good, because a reviewer of a pull request of `office.client` sees the invoice's view rendered by
  the `invoice-pdf` build that production runs, with no step of their own.
- Good, because test data stays in the preview's namespace: it reaches no production workload, no
  production log and no production secret, and production's network rules do not change.
- Good, because nobody gains authority through a preview: the service's side decides which service
  runs beside which application, and only where the application's version asks for it; the
  application's side agrees to hosts; each is checked again at each copy, as D-161 checks a role
  entry.
- Good, because a preview tests what will be promoted: the application against the service as
  production has it.
- Bad, because each preview pays for each copy: CPU, memory and a pod against its quota, and the
  installation runs as many copies as it has previews, up to D-98's cap of 6 by default. On the
  chart's ephemeral quota (500m of CPU and 1 GiB of memory requested) two workloads at the defaults
  of 256 MiB fit with room for a rollout; larger ones do not. Mitigation: the refusal names the
  service and says how to make room, and a template's quota may be raised within the ceiling
  (D-98, D-143).
- Bad, because a preview whose service cannot be copied is refused, not started without it: a
  missing secret of the service, or no room, stops the application's preview. Mitigation: the
  refusal names the service and what is missing; removing the entry restores today's behaviour.
- Bad, because a build no person reviewed, the pipeline's, makes the copy call the service's hosts
  outside the installation with what it sends and the service's preview secrets. A host can be
  another company's production system, which then receives test data. Mitigation: the application's
  side agrees to those hosts on the entry, seeing them and that previews are unreviewed; the copy is
  skipped when production's build names a host it did not agree to; the service's secrets in a
  preview are its own, so a service whose host has a sandbox can be given the sandbox's credentials
  there.
- Bad, because the copy follows production only at the application's next deployment, so a preview
  can run an older build of the service than production for as long as it lives (at most 7 days,
  D-98).
- Bad, because a service whose host list grows in production stops being copied into previews until
  the application's side agrees again on the entry.
- Bad, because a change to a service is still not tried with its callers before it reaches
  production: its own ephemeral environment holds no caller. An installer can try one in an
  ephemeral environment of no application, in which any application and service agreement is
  allowed today
  ([D-133](0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md),
  `Ehos.Environments.of_application?/2`). That is no mitigation for a service's developer: only
  the release command makes such an environment (`Scope.release/0`, `Ehos.Environments`), so it is
  not open to them, and pairing new builds stays a later record.
- Bad, because templates carry one more kind of entry, with its pages in the console, its routes in
  the API and its commands in `ehosctl`, and each preview's deployment decides more under one lock.
- Neutral: a template that names no service entry, and an application that asks for no service,
  behave as today.

### Confirmation

Each item names the tests that hold it. The console's part is held by
[`test/ehos_web/live/application_service_entries_live_test.exs`](../../test/ehos_web/live/application_service_entries_live_test.exs), and EHOS's API by
[`test/ehos_web/controllers/template_service_entry_controller_test.exs`](../../test/ehos_web/controllers/template_service_entry_controller_test.exs).

- A service entry is set only by a person who holds `ehos.application.deploy` over the service at
  its scope or the whole platform; a person who holds only `ehos.environment.manage` is refused,
  and each refusal is recorded ([`test/ehos/template_service_entries_test.exs`](../../test/ehos/template_service_entries_test.exs)).
- A service entry whose source's version in force names a host is not complete until a person who
  holds `ehos.release.approve` over the application agrees, with the hosts kept; a source that is
  not a production environment, and a service that is not a utility service, are refused
  ([`test/ehos/template_service_entries_test.exs`](../../test/ehos/template_service_entries_test.exs)).
- When a version of the application is put in force in an ephemeral environment made from the
  template, by a person and by a pipeline, the service's build in force in the source is put in
  force there, a service agreement with the template as origin holds, and the application's object
  carries the service's address ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- No copy is made in a preview whose version does not ask for the service in `needs.services`,
  even where the template holds an entry for the service and the application; the preview's quota,
  refusals and logs then hold nothing of the service. A copy already there is withdrawn, with its
  service agreement, when a version that no longer asks is put in force ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- The copy's secrets resolve to the preview's value or the template's default for the service, and
  never to a value of a production environment, the source's included (FM-23 for the service); a
  secret with neither is refused, as below ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- The copy is skipped, and the skip recorded, when a setter has lost the authority, when the source
  has no version in force, and when that version names a host the entry did not agree to; the
  application is still deployed, with no address ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- The application's deployment is refused `no_room` when the two workloads do not fit the
  preview's quota, and refused for a secret of the service with no value there, each naming the
  service ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs), [`test/ehos/deployment_room_test.exs`](../../test/ehos/deployment_room_test.exs)).
- A promotion of the service in the source reaches a preview at the application's next deployment
  there, and not before ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- A person's deployment of a utility service by hand into an application's ephemeral environment is
  still refused `not_its_environment` ([`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- The teardown of a preview withdraws the copy and its service agreement (D-100;
  [`test/ehos/service_copies_test.exs`](../../test/ehos/service_copies_test.exs)).
- A cluster test: in a preview, the application reaches the copy of the service, and no pod of
  another namespace, production's included, reaches it or is reached by it
  ([`test/cluster/utility_service_test.exs`](../../test/cluster/utility_service_test.exs)).
- In ehos-tools: `ehosctl` sets, lists and removes a template's service entries, and gives the
  application's side with the hosts shown. ehos-tools tests the commands, and a cluster test runs
  the released `ehosctl` against EHOS ([`test/cluster/utility_service_test.exs`](../../test/cluster/utility_service_test.exs)).

## Pros and cons of the options

### 1. The template names services to deploy beside the application

- Good, because the preview's data and traffic stay in its own namespace, and production is not
  touched.
- Good, because it reuses the template, D-161's checked entries, the service agreement, the network
  rule and D-100's teardown, so what is new is an entry and a decision at deployment.
- Good, because the build is production's, so what a reviewer sees is what will run.
- Bad, because the cost grows with the number of previews.
- Bad, because a preview cannot pair a new application with a new service.

### 2. A long-lived, non-production place for shared services

- Good, because one copy serves every preview, so the cost does not grow with them.
- Good, because a new build of a service could be tried there with every caller's previews.
- Bad, because it needs a third type of environment: an environment's type is one of two, held by
  the database's constraints, and about thirty modules decide by it (D-175). Every deployment,
  quota, promotion, teardown and operator object would take the new type.
- Bad, because previews would reach a namespace that is not theirs, so D-175's rule would name
  namespaces, and the operator and admission
  ([D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md))
  would hold a path between namespaces that nothing holds today.
- Bad, because every preview shares the copy, and its logs then hold every preview's data together;
  a new build tried there breaks every preview at once.
- Bad, because the place lasts, so who may deploy there, who approves, and who answers for it are
  all new decisions, beside the D-98 caps and expiry that no longer apply.

### 3. A preview reaches the copy in a production environment

- Good, because nothing new is deployed, and a preview costs nothing more.
- Bad, because test data from unreviewed builds reaches a production workload, its logs, which a
  production log reader then reads, and, through the service, its hosts with production's secrets.
- Bad, because production gains a path between namespaces, against D-98's isolation and D-175's
  "production gains no path between namespaces", and the service's rule must name namespaces.
- Bad, because previews share production's copy and quota, so a busy preview slows down production's
  callers: EHOS bounds neither the rate nor the size of a call (D-175).
- Bad, because a service agreement would cross environments, which its key, one environment's id,
  does not express.

### 4. Nothing changes

- Good, because nothing is built.
- Bad, because a preview cannot show what the service does for the application, so that part of
  each pull request is reviewed on a developer's computer or not at all.
- Bad, because an application that keeps a fallback for previews keeps a second implementation of
  the capability, which is what D-175 removes, and the preview shows the fallback, not the service.
- Bad, because the cost grows with each application that moves a capability into a utility service.

## More information

Decided under [#1681](https://github.com/EmpoweredHouse/eh-os/issues/1681), where the options were
first listed. The user decided there, on 18 November 2026, that this record is written with a
recommendation and the status `proposed`, and that the user accepts it. The user accepted it on 18
November 2026. [#1713](https://github.com/EmpoweredHouse/eh-os/issues/1713) builds it.

D-98 and D-175 each have a line under their title naming this record. Once it is built,
[docs/ehos-yaml.md](../ehos-yaml.md) and [docs/agreements-api.md](../agreements-api.md) stop saying
that an application in its ephemeral environment gets no address.

Revisit this record when a preview must pair new builds of an application and a service, when a
utility service gets data of its own, when the copies of previews no longer fit the installation's
servers, or when a third type of environment is decided for another reason, which would make
option 2 cheaper.
