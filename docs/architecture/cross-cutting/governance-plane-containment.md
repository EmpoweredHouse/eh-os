# Containing a compromised governance plane

**Maturity:** [Idea](../../plans/stage-8-environments-and-promotion.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)

**Known gaps:** [G-21](../../ADR.md#g-21)

A compromised governance plane reaches every application today
([its trust boundary](governance-plane-trust.md)). Containing it means that what it writes can no
longer become a workload that is given an application's secrets and data, and that what it does
leaves a trace it cannot forge or erase. D-104 left this to a record of its own; none is written,
and no plan has a step for it. Nothing of it runs today.

## What it would take

Each piece closes one path, and only together do they contain it:

- **Secrets and data only for images signed elsewhere.** The operator, or an admission policy, gives
  a workload its secrets and its database only when its image is signed with a key the governance
  plane does not hold, by the application's own pipeline
  ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)).
- **The commands bound to the signature.** A deployment's migrations and seed run commands its object
  names, which the governance plane writes; they would come from the signed image instead, and EHOS's
  own image would no longer be allowed in an environment
  ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)).
- **Logs it can read but not write.** The log store would take writes from the collector alone, and
  reads from the governance plane alone, as D-94 plans before a second node
  ([#560](https://github.com/EmpoweredHouse/eh-os/issues/560)).
- **A record it cannot rewrite or forge.** Migrations run from something other than the image that
  serves, and rows chained or signed by something the governance plane cannot reach
  ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569),
  [#571](https://github.com/EmpoweredHouse/eh-os/issues/571), [G-21](../../ADR.md#g-21)).
- **The cluster's own audit log**, kept where the governance plane cannot write, so its writes to
  EHOS's objects are seen ([#561](https://github.com/EmpoweredHouse/eh-os/issues/561)).
- **A way out closed.** A network rule that lets its pods reach only what they use
  ([#582](https://github.com/EmpoweredHouse/eh-os/issues/582)).

## What it would still leave

- **Every credential.** The governance plane signs credentials, so a compromised one can still act
  in any application as any person, within what that application lets a person do. Containing that
  would take signing outside it, which nothing describes.
- **Every log**, which it reads by design.
- **What the others reach.** The operator, the controllers that read every secret in the cluster,
  and the installation administrator are untouched by all of the above
  ([its trust boundary](governance-plane-trust.md#others-who-reach-as-far)).

## What it costs

A signing key kept outside the governance plane, a signing step in every application's pipeline,
which the application template would carry, and a verifier in the cluster. An installation run by
one person may not want it, which is why D-104 left it to a decision of its own.

Part of [Across the areas](../cross-cutting.md).
