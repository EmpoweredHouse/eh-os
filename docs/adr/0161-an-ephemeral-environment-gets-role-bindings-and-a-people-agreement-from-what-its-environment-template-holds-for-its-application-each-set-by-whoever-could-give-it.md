---
status: accepted
date: 2026-11-05
decision-makers: [Emil]
consulted: [D-31, D-32, D-39, D-47, D-57, D-58, D-70, D-81, D-87, D-98, D-100, D-103, D-110, D-112, D-114, D-121, D-135, D-140, D-156, "#1048"]
---

# D-161 · An ephemeral environment gets role bindings and a people agreement from what its environment template holds for its application, each set by whoever could give it

*Extended by [D-259](0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md) (accepted, 23 December 2026, not built yet):* the people agreement a template holds has the same two parts.

*Extended by [D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md) (accepted, 18 November 2026):* an environment template also holds service entries, set by the service's side and, where the service names hosts outside, the application's side, each checked again at use.

Extends [D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)
(what a template gives an environment). Amends
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md),
whose agreement a people manager gives to a request already made: here they may give it in advance,
on a template, for requests to come. Amends
[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md):
a role binding made from a template is no rule to grant by. Both are accepted and are not
rewritten.

*Amended by [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md) (accepted, 17 November 2026):* the Confirmation's test of an ephemeral environment made with `--no-role-bindings` stays in `test/cluster/template_entries_test.exs`, in the core; its other two cases moved to `test/cluster/template_entries_full_test.exs`, in the full run.

## Context and problem statement

