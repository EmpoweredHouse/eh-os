---
status: accepted
date: 2026-10-13
decision-makers: [Emil]
consulted: []
---

# D-98 · An ephemeral environment belongs to one application, is made from a template by whoever may deploy it, seeds itself, and is removed by the governance plane when it expires

*Amended by [D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md) (accepted, 18 November 2026):* besides the application, the copies of utility services that its environment template's service entries name are deployed in its ephemeral environment.

*Amended by [D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md) (accepted, 25 October 2026):* a spec above `environments.ephemeral.ceiling`, the ceiling lowered under it or not, is applied by the operator at the ceiling's values, its limits held to them, and its quota reported clamped, rather than the environment's object refused.

*Amended by [D-133](0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md) (accepted, 22 October 2026):* an ephemeral environment of no application, which only the release command makes, is taken down whole by whoever holds `ehos.environment.manage` on the whole platform, and expires like any other.

## Context and problem statement

Stage 8 lets a developer try a change without touching production. EHOS already has the word for
where: an environment of type `ephemeral` exists in the schema, the `EhosEnvironment` kind, the
console and the API. Nothing else about it is designed. An ephemeral environment is made the way
production is: by someone holding `ehos.environment.manage` at the whole platform. Nothing ends it,
and it starts with empty schemas. The operator gives it production's quota: 4 GiB of memory
requests, on servers of 6 or 8 GB ([INSTALLING.md](../INSTALLING.md)).

