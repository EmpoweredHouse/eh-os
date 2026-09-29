---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [ehos-knowledge environments/production-staging-ephemeral.md]
---

# D-57 · An installation may have several production environments, and a data resource serves production environments or non-production ones, never both

Amends [D-08](../ADR.md#d-08), which is accepted. D-08 keeps its text; a note on it points here.

## Context and problem statement

D-08 says one installation serves one company, with "one hard production plus environments created
on demand", and that production's data services run apart from non-production's: "Two instances,
not one and not N". Its reason is resources, not access. Non-production environments are created by
a developer or CI with one command and no review, and a migration or a bulk import there must not
compete with the company's real work for the same machine.

On 29 September 2026 the user said a company can need two production environments, one per region.
Read literally, D-08 allows neither the second production nor a second production instance.
[D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) also needs D-08's line drawn as
something the register of resources can check, since one application may now have an instance of
its own.

## Decision drivers

1. D-08's reason stands: nothing created without review competes with production for a machine.
2. One company, one installation, one console, no tenants (D-08). A region is not a tenant.
3. The line between production and the rest is enforced by a refusal, not by a naming convention.

## Considered options

1. **Several production environments in one installation**, and D-08's two instances turned into a
   rule: a resource serves production or non-production, never both.
2. **One production environment spanning regions**, whose workloads run in several places.
3. **One installation per region.**

## Decision outcome

Chosen option: **"Several production environments in one installation"**, because it keeps one
console and one record for one company, and states D-08's reason as the rule that enforces it.

- An environment of type `production` may exist more than once, for example `production-eu` and
  `production-us`. Each is a production environment in every respect: never expires, its own
  bindings of roles ([D-31](0031-roles-and-the-union-credential.md)) and its own credentials'
  audience (`<application>/<environment>`, [D-33](0033-credential-format-and-keys.md)).
- **Resources are apart by rule.** A data resource is registered as serving production environments
  or non-production ones, and never changes ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)).
  A binding across that line is refused and recorded. How many instances there are is the
  installation's choice: one production instance for both regions, one each, or one more for a
  single application.
- **In Stage 5 every environment is in the one cluster the installation runs on.** A region is
  usually a cluster of its own. An environment in another cluster needs an operator there,
  resources reachable there, and an address EHOS can give there. That is a gap,
  [G-22](../ADR.md#g-22), not part of this decision.
- **Promotion (Stage 8) targets one production environment.** Promoting the same digest to two
  regions is two promotions, each approved. Stage 8's record decides whether one approval may cover
  several.

### Consequences

- Good, because a company with two regions has two production environments in one console, one
  audit record and one set of people.
- Good, because D-08's reason is now checked on every binding, whatever the number of instances.
- Bad, because "production" is no longer one thing. A screen or a check that said "the production
  environment" says which one.
- Bad, because the rule rests on each resource's class being registered correctly. It is set once,
  recorded, and never changed.
- Neutral: environments in more than one cluster are open (G-22). Until that gap closes, two
  regions are two production environments in one cluster.

### Confirmation

- Creating a second environment of type `production` succeeds and is recorded.
- Binding a production environment to a non-production resource, and the reverse, is refused and
  recorded (a unit test in `test/ehos`, and D-54's cluster test).

## Pros and cons of the options

### Several production environments in one installation

- Good, because it is one installation per company, as D-08 wants.
- Bad, because everything that assumed one production says which.

### One production environment spanning regions

- Good, because "production" stays one thing.
- Bad, because an environment is a namespace in one cluster (D-55), and its data, credentials'
  audience and bindings would have to differ inside it by region, which is what an environment is
  for.

### One installation per region

- Good, because each region is independent, including of the other's EHOS.
- Bad, because a company has two consoles, two sets of people and two audit records, which D-08
  rejects.

## More information

- `ehos-knowledge/environments/production-staging-ephemeral.md`: production, permanent
  non-production and ephemeral as the three kinds, with production and ephemeral enough to start.
- Revisit when an environment is to run in a cluster other than the installation's (G-22).
