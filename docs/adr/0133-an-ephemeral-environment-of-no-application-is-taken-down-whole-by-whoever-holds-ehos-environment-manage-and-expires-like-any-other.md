---
status: accepted
date: 2026-10-22
decision-makers: [Emil]
consulted: []
---

# D-133 · An ephemeral environment of no application is taken down whole by whoever holds `ehos.environment.manage`, and expires like any other

Amends [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md),
whose expiry and teardown reach only an ephemeral environment that belongs to an application, and
[D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md),
which takes only such an environment down whole on removal.

## Context and problem statement

D-98 gave every ephemeral environment an application, a template, a maker and an expiry. It left
two kinds without one: the ephemeral environments made before it, and those the release command
still makes (`Ehos.Release.create_environment/3`, as `Scope.release/0`), which belong to no
application. Any application may be deployed there. The cluster tests rely on them
(`test/support/cluster/environment.exs`), and an installer may make one before anyone can sign in.

Such an environment cannot be got rid of once anything has been deployed there
([#827](https://github.com/EmpoweredHouse/eh-os/issues/827)):

- `Ehos.Environments.remove/3` removes it only when nothing names it (D-58). A deployment that may
  be in force names it, and no public function withdraws one.
- The teardown of D-100, which withdraws deployments, runs only for an environment that belongs to
  an application.
- `expire_due/1` passes over it, and it has no expiry to pass.

On the local cluster, seven runs of a test that made one each time left fourteen copies of an
application connected to the `trial` database
([D-108](0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)).
That database was then killed for running out of memory, again and again, and every deployment
that used it failed. The cluster tests now reuse one environment name each to work around it.

The question D-98 did not have to answer is whether a person removing a shared ephemeral
environment may withdraw deployments other people made there. The user decided on 22 October 2026,
on #827: yes, whoever holds `ehos.environment.manage` on the whole platform; and such an
environment expires too.

## Decision drivers

1. Every ephemeral environment can be taken down, and leaves nothing behind but its record (D-100's
   "Good").
2. A small server is not filled by environments nobody remembers (D-98's driver 3).
3. Nobody gains authority over an application's deployments in production or in its own ephemeral
   environments through this.
4. An upgrade never removes an environment an installer made and relies on.
5. One decision and one record per action, the same through the console, the API and `ehosctl`
   ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Considered options

**Who may take it down, and how**

1. Whoever holds `ehos.environment.manage` on the whole platform removes it, and the removal takes
   it down whole, as D-100 takes down one of an application.
2. As today: removed only once nothing names it. Withdrawing a deployment becomes a decision of its
   own, for whoever holds `ehos.application.deploy` on its application.
3. Only the release command may take it down whole, as the installer.

**What ends it**

1. An expiry, set when the release command makes it, from the installation's default unless the
   command asks for another; `expire_due/1` takes it down, and whoever holds `ehos.environment.manage`
   extends it.
2. No expiry: removal alone.
3. An expiry for the ones that exist too, set by a migration.

## Decision outcome

Chosen: **removal by `ehos.environment.manage`, taking it down whole** (1), and **an expiry for a
new one, extended with `ehos.environment.manage`** (1). The ones that exist keep having none.

**Removal.**

- Whoever holds `ehos.environment.manage` on the whole platform may remove an ephemeral environment
  of no application, confirming it by its name (D-100); the release command confirms nothing.
- The removal is D-100's teardown, under the environment's row: every deployment there that may be
  in force is withdrawn, whichever application it is of; the role bindings, versions in force,
  secrets and promotions waiting to reach it go; its resource bindings stay until the operator has
  dropped their schemas
  ([D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)).
- It is recorded as `environment.remove` at the platform's scope, with what was withdrawn and
  removed in the details, as one of an application's is.
- The promotions of each application whose deployment was withdrawn are told, as they are for an
  application's environment
  ([#805](https://github.com/EmpoweredHouse/eh-os/issues/805)).

**Expiry.**

- The release command gives a new ephemeral environment an expiry: the installation's default
  (D-98, 24 hours) unless it asks for another, within the installation's maximum.
- The governance plane's pass takes it down when it is due, as D-98 says, recorded as
  `environment.expire` at the platform's scope.
- Whoever holds `ehos.environment.manage` on the whole platform extends it, within the
  installation's maximum (D-98, 7 days from the extension). Extending one that has no expiry gives
  it one.
- An ephemeral environment of no application made before this has no expiry, and gets none until
  someone extends it: it is removed by a person.

**What does not change.** An application's ephemeral environment is still created, extended and
removed by whoever deploys that application. A production environment is still removed only with
`ehos.environment.remove_production`. `ehos.environment.manage` reaches no environment that belongs
to an application.

### Consequences

**Good**

- Every ephemeral environment can be taken down, by a person or by its expiry.
- The cluster tests remove the environment they made, and a run that dies leaves one that expires.
- An installation's `trial` database stops filling with connections nobody can close.

**Bad**

- A platform operator can withdraw an application's deployment in a shared environment without
  holding `ehos.application.deploy` on it. It is a non-production environment that only the
  installer makes, and the withdrawal is recorded with the deployment it withdrew. An application
  that needs an environment nobody else may clear gets one of its own (D-98).
- An environment the release command makes now disappears after a day unless someone extends it,
  at most a week at a time. An installer who needs a lasting non-production environment extends
  it, or makes it one of an application's. A permanent one is what D-98's "Revisit" names.
- The older environments without an expiry stay until someone removes them.

**Neutral**

- `docs/environments-api.md` and the release command's documentation say who removes and extends
  such an environment.

### Confirmation

- `test/ehos/environments/teardown_test.exs`: a person holding `ehos.environment.manage` removes
  an ephemeral environment of no application where two applications are deployed. Both deployments
  are withdrawn and the removal is recorded with them. A person holding only
  `ehos.application.deploy` on one of them is refused.
- `teardown_test.exs` and `ephemeral_test.exs` there: the release command's environment gets the
  default expiry; `expire_due/1` takes one of no application down and records `environment.expire`
  at the platform's scope; an extension by `ehos.environment.manage` is allowed and recorded, and
  one by a deployer refused.
- The cluster tests that deploy to an environment of no application of their own each run
  (`deployment_status_test.exs`, `landscape_test.exs`) remove it when they finish; those that keep
  one from run to run extend it each time they use it.

## Pros and cons of the options

### Who may take it down

- **`ehos.environment.manage`, whole.**
  - Good: one decision clears the environment, through the console, the API and `ehosctl`'s
    existing `env remove`. The capability is the one that already removes such an environment.
  - Bad: it withdraws deployments whose application the person may not deploy.
- **Only when unused, with withdrawal of its own.**
  - Good: nobody withdraws what they could not deploy.
  - Bad: a new decision, route and command; clearing a shared environment needs a deployer of
    every application in it, who may have gone.
- **Only the release command.**
  - Good: no capability changes.
  - Bad: only someone at the server can clear it, and the console still cannot.

### What ends it

- **An expiry for new ones, extended with `ehos.environment.manage`.**
  - Good: D-98's pass and extension, unchanged but for who extends; a forgotten environment goes.
  - Bad: an installer's environment needs extending to last.
- **No expiry.**
  - Good: nothing an installer made disappears.
  - Bad: a forgotten one, or one a dead test run left, stays until someone notices.
- **An expiry for existing ones too.**
  - Good: every such environment is bounded.
  - Bad: an upgrade would take down environments an installer relies on, a day after it runs.

## More information

Decided under [#827](https://github.com/EmpoweredHouse/eh-os/issues/827), found while running
Stage 16's closing test ([#820](https://github.com/EmpoweredHouse/eh-os/issues/820)).

Revisit when a client needs a permanent non-production environment, or when the release command
stops making ephemeral environments of no application.