[ARCHITECTURE.md](https://github.com/EmpoweredHouse/eh-os/blob/04d7e78a/docs/ARCHITECTURE.md#environment) says an ephemeral environment is made "by any
developer or by CI, with no review at all", carries a time limit and is removed when it runs out.
It also says that is why the resource argument of [D-08](../ADR.md#d-08), not the access argument,
keeps production data apart. [D-57](0057-several-production-environments-and-resources-apart.md)
made that a rule: a resource serves production or non-production, never both.
[D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) left an ephemeral environment's
template, which names its resources, to this stage. [D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)
already made removal safe to do by the dozen under names that come back.

Five things are open:

- who may make one;
- what it is made from;
- what data it starts with;
- what ends it;
- what keeps it from production.

The user decided four of them on 13 October 2026, on #468. This record writes them down with the
rest of the design.

## Decision drivers

1. Nothing made in an ephemeral environment reaches production's data, secrets or authority
   ([REQ-11](../REQUIREMENTS.md#req-11), FM-23, P-6 across environments).
2. A developer tries a change with one command and no administrator, so the safe path is the easy
   one (the stage's "done when").
3. A small server is not filled by environments nobody remembers.
4. The governance plane being down never breaks a running workload (P-7). Anything that waits on it
   only waits.
5. EHOS does not learn an application's domain. Test data is the application's own
   (ARCHITECTURE §5.2).
6. One decision and one record per action, the same through the console, the API and `ehosctl`
   ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Considered options

**Who may make one, and what it belongs to**

1. It belongs to one application, and whoever may deploy that application makes it.
2. A capability of its own (`ehos.environment.trial`) in `ehos.application_administrator` and
   `ehos.platform_operator`. The environment belongs to no application, and any may be deployed there.
3. As today: `ehos.environment.manage` at the whole platform.

**What ends it**

1. The governance plane removes it when its expiry passes, through the same removal a person makes.
2. The operator removes the namespace when an expiry on the `EhosEnvironment` passes, and the
   governance plane catches up.
3. A job scheduled for the expiry in a job queue (Oban), moved at each extension.

**What it starts with**

1. A command the application declares in `ehos.yaml`, run after its migrations in an ephemeral
   environment only, with the template's seed profile.
2. A declared command of the application's contract, which EHOS calls once the workload is up.
3. Nothing: the developer fills it by hand.

**What keeps it from production on the network**

1. Credentials, as they are: nothing issued in an ephemeral environment names a production
   audience. A test shows production refusing it, and the path through the ingress controller is
   named and accepted.
2. A second ingress controller for production, with network rules that keep non-production pods off
   it.

## Decision outcome

Chosen: an ephemeral environment **belongs to one application and is made by whoever may deploy it**
(1), **from a template the installation keeps**. It **seeds itself with a command its application
declares** (1). It is **removed by the governance plane when it expires** (1), and it is kept from
production **by credentials, with a test** (1). The user chose ownership, expiry, the limits and
isolation. The assistant proposed the template's place, the seed and the remover. The user accepted
them on 13 October 2026, adding a quota per template within a ceiling the chart sets.

**Ownership.** An ephemeral environment names its application.

- Whoever holds `ehos.application.deploy` on that application, at platform or application scope
  ([D-31](0031-roles-and-the-union-credential.md)), may create it, extend it and remove it.
- Only that application is deployed there. Another application arrives as a mock or a pointer
  (ARCHITECTURE §5.3), with the second application.
- `ehos.environment.manage` keeps production and every environment that is not ephemeral.
- A production environment has no application, no expiry, no template and no creator, and refuses
  them.
- The environment's name stays global (D-58), so CI names one `<application>-pr-<n>`.
- The schema-name limit of [D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md) is checked at
  creation, as today.

**Expiry.**

- An ephemeral environment expires 24 hours after it is made unless the request asks for less.
- An extension sets a new expiry, at most 7 days from the extension.
- Both values are the installation's settings.
- A process in the governance plane, like `Ehos.Deployments.Poller` and `Ehos.SignIn.Pruner`,
  passes every minute and finds environments past their expiry. It takes each one down in a single decision, recorded as `environment.expire`:
  1. its deployment is withdrawn;
  2. the role bindings and resource bindings scoped to it are removed;
  3. it is removed as D-58 says, so its row stays and its name is freed once the cluster has removed
     its namespace.
- A person's removal of an ephemeral environment takes the same path.
- One runs on each governance node. Every move is a conditional update, so two nodes take an
  environment down once, and a pass interrupted halfway is finished by the next one.
- While no governance node runs, nothing expires; an environment then lives longer.

**Limits.**

- At most 3 ephemeral environments per application and 6 per installation, by default. Both are
  the installation's.
- A creation past either cap is refused, and the refusal is recorded like any other.
- The chart has values of its own for an ephemeral environment's `ResourceQuota` and `LimitRange`
  (`environments.ephemeral.quota`, `environments.ephemeral.limits`). The defaults are smaller than
  production's: `requests.cpu` 500m, `requests.memory` 1 GiB, `limits.memory` 2 GiB and 6 pods.
  That fits one copy of an application, its migration and seed, and a second copy during a
  rollout.
- The chart also sets the most any ephemeral environment may get (`environments.ephemeral.ceiling`),
  by default the production quota.
- A template may name a quota of its own, within that ceiling (see *Templates*). The governance
  plane writes the quota an environment gets into its `EhosEnvironment`'s spec. The operator
  applies it, and refuses one above the ceiling as a second check.

**Templates.**

- A template is a row the installation keeps, managed with `ehos.environment.manage` through the
  console, the API and `ehosctl`.
- It has a name, a default resource binding for each kind of need, a seed profile, and optionally
  a quota and limits of its own. Without them the chart's ephemeral defaults apply. A quota above
  the chart's ceiling is refused when the template is set.
- A template's quota is copied to the environment when it is made, as its bindings are.
- A template's binding on a production resource is refused when it is set (D-57).
- An ephemeral environment is always made from one, named in the request or the installation's
  default. Its default bindings ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md))
  are copied from the template when it is made, so a later change to the template never moves a
  binding a deployment has used.
- Step 3 of Stage 8 adds secrets' defaults to the template.

**The seed.**

- `ehos.yaml` gets `needs.database.seed`: a command and its arguments, beside `migrate`. The new
  schema version is v4 ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)). Secrets extend v4 if EHOS has
  not released it in between, and make v5 otherwise.
- At deploy, the governance plane puts the seed command into the deployment's spec only when the
  environment is ephemeral, with the template's profile as `EHOS_SEED_PROFILE`. The operator never
  reads a manifest and never decides this.
- The operator runs the command in an init container after the migration, as the schema's owner.
- It runs at every start of the workload, so a seed must be idempotent. The template generated by
  `ehosctl init` gives one that is.
- A production deployment's spec never carries it, whatever the manifest says.

**Isolation.**

- An environment's pods may reach any address the ingress controller serves, production's
  included (ARCHITECTURE, "Isolation between environments"). That path stays open.
- It does not carry authority. A workload's credential for EHOS's API has the audience `ehos`, not
  an application's ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
- The credentials a workload's pages get are for `<application>/<environment>` of its own
  environment ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
  [D-88](0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md)).
  Production accepts only `<application>/production`.
- Its data is on non-production resources (D-57). Its secrets are its own (FM-23, step 3).
- What is left is what anyone outside could do: call a production address with no credential, and
  reach what that application serves to nobody in particular.

### Consequences

**Good**

- A developer tries a change with one command, under a role they already hold, and no administrator
  is involved.
- A forgotten environment is gone the next day, and the caps and quota keep a 6 GB server from
  filling.
