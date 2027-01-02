# The things with a lifecycle

<!-- generated: concept lifecycles -->

**Maturity:** [Built](../../evidence/stage-5.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md), [D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md), [D-67](../../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md), [D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)

**Known gaps:** [G-17](../../ADR.md#g-17), [G-20](../../ADR.md#g-20)

<!-- /generated -->

Four things pass through states that the rest of EHOS relies on: a contract version, a deployment
with the promotion that takes it to production, an environment, and a role binding. Each area page
describes its own; this page puts them side by side, says what they share, and says where what runs
differs from the target.

## What they share

- **Decided, then made.** Every move is made by the governance plane in its database. One that a
  person or EHOS decides is recorded with its decision, in one transaction. One that follows from
  the cluster is the operator's report, read back by the governance plane and kept on the row, never
  assumed: a deployment is active once the operator says its workload is available
  ([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)).
- **One move at a time.** A move is made only from the state it leaves, so two pods of the
  governance plane cannot both make it, and changes to role bindings are made one after another
  ([D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
- **What the record names is kept.** Deployments, promotions, versions of an application manifest
  and removed environments keep their rows, so the audit record never names something that is gone
  ([D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)). Role bindings,
  sign-in agreements, resource bindings and secrets are deleted when they end; the decision to end
  them stays in the record. A withdrawn people agreement keeps its row, marked, until its
  environment is removed ([#1361](https://github.com/EmpoweredHouse/eh-os/issues/1361)).

## A contract version

The target: a version is drafted, checked, tried in an ephemeral environment, approved by the
process owner after they have watched it run, put in force, and later superseded or withdrawn. A
superseded version is never deleted, because it is what tells behaviour that was agreed at the time
apart from drift.

What runs: EHOS knows a contract only through the application manifest generated from it. Every
version submitted is kept, named by its digest, and one is in force for each application in each
environment, put there only by a deployment, but for a version a person put there by hand before
D-154, which stays until the next deployment
([the application manifest](../agreement/application-manifest.md)). Inside the application, every
event carries the contract version that recorded it, and older events are read through the contract's
upcasts, so history stays readable after the contract changes
([a contract's versions](../agreement/contract-version.md)). Nothing records that the process owner
approved a version ([G-17](../../ADR.md#g-17)): what they approve is the promotion of a deployment.

## A deployment, and its promotion

A deployment is **pending** when it is decided, **activating** once its object is in the cluster and
**active** once its workload is available; the one it replaces is then **superseded**. It is
**failed** when the cluster refuses its object or the operator marks its rollout stalled, and the
last workload that was available keeps serving, if there is one
([D-67](../../adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)).
It is **withdrawn** when its ephemeral environment is taken down. Failed, superseded and withdrawn
are final ([a deployment and its lifecycle](../operation/deployment-lifecycle.md)).

A deployment that is active in an ephemeral environment of its application is a candidate. Its
promotion is **requested** by a person who may deploy, then **approved** by the process owner,
**refused**, or **withdrawn**: by its requester or anyone who may deploy there, by a newer request,
or by EHOS when the candidate stops running. An approval decides a deployment to production with the
same digest and manifest, which then passes through the same states
([promotion](../operation/promotion.md),
[D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
Rolling back is promoting a candidate built from the earlier version.

## An environment

Production is made once and never expires. It is removed only by someone who may remove production,
and only when nothing uses it any more: no role binding, version in force, resource binding,
secret, running deployment or waiting promotion.

An ephemeral environment belongs to one application and lives a limited time, which whoever may
deploy the application can extend. When the time runs out, or someone who may deploy it removes it,
it is taken down whole: its deployments are withdrawn, its role bindings, sign-in and people
agreements and secrets deleted, and its cluster objects, its secrets' values and its data removed
with it ([ephemeral environments](../operation/ephemeral-environments.md),
[D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).

Either kind is current or removed. A removed one keeps its row, and its name is free again once
nothing in the cluster still names it
([D-58](../../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)). Whether its
namespace is ready is the operator's report, shown but never stored
([environments](../operation/environments.md)).

## A role binding

A role binding exists or it does not. Someone who may manage role bindings, and holds what the role
grants where it is a platform role, makes it; removing it deletes it ([roles, capabilities and role
bindings](../authority/roles-and-capabilities.md)). A person can also get one through an application
whose role may grant others
([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)),
and an ephemeral environment gets the ones its environment template holds
([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)).

A role binding of `ehos.data_reader` or `ehos.data_writer` at a production environment has an end
and a reason. It grants nothing past its end, and the governance plane then removes it, within about
a minute while it runs
([D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md),
[`Ehos.RoleBindings.Expirer`](../../../lib/ehos/role_bindings/expirer.ex)).

What it grants is
worked out again at each decision:

- EHOS's own console and API decide at each call, so a removed role binding stops there at once,
  though a log tail already open runs up to fifteen seconds more.
- An application decides from the credential its caller carries, which lasts ten minutes and whose
  renewal is decided again. A removed role binding is honoured there until then
  ([credentials and keys](../authority/credentials-and-keys.md)).
- A role binding whose role the version in force no longer declares stays, and grants nothing; an
  agent's grants nothing beyond what its owner holds at that moment; a disabled person's grant
  nothing, and are given back when the person is enabled.

A sign-in agreement and a people agreement last until withdrawn, and a withdrawal takes effect at
the next credential, renewal or read ([signing in to an
application](../authority/application-sign-in.md), [the people
directory](../authority/people-directory.md)).

## What stays interim

[D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)
names four departures from the target:

- **A contract version has no lifecycle of its own.** An approval is of a deployment's digest and
  authority, not of a contract version, so G-17 stays open.
- **A deployment is tried, not verified.** The target adds two states before activating,
  **verifying** and **verified**, in which a candidate is booted in a throwaway environment and
  checked against what its manifest declares ([D-16](../../ADR.md#d-16)). Until that exists,
  promotion trusts the trial.
- **A rollback takes the full path**: a candidate built from the earlier version, tried and
  promoted like any other. Promoting again a version that was in force before, without a new trial,
  is left to a later record.
- **The collision check at promotion covers what exists**: names, addresses, cluster objects,
  resource bindings, authority and secrets, not a reader left on a version no longer produced, which
  needs the dependency graph ([dependencies and
  collisions](../system/dependencies-and-collisions.md)).

## Where what runs falls short

- **Nothing revokes a credential.** A removed role binding is honoured by an application until the
  credentials already issued expire, and a workload's own grants in another application have no
  lifecycle at all yet ([G-20](../../ADR.md#g-20)).
- **A removal can race some decisions.** Signing in, requesting, approving, refusing and
  withdrawing a promotion, deploying, setting and deleting a secret and issuing a credential wait
  for a role binding being removed at the same instant, and then see it
  ([the test](../../../test/ehos/binding_lock_test.exs)). Submitting a manifest, changing
  environments, templates and resources, the agreements and
  claiming a GitHub account do not yet, and an environment's teardown removes its bindings without
  the lock ([#638](https://github.com/EmpoweredHouse/eh-os/issues/638)).
- **An environment's object is not checked against its row** when the governance plane starts
  ([#68](https://github.com/EmpoweredHouse/eh-os/issues/68)).

Part of [Across the areas](../cross-cutting.md).
