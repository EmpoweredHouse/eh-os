---
status: proposed
date: 2026-11-05
decision-makers: []
consulted: [D-31, D-47, D-81, D-98, D-100, D-103, D-105, D-112, D-114, "#1048"]
---

# D-159 · An ephemeral environment starts with the role bindings and the people agreement its template holds for its application, each set by whoever could give it

Extends [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)
(what a template gives an environment) and reads
[D-31](0031-roles-and-the-union-credential.md),
[D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md) and
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)
for a binding and an agreement given once for every ephemeral environment of an application.

## Context and problem statement

An application role is bound in one application × environment
([P-6](../TESTING.md#a1-the-nine-properties), `Ehos.RoleBindings`), and an application's reading of
the people directory is agreed for one environment, keyed by its id (D-81). An ephemeral
environment is made often: a pull request's preview comes back after eight hours without a push,
a hand-made environment lasts a day, and the only way to seed it again is to make it again
([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
Each time, it starts with no binding and no agreement. Nobody can sign in to the application until
someone who holds `ehos.role_binding.manage` binds the roles again, and the pages show no names
until a person who holds `ehos.people.manage` agrees again.
[#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048) shows the cost on a pilot application
with 19 human roles: the same people give the same bindings and the same agreement, for the same
application, every few days.

A template already holds what every environment made from it starts with: resource bindings, a
seed profile, a quota and secret defaults (D-98). Its resource bindings are copied when an
environment is made, so a later change to the template never moves what a deployment has used
(`Ehos.Environments`). It also holds each application's defaults for its secrets, which a person who manages that
application's secrets sets, not whoever manages the template
([D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)).
It holds nothing about who may use the environment.

An ephemeral environment holds no production data. Its data is seeded by the application's own
seed (D-98) on resources that serve non-production only
([D-57](0057-several-production-environments-and-resources-apart.md)), and nothing issued in it is
accepted by production (D-98, *Isolation*;
[D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
So a role bound there more widely than strictly needed exposes synthetic data, not the company's.
Two things in it are real all the same: the people directory, which holds the company's people,
and a person's sign-in, which the environment's unreviewed build receives.

## Decision drivers

1. **A binding is caused only by someone who could make it** (D-47, D-31). Neither the person nor
   the pipeline that makes the environment
   ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md))
   gains authority to bind by making it.
2. **A binding holds in one environment** (P-6). Whatever an ephemeral environment starts with
   holds nothing in production or in another environment, and is recorded there like any other
   binding ([D-39](0039-audit-record-of-platform-decisions.md)).
3. **The people directory is the company's real data**, so reading it stays a people manager's
   decision (D-81), even where everything else in the environment is synthetic.
4. **An environment made again inherits nothing it was not given by a standing decision** (D-81's
   keying by id stays).
5. **The people who test are not the people who use production.** A developer needs wide roles in
   an ephemeral environment and often none in production; a process owner needs their production
   roles to try a change.
6. **One decision, the same through the console, the API and `ehosctl`**
   ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Considered options

1. **The template holds, per application, role bindings and a people agreement**, copied to an
   ephemeral environment of that application when it is made.
2. **A new ephemeral environment copies its application's production bindings and agreement.**
3. **A binding scope of its own, "every ephemeral environment of an application"**, read live at
   each check instead of copied.
4. **Leave it by hand, and add a reset of an environment's data** so an environment is made again
   less often.

## Decision outcome

Chosen option: **"The template holds, per application, role bindings and a people agreement"**,
because it answers drivers 1 to 5 with the mechanism a template already has for resources, and the
people who test are named for testing rather than taken from production.

1. **What a template holds.** A template gets *role entries*: an application, a person and a role
   of that application. Only a role the application's contract declares for a `:human` actor is
   accepted. A platform role (`ehos.…`) is refused, and so is an agent. A template also gets
   *people agreements*: an application whose ephemeral environments made from it may read the
   people directory.
2. **Who sets them.** A role entry for an application is set or removed only by a person who holds
   `ehos.role_binding.manage` over that application or the whole platform: the scope that holds
   every environment of it. Holding `ehos.environment.manage`, which manages the rest of a
   template, is not enough. A people agreement on a template is set or removed only by a person who
   holds `ehos.people.manage` at the whole platform, as D-81's agreement is. Each change is
   recorded with the person who made it.
3. **When it holds.** When an ephemeral environment of an application is made from the template,
   EHOS binds each of the template's role entries for that application in the new environment and
   gives the agreement, in the same transaction as the environment and its resource bindings. A
   later change to the template moves nothing in an environment already made.
4. **Checked again at that moment.** An entry is skipped, and the skip recorded, when the person
   who set it no longer holds the authority that set it, or when the person it binds is disabled
   ([D-114](0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)).
   Nobody gains through the template what they could not give at that moment (D-47).
5. **Before the first deployment.** A binding made from a template may name a role that the
   environment has no version in force for yet. It is kept and grants nothing until a version in
   force has the role, as a binding whose role a later version drops is kept and listed as gone
   today (`Ehos.RoleBindings`). The console and `ehosctl` list it as waiting for its role, not as
   gone. A person binding by hand is still refused `not_in_force`.
6. **Ordinary bindings afterwards.** What the template gave is a binding and an agreement of the
   environment like any other: listed, withdrawn one by one, and removed with the environment
   (D-100). The audit record names the template and the person who set each entry.
7. **Not taken.** A person who makes an environment can make it without the template's bindings
   and agreement: a field of the create request in the API, a checkbox in the console, and
   `ehosctl env create --no-role-bindings`. Taking them is the default.
8. **Only the environment's own application.** An entry for another application gives nothing in
   the environment. An ephemeral environment of no application
   ([D-133](0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md))
   gets no role entries.

### Consequences

- Good, because a developer or a process owner signs in to a new preview with the roles set once,
  and its pages show names, with no administrator in the loop each time.
- Good, because every binding still traces to a person who could make it, checked when it is made,
  and the audit record says which template and which person.
- Good, because the people who test are named for testing: a developer can hold wide roles in
  previews and none in production.
- Bad, because a person set on a template has the role in every ephemeral environment of that
  application made while the entry stands, more than they may need at a time. Accepted: the data is
  synthetic, the binding holds nothing in production, and the entry can be removed in one place.
- Bad, because the unreviewed build of a preview receives the sign-in of everyone a template
  binds. Accepted: the credential is for `<application>/<environment>` and production refuses it
  (D-98, *Isolation*), and a grant made through it under
  [D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)
  holds in that environment only.
- Bad, because a binding may now exist before its role does, which the role-binding pages and
  `ehosctl` must show apart from a gone role.
- Neutral: a template keeps rows per application although it belongs to none, as it already does
  for secret defaults (D-103), so its page grows a section per application.
- Neutral: resetting an environment's data without making it again, the other direction in #1048,
  is not decided here and stays open.

### Confirmation

Tests to write under P-6 in [TESTING.md](../TESTING.md#a1-the-nine-properties):

- An ephemeral environment made from a template holds the template's role entries for its
  application as bindings, and none of another application's; a production environment and a
  second ephemeral environment hold none of them (`test/ehos/role_bindings_test.exs`).
- A role entry is refused to a person who holds `ehos.environment.manage` but not
  `ehos.role_binding.manage` over the application, and a platform role is refused in an entry.
- An entry whose setter lost the authority, or whose person is disabled, is skipped when the
  environment is made, and the skip is in the audit record.
- An environment made with the opt-out holds no binding and no agreement from the template.
- A people agreement on a template is refused to a person without `ehos.people.manage` at the
  whole platform; an environment made again under a removed one's name gets the agreement only
  from the template, never from the removed environment.

## Pros and cons of the options

### The template holds, per application, role bindings and a people agreement

- Good, because a template already says what an ephemeral environment starts with, and copying at
  creation is how its resources work.
- Good, because the authority behind each entry is checked when it is set and again when it holds.
- Good, because a template already keeps per-application rows set by an application's own
  administrators: its secret defaults (D-103).

### A new ephemeral environment copies its application's production bindings and agreement

- Good, because nothing new has to be set: who uses production can try a change.
- Bad, because the people who test are not those who use production (driver 5): a developer needs
  roles there that production never gives them.
- Bad, because making an environment, by a person or a pipeline that holds no binding authority,
  would cause bindings (driver 1), unless a standing decision behind it is added, which is then
  this option with production as its list.
- Bad, because an installation may have several production environments
  ([D-57](0057-several-production-environments-and-resources-apart.md)), so one would have to be
  named anyway.

### A binding scope of its own, "every ephemeral environment of an application"

- Good, because nothing is copied: one binding holds in every preview, and removing it takes
  effect everywhere at once.
- Bad, because it is a binding wider than one environment, which P-6 rules out for an application
  role, and every check would have to read it.
- Bad, because an environment's bindings would no longer be its own rows, so the audit record and
  the environment's pages would show authority the environment does not hold itself.

### Leave it by hand, and add a reset of an environment's data

- Good, because no rule about authority changes.
- Bad, because a pull request's preview is still made again after eight hours, and a process owner
  still waits for an administrator each time.

## More information

Decided under [#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048), from a discussion with
the user on 5 November 2026, who chose the template over copying production and limited it to the
roles of the application's contract.

Revisit if an application needs groups of people rather than named people on a template, or if
a production environment's bindings turn out to be the list most applications want.
