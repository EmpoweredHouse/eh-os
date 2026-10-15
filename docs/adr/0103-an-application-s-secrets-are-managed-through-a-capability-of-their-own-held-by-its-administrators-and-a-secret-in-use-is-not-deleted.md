---
status: accepted
date: 2026-10-15
decision-makers: [Emil]
consulted: [D-31, D-82, D-98, D-99, D-102, "#503"]
---

# D-103 · An application's secrets are managed through a capability of their own, held by its administrators, and a secret in use is not deleted

## Context and problem statement

[D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)
decides where a secret's value lives and how it reaches a workload: in OpenBao, written only by the
governance plane, read only by the operator. It leaves to Stage 8's step 3 (#503) who may set a
value through EHOS. That is an authority question
([D-31](0031-roles-and-the-union-credential.md)).

A secret holds what an application uses to act outside the installation, such as a mail server's
password or a payment provider's live key. Whoever may set it can point production's mail at a
server of their choice, or swap a live key. That is more than deploying an image the application's
contracts already describe. Step 5 adds a deployment identity for CI, which will hold
`ehos.application.deploy`. A CI job that may deploy must not also be able to set production's
payment key.

Two more questions sit with this one:

- **Who sets a template's default.** A template ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md))
  belongs to the installation and is managed with `ehos.environment.manage`, but its defaults are
  per application: the sandbox key TaxVision's ephemeral environments get.
- **What deleting a secret does.** D-99 names the risk: deleting a secret in OpenBao removes every
  version, including one a running deployment pins
  ([FM-25](../TESTING.md#environments-and-promotion)).

## Decision drivers

1. Setting a value is no weaker than what the value protects: a deployer is not, by deploying, a
   holder of production's credentials.
2. An application's own administrators manage its secrets without asking the platform's operator,
   as they deploy it and read its logs.
3. The platform's operator runs the platform without holding applications' credentials, as D-102
   keeps them from applications' logs.
4. Nobody reads a value back ([FM-24](../TESTING.md#environments-and-promotion)); seeing which
   secrets exist and which are missing is not reading one.
5. A running deployment keeps the values it resolved (FM-25,
   [FM-29](../TESTING.md#environments-and-promotion)).

## Considered options

1. A capability of its own, `ehos.secret.manage`, held by `ehos.administrator` and
   `ehos.application_administrator`, at an application or an application in one environment.
2. `ehos.application.deploy`: whoever may deploy may set secrets.
3. `ehos.environment.manage`: whoever manages environments sets every application's secrets.

## Decision outcome

Chosen option: **1, a capability of its own**, because it is the only one that keeps a deployer,
and step 5's CI identity, apart from production's credentials (driver 1), while leaving an
application's secrets to its administrators (driver 2).

**The capability.** `ehos.secret.manage`, "Set, rotate and delete an application's secrets within
scope; never read a value", stage 8.

- It is bound at an application, for every environment, or at an application in one environment.
  At the whole platform, it holds for every application.
- `ehos.administrator` holds it, as every capability.
- `ehos.application_administrator` holds it. Bound at an application, it sets the application's
  secrets everywhere. Bound at the application in an ephemeral environment, it sets that
  environment's only.
- `ehos.platform_operator` does not hold it (driver 3), and it is not one of D-82's platform
  capabilities: holding it opens no environment or resource listing.
- No new role. A role that sets secrets without deploying can be added when someone needs one.

**A template's defaults.** A template's default for an application is set with
`ehos.secret.manage` at that application. `ehos.environment.manage` decides which templates exist
and what they bind, not the applications' credentials. A default only ever reaches an ephemeral
environment, since production has no template (D-98, FM-23).

**Listing.** The names, versions, when each was set and by whom, and whether each declared name
resolves are shown to whoever holds `ehos.secret.manage` or `ehos.application.deploy` there. A
deployer needs to see that a deployment will be refused for a missing secret before it is. Never a
value: no route returns one, to anyone (FM-24).

**Deletion.**

- A secret that an active or activating deployment resolves to, pinned or not, is refused deletion
  (`in_use`), naming the deployments.
- Once nothing uses it, deletion removes its metadata and every version in OpenBao, recorded.
- Rotation never deletes. A rotation is a new version, and OpenBao keeps 1000 per secret (D-99), so
  a pinned version outlives any rotation that happens in practice.

**What carries the value.**

- The value is in a request's body only, never in a URL or a query string. It is filtered from
  Phoenix's logs and from the audit record's details.
- `ehosctl secret set` reads it from standard input or a file, never from an argument, which
  another process could read. That is ehos-tools' to build, and it gets an issue there.

### Consequences

- Good, because a deployer, a CI identity included, cannot change what production uses to reach
  the world (driver 1).
- Good, because an application's administrators need nobody else to set its secrets, in every
  environment or in one (driver 2).
- Good, because the platform's operator, who runs EHOS and its resources, holds no application's
  credentials (driver 3).
- Good, because a running deployment never loses a value it resolved to a deletion (driver 5).
- Neutral: an installation upgraded to this release needs no new binding, since
  `ehos.application_administrator` gains the capability and whoever holds the role holds it.
- Bad, because an application administrator bound at the application can set production's
  secrets. An installation that wants a narrower holder binds the role per environment, or waits
  for a role of its own.
- Bad, because listing shows a deployer which secrets an application has, and when each changed.
  Mitigated: names and dates, never values, and the audit record shows the same to its readers.
- Neutral: a template default set by an application's administrator reaches every ephemeral
  environment of that application made from the template, whoever makes it (D-98).

### Confirmation

- Unit tests of `Ehos.Authority`:
  - `ehos.secret.manage` is held by `ehos.administrator` and `ehos.application_administrator`, and
    not by `ehos.platform_operator` or `ehos.log_reader`;
  - it is not a platform capability (D-82).
- Tests of the secrets context:
  - a person with `ehos.application.deploy` alone is refused setting a value, and is shown the list;
  - a person bound at the application in one environment is refused another environment's secret;
  - deleting a secret a deployment resolves to is refused `in_use`; once the deployment is
    withdrawn, deletion removes every version.
- FM-24: no route returns a value, to an administrator either. FM-25: a pinned workload keeps its
  version through a rotation. Both are step 3's cluster tests.
- A test that a value sent in a query string is refused, and that a body parameter is filtered
  from the logs.

## Pros and cons of the options

### A capability of its own

- Good, because the authority to set credentials is bound on purpose, apart from deploying (driver
  1).
- Good, because it fits D-31's catalogue and D-102's precedent of a capability per kind of
  sensitive act.
- Bad, because one more capability to explain, and to bind where a role does not already give it.

### `ehos.application.deploy`

- Good, because nothing new: whoever deploys an application sets what it needs.
- Bad, because step 5's CI identity, which deploys, could then set production's payment key; a
  leaked CI credential would reach every credential the application uses (driver 1).

### `ehos.environment.manage`

- Good, because environments and what they hold are managed together.
- Bad, because it holds at the whole platform: whoever runs environments would hold every
  application's credentials (drivers 2 and 3).

## More information

Decided under [#503](https://github.com/EmpoweredHouse/eh-os/issues/503), Stage 8's step 3.

Revisit when an installation needs someone who sets secrets without administering the
application: a role `ehos.secret_manager` holding `ehos.secret.manage` alone, bound per application.
