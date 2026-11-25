# A database outside the installation as a resource

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). The plan
runs beside the stages. Everything it opens goes under the
[A database outside the installation as a resource milestone](https://github.com/EmpoweredHouse/eh-os/milestone/26).
[#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543) holds the whole of what the plan is
for and closes with its last step.

**The plan runs beside Stage 14** since 16 November 2026, when the user started it; it was parked
from 12 November 2026 ([#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543)). The user accepted [D-170](../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)
on 16 November 2026.

On 16 November 2026 the user chose that a person reaches a database outside the installation by
its provider's means, and that EHOS opens no data session there. D-170 says so now, and the step
that built such sessions is gone. With that, steps 1 to 4 wait for no part Stage 14 builds. Three
things do: what `ehosctl db connect` prints (steps 5 and 6), and the sentence on the console's
list of sessions (step 5), which follow Stage 14's steps 6 and 7. The order is the user's to change.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision record, the milestone and the plan's issue | ☑ | [D-170](../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), accepted on 16 November 2026; [#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543); [#1546](https://github.com/EmpoweredHouse/eh-os/pull/1546), [#1627](https://github.com/EmpoweredHouse/eh-os/pull/1627) |
| 1 · The chart lists a database outside the installation, and EHOS registers it | ☑ | [#1634](https://github.com/EmpoweredHouse/eh-os/issues/1634); [#1638](https://github.com/EmpoweredHouse/eh-os/pull/1638) |
| 2 · The operator checks the database and keeps the network to it closed | ☑ | [#1641](https://github.com/EmpoweredHouse/eh-os/issues/1641); [#1648](https://github.com/EmpoweredHouse/eh-os/pull/1648) |
| 3 · A deployment gets its schema and roles there | ☑ | [#1664](https://github.com/EmpoweredHouse/eh-os/issues/1664); [#1670](https://github.com/EmpoweredHouse/eh-os/pull/1670) |
| 4 · A removal drops what a deployment got | ☑ | [#1678](https://github.com/EmpoweredHouse/eh-os/issues/1678); [#1684](https://github.com/EmpoweredHouse/eh-os/pull/1684), [#1692](https://github.com/EmpoweredHouse/eh-os/pull/1692) |
| 5 · The console, the API and `ehosctl` show and check it | ☑ | [#1712](https://github.com/EmpoweredHouse/eh-os/issues/1712); [#1717](https://github.com/EmpoweredHouse/eh-os/pull/1717), [#1719](https://github.com/EmpoweredHouse/eh-os/pull/1719); [EmpoweredHouse/ehos-tools#992](https://github.com/EmpoweredHouse/ehos-tools/issues/992), [EmpoweredHouse/ehos-tools#996](https://github.com/EmpoweredHouse/ehos-tools/pull/996), [EmpoweredHouse/ehos-tools#997](https://github.com/EmpoweredHouse/ehos-tools/pull/997), [EmpoweredHouse/ehos-tools#999](https://github.com/EmpoweredHouse/ehos-tools/pull/999) |
| 6 · The guides, and the way through for an administrator and a developer | ☑ | [#1737](https://github.com/EmpoweredHouse/eh-os/issues/1737); [#1742](https://github.com/EmpoweredHouse/eh-os/pull/1742), [EmpoweredHouse/ehos-tools#1006](https://github.com/EmpoweredHouse/ehos-tools/issues/1006), [EmpoweredHouse/ehos-tools#1007](https://github.com/EmpoweredHouse/ehos-tools/pull/1007) |
| 7 · On Cloud SQL and on RDS | ◐ | [#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773); [#1793](https://github.com/EmpoweredHouse/eh-os/pull/1793), [#1856](https://github.com/EmpoweredHouse/eh-os/pull/1856), [#1861](https://github.com/EmpoweredHouse/eh-os/pull/1861), [EmpoweredHouse/ehos-tools#1125](https://github.com/EmpoweredHouse/ehos-tools/pull/1125) |
| 8 · Close the plan | ☐ | |

**Current:** step 7 is under way ([#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773)). The run on Cloud SQL from the local cluster is done (20 November 2026): the whole check passes on a Cloud SQL instance over its public address, and a deployment, start again without data, the refusal before an upgrade, an upgrade with `--reuse-values` and a removal worked there. The run's comments on #1773 say what it settled; the exact commands and outputs of its last steps were added on 22 November 2026, from the run's transcript ([comment](https://github.com/EmpoweredHouse/eh-os/issues/1773#issuecomment-7086121562), and the comment before it, edited). The trailing dot of Cloud SQL's name was [#1774](https://github.com/EmpoweredHouse/eh-os/issues/1774), fixed by [#1780](https://github.com/EmpoweredHouse/eh-os/pull/1780) and [EmpoweredHouse/ehos-tools#1046](https://github.com/EmpoweredHouse/ehos-tools/pull/1046). [#1793](https://github.com/EmpoweredHouse/eh-os/pull/1793) added the how-to's Cloud SQL section and the run's corrections, merged on 22 November 2026; [EmpoweredHouse/ehos-tools#1057](https://github.com/EmpoweredHouse/ehos-tools/issues/1057) holds what `ehosctl`'s help does not say. The read of the server as `dba` after the removal of `drop1`, on 22 November 2026, found only `ehos_manager` and no schema of EHOS's left. [D-192](../adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md) is built and merged on 23 November 2026 ([#1813](https://github.com/EmpoweredHouse/eh-os/pull/1813), [EmpoweredHouse/ehos-tools#1092](https://github.com/EmpoweredHouse/ehos-tools/pull/1092)), which closes [#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704): `ehosctl resources mark-gone` and `remove-database` set the mark and take the entry away; Cluster passed on `main`. [#1814](https://github.com/EmpoweredHouse/eh-os/issues/1814) was filed from its review. The run from a server made with `deploy/tofu/gcp` to Cloud SQL on a private address is done (24 November 2026), with `ehosctl` 0.48.0 and EHOS 0.31.0, then `main`; [#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773#issuecomment-7141880038) has the commands and outputs, and everything it made is removed. It settled: a private instance's name is in `dnsNames` (`….sql-psa.goog.`, with the dot), not `dnsName`; a Cloud DNS private zone on the server's network gives the pods the name; the whole check passes (16 of 16, PostgreSQL 17); Cloud SQL takes a ready SCRAM verifier; a Cloud IAM identity (a service account) can be a member of a group `WITH INHERIT TRUE, SET FALSE`; `ehosctl resources add-database` works against a real server, once the flag is set with Helm, which no `ehosctl` command does; the refusals of D-187 and D-196 hold there. It is GCP's first `ehosctl server down` ([#273](https://github.com/EmpoweredHouse/eh-os/issues/273#issuecomment-7147035053)). The how-to's corrections are [#1856](https://github.com/EmpoweredHouse/eh-os/pull/1856), merged on 25 November 2026. Old instance `ehos-db` deleted on the user's word.

**Follow-ups before step 7** (19 November 2026, the user's choice): [#1743](https://github.com/EmpoweredHouse/eh-os/issues/1743) is fixed by [#1749](https://github.com/EmpoweredHouse/eh-os/pull/1749), and [#1716](https://github.com/EmpoweredHouse/eh-os/issues/1716) and [#1720](https://github.com/EmpoweredHouse/eh-os/issues/1720) by [#1750](https://github.com/EmpoweredHouse/eh-os/pull/1750), both merged; [#1747](https://github.com/EmpoweredHouse/eh-os/issues/1747) was filed from #1750's review. [#1739](https://github.com/EmpoweredHouse/eh-os/issues/1739): the user accepted D-189 on 19 November 2026 ([#1751](https://github.com/EmpoweredHouse/eh-os/pull/1751), [#1755](https://github.com/EmpoweredHouse/eh-os/pull/1755)), built and merged in [#1763](https://github.com/EmpoweredHouse/eh-os/pull/1763) and [EmpoweredHouse/ehos-tools#1019](https://github.com/EmpoweredHouse/ehos-tools/pull/1019). [#1683](https://github.com/EmpoweredHouse/eh-os/issues/1683): its fixes do not hold against the operator; the user accepted the risk on 20 November 2026, and [#1768](https://github.com/EmpoweredHouse/eh-os/pull/1768) says why in the threat model. Every follow-up the milestone held before step 7 is closed.

**The milestone's other follow-ups** (20 November 2026, the user's choice): all merged. [#1776](https://github.com/EmpoweredHouse/eh-os/pull/1776) fixes [#1667](https://github.com/EmpoweredHouse/eh-os/issues/1667), [#1747](https://github.com/EmpoweredHouse/eh-os/issues/1747) and [#1553](https://github.com/EmpoweredHouse/eh-os/issues/1553); [#1777](https://github.com/EmpoweredHouse/eh-os/pull/1777) fixes [#1649](https://github.com/EmpoweredHouse/eh-os/issues/1649); [#1779](https://github.com/EmpoweredHouse/eh-os/pull/1779) and [EmpoweredHouse/ehos-tools#1045](https://github.com/EmpoweredHouse/ehos-tools/pull/1045) fix the last item of [#1637](https://github.com/EmpoweredHouse/eh-os/issues/1637); [#1778](https://github.com/EmpoweredHouse/eh-os/pull/1778) accepts D-192 for [#1704](https://github.com/EmpoweredHouse/eh-os/issues/1704). [#1785](https://github.com/EmpoweredHouse/eh-os/pull/1785) took Phoenix LiveView 1.1.34 for the advisory EEF-CVE-2026-126334.

**Next:** the user decided on 25 November 2026 that the run on RDS is parked ([#1859](https://github.com/EmpoweredHouse/eh-os/issues/1859), no AWS account) and that the flag goes without it: D-200, accepted the same day and written in #1861, amends D-170. The flag's removal and the changelog line that offers the feature are [#1861](https://github.com/EmpoweredHouse/eh-os/pull/1861) and [EmpoweredHouse/ehos-tools#1125](https://github.com/EmpoweredHouse/ehos-tools/pull/1125), open; once they merge, step 7 is done and step 8 closes the plan. `deploy/tofu/gcp` gains no database option for now ([#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773#issuecomment-7157061372)). Left out of the plan, each the user's to start: a Cloud IAM user, a person's own account, as a person's role (the run used a service account); D-192's `mark-gone` and `remove-database` against a real server, once released. Then remove the flag `dataResources.externalUnderDevelopment`, add the changelog line that offers the feature, and release `ehosctl`. Follow-ups (23 November 2026, the user's choice): [#1814](https://github.com/EmpoweredHouse/eh-os/issues/1814), a teardown on a database marked gone that deleted another binding's passwords, is fixed by [#1823](https://github.com/EmpoweredHouse/eh-os/pull/1823), merged; [#1821](https://github.com/EmpoweredHouse/eh-os/issues/1821) was filed from it, for the same collision at deployment. #1821: [D-198](../adr/0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md), accepted on 24 November 2026, names a password Secret outside the installation after its application and environment; built and merged in [#1847](https://github.com/EmpoweredHouse/eh-os/pull/1847) (24 November 2026), which closed #1821. Its review filed [#1846](https://github.com/EmpoweredHouse/eh-os/issues/1846) (the same names on two databases outside). [#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772): a chart rendered without the cluster gets no check before an upgrade, and only `bin/migrate` refuses, after the operator has the new location; [#1824](https://github.com/EmpoweredHouse/eh-os/pull/1824), merged, says so. The user then chose, on 23 November 2026, to have the operator itself refuse a moved database: [D-196](../adr/0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md), accepted the same day ([#1829](https://github.com/EmpoweredHouse/eh-os/pull/1829)), is built and merged in [#1835](https://github.com/EmpoweredHouse/eh-os/pull/1835) (24 November 2026), which closed #1772. Still to decide: [#1702](https://github.com/EmpoweredHouse/eh-os/issues/1702) (the data sessions' watch test fails now and then).

## Context

An application's database runs today on a PostgreSQL instance inside the installation, which
CloudNativePG runs in `ehos-data` (D-54). The register knows one kind and one provider:
`%{"postgres" => ["cloudnativepg"]}` in `Ehos.Resources`. The architecture names the gap twice:
"a database the company already runs cannot be registered as a resource"
(`docs/architecture/operation/resources-and-schemas.md`), and the seam "the databases applications
get" has one provider (`docs/architecture/cross-cutting/replaceable-seams.md`). D-54 already says a
resource names how it is provided, "later a client's own database".

Two reasons make it worth building now:

- **Separation.** The administrator of an installation may not want the applications and their
  data on one server. A workload that breaks out of its pod is then on the machine that holds
  every schema's files.
- **What a managed database gives.** Cloud SQL on GCP and RDS on AWS take backups, restore to a
  point in time and fail over by themselves. EHOS takes no backup of an application's database
  today (#249).

What is there to build on:

- **The model does not change.** A resource, its class (D-57), a resource binding, the schema
  `ehos_<application>_<environment>` and its owner and runtime roles (D-54, D-63) stay as they are.
  `ehos.yaml` names no server, so no application changes.
- **The Jobs that run SQL.** The grants Job and the reclaim Job run EHOS's image as the schema's
  owner role, from `PGHOST`, `PGPORT`, `PGDATABASE` and `PGSSLROOTCERT`
  (`Ehos.Operator.Grants`, `Ehos.Operator.Reclaim`, and the pod `Ehos.Operator.Binding` makes for both). They need
  another host and another CA, nothing else.
- **The chart's list.** `dataResources.postgres` in the chart's values lists the instances, and
  `Ehos.Resources.register/1` registers what the chart lists when EHOS is installed or upgraded.
- **The servers on AWS and GCP** (`deploy/tofu/aws`, `deploy/tofu/gcp`, D-83), and the issues
  already open for the clouds' managed services (#254 to #258).

What is in the way:

- **Everything the operator provisions, it provisions through CloudNativePG's objects**:
  `DatabaseRole` for each role, `Database` for the schemas, the `Cluster`'s status for the version
  (`Ehos.Operator.DeploymentController.Data`). A database outside the installation has none of
  them.
- **The operator never connects to a database** (D-55, D-60), and may not read the Secrets in
  `ehos-data`. Both are guards worth keeping.
- **An environment reaches only pods.** Its rule to the database selects the instance's pods in
  `ehos-data` (`Binding.network_policy/1`), and admission holds the rules the operator writes to
  the peers EHOS names (D-136).
- **The proxy for outside hosts cannot carry PostgreSQL.** It checks the name in the TLS handshake
  (D-135), and PostgreSQL starts TLS after a request in plain text.
- **One CA.** Every workload and Job verifies the server against the installation's data CA
  (`ehos-data-ca`, D-59). A cloud's database has the cloud's CA.

## What the record must decide

Each has a recommendation and the options it beats. The user decides; step 0 writes the record.

### 1 · Where the facts of the database come from

**Recommended: the chart's values, as today.** A new list `dataResources.external` holds, for each database:
its `name`, `version`, `host`, `port`, `database`, the CA that signed its certificate, the address
ranges it answers from, and the name of a Secret in `ehos-data` that holds the managing role's
name and password. The installation's administrator makes that Secret; the chart never holds a
password.

- It keeps the rule that no person registers a resource (`resource.register` has no route), and
  that the governance plane does not say where a database is. A governance plane
  that someone has taken over (D-115) then cannot point an application at a database of their own
  or open the network to an address of their choice: the chart rendered both.
- Lost: *registration in the console or through the API*, which is the friendlier way in, but puts
  the managing role's password and the network's reach in the hands of whoever holds
  `ehos.resource.manage` and of the governance plane.

### 2 · Who runs the SQL that CloudNativePG ran

**Recommended: a provisioning Job, EHOS's own image, in `ehos-data`.** The operator writes the Job;
the Job mounts the administrator's Secret, connects as the managing role, and makes the two roles
with the passwords the operator already wrote in `ehos-data`, the schema with its owner, and each
role's connection limit. Every statement is safe to run again. The grants Job then runs as today.

- The operator still connects to no database and reads no Secret in `ehos-data`.
- Admission admits in `ehos-data` only a Job of EHOS's image with the commands EHOS names, so
  the operator's right to write a Job is not a right to run anything as the managing role.
- Lost: *the operator connects itself*, which is less code and breaks D-55's guard; *a Terraform or
  Crossplane provider per cloud*, which is one more controller with cluster-wide rights and one
  implementation per cloud, where PostgreSQL's own SQL is the same on all of them.

### 3 · What the managing role may do

**Recommended: no superuser, and never the cloud's own administrator.** The administrator makes one
role for EHOS with `CREATEROLE` and `CREATE` on one database, and gives EHOS that database alone.
The guide gives the SQL. EHOS's check (step 2) refuses a managing role that is a superuser, a
member of `rds_superuser` or `cloudsqlsuperuser`, or that may create databases, replicate or
bypass row security.

- EHOS touches only roles and schemas whose names start with `ehos_` (D-63), so a database the
  company also uses for something else keeps its own roles. The guide still says to give EHOS an
  instance of its own: applications on one instance share its catalogue, its connections and its
  locks (D-54).

### 4 · How a workload's traffic gets there

**Recommended: a network rule to the address ranges the chart lists, on the database's port, and
TLS that verifies the server's name and CA.** The ranges are the database's subnets, not one
address: a managed database changes its address when it fails over. The chart refuses a range that
covers the cluster's own pods, services or nodes, the link-local range where a cloud serves
instance metadata, and anything wider than the administrator would mean (the record sets the
widest prefix). Admission (D-136) admits, in an environment, an address range only when the chart
listed it.

- The guide's way in is a private address: VPC peering or Private Service Connect on GCP, the
  same VPC on AWS. A public address works and is discouraged; the database's own firewall then
  admits the server's reserved address (D-124).
- Lost: *through the application's proxy* (D-135), which cannot check PostgreSQL's handshake
  before PostgreSQL 17's direct TLS, and Postgrex does not offer that; *a sidecar such as the
  Cloud SQL Auth Proxy*, which is one per cloud and needs a cloud credential in every pod.

### 5 · Which CA a workload trusts

**Recommended: a bundle for each database outside the installation**, made by trust-manager from
the CA in the chart's values, and mounted where `ehos-data-ca` is mounted today, in the pods bound
to that database alone. A workload on `shared` does not start to trust a cloud's CA.

### 6 · How EHOS knows the database is there and fit

**Recommended: an object for each database, `EhosResource`, which the chart writes and the operator
realises.** The operator runs a check Job when the object changes and on a timer, and writes what
it found into the object's status: reachable, the certificate verifies, PostgreSQL 16 or later
(D-170 gives the reason), the managing role as decision 3 says and a member of no role but those
it made, `PUBLIC` holds no `CREATE` or `TEMPORARY` on the database and no `CONNECT` on any database
(D-189). The governance plane reads the status, as it reads the cluster's nodes (D-90), and the
console and `ehosctl` show it.

- A deployment bound to a database whose check fails is refused before anything is written, with
  the check's reason, as a version the resource does not run is refused today.
- Lost: *a check only at each deployment*, which finds a wrong CA at the first deployment and not
  at the installation; *a Helm hook*, whose result nobody sees afterwards.

### 7 · What EHOS does not take on

To say in the record, and on the concept's page:

- **Backups, restore, failover and upgrades** of the database are the provider's and the
  administrator's. EHOS shows that it does not manage them.
- **Moving an application's data** from `shared` to a database outside is not part of this: D-54
  leaves moving a used binding to its own record.
- **EHOS's own database** stays apart (D-60). The chart already takes an external one; nothing
  here changes it, and step 7 may run it against the same cloud for the first time.
- **Signing in with a cloud's identity** (IAM database authentication) instead of passwords.

### 8 · How a person reaches the data there

Added on 16 November 2026, after Stage 14 built a person's data session on the instances EHOS
runs.

**Recommended, and chosen by the user: by the provider's own means, outside EHOS.** EHOS opens no
data session on a database outside the installation. `ehosctl db connect` refuses there and says
why. EHOS still makes the schema's two group roles, so the administrator gives a person one
schema, to read or to write, and not the database.

- A session's guards rest on what EHOS holds only on its own instances: their network rules, one
  data CA that `ehosctl` keeps, CloudNativePG making the role of a session opened alone within two seconds (D-177), and a
  keeper that signs in with a certificate (D-171, D-178).
- What ends a session at its time would stay up and hold a password all the time: the managing
  role's, or that of a role with `pg_signal_backend` on a server the company may share. Without
  sessions a Job holds the managing role's only while it runs.
- So that the administrator never signs in as the managing role to give a person a group, the
  Job gives the administrator's own role the right to grant each group (D-170).
- Lost: *a data session of EHOS's there*, which keeps one decision and one record for every
  database and cannot hold its guards; *EHOS giving a cloud identity the right for a time*, which
  puts a credential of each cloud in EHOS.
- The cost, which the record states: who reaches production's data there is not in EHOS's role
  bindings or its audit record, and a deployment cannot end a person's connections.

## Steps

Each step ends with its tests green and `mix precommit` passing. A step not yet started may be
rewritten.

### 0 · The decision record, the milestone and the plan's issue

The record (`ehos-dev:write-adr`) from the decisions above, as the user settles them. Where the record and
the sections above differ, the record is the later and wins. It amends D-54, D-55, D-56, D-59,
D-87, D-101, D-116, D-136, D-149 and D-171. Once it is accepted, the threat model gets a boundary of its own for it,
what crosses it and what guards it, in the same commit as the status (`ehos-dev:architecture`). A milestone named as
this plan, and an issue that holds what the plan is for, as #883 did for the hosts outside the
installation.

Ends with: the record accepted by the user, and the table above linking it.

### 1 · The chart lists a database outside the installation, and EHOS registers it

- `dataResources.external` in `values.yaml`, checked in the chart's helpers where
  `dataResources.postgres` is checked, with the refusals D-170 gives the chart (the overlap with
  the cluster's own ranges is step 2's), and its section in the chart's README. Until step 4 is
  merged the chart accepts the list only with a development flag, so no released chart offers
  what the operator cannot serve or cannot remove. The chart makes `ehos-data` when either list has an entry;
  today it makes it only for an instance.
- `Ehos.Resources`: `"postgres" => ["cloudnativepg", "external"]`; a migration adds to `resources`
  what is not secret and a person needs to see: `host`, `port`, `database`. `register/1` refuses a
  changed `host`, `port` or `database` while a resource binding names the resource (D-170), as
  the last check; what refuses the upgrade before the chart's objects change is step 4's.
- The deployment's spec still names the resource alone. The operator takes the provider and the
  connection from what the chart rendered for that name (D-170), never from the governance plane,
  and so does not derive `<resource>-rw.ehos-data.svc` for it.

Depends on: step 0. Ends with: a chart that lists one registers it; the tests of `register/1` and
of the chart's schema.

### 2 · The operator checks the database and keeps the network to it closed

- The `EhosResource` definition, which the chart writes in `ehos-system` from
  `dataResources.external` and the governance plane only reads; the operator's controller for it;
  a trust-manager bundle of each entry's `ca`, apart from the data CA's (decision 5). The step
  shows on a new cluster how the chart writes an object whose definition it ships itself.
- The check Job in `ehos-data` (decision 6): `Ehos.Operator.ResourceCheck`, beside `Grants` and
  `Reclaim`, EHOS's image, which mounts the managing role's Secret; the operator connects to no
  database and reads no Secret there. It checks what D-170 lists, makes the `administratorRole`'s
  grant on every group again, and reads each group's direct members into the status, bounded as
  D-170 says. Its statements are tested against a real PostgreSQL. The step says how a result of
  that size reaches the operator, which reads no Secret in `ehos-data`.
- The network: a rule the chart writes for the check Job's pods to the listed ranges on the
  entry's port, beside what every pod in `ehos-data` reaches already. The step says what computes
  a range's overlap with the cluster's own pods, services and nodes.
- Admission: the clause that admits in `ehos-data` only EHOS's Jobs (its image, the commands EHOS
  names, the chart's values for the resource), and no CronJob; the clause that admits an `ipBlock`
  in an environment's rule only when it equals a range the chart listed for a resource, on that
  resource's port (D-136's one exception). Each with a test that it refuses what it must: another
  image, another command, a range the chart did not list.
- Out: a schema and roles (step 3), removal (step 4), the console, the API and `ehosctl` (step 5).
  `Data.provision/4` keeps failing with `OutsideInstallation`, and everything stays behind the
  development flag.

Depends on: step 1. Ends with: on the local cluster, a PostgreSQL that runs outside `ehos-data`
and outside CloudNativePG stands for the cloud's; its `EhosResource` reports fit, and one with a
wrong CA, a superuser as managing role or PostgreSQL 15 reports why not. That is a cluster test.

### 3 · A deployment gets its schema and roles there

- `Ehos.Operator.DeploymentController.Data` splits by provider behind one behaviour: what is there
  today for CloudNativePG, and a second implementation that writes the passwords as today and runs
  the provisioning Job (decision 2: `Ehos.Operator.Provision`) where the first applies
  `DatabaseRole` and `Database` objects.
- The claim. Today the roles' objects say whose a schema is (`RoleTaken`, `SchemaLeft`). The
  provisioning Job reads PostgreSQL itself: it refuses a schema another role owns, and a schema
  whose roles are gone.
- `Binding.uri/3`, `network_policy/1` and the pod `Binding` makes for the Jobs take the host, the port, the database, the
  bundle and the ranges from the resource. `POOL_SIZE` (D-120) comes from the role's limit as
  today.
- The provisioning Job makes the schema's two group roles with the two roles, the grants Job
  grants to them as on a managed instance, and nothing of EHOS makes a role their member but the managing
  role, which made them, and the role the next sentence names. The Job grants each group to the entry's `administratorRole`, with the right to grant it; the role can
  then give itself the group, which D-170 says. The Job takes the role's name from what the
  chart rendered, and admission holds it there.
- `Ehos.DataAccess` already refuses a data session for any provider but CloudNativePG
  (`outside_installation`), recorded, before it writes an `EhosSession`. The step changes what
  the refusal says, which today ends "EHOS cannot open a data session there yet" in
  `EhosWeb.DataSessionController`, gives `outside_installation` its sentence in
  `docs/refusals.md`, and adds its test, which needs the provider step 1 adds.
- The operator makes no Secret and no role for an `EhosSession` whose resource binding is on an
  `external` resource, ends it, and holds no rollout for one (D-170).
- New reasons a deployment waits or fails for, each in `docs/refusals.md`: the database does not
  answer, its certificate does not verify, the managing role is refused.

Depends on: step 2. Ends with: a cluster test in which the test application `ledger`, bound to the
database outside, migrates as its owner role and serves as its runtime role, cannot change its
schema as the runtime role, and cannot reach another range. The development flag of step 1 stays until step 7
(the user, 18 November 2026).

### 4 · A removal drops what a deployment got

- An ephemeral environment's teardown (D-100, D-101): the reclaim Job drops the schema as today,
  then the provisioning Job, asked to remove, drops the two roles and the two groups. A database that does not answer
  leaves the teardown waiting with its reason, and the schema's name is kept until the data is
  gone.
- A deployment removed from a production environment keeps its schema and roles, as on
  CloudNativePG. The step says how an administrator drops them later without the managing role's
  password, and what takes back the grant of a role that is no longer the `administratorRole`.
- An upgrade that takes a database a resource binding names out of the chart's list, or changes
  its `host`, `port` or `database`, is refused before the chart's objects change (D-170): a hook
  of the chart before the upgrade, or the installer's command, each reading the resource
  bindings; the step chooses and shows it. The release task then also refuses a removal, which
  needs the registered rows the list no longer has; step 1 gave it the change. One that no
  binding names stays registered when it leaves the list, as an instance does.
- The governance plane records when a binding's first deployment had its data ready and says so
  in each later deployment; the provisioning Job, told so, makes no schema that is not there
  (D-170). Admission lists the variable.
- The development flag of step 1 stays: step 7 removes it (the user, 18 November 2026, #1678).
- Two things step 3 left, in [its closing comment on #1664](https://github.com/EmpoweredHouse/eh-os/issues/1664#issuecomment-6957032531): the provisioning Job
  writes no drop mark on the roles it makes, and a binding outside the installation keeps its
  roles' password Secrets in `ehos-data`, which no removal deletes yet.

Depends on: step 3. Ends with: the cluster test of an ephemeral environment's teardown, run on the
database outside, and the test of each refused upgrade.

### 5 · The console, the API and `ehosctl` show and check it

Console (`ehos-dev:voice` for every string, `docs/DESIGN.md` for the page):

- **Resources**: the provider in words ("In the installation", "Outside the installation"), and
  for one outside, its address and its state from the check, with the time of the last check.
- **A page for one resource**, `/resources/:name`, in the `live_session` the list is in, since it
  needs the same signed-in person and the same capability: what the check found, line by line;
  which environments and applications are bound to it; "EHOS takes no backup of this database and
  does not restore it. Backups and restore are its provider's and the administrator's." The page has no button that asks for a check: the
  governance plane only reads an `EhosResource` (D-170), and the operator checks every hour and
  when the chart's entry changes. The page says that EHOS does not decide or record who reaches
  this database's data, and shows the two groups of each schema there. Their members, as the
  check last read them, are shown to whoever holds `ehos.resource.manage` alone: the page's
  other readers, and the API's, do not get them.
- **Where `ehos.data.read` and `ehos.data.write` are bound**: for an environment bound to a
  database outside, the page says that the role binding opens nothing there, and that taking it
  away takes nothing away.
- **An environment's Resources section** and **an environment template's**: the provider beside
  each resource in the chooser, so nobody binds production to a database outside by its name
  alone. Before a person binds one, the page says what changes: EHOS opens no data session there.
- **The sessions of an application** (Stage 14's step 7, merged): for an environment bound to a
  database outside, the same sentence where the list of sessions would be.
- **A deployment's page**: the new reasons, in words, with what to do.

The governance plane reads each `EhosResource`'s status and refuses, recorded, a deployment bound to a
resource whose check does not pass (D-170, FM-28); step 3's operator only waits for the check.

API: `GET /api/v1/resources` gains `provider`, `host`, `port`, `database` and `state`;
`GET /api/v1/resources/:name`, with what the last check found and when.

`ehosctl`, in ehos-tools, in the same session (`docs/ehosctl.md` gets each route's row):

- `ehosctl resources list` shows the provider and the state; `ehosctl resources show <name>`
  prints what the check found; `ehosctl resources check <name>` reads what the last check found, and exits non-zero
  when the database is not fit, so a pipeline can use it.
- The operator's side: a command that adds a database to an installation, which writes the Secret
  in `ehos-data` from a password it reads without echo or from standard input, never from an
  argument, adds the entry to the installation's values and upgrades. Its shape follows how
  `ehosctl install` keeps an installation's values, which this plan has not read: the ehos-tools
  issue decides it.
- `ehosctl db connect` and `db tunnel` (Stage 14's step 6, merged and released) print the refusal
  for a database outside: what it is, why EHOS opens no session there, and the two groups to ask
  the administrator for, which EHOS's refusal now names.
- `ehosctl env bind` and `ehosctl env template bind` say, when the resource is outside, that EHOS
  opens no data session there.

Depends on: step 3 for the state; may run beside step 4, and `ehosctl`'s command that adds a
database is merged with this step and released once step 7 has removed the flag. Ends with: the
LiveView tests by element id, the API's tests, `docs/ehosctl.md`'s test, and `ehosctl` released
with the other commands.

### 6 · The guides, and the way through for an administrator and a developer

Steps 1 to 5 each write the reference of what they build. This step writes what a person follows,
and removes what is in their way. `ehos-dev:voice` for every page and every message, one type and
one question a page; `ehos-dev:diagrams` for the picture. What it changes in `ehosctl` has its
issue in ehos-tools, opened in the same session, and its rows in `docs/ehosctl.md`.

Two rules hold for every page and every command here. No statement that a page or `ehosctl`
prints holds a password or takes one as an argument, and each name from the installation's values
is quoted as an identifier: the administrator runs it as the provider's own administrator, and a
statement reaches a shell's history and the server's log. And nothing tells the administrator to
sign in as the managing role.

The guides:

- **"Use a database outside the installation"**, a how-to, a section of `docs/INSTALLING.md`, for the
  installation's administrator: what must be there first (PostgreSQL 16 or later, a way from the
  server to the database, its CA, a name the administrator controls), then the steps in the order
  they are done, each with what the administrator sees when it is right: prepare the database,
  make the Secret, list the database, read the check, set its class, bind it.
- **"Give a person a way to an application's data on a database outside the installation"**, a
  how-to, the section after it, for the same reader. It starts with what EHOS does not do there,
  before the first step: no role binding in EHOS gives or takes this, and EHOS records none of
  it. Then: a role of the person's own, made by SQL or as a cloud identity, never one the
  provider gives every user; made a member of one group of one schema `WITH INHERIT TRUE, SET FALSE`, granted
  as the administrator's own role; its connection limit; its default times, said as defaults the
  person can change; and how to take it back, also when a person leaves.
- **"Why did the check fail?"** and **"Why does my deployment wait?"**, troubleshooting, in the
  table of `docs/INSTALLING.md`'s "Troubleshooting": each message of the check and each reason of a
  deployment as it is printed, its cause and its fix. Each has its row in `docs/refusals.md`.
- **One picture** on the concept's page, `docs/architecture/operation/resources-and-schemas.md`:
  the server, the database outside, what signs in there (a bound workload, EHOS's Jobs) and what
  holds no role there (the governance plane, the operator, the data gateway, a person through
  EHOS).
- **A table of who does what**, on the same page: for a database EHOS runs and for one
  outside, who takes backups, who sets the server, who makes roles, who decides and records a
  person's way in.
- `CHANGELOG.md` and the chart's README are each step's own; this step reads them as one text.

The way through, for the administrator:

- `ehosctl` prints the SQL that prepares the database, with the installation's own names in it,
  so nobody copies it from a page and edits it by hand.
- The command that adds a database (step 5) says, before it changes anything, what it will write
  and what the chart would refuse: a range, a name, a database a resource binding names.
- `ehosctl resources check` prints one line a check, passed or failed, and for a failed one what
  to do, in the words of the troubleshooting page.

For a developer of an application:

- Nothing in the application or its `ehos.yaml` changes, and the application template's guide,
  in ehos-tools, says so in one sentence where it speaks of the database.
- A deployment's reason, in the console and in `ehosctl`, says what happened, why, and who can
  fix it: the developer, or the installation's administrator.
- `ehosctl db connect` on a database outside leads somewhere: the refusal names the group and
  links the how-to.

For a developer of EHOS:

- `mix ehos.cluster` starts the PostgreSQL that stands for a cloud's (step 2) with one option,
  listed, checked and ready to bind, and `docs/DEVELOPMENT.md` says how, so the path can be tried
  on a laptop without an account in a cloud. Until step 7 removes the development flag, the
  how-tos set `dataResources.externalUnderDevelopment`, and say that it goes. No value of the
  released chart turns off a refusal
  of a range or the check to make this work: if the stand-in's address falls in a range the chart
  refuses, the step gives it one that does not. Its password and its CA are the development
  cluster's alone and appear in no how-to an administrator follows.

Two follow-ups step 5 left are this step's: [#1682](https://github.com/EmpoweredHouse/eh-os/issues/1682)
(a binding whose data was dropped on purpose refuses every deployment; a governed action to start
it again) and [#1708](https://github.com/EmpoweredHouse/eh-os/issues/1708) (a schema made again over
kept groups takes back a former administrator's grants). The command that adds a database follows
T-29 in ehos-tools, built in EmpoweredHouse/ehos-tools#997: the how-to uses `ehosctl resources add-database`.

Depends on: steps 4 and 5. Ends with: a person who did not build it follows the first how-to on
the local cluster as it is written, from a new cluster to an application that serves from the
database outside, and uses no step the page does not have; follows the second, and a role given
the read group reads one schema's tables and no other's, until it is taken back; each failure
the troubleshooting page names is made once, and its message leads to its fix. What they
stumbled on, and how long it took, is on the step's issue, and is fixed before the step closes.

### 7 · On Cloud SQL and on RDS

- A real run on each, following step 6's how-to as it is written: a server from `deploy/tofu/gcp`
  with Cloud SQL on a private address, and one from `deploy/tofu/aws` with RDS in the same VPC.
  Each module gains the database as an option, with the provider's backups on.
- What the runs must settle, since nobody has checked it (D-170, "More information"): whether
  Cloud SQL's certificate verifies by name; which CA bundle each needs and how it rotates;
  whether the check's list can pass there, and whether an administrator who is no superuser can
  take `CONNECT` from `PUBLIC` on the databases the provider owns; whether a private address can be
  held to the addresses of the machines that run EHOS; whether the provider's password rules take
  a role made with a ready verifier; whether a cloud identity's role can be made a member
  of a group `WITH INHERIT TRUE, SET FALSE`; whether the administrator's role there can be given the right to
  grant a group; which roles a provider gives a user it makes itself; and whether the role that made
  the managing role holds `ADMIN OPTION` on it, which the drop of kept data rests on (D-187).
- The how-tos gain what differs on each cloud, as a section for each, with the cloud's own
  command beside each step, and the second how-to gains the cloud's way in for a person
  (`gcloud`, the AWS CLI).
- This needs an account on each cloud, which #273 still waits for.
- Once the runs have settled the check's list, the development flag of step 1,
  `dataResources.externalUnderDevelopment`, goes, with every guard and doc line that names it, and
  `CHANGELOG.md` says a user can list a database outside the installation. The user decided on
  18 November 2026 that it stays until then: D-170 asks the check's list to be settled by these
  runs before a release offers it (#1678). What a real installation meets once it goes is on #1678.

Depends on: steps 4 and 6. Ends with: the two runs recorded on the step's issue, with the commands
and what they printed, the how-tos corrected by them, and the flag gone.

### 8 · Close the plan

`ehos-dev:architecture`: `resources-and-schemas.md` (a second provider, and "Only CloudNativePG"
leaves "Where what runs falls short"), `replaceable-seams.md` (the seam swapped once, which no
seam has been), the threat model's rows as built, `where-state-lives.md`, `network.md`,
`maturity.yml` and the diagrams. `CHANGELOG.md` under `## [Unreleased]` in each pull request a user
can see. The closing comment on the plan's issue.

## What stays open after the plan

- A person's way in to a database outside that EHOS decides and records, if a company needs
  production's access there in EHOS's record (D-170, "More information").
- Data moved from one resource to another, for an application already running on `shared`.
- A cloud's identity instead of passwords.
- Kinds other than PostgreSQL: the register's `@kinds` takes them, and nothing here builds one.
- An instance's connections, counted against what it allows (#536), which a database outside makes
  more pressing: the provider, not EHOS, sets the limit.
