---
status: accepted
date: 2026-11-25
decision-makers: [Emil]
consulted: [D-63, D-101, D-170, D-192, D-196, D-198]
---

# D-202 · On a database outside the installation, a role's password Secret in `ehos-data` is named after its resource too, so a binding on another resource never writes over a kept one

## Context and problem statement

[D-198](0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md)
names a role's password Secret in `ehos-data`, on a database outside the installation
([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)),
`ehos-role-<application>.<environment>-<role>`, so that `a` in `b-c` and `a-b` in `c`, which
name one schema ([D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md)), never share it. Two
bindings of the same application and environment on two such databases still share it. Application
`a` in production environment `e` is bound to database `r1`; the environment is removed with its
data kept, which frees the schema's name
([D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md));
a new environment `e` binds `a` to database `r2`, through a default that moved or a person who
holds `ehos.resource.manage`. Its copies in the environment are new, so `Data.Passwords` makes new
passwords and, before it confirms them, deletes the Secrets of that name in `ehos-data`, which are
`r1`'s kept binding's, and writes its own. The provisioning Job finds no role on `r2`, so no claim
refuses it ([#1846](https://github.com/EmpoweredHouse/eh-os/issues/1846), found by the review of
[#1847](https://github.com/EmpoweredHouse/eh-os/pull/1847)).

What it costs is what [#1821](https://github.com/EmpoweredHouse/eh-os/issues/1821) cost: the kept
roles on `r1` keep their passwords in PostgreSQL, and EHOS reads no replaced Secret again, since the
kept binding has no copy and makes new passwords when it is deployed again. But D-198's title says
that two bindings of one schema name never share a Secret there, which is not true in this case,
and a Secret that EHOS names after one binding holds another's password. The feature is on `main`
and in no release yet (0.31.0 is the latest), so only development installations hold Secrets under
D-198's names: each later change of the name leaves more of them for a person to delete.

## Decision drivers

- A deployment never writes over a password Secret that another binding keeps, whatever its names
  and its database.
- The operator still reads no Secret in `ehos-data` and gets no new right there
  ([D-55](0055-operator-realises-environments-and-deployments.md)); the admission policy can still
  pin each password the provisioning Job reads from what it already reads.
- An instance's names, which its `DatabaseRole`s and the admission policy fix, do not change.
- A person who reads `ehos-data` can tell from a Secret's name whose it is, and which ones EHOS no
  longer uses.

## Considered options

1. **The resource's name in the Secret's name.** `ehos-role-<resource>.<application>.<environment>-<role>`.
   None of the three names holds a `.`, so only a binding of the same application and environment
   on the same entry of the chart has the same name.
2. **The environment's uid in the Secret's name.** `ehos-role-<application>.<uid>-<role>`, where
   the uid is the `EhosEnvironment`'s, which an environment made again under its name does not
   have.
3. **A known limit.** Keep D-198's names, say the case in the threat model's row "A Job of EHOS to
   that database", as it says now, and correct D-198's title.
4. **Option 1 and a claim before the passwords.** Option 1's names, and D-198's option 2: the
   provisioning Job first runs once to check its claim, with no password, and the operator writes
   the passwords only after it passes.

## Decision outcome

Chosen option: **1, the resource's name in the Secret's name**, because it removes the case #1846
names, two entries of the chart, at the cost of the same small change D-198 made: one function, the
admission policy's two pinned variables, and the tests that name the Secrets. It does not remove
every case (below), so the first driver is not met in full: option 4 would also close the first of
those cases, at the cost D-198 weighed against it, and only option 2 closes both. The resource's
name comes first, so a person who lists `ehos-data` sees each resource's passwords together.

- `Ehos.Operator.Binding.outside_secret_name/2` names a role's Secret in `ehos-data` on a database
  outside the installation `ehos-role-<resource>.<application>.<environment>-<role>`, for example
  `ehos-role-billing.ledger.production-owner`. The provisioning Job calls it, and
  `data_secret_name/3`, which `Data.Passwords`, a removal and a teardown on a database marked gone
  name the Secret by, calls it on a database outside the installation; on an instance
  `data_secret_name/3` is still the copy's name, after the schema. The copy in the environment
  keeps the name it has.
- The admission policy `ehos-operator-writes` pins the provisioning Job's two password variables to
  the new names. It builds them from `variables.provisionName`, the resource that the Job's one
  label names and that must be a database outside the installation the chart lists, and from the
  Job's `EHOS_APPLICATION` and `EHOS_ENVIRONMENT`, as now. Its rule for Secrets in `ehos-data`, the
  prefix `ehos-role-` and the operator's label, stays.
- Two resource bindings then share a Secret's name in `ehos-data` only when they bind the same
  application and environment to the same entry of the chart. Most often that is an environment
  made again under its removed name, which takes back its kept roles as D-198 lets it: its new
  passwords replace the kept ones there, and its provisioning Job sets them in PostgreSQL.

Two cases remain in which a deployment replaces a kept binding's Secrets before anything refuses
it, at the cost #1821 had (the kept roles keep their passwords in PostgreSQL, and EHOS reads no
replaced Secret again):

- The environment is made again on the same entry, but its data is dropped where the kept
  binding's is kept (a production environment's name used again by an ephemeral one), or the other
  way round, where roles marked to be dropped outlived their teardown; or the kept roles were made
  by another managing role. `Data.Passwords` replaces
  the Secrets, and only then does the provisioning Job refuse the binding with `DataKept` or
  `RoleTaken` (`Ehos.Operator.Provision`, its claim).
- The entry is pointed at another database once no resource binding names it any more, the kept
  one's released (`Resources.release_bindings/2`): [D-187](0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md)'s hook refuses moving an entry only while a resource binding names it.
  A binding there finds no role, and nothing refuses it.

So D-198's title still does not hold in full: two resource bindings of one schema's name on two
entries never share a Secret, and two on one entry may. Both cases need the same names on the same
entry, and the second an installation administrator who re-points an entry that kept data is on.
The threat model's row "A Job of EHOS to that database" names them.

Length and characters: the chart and the operator hold a resource's name to a DNS label of at most
50 characters, starting with a letter; an application's to a DNS label starting with a letter; an
environment's to a DNS label of at most 54; and the schema `ehos_<application>_<environment>` to
57 characters, so an application's and an environment's names together are at most 51. The longest
name is then `ehos-role-` (10), the resource (50), `.`, the application and the environment (51)
with `.` between them, and `-owner` (6): 119 characters, within the 253 that Kubernetes allows a
Secret's name. Each part between two dots starts and ends with a letter or a digit and is at most
63 characters (`ehos-role-<resource>` 60, the application 50 and `<environment>-owner` 56, since
an application's and an environment's names are each at least one character), so the
name is a DNS subdomain by RFC 1123, which Kubernetes requires, also for a tool that holds each part
to a DNS label. No longer name can reach the operator: `Binding.from_deployment/1` refuses a
binding whose names do not match, and the admission policy refuses a provisioning Job whose
application, environment or schema is longer, before either names a Secret.

Secrets under D-198's names: an installation that ran `main` with a binding on a database outside
the installation between #1847's merge (24 November 2026) and this change holds
`ehos-role-<application>.<environment>-owner` and `-app` in `ehos-data`; no release holds any. The
next pass of each such binding writes the new names from its confirmed copy
(`Data.Passwords`, which creates the Secret in `ehos-data` when the copy is confirmed), and its next
provisioning Job reads them, so EHOS uses nothing under the old names. The operator does not delete
the old ones: it cannot tell whether one is its binding's or a kept binding's on another database,
which is the defect, and removing them would add a path that deletes a Secret another binding wrote,
for a state only development installations are in. A person deletes them: they are the Secrets in
`ehos-data` labelled `app.kubernetes.io/managed-by=ehos-operator` whose name, after `ehos-role-`,
holds exactly one `.`. EHOS writes no other Secret of that shape: an instance's names hold none, and
the new ones two. Those under the schema's name that D-198 left are left as D-198 says.

A teardown on a database marked gone
([D-192](0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md),
[#1823](https://github.com/EmpoweredHouse/eh-os/issues/1823)) and a removal name the Secrets
through `data_secret_name/3` from the binding's own resource, the database the governance plane
resolved it to ([D-196](0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md)),
so they find this binding's Secrets of that entry and never another entry's. The teardown keeps
its check that a confirmed copy shows the binding wrote a Secret
([#1814](https://github.com/EmpoweredHouse/eh-os/issues/1814)), which the cases above still need:
another writer of the name is a resource binding of the same names on the same entry.

### Consequences

- Good, because a resource binding on another entry of the chart never writes over a kept binding's
  password Secrets, which is the case #1846 names.
- Good, because a person who reads `ehos-data` sees each password under its database's name, its
  application's and its environment's, and can tell the old names from the new by their dots.
- Good, because no right, object kind, variable or Job is added; the admission policy uses a
  variable it already has.
- Bad, because the name changes a second time in two days, and Secrets under D-198's names stay in
  development installations until a person deletes them. Mitigation: none is in a release, the
  operator no longer reads or writes them, and the rule above finds them.
- Bad, because two cases remain on one entry (above), and D-198's title still claims more than
  holds there. Mitigation: each needs the same names on the same entry and a removal that left
  roles, and costs what #1821 cost; option 4 would close the first, option 2 both, and the threat
  model names them.
- Bad, because the provisioning Job's password variables now depend on its label as well as its
  variables. Mitigation: admission already holds the label to a listed database outside the
  installation, and a test refuses a Job that reads the name without the resource.
- Neutral: the instances' names, D-101's release of a schema's name, the governance plane and the
  provisioning Job's claim (`RoleTaken`) are unchanged.

### Confirmation

- `Ehos.Operator.DeploymentControllerTest`, "a database outside the installation leaves the
  passwords in ehos-data of a kept binding of the same names on another database outside": fails
  while the two bindings' names are one. It was written for this record and fails on `main` at
  af67289b; it is committed with the change that builds this.
- `Ehos.Operator.BindingTest`, the doctests of `data_secret_name/3` and `outside_secret_name/2`, and
  `Ehos.Operator.ProvisionJobTest`: the new name.
- `deploy/charts/ehos/tests/operator_admission_test.yaml`: `provisionPasswords` builds both names
  from `variables.provisionName`.
- `test/cluster/external_resource_test.exs`: "refuses another command, administrator, password
  Secret, limit, binding's names or check's" refuses a provisioning Job that reads a password under
  D-198's name; the removal and the teardown on a database marked gone find and delete the Secrets
  under the new names.

## Pros and cons of the options

### 1. The resource's name in the Secret's name

- Good, because two resource bindings on two entries never share a name, and the name says the
  resource.
- Good, because admission builds it from what it already reads.
- Bad, because it changes a name admission pins again, and leaves Secrets of D-198's names where
  they were written.
- Bad, because an environment made again under its name on the same entry still shares the name
  with its kept binding. That is most often the same binding taking back its roles, which D-198
  allows; with another drop mark or managing role, or an entry pointed at another database, it
  still replaces the kept Secrets.

### 2. The environment's uid in the Secret's name

- Good, because even an environment made again on the same entry has names of its own, which also
  closes the cases option 1 leaves.
- Bad, because the provisioning Job has no uid, and admission could pin the password only if the Job
  carried the uid as one more variable whose value admission cannot check: it reads the request and
  the namespace `ehos-data`, not the `EhosEnvironment`. Any uid would pass, so admission would no
  longer hold the Job's passwords to the Secrets named after the roles it makes.
- Bad, because the name says nothing a person can read.

### 3. A known limit

- Good, because nothing changes, and no Secret is left under an old name.
- Bad, because a Secret EHOS names after one binding holds another's password, which D-198 set out
  to end, and every later path that deletes or reads these Secrets has to allow for it, as
  [#1814](https://github.com/EmpoweredHouse/eh-os/issues/1814) had to.
- Bad, because D-198's title must then be corrected to say what it does not cover.

### 4. Option 1 and a claim before the passwords

- Good, because no password is written before a claim that would refuse it, which also closes the
  first case option 1 leaves: another drop mark or managing role on the same entry.
- Bad, because it does not close the second: on an entry pointed at another database, the claim
  finds no role and passes, as it does on #1846's second database without option 1's names.
- Bad, for the reasons [D-198](0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md) gave: each provisioning runs two Jobs, the first a new shape
  the admission policy must admit, so a deployment waits about twice as long; and a binding whose
  claim passed and whose pass stopped before it wrote a password is checked again only by the next
  pass.

## More information

Decided under [#1846](https://github.com/EmpoweredHouse/eh-os/issues/1846). Amends D-198: its name
on a database outside the installation, and with it the claim of its title, which this makes true
between entries of the chart, though not on one entry (above); the rest of D-198 stands.

Not decided here: on an instance, the `DatabaseRole`s and the password Secrets in `ehos-data` are
named after the schema alone, so a resource binding of the same application and environment on a
second instance, made after the first one's environment was removed with its data kept, finds the
kept `DatabaseRole`s labelled with its own names, which `Data.CloudNativePG`'s claim takes for its
own. It then replaces the Secrets those `DatabaseRole`s name, which CloudNativePG reloads, before
admission refuses moving them to the second instance. That is read from the code, not reproduced,
and is [#1866](https://github.com/EmpoweredHouse/eh-os/issues/1866).

Revisit if either case that remains on one entry is found on an installation, if a resource can be
renamed while resource bindings name it, or if the operator is given a way to read a Secret's
labels without its data.
