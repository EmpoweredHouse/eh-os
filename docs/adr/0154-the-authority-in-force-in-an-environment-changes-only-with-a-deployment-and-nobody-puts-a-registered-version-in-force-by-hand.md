---
status: accepted
date: 2026-10-31
decision-makers: [Emil]
---

# D-154 · The authority in force in an environment changes only with a deployment, and nobody puts a registered version in force by hand

Amends [D-32](0032-application-manifest.md), [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md),
[D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md),
[D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md),
[D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)
and [D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md),
which are accepted and are not rewritten.

## Context and problem statement

An application's roles and capabilities come from its contracts, through the application manifest
its build generates ([D-32](0032-application-manifest.md),
[D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)). Each image is built with exactly
one manifest. A deployment carries both and puts the manifest in force in its environment, and
production is reached only by promoting a candidate
([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
The promotion's review shows the roles added, removed and grown, and approving one that changes the
authority needs `ehos.application.register`
([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).

A second path predates deployments. In Stage 4, before EHOS deployed anything, a person with
`ehos.application.register` put a registered version in force in an environment by hand, after a
review of the difference (D-32). D-105 kept it, as "it changes authority, not code". It is still on
the application page's Roles tab, in the API (`POST /api/v1/applications/:name/versions/:digest/activate`)
and in `ehosctl apps activate`.

That path lets the authority in force differ from the manifest of the code that runs. The workload
asks for the capabilities its own contracts name; credentials carry those of the version in force
(`Ehos.Credentials`). A version older than the image refuses people what the code expects them to do;
a newer one grants capabilities for commands the image does not have. Nothing in EHOS checks the pair.
It is also the one way to change authority in production that a promotion does not see: D-119
records that a process owner who holds `ehos.registrar` there "may then put a registered version's authority in force
in production alone, by activating it, with no promotion and no four eyes". Reviewing the Roles tab
on a live installation (31 October 2026), the user asked what the tab is for, and found that its only
action is one the promotion already does better.

## Decision drivers

1. What runs and the authority it runs with are one artifact. A pair that EHOS never built cannot be
   in force.
2. One path changes authority in production, the promotion, with its review, its approval and its
   record (D-105 driver 1, D-119 driver 1).
3. A change that gives people more is shown before it takes effect, and decided by someone who may
   register it (D-10, D-52), which the promotion already does.
4. Taking a capability away quickly stays possible.

## Considered options

1. **Keep activation, and show where the version in force differs from the deployed manifest.**
2. **Authority follows the deployment.** Activation by hand is removed: from the console, from the
   API and from `ehosctl`. A deployment, or in production a promotion, is the only thing that puts a
   version in force.
3. **Activation only of a version an earlier deployment of that environment carried**, as a fast
   rollback of authority.
4. **Activation only where nothing is deployed**, and authority follows the deployment everywhere
   else.

## Decision outcome

Chosen option: **"Authority follows the deployment"**, because it is the only option under which the
authority in force is always the one built with the code that runs, and production has one path that
changes who may do what.

- **What goes.** A person can no longer put a registered version in force. The console's activation
  on the Roles tab and `ehosctl apps activate` are removed. For one release,
  `POST /api/v1/applications/:name/versions/:digest/activate` stays as a route that refuses every
  request, changes nothing, and names the promotion as the path; the release after removes it. The
  audit action `manifest.activate` stays readable for the records already written.
- **What stays.**
  - Registering a version (`POST /api/v1/applications/manifests`, `ehosctl apps register`). It
    creates an application and keeps a version, and puts nothing in force.
  - Comparing a version with the one in force (`GET …/versions/:digest/review`,
    `ehosctl apps review`). It reads and changes nothing.
  - A deployment puts its manifest in force, as D-52 says, with `ehos.application.register` when the
    authority digest differs. In production that deployment is a promotion's (D-105, D-119).
- **A rollback of authority is a rollback of code.** It is a promotion of a candidate built from the
  earlier version, as D-105 already says of every rollback.
- **To take a capability away at once**, remove the role bindings that grant it
  (`ehosctl role-bindings unbind`, the console's Role bindings). That takes effect for credentials
  issued from then on, without a deployment.
- **What is in force today stays.** An environment where a version was activated by hand keeps it
  until its next deployment. The Roles tab marks it as different from the deployed manifest until
  then.
- **The Roles tab is rebuilt** to say, for each environment, which version is in force, which
  deployment or promotion put it there, and whether it is the manifest of the deployment in force;
  and, for each version, whether it is the latest, in force or deployed, and what changed from the
  version before it. It has no action of its own.

### Consequences

- Good, because, once each environment has been deployed again after the change, the code that
  runs and the authority it runs with were built together and are always the pair a deployment
  recorded. Until then, an environment that keeps a version activated by hand is marked on the
  Roles tab.
- Good, because every change of authority in production passes the promotion's review, its approval
  and its four eyes where an installation turns them on
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  The bypass D-119 accepted as a bad consequence is gone.
- Good, because the application page loses an action that looked like its main one and was the
  exception.
- Bad, because restoring an earlier authority now takes a build, a candidate and a promotion, not a
  click. Mitigation: removing role bindings takes a capability away at once, and a promotion of an
  earlier candidate is the path D-105 already gives every rollback.
- Bad, because an API route and an `ehosctl` command disappear, which breaks a script that calls them.
  Mitigation: the route answers with a refusal that names the promotion as the path, for one
  release, and the change is in the changelog of eh-os and ehos-tools.
- Bad, because 28 test files, about 75 calls, and the two cluster scripts use activation to put
  authority in force as setup, many of them where nothing is deployed. Mitigation: a test fixture
  calls `Ehos.Applications.put_version_in_force/3`, which deployments already use and which checks
  no capability; production cases use a real promotion, as
  `Ehos.PromotionReadersFixtures.in_production/4` does.
- Bad, because the promotion code assumes that the version in force in production can move without
  a deployment (`Ehos.Promotions`' stale and changed checks, D-146's amendment). Those checks stay,
  since another promotion can still move it, but their reasons and tests are rewritten.
- Neutral: an application that was registered and never deployed has no authority in force, and so
  no credentials for its people. Its first deployment puts its manifest in force.

### Confirmation

- A test that `POST /api/v1/applications/:name/versions/:digest/activate` is refused and changes
  nothing in force; the console's Roles tab has no activation form.
- The tests of deployments and promotions that a deployment puts its own manifest in force stay
  green, and a new one checks that, after any deployment, the version in force is the one that
  deployment carried.
- `docs/ehosctl.md`'s table, which a test holds to the router, loses the route's row.

## Pros and cons of the options

### Keep activation, and show the difference

- Good, because nothing is removed and nothing breaks.
- Bad, because the authority in force can still differ from the code that runs; a marker says so
  after the fact.
- Bad, because a registrar in production keeps a path around the promotion (D-119).

### Authority follows the deployment

- Good, because the pair in force is always the pair that was built and deployed.
- Good, because production has one path that changes authority.
- Bad, because an earlier authority comes back only with earlier code.

### Activation only of a version an earlier deployment carried

- Good, because it keeps a fast rollback of authority.
- Bad, because that version was built with other code than the code that runs, so the pair still
  differs; it narrows the problem, it does not remove it.
- Bad, because it keeps the bypass of the promotion in production.

### Activation only where nothing is deployed

- Good, because an application registered without a deployment could still give its people
  credentials.
- Bad, because no product case is known: the first time an application reaches production it is
  deployed to an ephemeral environment and promoted (D-105). The only users found are tests: Stage
  4's closing test applies `ledger` with `kubectl` and activates its manifest
  (`test/support/cluster/ledger_credentials.exs`), and `test/support/cluster/isolation.exs` puts a
  version in force with no workload. Tests can put a version in force without a person's action,
  so an exception for them is code to keep and test for no user.

## More information

Decided in [#1131](https://github.com/EmpoweredHouse/eh-os/pull/1131): the user asked for this
record on 31 October 2026, after a review of the Roles tab
([#1129](https://github.com/EmpoweredHouse/eh-os/issues/1129)), and accepted it the same day without
building it then. [#1133](https://github.com/EmpoweredHouse/eh-os/issues/1133) builds it. An audit of
the repository on that day found what it changes:

- **Code.** The activate and review routes and `EhosWeb.VersionController`'s actions for them;
  `Ehos.Applications.activate/4`, `activate_named/5` and what only they call, among them
  `hosts_changed/2` and `Ehos.Deployments.hosts_in_force/2`; the activation panel, form and events
  of `EhosWeb.ApplicationLive`; the refusal codes `hosts_not_deployed` and `unknown_replacing`.
  `put_version_in_force/3`, the diff functions and the audit labels `manifest.activate` and
  `manifest.review`, which old rows need, stay. Whether the read-only review stays as a comparison
  is settled on the issue.
- **Tests.** The tests of activation are removed; the setup calls move to the fixture above.
- **Documents.** `docs/versions-api.md`, `docs/manifest.md`, `docs/ehosctl.md`, `docs/refusals.md`,
  `docs/INSTALLING.md`'s registrar guidance; the architecture pages
  `agreement/application-manifest.md`, `agreement.md` (its interim item on authority changed in
  production without an approval goes), `operation/promotion.md` ("What is not a promotion"),
  `operation/hosts-outside.md`, `cross-cutting/lifecycles.md`, `system/event-delivery.md`, and
  `maturity.yml`; `.claude/review.md`'s example; a "Removed" line in `CHANGELOG.md`. Plans and
  evidence are history and stay.
- **ehos-tools.** `ehosctl apps activate` is removed, and the generated `DEVELOPMENT.md` and the
  registrar guidance of
  [EmpoweredHouse/ehos-tools#297](https://github.com/EmpoweredHouse/ehos-tools/issues/297) are
  checked for activation.

Revisit if an application appears whose code EHOS does not deploy but whose people EHOS must give
credentials to: that is option 4's case.
