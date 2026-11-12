# A database outside the installation as a resource

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). The plan
runs beside the stages. Everything it opens goes under the
[A database outside the installation as a resource milestone](https://github.com/EmpoweredHouse/eh-os/milestone/26).
[#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543) holds the whole of what the plan is
for and closes with its last step.

**This plan is a draft (12 November 2026).** The user kept every recommendation under
[What the record must decide](#what-the-record-must-decide) on 12 November 2026, and
[D-170](../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) records them, proposed. No code that depends on it starts before the user
accepts it.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision record, the milestone and the plan's issue | ◐ | [D-170](../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), proposed; [#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543) |
| 1 · The chart lists a database outside the installation, and EHOS registers it | ☐ | |
| 2 · The operator checks the database and keeps the network to it closed | ☐ | |
| 3 · A deployment gets its schema and roles there | ☐ | |
| 4 · A removal drops what a deployment got | ☐ | |
| 5 · The console, the API and `ehosctl` show and check it | ☐ | |
| 6 · A person's data session reaches it | ☐ | |
| 7 · On Cloud SQL and on RDS, and the guide | ☐ | |
| 8 · Close the plan | ☐ | |

**Current:** step 0. D-170 is written and proposed.

**Next:** the user reads D-170 and accepts it or changes it. Then `ehos-dev:architecture` with
the accepted record. Then step 1.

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
member of `rds_superuser` or `cloudsqlsuperuser`, or that may create databases.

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
(D-149), the managing role as decision 3 says, `PUBLIC` holds no `CREATE` or `TEMPORARY` on the
database. The governance plane reads the status, as it reads the cluster's nodes (D-90), and the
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

## Steps

Each step ends with its tests green and `mix precommit` passing. A step not yet started may be
rewritten.

### 0 · The decision record, the milestone and the plan's issue

The record (`ehos-dev:write-adr`) from the decisions above, as the user settles them. Where the record and
the sections above differ, the record is the later and wins. It amends D-54, D-55, D-56, D-59,
D-101, D-136 and D-149. Once it is accepted, the threat model gets a boundary of its own for it,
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

- The `EhosResource` definition, which the chart writes from `dataResources.external`; the operator's
  controller for it; the bundle of its CA (decision 5).
- The check Job in `ehos-data` (decision 6): `Ehos.Operator.ResourceCheck`, beside `Grants` and
  `Reclaim`, with its statements tested against a real PostgreSQL. A network rule for the Job's
  pod to the listed ranges, beside what every pod in `ehos-data` reaches already. How the chart
  writes an `EhosResource` when it ships the definition itself, and what computes a range's
  overlap with the cluster's own, shown on a new cluster.
- Admission: the clause that admits EHOS's Jobs in `ehos-data` (decision 2), and the clause that
  admits a listed range in an environment's rule (decision 4). Each with a test that the rule
  refuses what it must: another image, another command, a range the chart did not list.

Depends on: step 1. Ends with: on the local cluster, a PostgreSQL that runs outside `ehos-data`
and outside CloudNativePG stands for the cloud's; its `EhosResource` reports fit, and one with a
wrong CA, a superuser or PostgreSQL 15 reports why not.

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
- New reasons a deployment waits or fails for, each in `docs/refusals.md`: the database does not
  answer, its certificate does not verify, the managing role is refused.

Depends on: step 2. Ends with: a cluster test in which the test application `ledger`, bound to the
database outside, migrates as its owner role and serves as its runtime role, cannot change its
schema as the runtime role, and cannot reach another range. The development flag of step 1 stays until step 4.

### 4 · A removal drops what a deployment got

- An ephemeral environment's teardown (D-100, D-101): the reclaim Job drops the schema as today,
  then the provisioning Job, asked to remove, drops the two roles. A database that does not answer
  leaves the teardown waiting with its reason, and the schema's name is kept until the data is
  gone.
- A deployment removed from a production environment keeps its schema and roles, as on
  CloudNativePG.
- An upgrade that takes a database a resource binding names out of the chart's list, or changes
  its `host`, `port` or `database`, is refused before the chart's objects change (D-170): a hook
  of the chart before the upgrade, or the installer's command, each reading the resource
  bindings; the step chooses and shows it. The release task then also refuses a removal, which
  needs the registered rows the list no longer has; step 1 gave it the change. One that no
  binding names stays registered when it leaves the list, as an instance does.
- The governance plane records when a binding's first deployment had its data ready and says so
  in each later deployment; the provisioning Job, told so, makes no schema that is not there
  (D-170). Admission lists the variable.
- The development flag of step 1 goes.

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
  when the chart's entry changes.
- **An environment's Resources section** and **an environment template's**: the provider beside
  each resource in the chooser, so nobody binds production to a database outside by its name
  alone.
- **A deployment's page**: the new reasons, in words, with what to do.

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
- `ehosctl env bind` and `ehosctl env template bind` do not change.

Depends on: step 3 for the state; may run beside step 4, and `ehosctl`'s command that adds a
database is released once step 4's flag is gone. Ends with: the LiveView tests by element
id, the API's tests, `docs/ehosctl.md`'s test, and `ehosctl` released with the commands.

### 6 · A person's data session reaches it

How a person's database session gets its role is not settled for a managed instance: D-116,
with D-150 and D-167 for its managing role, has OpenBao make it as `ehos_sessions`, and
[D-171](../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), proposed, would have it made as the binding's roles are made. This step
follows whichever holds when it starts.

- **With D-171:** the part that provisions the binding makes the session's role as the managing
  role, no `ehos_sessions` is made, and OpenBao gets no way out of the cluster. The step says
  what ends a session's connections at its time, as the record gives the two ways, and so
  whether a part, never the governance plane, the operator or the data gateway, holds the
  managing role's password all the time. It also says what drops what an ended session's role
  owns.
- **With D-116:** the provisioning Job makes `ehos_sessions`, and OpenBao gets a network rule to
  the listed ranges and the database's bundle. OpenBao's statements for a person's role send its
  password as a verifier, or the step says why they cannot.
- **Either way:** the data gateway (D-149) gets a rule to the listed ranges and the database's
  bundle; the connections the instance keeps for applications (`reserved_connections`) are the
  administrator's to set in the cloud, and the check reports them; and the step asks for
  `ADMIN OPTION` on `pg_signal_backend` if what it builds needs it.

Until this step, a session on a database outside is refused, saying so.

Depends on: step 3, and Stage 14's steps that open sessions. Ends with: Stage 14's cluster test of
a session, run on the database outside.

### 7 · On Cloud SQL and on RDS, and the guide

- A real run on each: a server from `deploy/tofu/gcp` with Cloud SQL on a private address, and one
  from `deploy/tofu/aws` with RDS in the same VPC. Each module gains the database as an option,
  with the provider's backups on. What the run must settle, since nobody has checked it: whether
  Cloud SQL's certificate verifies by name; which CA bundle each needs and how it rotates; whether
  each lets `reserved_connections` be set.
- `docs/INSTALLING.md`: a how-to, "Use a database outside the installation", with the SQL that
  prepares the database and the managing role, the Secret, the values, and what each failed check
  means. `ehos-dev:voice`.
- This needs an account on each cloud, which #273 still waits for.

Depends on: steps 4 and 5. Ends with: the two runs recorded on the step's issue, with the commands
and what they printed.

### 8 · Close the plan

`ehos-dev:architecture`: `resources-and-schemas.md` (a second provider, and "Only CloudNativePG"
leaves "Where what runs falls short"), `replaceable-seams.md` (the seam swapped once, which no
seam has been), the threat model's rows as built, `where-state-lives.md`, `network.md`,
`maturity.yml` and the diagrams. `CHANGELOG.md` under `## [Unreleased]` in each pull request a user
can see. The closing comment on the plan's issue.

## What stays open after the plan

- Data moved from one resource to another, for an application already running on `shared`.
- A cloud's identity instead of passwords.
- Kinds other than PostgreSQL: the register's `@kinds` takes them, and nothing here builds one.
- An instance's connections, counted against what it allows (#536), which a database outside makes
  more pressing: the provider, not EHOS, sets the limit.