An application role is bound in one application × environment
([P-6](../TESTING.md#a1-the-nine-properties), `Ehos.RoleBindings`), and an application's reading of
the people directory is agreed for one environment, keyed by its id (D-81). An ephemeral
environment is made often: a pull request's preview comes back after eight hours without a push
([D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)),
a hand-made environment lasts a day, and the only way to reset its data is to make it again
([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
Each time, it starts with no role binding and no agreement. Nobody can sign in to the application
until someone who holds `ehos.role_binding.manage` binds the roles again, and the pages show no
names until a person who holds `ehos.people.manage` agrees again.
[#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048) shows the cost on a pilot application
with 19 human roles: the same people give the same role bindings and the same agreement, for the
same application, every few days.

A template already holds what every environment made from it starts with: resource bindings, a
seed profile, a quota and secret defaults (D-98). Its resource bindings are copied when an
environment is made, so a later change to the template never moves what a deployment has used
(`Ehos.Environments`). It also holds each application's defaults for its secrets, which a person
who manages that application's secrets sets, not whoever manages the template
([D-103](0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)).
It holds nothing about who may use the environment.

What an ephemeral environment holds is mostly not the company's: its data is seeded by the
application's own seed (D-98) on resources that serve non-production only
([D-57](0057-several-production-environments-and-resources-apart.md)), and a credential EHOS issues
there is refused by production (D-98, *Isolation*). That is why a wider role binding there costs
less than in production. It is not all synthetic, though:

- the people directory holds the company's people;
- a person's sign-in reaches the environment's build, which nobody reviewed when a pipeline
  deployed it ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md));
- the build chooses the outside hosts it reaches
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  so what it reads can leave the installation;
- a grant through the application (D-112) registers a person in the whole installation and mails
  them, beyond the one environment its role binding is in.

## Decision drivers

1. **A role binding is caused only by someone who could make it** (D-31,
   [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), checked under D-47's
   lock. Neither the person nor the pipeline that makes the environment gains authority to bind by
   making it.
2. **A role binding holds in one environment** (P-6). Whatever an ephemeral environment starts with
   holds nothing in production or in another environment, and is recorded there like any other
   ([D-39](0039-audit-record-of-platform-decisions.md)).
3. **The people directory is the company's real data**, so reading it stays a people manager's
   decision (D-81), and an unreviewed build does not get it without one.
4. **An unreviewed build gains no authority over people** beyond its environment: no grant through
   it registers or mails anyone on a role binding nobody gave for that environment.
5. **An environment made again inherits nothing it was not given by a standing decision** (D-81's
   keying by id stays).
6. **The people who test are not the people who use production.** A developer needs wide roles in
   an ephemeral environment and often none in production; a process owner needs their production
   roles to try a change.
7. **One decision, the same through the console, the API and `ehosctl`**
   ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Considered options

1. **The template holds, per application, role entries and a people agreement**, which an ephemeral
   environment of that application gets when a version is first in force there.
2. **A new ephemeral environment copies its application's production role bindings and
   agreement.**
3. **A binding scope of its own, "every ephemeral environment of an application"**, read live at
   each check instead of copied.
4. **Leave it by hand, and add a reset of an environment's data** so an environment is made again
   less often.

## Decision outcome

Chosen option: **"The template holds, per application, role entries and a people agreement"**,
because it answers the drivers with the mechanism a template already has for resources and
secret defaults, and the people who test are named for testing rather than taken from production.

1. **What a template holds.** A template gets *role entries*: an application, a person and a role
   in that application's namespace (`<application>.…`). A platform role (`ehos.…`) is refused, and
   so is an agent. A template also gets a *standing people agreement*: an application whose
   ephemeral environments made from it may read the people directory while a person's deployment
   runs there (rule 6). A template holds at most 200 role entries per application; one past it is
   refused `too_many_entries`.
2. **Who sets them.** A role entry for an application is set or removed only by a person who holds
   `ehos.role_binding.manage` over that application or the whole platform: the scope that holds
   every environment of it. Holding `ehos.environment.manage`, which manages the rest of a
   template, is not enough. A standing people agreement is set or withdrawn only by a person who
   holds `ehos.people.manage` at the whole platform, as D-81's agreement is. Each is set and removed
   through the console, the API and `ehosctl`, and each change is recorded with the person who made
   it.
3. **When the role bindings are made.** A role binding needs a version in force to mean anything
   ([D-32](0032-application-manifest.md)). So when a version is first put in force in an ephemeral
   environment of the application, EHOS makes the template's role entries for that application into
   role bindings there, as the template stands at that moment. It does so in a transaction of its
   own, which takes D-47's lock before it reads anything its decision rests on, and calls nothing
   outside the database. A role the version in force does not declare is skipped and the skip
   recorded; the binding rule of D-32 is unchanged. The checks of rule 4 read each setter's
   authority and the people's state once for all entries, and the rows are written in one
   statement. Only the first version in force does this: a role skipped then, or a person who joins
   later, is bound there by hand.
4. **Checked again at that moment.** An entry is skipped, and the skip recorded, when the person who
   set it no longer holds the authority that set it, when the person it binds is disabled
   ([D-114](0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)),
   or when that person has not joined yet. A template's role binding makes no sign-in link and ends
   none, so D-47's rule on links is untouched. Nobody gains through the template what they could not
   give at that moment.
5. **No rule to grant by** (amends D-112). A grant through the application rests on a role binding
   of the granting person. A role binding made from a template carries the template as its origin,
   on its row, and does not count for a grant: the grant is refused `beyond_rule` as if the role
   binding were not there. A person who must grant in an ephemeral environment is bound there by
   hand, by someone who decides for that environment; binding by hand a role that a template's role
   binding already holds there clears its origin, and that is recorded.
6. **The people agreement** (amends D-81). When a version that declares `needs.people` is put in
   force in an ephemeral environment of the application by a person, not through its deployment
   identity, EHOS gives the agreement for that environment as if the people manager had agreed to
   the request, recorded with their name and the template's. It does so under D-47's lock, and
   checks again that the person who set it still holds `ehos.people.manage` at the whole platform; if
   not, it is not given. Nor is it given in an environment where any people agreement for that application was
   withdrawn, whether it came from the template or a people manager gave it by hand: EHOS reads
   that from D-81's record of withdrawals, under the same lock, so a withdrawal holds for every
   later deployment. An agreement given this way carries
   the template as its origin, and permits a read only while the deployment in force was made by a
   person, not by a pipeline: reads through it are refused while a deployment made by a pipeline
   ([D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md))
   is in force there, whoever made the environment. Otherwise reads stay gated as D-81 says: only while
   the deployment in force asks. The test is the deployment's, since the person who made an
   environment says nothing about the build that runs in it.
7. **Ordinary afterwards.** Apart from rules 5 and 6, what the template gave is a role binding or an
   agreement of the environment like any other: listed, withdrawn one by one, and removed with the environment
   (D-100). The audit record names the template and the person who set each entry. A later change
   to the template moves nothing in an environment that already has them.
8. **Not taken.** A person who makes an environment can make it without the template's role entries
   and agreement, wherever an environment is made: a field of the create request in the API, a
   checkbox in the console where it makes one, and `--no-role-bindings` on each `ehosctl` command
   that makes one (`env create`, and `deploy` with `--create-env`). The one choice leaves out both:
   the role bindings and the people agreement, despite the flag's name. The choice is kept on the
   environment when it is made: an environment made without them never gets the template's role
   bindings or people agreement, however a deployment is made there (through the console, the API
   or `ehosctl`, by a person or a pipeline). Taking them is the default.
9. **A template that holds them is not removed.** Like secret defaults, role entries and a standing
   agreement keep a template from removal until whoever may remove them does.

### Consequences

- Good, because a developer or a process owner signs in to a new preview with the roles set once,
  and an environment a person made shows names, with no administrator in the loop each time.
- Good, because every role binding still traces to a person who could make it, checked under D-47's
  lock when it is made, and the audit record says which template and which person.
- Good, because the people who test are named for testing: a developer can hold wide roles in
  previews and none in production.
- Bad, because a person on a template has the role in every ephemeral environment of that
  application while the entry stands, more than they may need at a time. Removing the entry stops it
  reaching new environments, not those that have it: a preview extended on each push keeps it until
  it is withdrawn there or the preview ends. Accepted: the role binding holds nothing in production.
- Bad, because a preview's unreviewed build receives the sign-in of everyone a template binds. The
  credential is for `<application>/<environment>` and production refuses it (D-98, *Isolation*), and
  rule 5 keeps it from granting; but what the person sees and types there reaches that build, and
  the build may send it to a host it names (D-135).
- Bad, because the workload of a deployment made by a pipeline never reads people through the template's agreement, so
  a preview's pages show no names until a people manager agrees for that preview. Accepted: that
  build is the one nobody reviewed, and the directory is real.
- Bad, because a person who deploys a build by hand, the one a pull request built among them
  (D-156), lets it read the directory under the template's agreement. The person chose that build,
  and the deployment names them.
- Bad, because a grant through the application in an ephemeral environment needs a role binding
  made by hand there, and a role a later version adds, or a person who joins later, is bound by hand
  too.
- Neutral: a template keeps rows per application although it belongs to none, as it already does
  for secret defaults (D-103).
- Neutral: an environment made again also loses its pages' agreements between applications
  ([D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md))
  and its mail agreement
  ([D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)),
  and resetting an environment's data without making it again, the other direction in #1048, is not
  decided here. Both stay open.

### Confirmation

Tests to write under P-6 in [TESTING.md](../TESTING.md#a1-the-nine-properties):

- When a version is first in force in an ephemeral environment made from a template, the
  environment holds the template's role entries for its application as role bindings, and none of
  another application's entries; a production environment holds none of them, and neither does an
  ephemeral environment made with the opt-out (`test/ehos/role_bindings_test.exs`).
- A role the version in force does not declare is skipped and the skip recorded.
- A role entry is refused to a person who holds `ehos.environment.manage` but not
  `ehos.role_binding.manage` over the application, and a platform role is refused in an entry.
- An entry whose setter lost the authority, or whose person is disabled or has not joined, is
  skipped, and the skip is in the audit record; an unbinding of the setter's authority that races
  the making of the role bindings is either seen by it or waits for it, never neither.
- A grant through the application is refused `beyond_rule` when the granting person's rule rests on a
  role binding made from a template.
- A version put in force by a person gets the agreement from the template, not before and not when
  the setter lost `ehos.people.manage`; a read is refused while the deployment in force was made
  by a pipeline, also in an environment a person made, and passes again once a
  person's deployment is in force.
- After a people manager withdraws a people agreement in an environment, whether it came from the
  template or was given by hand, a later deployment by a person that asks to read people does not
  give the template's again, and a withdrawal racing that deployment is either seen by it or waits
  for it.
- A template with role entries or a standing agreement is refused removal, and a template past 200
  role entries for an application is refused `too_many_entries`.
- A standing agreement is refused to a person without `ehos.people.manage` at the whole platform.
- A later change to the template moves no role binding or agreement already given.
- A person who runs `ehosctl deploy --create-env --no-role-bindings` with a version that asks to read
  people gets an environment with no role binding and no people agreement from the template; the
  same person and version without the flag get both.
- An environment made with `ehosctl env create --no-role-bindings`, then deployed to by a person,
  separately and more than once, with a version that asks to read people, gets neither.

## Pros and cons of the options

### The template holds, per application, role entries and a people agreement

- Good, because a template already says what an ephemeral environment starts with, and per
  application through secret defaults set by the application's own administrators (D-103).
- Good, because the authority behind each entry is checked when it is set and again, under D-47's
  lock, when it holds.
- Bad, because, like option 3, one standing decision reaches many previews; it differs from option 3
  in that what it reaches is rows of each environment, checked when made.

### A new ephemeral environment copies its application's production role bindings and agreement

- Good, because nothing new has to be set: who uses production can try a change.
- Bad, because the people who test are not those who use production (driver 6): a developer needs
  roles there that production never gives them.
- Bad, because making an environment, by a person or a pipeline that holds no binding authority,
  would cause role bindings (driver 1), unless a standing decision behind it is added, which is then
  this option with production as its list.
- Bad, because an installation may have several production environments (D-57), so one would have
  to be named anyway.

### A binding scope of its own, "every ephemeral environment of an application"

- Good, because nothing is copied: one role binding holds in every preview, and removing it takes
  effect everywhere at once, which option 1 does not do.
- Bad, because each check of authority in an ephemeral environment would read a second scope, and
  P-6's tests hold that an application role is bound in one environment; both would change.
- Bad, because an environment's role bindings would no longer be its own rows, so its pages and the
  audit record would show authority the environment does not hold itself, and a skip for a setter
  who lost authority would have to happen at every check.

### Leave it by hand, and add a reset of an environment's data

- Good, because no rule about authority changes.
- Bad, because a pull request's preview is still made again after eight hours, and a process owner
  still waits for an administrator each time.

## More information

Decided under [#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048), from a discussion with
the user on 5 November 2026, who chose the template over copying production and limited it to the
roles of the application's contract. The two reviews of this record asked for rules 4 to 6: a
template's role binding is no rule to grant by, and the workload of a deployment made
by a pipeline reads no people under a template's agreement.

Revisit if an application needs groups of people rather than named people on a template, if a
pipeline's preview needs names on its pages, or if a production environment's role bindings turn
out to be the list most applications want.
