# Roles, capabilities and role bindings

<!-- generated: concept roles-and-capabilities -->

**Maturity:** [Built](../../evidence/stage-4.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-10](../../ADR.md#d-10), [D-15](../../ADR.md#d-15), [D-31](../../adr/0031-roles-and-the-union-credential.md), [D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md), [D-82](../../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md), [D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-119](../../adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md), [D-128](../../adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md), [D-131](../../adr/0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md), [D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md), [D-267](../../adr/0267-a-person-changes-at-most-100-roles-a-day-through-one-application-and-the-platform-s-administrators-are-mailed-when-many-change.md)

<!-- /generated -->

What a principal may do is never a property of the principal. It is a **grant**: a capability given
through a role binding, for one application in one environment, or for a platform capability at a
wider scope
([D-31](../../adr/0031-roles-and-the-union-credential.md)). Nobody in EHOS writes a permission by hand. An application declares what can be
granted, and people decide who holds it ([D-10](../../ADR.md#d-10)): a version that changes what
can be granted is put in force in an environment only by someone who may register the application
there (`Ehos.Applications`, `Ehos.Deployments`).

## Capabilities

A **capability** is the permission to call one command, query or recording of one application,
named after it: `sales.win_opportunity` for the command `win_opportunity` of `sales`
([D-15](../../ADR.md#d-15), [D-73](../../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). It is derived from the contract when the application manifest is
generated, never typed separately, and an application declares capabilities only in its own name.
EHOS checks the names in a manifest it is given; that each one stands for a declaration of the
contract rests on the generator that wrote the manifest.

A **platform capability** is a permission over EHOS itself, named `ehos.<name>`: registering and
deploying applications, managing environments, removing a production one, managing resources,
secrets and role bindings, reading or managing people, approving a promotion, reading logs and the
audit record. EHOS declares these in its own code,
versioned with it, since EHOS has no contract of its own.

## Roles

A **role** is a named set of capabilities. An application's roles come from its application
manifest, beside its capabilities, so they change only with a new version of the manifest. Nobody
authors a role in the console.

EHOS declares its own platform roles the same way. Each is a set of platform capabilities meant for
one kind of work, such as administering one application, running the platform, reading one
application's logs ([D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)), reading the people directory, or approving promotions as an
application's **process owner** ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)), or registering an application's authority without administering
it, which a process owner also needs for a promotion that changes the authority in force
([D-119](../../adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)). The administrator of the whole platform holds
every platform capability. Setting an application's secrets is a capability of its own, held by
its administrators and not by the platform operator role ([D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)). Whoever may deploy to an
environment still reaches its secrets' values, by deploying a workload that is given them; the
platform operator role, bound at the whole platform, may deploy to every ephemeral environment, and
production is reached only by a promotion that its process owner, or the platform's administrator,
approves ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). The list of roles and what each holds is
in the code and the console, not here.

## Role bindings

A **role binding** joins a principal, a role and a scope:

- an **application role** is bound in one application, in one environment, so holding it in a
  non-production environment gives nothing in production;
- a **platform role** is bound at the whole platform, at one application, or at one application in
  one environment. Some are held to one scope (`Ehos.Authority`): `ehos.people_reader` and
  `ehos.member` to the whole platform, and `ehos.data_writer` to one application in one environment.

A role binding to the whole platform holds everywhere, one to an application holds in each of its
environments, and one to an environment holds only there. `ehos.data.read` and `ehos.data.write` in a production environment hold only from a role binding
of `ehos.data_reader` or `ehos.data_writer` at that environment, which ends on its own and is given
for a reason ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md),
[D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md);
[reaching an application's data](../operation/data-sessions.md)). Such a role binding is made with an end and a reason and grants
nothing past its end (`Ehos.Authority.unended/0`, `allowed_by_name?/3`); one made before had the
installation's default end set at the upgrade; one past its end is removed within a minute
(`Ehos.RoleBindings.Expirer`); and the console and `ehosctl` show its end and reason and extend it
by binding it again (`EhosWeb.BindingsLive`, `Ehos.RoleBindings`). A role the version in force no longer
declares grants nothing; its role binding stays, is shown as such, and grants again if a later
version declares the role again.

An environment template can hold **role entries** for an application: a person and a role. When a
version is first in force in an ephemeral environment made from it, EHOS makes them into role
bindings there, unless the person who made the environment opted out. It checks again, under the
same lock as any role binding, that whoever set each entry still manages role bindings of the
application, and skips an entry otherwise, or when its person is disabled or has not joined, or
its role is not in that version. Such a role binding gives no rule to grant roles through
the application ([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)). What runs makes the role bindings, each with the environment template as its origin ([#1332](https://github.com/EmpoweredHouse/eh-os/issues/1332)), and refuses a grant that rests on one alone ([#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359)). A person who manages role bindings there and binds the same role by hand clears its origin, and the audit record names the template.

What a principal holds in one application and environment is the **union** of every capability of
every role bound to it there, worked out when a credential is issued, never chosen per call
([credentials and keys](credentials-and-keys.md)). Who may see the platform's environments and
resources at all follows from holding one of the platform capabilities that register or deploy an
application, approve a promotion or run the platform
([D-82](../../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)).
Who may open the console at all follows from `ehos.console.use`, which `ehos.member` holds alone,
an invitation binds, and every other EHOS capability implies
([D-131](../../adr/0131-opening-the-console-is-a-capability-bound-to-everyone-invited-into-the-installation-and-to-no-one-a-process-brought-in-through-an-application.md)).

## Who may bind

Binding or removing a role needs `ehos.role_binding.manage` over a scope that contains the role
binding. For a platform role, the person binding it must also hold, in that scope, every capability
the role grants, so nobody hands out what they do not hold. An application's roles are bound by
whoever manages role bindings in that application: its administrator may bind any of its roles, in
any of its environments, to anyone, themselves included. Each decision, refused or allowed, is
recorded.

Two limits hold whoever binds:

- an agent is never bound beyond its owner ([who can act](principals.md));
- a workload principal and a deployment identity are bound no role at all.

Removing a role binding needs only `ehos.role_binding.manage` over its scope. The one role binding
that cannot be removed is the last one that makes a person administrator of the whole platform.

A person may also bind a role without managing role bindings, through their application, when a
rule in its contract lets a role they hold there grant it
([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)): an accountant gives a client's
representative the client role from the application's page. A role binding made
from an environment template does not count for this ([#1359](https://github.com/EmpoweredHouse/eh-os/issues/1359)). The rule is approved with the manifest
it is in, as any change of authority is. EHOS checks each grant on the person's own credential,
presented by the application's workload ([credentials](credentials-and-keys.md)), so the person
decides and the application alone grants nothing; only roles the rule names, of that application,
in that environment, and the same rule takes them away again. One person changes a bounded number of
roles this way in a day, and the platform's administrators are told when many change
([D-267](../../adr/0267-a-person-changes-at-most-100-roles-a-day-through-one-application-and-the-platform-s-administrators-are-mailed-when-many-change.md)), since EHOS cannot tell the person's own change from one that a
compromised application makes in their name. The person granted is invited by
mail only, since a sign-in link must never pass through the application, and an installation that
sends no mail refuses the grant. A binding made this way keeps the rule and the application it
came through, and is shown so wherever bindings are listed; it is never made from the terminal,
which only shows it ([#798](https://github.com/EmpoweredHouse/eh-os/issues/798)). Scope values on
such a grant wait for D-40.

Approving a promotion is separate from deploying it, and an agent never does it
([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
An installation can turn on [four eyes](../operation/promotion.md#four-eyes). Then the person who
deployed the candidate, or who asked for the promotion, cannot approve it. It is off in a new
installation
([D-128](../../adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).

## Where the detail is

- The platform roles and capabilities: `Ehos.Authority`, and the console's role pages.
- The manifest's roles and capabilities: [manifest.md](../../manifest.md).

Part of [Authority](../authority.md).
