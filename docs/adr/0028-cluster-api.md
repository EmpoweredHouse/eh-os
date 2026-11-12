---
status: accepted
date: 2026-09-23
decision-makers: [Emil]
---

# D-28 · EHOS's cluster objects: group `ehos.empowered.house`, prefixed kinds, all in `ehos-system`

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* one more kind, `EhosSession`, which the governance plane writes for a person's database session and the operator realises.

## Context and problem statement

[D-23](../ADR.md#d-23) makes EHOS an operator on Kubernetes: the governance plane writes three kinds
of EHOS object — an environment, an application and a deployment — and the operator turns them into
the cluster's own resources. The research repository called those objects "the public contract
between the governance plane and the operator", so that the operator can be rewritten without
touching the rest. Neither the research nor the architecture fixed their names, their API group,
where they live, or who writes which part of them. Stage 3 defines them, before any controller
realises them (Stage 5).

## Decision drivers

1. The objects are a public contract: named so they do not collide with anything else a cluster
   runs, and versioned so they can change.
2. The governance plane holds no infrastructure permission ([D-23](../ADR.md#d-23)); the less it can
   write, the better.
3. One writer per field, so the governance plane's intent and the operator's observation cannot be
   confused.
4. Standard Kubernetes conventions, so `kubectl` and existing tooling read them correctly.

## Considered options

- **API group:** a subdomain of the company's domain (`ehos.empowered.house`); an unowned name such
  as `ehos.io`.
- **Kind names:** prefixed (`EhosEnvironment`, `EhosApplication`, `EhosDeployment`); bare
  (`Environment`, `Application`, `Deployment`).
- **Placement:** every EHOS object namespaced in `ehos-system`; environments cluster-scoped and the
  rest in each environment's namespace.

## Decision outcome

- **Group `ehos.empowered.house`, version `v1alpha1`.** Kubernetes requires a group in a domain its
  owner controls; `empowered.house` is the company's. `v1alpha1` says the schema will change without
  compatibility promises until it reaches `v1beta1`.
- **Kinds `EhosEnvironment`, `EhosApplication`, `EhosDeployment`**, with the `ehos` category, so
  `kubectl get ehos` lists them all. Prefixing follows Cilium (`CiliumNetworkPolicy`) and Traefik
  (`TraefikService`): a bare `Deployment` collides with `apps/v1` in `kubectl get deployment`, and a
  bare `Application` with Argo CD's.
- **Every EHOS object is namespaced and lives in `ehos-system`.** Environments reference nothing by
  namespace; a deployment names its application and its environment by `metadata.name`. The
  governance plane therefore needs only a namespaced `Role` in `ehos-system`, never a `ClusterRole`.
- **The governance plane writes `spec`; the operator writes `status`.** Status is a subresource, so
  the two are separate permissions. Status carries `observedGeneration` and standard Kubernetes
  conditions (`type`, `status` of `True`/`False`/`Unknown`, `reason`, `message`,
  `lastTransitionTime`, `observedGeneration`) — not bonny's built-in condition schema, which lacks
  `reason` and `Unknown`.
- **The schemas are minimal and validated by the API server**: an environment's `type`
  (`production` or `ephemeral`); an application's `displayName`; a deployment's `application`,
  `environment` and `image`, where the image must be pinned by digest
  ([ARCHITECTURE.md §5.5](../architecture/operation/promotion.md)). Fields are
  added when a stage needs them, never in advance.
- **The definitions live in code** (`Ehos.Cluster`, as bonny `Bonny.API.Version` modules). The YAML
  the distribution installs is generated from them by `mix ehos.gen.crds`, and CI fails when the two
  differ.

### Consequences

- Good, because the governance plane's cluster permission is the smallest there is: write three
  kinds of object, in one namespace, and read their status.
- Good, because "who decided" and "what happened" are separate fields with separate writers.
- Good, because the API server rejects a deployment whose image is not pinned by digest before any
  EHOS code sees it.
- Bad, because "only in `ehos-system`" is enforced by RBAC, not by the CRD's scope: an administrator
  with cluster rights can create an EHOS object elsewhere, and the operator, watching only
  `ehos-system`, will ignore it.
- Bad, because references by name across objects are not checked by Kubernetes; the operator has to
  report a deployment whose application or environment does not exist, as a condition.
- Neutral: the operator's own permissions are namespaced in Stage 3, while it only observes. Stage 5
  gives it a `ClusterRole` for the namespaces it creates, so its namespaced `Role` is a Stage 3
  state, not a permanent property.
- Neutral: bonny cannot serve conversion webhooks, so moving from `v1alpha1` to a later version with
  a breaking schema change means a migration, not a conversion. That is acceptable while nothing
  depends on `v1alpha1` in production.

### Confirmation

- `mix ehos.gen.crds --check` in `mix check` fails when the committed CRDs differ from the code (P-2).
- In the cluster (Stage 3, step 9): the governance plane's service account may write EHOS objects in
  `ehos-system` and is refused them elsewhere, and is refused pods, secrets, network policies and
  namespaces everywhere; an `EhosEnvironment` gets `status.observedGeneration` from the operator; a
  deployment with a tag instead of a digest is rejected by the API server.

## Pros and cons of the options

### API group

- **`ehos.empowered.house`** — Good: owned, so no collision is possible. Bad: long.
- **`ehos.io`** — Good: short. Bad: not ours; Kubernetes' guidance is to use a domain you control.

### Kind names

- **Prefixed** — Good: unambiguous everywhere. Bad: redundant with the group in YAML.
- **Bare** — Good: reads naturally in YAML. Bad: collides in `kubectl` with `apps/v1` and Argo CD.

### Placement

- **All in `ehos-system`** — Good: a namespaced `Role` suffices; one place to look. Bad: owner
  references cannot cross namespaces, so the operator cleans up by label rather than by garbage
  collection.
- **Environments cluster-scoped, the rest per environment** — Good: owner references work. Bad: the
  governance plane needs a `ClusterRole` and write access in every environment namespace.

## More information

Revisit when EHOS objects need a breaking schema change after a client runs them, or when bonny's
lack of conversion webhooks starts to cost more than writing the operator in another language.
