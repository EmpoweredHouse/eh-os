---
status: accepted
date: 2026-10-13
decision-makers: [Emil]
consulted: []
---

# D-100 · An ephemeral environment is taken down whole: its deployments withdrawn, what names it removed, and its data dropped; and no environment is removed by accident

*Amended by [D-133](0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md) (accepted, 22 October 2026):* an ephemeral environment of no application, which only the release command makes, is taken down whole by whoever holds `ehos.environment.manage` on the whole platform, and expires like any other.

*Amended by [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) (accepted, 19 October
2026, not built yet):* taking an environment down also removes its addresses and their certificates in
`ehos-addresses`.

Amends [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md),
which says an expired environment's deployment is withdrawn and its bindings removed without saying
how, and [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), whose data is kept when its
objects go.

## Context and problem statement

D-98 has an ephemeral environment removed when it expires, or when a person removes it: its
deployment withdrawn, the role and resource bindings scoped to it removed, and the environment
removed as [D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md) says. Building it
(#468) showed that none of the first two exists. Three things stand in the way.

- **Nothing withdraws a deployment.** A deployment's states are `pending`, `activating`, `active`,
  `failed` and `superseded`. No code deletes a version in force or an `EhosDeployment`, and
  `Ehos.Environments.remove/2` refuses while a version in force or a resource binding names the
  environment. A binding a deployment has used never moves (D-54). So an environment anything was
  ever deployed to cannot be removed at all today.
- **Data outlives everything.** The operator makes each binding's two `DatabaseRole`s with
  `databaseRoleReclaimPolicy: retain`, keeps the `apps` `Database` with `databaseReclaimPolicy:
  retain`, only ever adds a schema to it, and keeps the roles' password Secrets in `ehos-data`. That
  is right for production, whose data must survive a mistaken deletion.
- **A name brings its data back.** The operator recognises a role as an application's in an
  environment by the environment's *name*. D-58 frees a removed environment's name, and CI names
  environments `<application>-pr-<n>`, so a pull request opened again gets the same name. The new
  environment would take over the old one's roles, write new passwords over theirs, and serve the
  old schema with its data. That breaks D-58's driver that nothing issued for an environment
  reaches a new one of the same name.

The user decided on 13 October 2026, on #468, that an ephemeral environment's data is dropped when
it goes, and that a deployment withdrawn with it gets a state of its own. Accepting this record, the
user added that removing an environment must never happen by accident: an ephemeral one's removal
asks for its name, and a production one's needs a capability of its own as well.

## Decision drivers

1. Nothing of a removed environment reaches a new one of the same name (D-58).
2. Production's data is never dropped by EHOS, by any path, whatever an ephemeral environment's
   teardown does ([REQ-11](../REQUIREMENTS.md#req-11), D-57).
3. Teardown is one decision, recorded, and a pass that stops halfway is finished by the next
   (D-98, P-7).
4. The audit record and the deployment history stay whole ([D-39](0039-audit-record-of-platform-decisions.md)).
5. The governance plane writes only EHOS objects; what is in `ehos-data` is the operator's
   ([D-55](0055-operator-realises-environments-and-deployments.md), D-90).

## Considered options

**What happens to the data**

1. Dropped when the environment goes, for ephemeral environments only.
2. Kept, and the name refused until someone removes it.
3. Kept for some days, then dropped.

**What a withdrawn deployment is**

1. A new final state, `withdrawn`.
2. `superseded`.

## Decision outcome

Chosen: **dropped, for ephemeral environments only** (1), and **a new state, `withdrawn`** (1), both
the user's choice.

**The teardown decision.** Removing an ephemeral environment, whether a person asks
(`environment.remove`) or it expires (`environment.expire`), is one decision of the governance
plane. It holds the environment's row and each of its applications' deployment locks, and in one
transaction:

1. it marks every deployment there that may be in force `withdrawn`, a final state beside
   `superseded` and `failed`, by a conditional update;
2. it deletes what names the environment and means nothing without it:
   - the versions in force;
   - the role bindings scoped to it;
   - the resource bindings, used or not;
   - the sign-in and people agreements scoped to it.

   The details name each one, and the schemas;
3. it keeps what the record or the history names:
   - the `deployments` rows;
   - the `workloads` principals, which the audit record names and which a new environment never
     shares, since they are keyed by the environment's id (D-81);
   - the environment's own row (D-58);
4. it deletes each `EhosDeployment` there, then the `EhosEnvironment`, each confirmed as
   `Ehos.Environments.remove/2` confirms a deletion that timed out, then sets `removed_at`.

A step that already happened is skipped, so the next pass finishes a decision interrupted after
its commit.

**The data.**

- At deploy, for an ephemeral environment only, the governance plane writes `spec.data.reclaim:
  delete` into the `EhosDeployment`. A production deployment's spec never carries it, whatever
  asks.
- When such a deployment is deleted, the operator's finalizer drops its data before releasing it:
  1. a Job, running as the schema's owner role, drops the schema with everything in it;
  2. the operator removes the schema's entry from the resource's `apps` `Database`;
  3. it sets both `DatabaseRole`s' reclaim policy to `delete` and deletes them, so CloudNativePG
     drops the roles;
  4. it deletes the roles' password Secrets in `ehos-data`, which D-55 already lets it delete under
     `ehos-role-`.
- The operator also refuses `reclaim: delete` when an `EhosEnvironment` of that name exists with
  type `production`, so a governance plane that wrote it wrongly still cannot drop production's
  data.
- Everything else keeps D-54's `retain`.

**A name comes back clean.** Creating an environment is refused as `being_removed` while an
`EhosDeployment` for that environment's name is still being deleted, as it already is while its
`EhosEnvironment` is (D-58). Once both are gone, the name has no roles, no schema and no passwords
left.

**Authority.**

- A person's removal of an ephemeral environment needs `ehos.application.deploy` on its
  application (D-98).
- Expiry is the governance plane's own decision, recorded with no person.
- Neither goes through `Ehos.Resources.unbind/2` or `Ehos.RoleBindings.unbind/2`: their own
  refusals (a used binding, the last administrator) guard decisions about one binding, and the last
  administrator is only ever bound at platform scope, which no environment names.

**Production is not torn down.** A production environment is still refused removal while anything
names it, deployments included, which [D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)
says and `Ehos.Environments.remove/2` did not check until now. Its data is never dropped (D-54).

**No environment is removed by accident.**

- **Typing the name.** A person removing any environment types its name, as a repository's
  deletion asks on GitHub:
  - the console shows a field for it;
  - `ehosctl env remove` asks for it, or takes `--confirm <name>` where nobody can type;
  - the API takes `confirm`, which must equal the name.

  A removal without it, or with another name, is refused (`confirmation_required`) and recorded.
  Expiry asks nobody: it is the date the person set or accepted.
- **A capability for production.** Removing a production environment needs
  `ehos.environment.remove_production` on the whole platform, a capability of its own that only
  `ehos.administrator` holds. `ehos.environment.manage` creates production environments and no
  longer removes them, so a platform operator can make one and cannot take one away.

### Consequences

**Good**

- An ephemeral environment can always be taken down, by a person or by its expiry, and leaves
  nothing behind but its record.
- A pull request opened again gets an empty environment, never the last one's data.
- A small server's database does not fill with schemas nobody can reach.
- Production's data is protected twice: the governance plane never asks to drop it, and the
  operator refuses if it does.

**Bad**

- Data in an ephemeral environment is gone when it expires. A developer who wanted to look at it
  later cannot. The expiry is the warning, and an extension is one command.
- The operator gains a destructive path, a Job that drops a schema.
  - It runs only for a deployment whose spec asks, in an environment that is not production, and
    only as the schema's owner role, which can drop nothing else.
  - A test holds each of those conditions.
- The teardown deletes rows several decisions made (bindings, agreements). The record keeps who made
  each, and the teardown's own entry names what went.
- A new deployment state that the console, the API and `ehosctl` must show.

**Neutral**

- `superseded` keeps its meaning: replaced by a later deployment.

### Confirmation

- Tearing down an ephemeral environment with a deployment, a role binding, an agreement and a used
  binding:
  - every in-force deployment there is `withdrawn`;
  - the rows that name it are gone;
  - the deployments, workloads and audit rows stay;
  - one event names what went.
- On the Cluster job, after teardown:
  - the schema and both roles are gone from the resource, and their Secrets from `ehos-data`;
  - an environment made again under the same name gets a new schema with nothing in it.
- A production deployment's spec never has `reclaim: delete`.
- An `EhosDeployment` with `reclaim: delete` in an environment whose object is production keeps its
  data (cluster test).
- Creating an environment is refused `being_removed` while an `EhosDeployment` of that environment's
  name is still being deleted.
- A production environment with a deployment in force is refused removal (`in_use`).
- A removal without `confirm`, or with another name, is refused `confirmation_required` and
  recorded, through the console, the API and `ehosctl`.
- A platform operator holding `ehos.environment.manage` is refused a production environment's
  removal, and an administrator is not.
- A teardown interrupted after its commit is finished by the next pass.

## Pros and cons of the options

### What happens to the data

- **Dropped, for ephemeral environments only.**
  - Good: a returning name is clean, the server does not fill, and nothing needs a second clock.
  - Bad: a destructive path in the operator, bounded as above.
- **Kept, and the name refused.**
  - Good: nothing is ever dropped.
  - Bad: CI must invent new names for every reopened pull request. The data stays until a person
    removes it, which nothing in EHOS offers, and a small server fills.
- **Kept for some days, then dropped.**
  - Good: a developer can look back.
  - Bad: a second expiry and a second process for the same end, and a returning name is still
    refused for those days.

### What a withdrawn deployment is

- **`withdrawn`.**
  - Good: the history says what happened. Step 4's promotion can tell a candidate that expired from
    one replaced by a later candidate.
  - Bad: a state every surface must show.
- **`superseded`.**
  - Good: no new state.
  - Bad: it says a later deployment replaced it, and none did.

## More information

Decided under [#468](https://github.com/EmpoweredHouse/eh-os/issues/468), Stage 8's step 1. The
research behind the context is on that issue.

Revisit if a client needs an ephemeral environment's data kept past its expiry, or when a
permanent non-production environment arrives, whose data should be kept like production's.
