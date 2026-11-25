---
status: accepted
date: 2026-11-24
decision-makers: [Emil]
consulted: []
---

# D-198 · On a database outside the installation, a role's password Secret in `ehos-data` is named after its application and environment, so two bindings of one schema name never share one

*Amended by [D-202](0202-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-resource-too-so-a-binding-on-another-resource-never-writes-over-a-kept-one.md) (accepted, 25 November 2026, not built yet):* on a database outside the installation, the Secret's name is to carry the resource's name too, `ehos-role-<resource>.<application>.<environment>-<role>`. Two resource bindings of one schema's name on different entries of the chart then never share a Secret; on one entry they still may, so this record's title holds only between entries.

## Context and problem statement

A schema's name is `ehos_<application>_<environment>` with `-` written as `_`
([D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md)), so `a` in `b-c` and `a-b` in `c`
name one schema, `ehos_a_b_c`. The governance plane's unique index on the name keeps two bindings
from holding it at once. It frees the name when the environment that held it is removed and no
`EhosDeployment` names it any more
([D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md)),
also when that environment's data was kept, as a production environment's always is.

The operator names each role's password Secret after the schema: `ehos-role-ehos-a-b-c-owner` and
`-app`, in `ehos-data` and, as its copy, in the environment's namespace
([D-55](0055-operator-realises-environments-and-deployments.md)). It may create and delete Secrets
in `ehos-data`, never read them. On an instance, a kept binding's `DatabaseRole`s carry its labels,
and the operator refuses another binding of the same schema name before it writes a password
(`Data.CloudNativePG`, `owned/2`). On a database outside the installation
([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md))
there is no such object. A deployment of `a-b` in `c` writes its passwords over the Secrets of the
kept `a` in `b-c` (`Data.Passwords`, which deletes the Secret of that name and creates its own),
and only then does its provisioning Job refuse it (`RoleTaken`): the roles in PostgreSQL keep the
first binding's passwords, but `ehos-data` no longer holds them
([#1821](https://github.com/EmpoweredHouse/eh-os/issues/1821), first recorded on
[#1664](https://github.com/EmpoweredHouse/eh-os/issues/1664#issuecomment-6953151756)).

EHOS reads no such replaced Secret today: the kept binding has no copy, so it makes new passwords
when it is deployed again. But a Secret that EHOS names after a binding holds another binding's
password, and a teardown on a database marked gone must already guess which of these Secrets it
wrote ([#1814](https://github.com/EmpoweredHouse/eh-os/issues/1814),
[D-192](0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md)).

## Decision drivers

- A deployment never writes over what another binding keeps, whatever the names collide into.
- The operator still reads no Secret in `ehos-data` and gets no new right there (D-55).
- An instance's names, which its `DatabaseRole`s and the admission policy fix, do not change.
- One rule for whatever a deployment writes, not a check that a window between two steps can miss.

## Considered options

1. **Names that cannot collide.** On a database outside the installation, the Secret in
   `ehos-data` is `ehos-role-<application>.<environment>-<role>`. Neither name holds a `.`, so two
   bindings never share one. The copy in the environment keeps its name.
2. **A check before the passwords.** The provisioning Job first runs once to check its claim, with
   no password, and the operator writes the passwords only after it passes.
3. **An owner mark the operator can read.** Beside each password, an object of another kind in
   `ehos-data` (a `ConfigMap` with no data) carries the binding's labels; the operator creates it
   first and reads it before it writes a password.
4. **Hold the name at the governance plane.** A removed environment's binding is kept while its
   data is, so the second binding is refused when it is made.
5. **A known limit.** Say it in "What EHOS does not see" of the concept page, and change nothing.

## Decision outcome

Chosen option: **1, names that cannot collide**, because it removes the shared name, which is the
defect, rather than guarding it: no order of steps, stopped pass or pending copy can make two
bindings write one Secret. It needs no new right and no new kind of object, and leaves the
instances as they are.

- `Ehos.Operator.Binding` names a role's Secret in `ehos-data` after the application and the
  environment when the chart lists the binding's resource as a database outside the installation,
  and after the schema, as now, for an instance. Its copy in the environment keeps the name it has.
- The admission policy `ehos-operator-writes` pins the provisioning Job's two password variables to
  the new names, which it already derives from the Job's `EHOS_APPLICATION` and `EHOS_ENVIRONMENT`.
  Its rule for Secrets in `ehos-data`, the prefix `ehos-role-` and the operator's label, stays.
- A removal and a teardown on a database marked gone delete the Secrets of the new names. Since
  the name is the binding's alone, the teardown on a gone database no longer needs a confirmed copy
  to know it wrote one (#1814); it keeps that check, which costs nothing.

### Consequences

- Good, because the kept binding's Secrets are never written by another binding, on any path,
  and a person who reads `ehos-data` sees each password under its own binding's name.
- Good, because no right, object kind or extra Job is added, and the instances' names, which their
  `DatabaseRole`s and the admission policy fix, do not move.
- Bad, because the two providers name the Secret in `ehos-data` in two ways. Mitigation: one
  function names both, and the Secret's labels say its binding in both.
- Bad, because a Secret written before this, under the old name, stays in `ehos-data`: the operator
  cannot tell whether it is the binding's or a colliding one's, which is the defect. The next pass
  of each binding writes the new name from its copy, so EHOS uses nothing under the old name. While
  `dataResources.externalUnderDevelopment` holds the feature back, only development installations
  hold such Secrets; a person deletes them (`ehos-role-…` Secrets in `ehos-data` without a `.`, whose
  binding is on a database outside the installation).
- Neutral: the governance plane, D-101's release of a name and the provisioning Job's claim
  (`RoleTaken`) are unchanged; the second binding still waits on `RoleTaken` until the first's
  roles are dropped.

### Confirmation

- `Ehos.Operator.DeploymentControllerTest`, "a database outside the installation leaves the
  passwords in ehos-data of a kept binding of the same schema's name": fails while the two names
  are one.
- `Ehos.Operator.BindingTest`, its doctests of `data_secret_name/3` and `outside_secret_name/2`:
  the Secret's name in `ehos-data` for a database outside and for an instance.
- `test/cluster/external_resource_test.exs`: "refuses another command, administrator, password
  Secret, limit, binding's names or check's" refuses a provisioning Job that reads a password under
  the schema's name; "drops the schema with its data, then the roles and the groups, then their
  passwords" finds and deletes them under the new names.

## Pros and cons of the options

### 1. Names that cannot collide

- Good, because the defect cannot happen, rather than being caught.
- Good, because nothing new is granted or run.
- Bad, because it changes a name the admission policy pins, and leaves Secrets of the old name in
  installations that have them.

### 2. A check before the passwords

- Good, because the names stay as they are.
- Bad, because each provisioning runs two Jobs, and the first a new shape the admission policy must
  admit; a deployment waits about twice as long.
- Bad, because the window stays: a binding whose check passed and whose pass stopped before it
  wrote a password is checked again only by the next pass.

### 3. An owner mark the operator can read

- Good, because the operator then knows whose a Secret is without reading it.
- Bad, because the operator gets a new kind of object in `ehos-data` and the rights to read,
  create and delete it, and a mark and its Secret can disagree after a stopped pass.

### 4. Hold the name at the governance plane

- Good, because the second binding is refused when it is made, with a reason a person reads.
- Bad, because it changes D-101's decision, and EHOS never learns that a database's administrator
  dropped kept data (D-187), so a name is held for ever.
- Bad, because an environment made again under its removed name could no longer take back its
  kept data, which an instance allows by its `DatabaseRole`s' labels.

### 5. A known limit

- Good, because nothing changes.
- Bad, because a Secret EHOS names after one binding holds another's password, and every later
  path that deletes or reads these Secrets has to allow for it, as #1814 had to.

## More information

Decided under [#1821](https://github.com/EmpoweredHouse/eh-os/issues/1821). The same collision on
an instance is not this defect: the `DatabaseRole`s' labels refuse it before a password is written
(`Data.CloudNativePG`, `owned/2`).

Revisit if the schema's name stops colliding (a change to D-63), which would make the name after
the schema safe again, or if the operator is given a way to read a Secret's labels without its data.
