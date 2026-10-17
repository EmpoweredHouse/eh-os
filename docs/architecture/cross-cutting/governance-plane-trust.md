# The governance plane's trust boundary

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-26](../../adr/0026-one-image-two-roles.md), [D-33](../../adr/0033-credential-format-and-keys.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)

**Known gaps:** [G-21](../../ADR.md#g-21)

The governance plane is the part of EHOS that faces the world: it serves the console, the API and
agents, and signs people in. It is the most exposed part, so it is built to decide and record, and
to hold nothing that changes infrastructure itself
([D-26](../../adr/0026-one-image-two-roles.md)). That holds for what it can do directly. It does not
hold for what it can have done: a governance plane under someone else's control is not contained
([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
This page states both halves, and what would contain it, which is only an idea.

![The governance plane writes EHOS's objects, writes secrets' values to OpenBao without reading them, signs every credential, reads and adds to the logs, and adds to its own audit record; the operator reads the objects and the values and makes each workload, held by admission; numbered connectors for what a compromised governance plane reaches through each](../img/trust.svg)

## What it holds

- **In the cluster**, it writes EHOS's three kinds of object, in its own namespace, and lists the
  nodes, the quotas and the metrics. Nothing else: no secret, no pod, not the status the operator
  writes ([D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)).
- **In OpenBao**, it writes secrets' values and deletes them, and cannot read one
  ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
- **The key that signs every credential**, in its server alone
  ([D-33](../../adr/0033-credential-format-and-keys.md)).
- **Its database.** Its server changes any table but the audit record, to which it can only add
  ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). Each start of its image first
  migrates the database as its owner.
- **The log store's one password**, which reads and writes every application's logs and EHOS's
  own ([logs and telemetry](../operation/logs-and-telemetry.md)).
- **No network rule of its own.** Nothing limits where its pods connect, outside the cluster
  included ([#582](https://github.com/EmpoweredHouse/eh-os/issues/582)).

## What no interface returns

This half of D-104 holds and is tested.

- **A secret's value.** No page, call or `ehosctl` command returns one, an administrator's
  included, and none is in EHOS's database, its objects, its logs or its record. The governance
  plane's own role is refused reading OpenBao
  ([secrets](../operation/secrets.md)).
- **What signs and what connects.** The key that signs credentials, an application's database
  passwords and the key it signs in with stay in places the governance plane's role cannot read;
  EHOS publishes only the public halves.
- **Another application's logs.** A read names one application in one environment, needs a role
  bound there, and is recorded. That narrowing is the governance plane's own code, so it holds
  against what a person asks, not against the governance plane
  ([logs and telemetry](../operation/logs-and-telemetry.md)).

## What a compromised one reaches

Whoever runs code in the governance plane, through a flaw or a stolen image, reaches every
application, without anything in EHOS saying so:

1. **Any application, as any person.** It holds the key that signs every credential, so it issues
   one for anyone, with any capability
   ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
2. **Every application's secrets and data.** It writes a deployment of any application, in any
   environment, with any allowed image and any command for its migrations and seed. The operator
   checks what it is given only against that same object, so it gives the workload that
   application's secrets, its database as the schema's owner and its sign-in key. No image of its
   own is needed: EHOS's own image is always allowed, and the commands are the object's
   ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513),
   [#576](https://github.com/EmpoweredHouse/eh-os/issues/576)).
3. **Every log, and lines in any.** It reads every application's logs and adds lines to any of
   them, OpenBao's audit among them
   ([#560](https://github.com/EmpoweredHouse/eh-os/issues/560)).
4. **Its own record.** It adds rows under any person's name
   ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)); a compromised image rewrites the
   record at its next start, as the database's owner
   ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569), [G-21](../../ADR.md#g-21)).
5. **Without a trace elsewhere.** What it writes to the cluster bypasses EHOS's record, and no
   installation keeps the cluster's audit log that would show it
   ([#561](https://github.com/EmpoweredHouse/eh-os/issues/561)).
6. **Destruction.** It takes environments down, drops an application's data through the
   migrations it names, and overwrites a secret's value or deletes it with every earlier version.
7. **Anywhere to send it**, since nothing limits where it connects.

## What still holds it back

- **What any workload may be.** Admission policies and the namespaces' pod security admit only
  images from the allowed registry, pinned by digest; nothing privileged, nothing from the host,
  never root. The operator builds each pod, so an object cannot choose its security, its volumes or
  a cluster identity
  ([the operator](../operation/operator-and-cluster-objects.md)).
- **What it can touch directly.** It cannot read OpenBao or any of the cluster's secrets, start a
  pod, give itself a role, run a command in a container, or change an admission policy.
- **Where it can connect inside.** The data's namespace and the environments' pods refuse it, except
  through the addresses every caller has.
- **The machine.** Nothing it can write reaches the server underneath.

So it can reach every application, but only through what the operator makes, held by the same
rules as any deployment, and never the server or the cluster beyond EHOS's objects.

## Others who reach as far

- **A compromised operator** reads every secret and every database password, and so every
  application's data; it cannot read the key that signs credentials
  ([the operator](../operation/operator-and-cluster-objects.md)).
- **Three controllers the installation brings**, the ingress controller, cert-manager and
  CloudNativePG's operator, read every secret in the cluster, the key that signs credentials
  included ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)).
- **The installation administrator** reaches everything with the cluster's own access, and can
  sign in from the server as any person not disabled, recorded under no principal
  ([who can act](../authority/principals.md)).
- **Whoever holds a backup** of the cluster or of OpenBao holds what is in it
  ([secrets](../operation/secrets.md)).

## Containing it

Nothing contains a compromised governance plane today, and no record decides how. What it would take,
and what it would still leave, is in
[containing a compromised governance plane](governance-plane-containment.md).

Part of [Across the areas](../cross-cutting.md).