- Production keeps its own resources, credentials and secrets by construction.
- The test data is the application's, and EHOS never learns its domain.
- Expiry and removal are one path, recorded the way every removal is (D-39, D-58).

**Bad**

- An environment cannot hold two applications under test until the second application brings mocks
  and pointers. That is accepted, since there is one application per installation today.
- A seed runs at every start of a workload, so an application whose seed is not idempotent gets
  duplicated rows. The template's seed is idempotent, and the record says so where `seed` is
  documented (`docs/ehos-yaml.md`).
- With the governance plane down, environments outlive their expiry. They hold nothing of
  production's, so this costs room on the server, not safety.
- The network path to production through the ingress controller stays open. A production
  application that serves something without a credential serves it to an ephemeral environment
  too, as it does to anyone the ingress serves.
- `ehos.yaml` v4 is a new version every application moves to before it can seed.

**Neutral**

- `ehos.environment.manage` no longer decides ephemeral environments. `docs/environments-api.md`
  says so.

### Confirmation

- A person bound `ehos.application_administrator` on one application creates an ephemeral
  environment for it.
  - They are refused one for another application, and refused one past the cap. Each refusal is
    recorded (FM-21).
- An environment past its expiry is taken down and recorded as `environment.expire`.
  - Its deployment is withdrawn, its bindings are removed, its row is kept, and its name is free
    again (D-58).
- A production environment is refused an expiry, an application and a template.
  - A template's binding on a production resource is refused (D-57).
- A deployment's spec carries `seed` in an ephemeral environment and never in production.
  - A cluster test shows the seed's rows in the ephemeral schema.
- An ephemeral namespace has the chart's ephemeral quota, or its template's; a template above the ceiling is refused, and the operator refuses a spec above it.
- A cluster test: a page's credential from the ephemeral environment is refused by the same
  application in production (P-6 across environments).

## Pros and cons of the options

### Who may make one

- **Belongs to an application, made by whoever deploys it.**
  - Good: it matches ARCHITECTURE's "any developer or CI", needs no new capability, and gives caps,
    expiry and CI's identity (step 5) one owner to be scoped by.
  - Bad: one application per environment until the second application.
- **A capability of its own.**
  - Good: several applications in one environment.
  - Bad: nobody owns it, so caps and removal are per installation only. It is also a capability to
    bind to every developer, beside the deploy capability they already hold.
- **As today.**
  - Good: no change.
  - Bad: every developer needs a platform-wide capability that also makes production.

### What ends it

- **The governance plane.**
  - Good: one writer of environments, as today. Withdrawal, unbinding and removal are one recorded
    decision, and D-58 holds unchanged.
  - Bad: expiry waits while the governance plane is down.
- **The operator.**
  - Good: expiry happens with the governance plane down.
  - Bad: the operator would delete what the governance plane still believes exists. The rows,
    bindings and record would be put right afterwards, and the operator would hold a decision D-55
    gives it no part in.
- **A job in Oban.**
  - Good: a standard library for scheduled work, with retries and a record of each run.
  - Bad: a new dependency and its tables, for work the state already describes. Every extension
    would have to move or cancel the job, and a lost job would leave an environment forever. A pass
    over `expires_at` cannot lose one, and EHOS already runs two such passes. Oban is worth it when
    EHOS needs a real queue: retries with backoff, or work triggered by events.

### What it starts with

- **A command in `ehos.yaml`.**
  - Good: it runs where migrations already run, as the schema's owner, before the workload serves.
    It needs no credential and nothing from the governance plane.
  - Bad: it needs a new schema version, and the seed must be idempotent.
- **A declared command of the contract.**
  - Good: the seed goes through the engine's own authorization and leaves facts in the log.
  - Bad: EHOS would need a credential and the workload running to seed it. It would also fail
    whenever the governance plane cannot reach the workload.
- **Nothing.**
  - Good: no work.
  - Bad: the link a process owner opens shows empty screens.

### What keeps it from production on the network

- **Credentials, with a test.**
  - Good: no new component. The guarantee is the one every application already relies on.
  - Bad: the network path stays, and the record has to name it.
- **A second ingress controller.**
  - Good: the network path is closed too.
  - Bad: another component, its memory on a small server, and certificates and addresses for two
    controllers.

## More information

Decided under [#468](https://github.com/EmpoweredHouse/eh-os/issues/468), Stage 8's step 1.

Revisit when the second application needs two applications in one environment, when a client needs
a permanent non-production environment, or when a production application must be unreachable from
non-production pods even without a credential.
