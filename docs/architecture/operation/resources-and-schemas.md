# Resources, resource bindings and schemas

<!-- generated: concept resources-and-schemas -->

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-57](../../adr/0057-several-production-environments-and-resources-apart.md), [D-60](../../adr/0060-ehos-database-apart-and-confined.md), [D-63](../../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md), [D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-187](../../adr/0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md), [D-189](../../adr/0189-on-a-database-outside-the-installation-the-provisioning-job-grants-connect-to-the-roles-it-makes-and-the-check-asks-that-public-may-connect-to-no-database.md), [D-192](../../adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md), [D-196](../../adr/0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md), [D-198](../../adr/0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md), [D-201](../../adr/0201-a-release-offers-a-database-outside-the-installation-once-its-check-has-passed-on-cloud-sql-and-the-run-on-rds-follows-without-holding-it.md), [D-202](../../adr/0202-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-resource-too-so-a-binding-on-another-resource-never-writes-over-a-kept-one.md)

**Known gaps:** [G-23](../../ADR.md#g-23)

<!-- /generated -->

An application that asks for a database gets a schema of its own, in each environment, on a
PostgreSQL instance EHOS knows. Three things make that happen: the **resource**, the **resource
binding** that says which resource an environment uses, and the **schema** EHOS makes there
([D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)).

## Resources

A **resource** is something real that satisfies a kind of need. Today there is one kind,
PostgreSQL. The chart's instances run inside the installation, by CloudNativePG; a database outside
the installation is a second provider
([below](#a-database-outside-the-installation)). By default the chart installs two instances
([D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)):

- `shared`, for production environments;
- `trial`, for non-production ones, where candidates run.

EHOS registers each resource the chart lists when it starts. A person who manages resources then says, once,
whether it serves production or non-production, and that never changes ([D-57](../../adr/0057-several-production-environments-and-resources-apart.md)). Until it is said, a
resource serves nothing. `ehos.resource.manage` is held by the administrator of the whole platform
and by the platform operator role.

## Resource bindings

A **resource binding** says which resource an environment uses for a kind of need: its default, or
for one application. Two rules hold:

- **Never across the line.** A resource binding from a production environment to a non-production
  resource, or the reverse, is refused ([D-57](../../adr/0057-several-production-environments-and-resources-apart.md)). An environment template names only non-production
  resources, and an ephemeral environment gets its resource bindings from it.
- **It does not move once used.** An application's first deployment that uses a database gives it a
  resource binding of its own; once used, rebinding or removing that is refused, and a later change
  of the environment's default leaves it where it is.

A deployment whose database need no resource binding meets is refused before anything reaches the
cluster.

## A schema for each application in each environment

On the resource it is bound to, an application gets a schema named after the application and the
environment, and two database roles ([D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-63](../../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)):

- an **owner role**, which runs the application's migrations and may change the schema;
- a **runtime role**, which the running application uses, and which may read and write rows but not
  change the schema.

The schema also gets two group roles. A group role cannot sign in and has no password; a role that
is its member gets its rights ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)):

- a **read group**, which may read every table of the schema;
- a **write group**, which may also insert, update and delete rows.

Neither group may change the schema, call a routine the migrations made, or give its rights to
another role. A person's data session gets a role that is a member of one group
([reaching an application's data](data-sessions.md)); on an instance EHOS runs, no other role is a
member of either.

On an instance, the operator makes the roles and the groups through CloudNativePG's own objects;
on a database outside the installation, a Job does
([below](#a-database-outside-the-installation)). A short job
run as the owner role grants the runtime role and the groups their rights. The runtime role alone
gets the routines the migrations make. The job runs again for an instance made again under its
name, which has none of these rights. It also takes back what an earlier design's role,
`ehos_sessions`, holds on the schema, so the role can be dropped. The name's length is checked when an environment is made
and when an application gets its first resource binding there ([D-63](../../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)). The workload gets the runtime role's password and the
address at start ([what a workload is given at start](../application/given-at-start.md)).

## What keeps one application's data from another's

- **Privileges.** Each role reaches only its own schema. Every application on a resource shares one
  database, and an instance's superuser is off.
- **The network.** A workload reaches only the instance its application is bound to, on its database
  port, by a rule the operator writes for it. An instance's own pods reach no other instance's, so
  `trial`, where candidates' databases live, does not reach `shared`, production's
  ([#523](https://github.com/EmpoweredHouse/eh-os/issues/523)).
- **Encryption.** A connection is only over TLS, verified against the installation's data
  certificate authority, or, for a database outside the installation, against the authorities the
  chart names for it alone ([certificates](certificates.md)).

What they share, because they share an instance ([D-54](../../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)): the catalogue, so every schema's tables,
columns, views and functions' bodies; notification channels, which any role may listen on; the
extensions installed; the instance's connections; what is running and the locks taken. A new
pod is reachable, and reaches out, for a moment before its network rules are in place ([G-23](../../ADR.md#g-23)).

## A database outside the installation

The target has a second provider: a PostgreSQL database that the company runs somewhere else, such
as a cloud's managed one, is a resource too ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
[D-187](../../adr/0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md),
[D-196](../../adr/0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md)). What runs today: the chart lists it and refuses an entry that is not correct, EHOS registers it
with where it is, and the operator takes from the chart which resources are outside. The operator
checks each one with a Job, every hour, more often for an hour after a check fails, and when its entry changes, and keeps what the check found
in its object. A deployment bound to one waits until the check passes, then gets its schema, its
two roles and its two group roles from a second Job, a rule to the listed ranges, and its grants
as on an instance. Their password Secrets in `ehos-data` are named after the application and the
environment apart, so a binding does not write over those of another binding of other names whose
schema has the same name, such as `a` in `b-c` and `a-b` in `c`, kept after its environment was
removed; the roles of that binding refuse it in the second Job ([D-198](../../adr/0198-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-application-and-environment-so-two-bindings-of-one-schema-name-never-share-one.md)); a resource binding of the same application and environment on another resource still gets the same Secret names, and replaces the kept one's passwords; [D-202](../../adr/0202-on-a-database-outside-the-installation-a-role-s-password-secret-in-ehos-data-is-named-after-its-resource-too-so-a-binding-on-another-resource-never-writes-over-a-kept-one.md) adds the resource's name to them, which the operator does not do yet, and which leaves the same names on one resource, as the threat model's row "A Job of EHOS to that database" says; a bound session is ended without a role. When an ephemeral environment is
taken down, the second Job checks that the binding's roles are ones it marked to drop, a Job
drops the schema as the owner role, the second Job then drops the two roles and the two groups,
and the operator deletes their passwords; production keeps its data, as on an
instance, and the database's administrator drops it later as the managing role, without its
password. The installation administrator marks a database that is
gone for good as gone, and it stays listed ([D-192](../../adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md)). The upgrade refuses the mark
while an environment that is not removed is bound there, and nothing new is bound to a gone
database. On a gone database, no check runs, and
the operator reports the database gone in its object. A teardown there drops nothing, and the
operator lets it go once the object says gone. It deletes only the passwords that it wrote for
that deployment. The governance plane reads the object, and records in the audit record which schema and roles each teardown left when
it deletes the binding. An upgrade that takes away or moves a database a resource binding names is refused by a
Job of the chart before Helm changes anything, when EHOS's database answers within the check's time limits and holds the register.
When it does not, or the Secrets the Job signs in with are not there yet, the Job checks nothing
and the upgrade goes on. The chart writes the Job only when Helm finds those Secrets in the
cluster. A render without the cluster, such as `helm template` or Argo CD, has no Job
([#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772)). Nor does an apply that does not
run the chart's hooks. The new governance plane's register then refuses such an upgrade, and a
binding made while the upgrade runs, after the Job read the bindings. It refuses after Helm or
the tool applied the new objects, and after the new release's migrations ran. The operator then
has the new list, but acts for a binding only where the register resolved it: the governance
plane writes that place into each deployment, and the operator provisions, removes, makes a data
session's role, and runs the resource's check only where its settings give the same place. A
deployment and its removal wait with `ResourceMoved` until the entry is back ([D-196](../../adr/0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md)). The check takes back each group of its database's schemas, each owned by its owner
role, from a role that is no longer the one the chart names to grant them, while every line of the
check passes
([its plan](../../plans/a-database-outside-the-installation-as-a-resource.md)). The governance
plane reads what the check found and refuses, recorded, a deployment bound to a database whose
check of its entry as it is now did not pass, or that it cannot read
([`Ehos.Resources.Check`](../../../lib/ehos/resources/check.ex)); the console and its API show it. A resource that the chart no longer lists stays registered for the resource
bindings that name it, and EHOS binds it nowhere new.

- **The chart lists it.** The installation administrator names its address, the certificate
  authorities it is verified against, the address ranges it answers at, and the Secret that holds
  the password of a **managing role**, a role the installation administrator makes there for EHOS. No person
  adds one in the console, so neither that password nor the reach of the network passes through
  the governance plane.
- **The managing role is no superuser.** The installation administrator makes it so: it may make roles, and
  make schemas in one database, and holds no predefined role. EHOS does not make it narrow; the
  check reports whether it is, and whether the database requires TLS and runs PostgreSQL 16 or
  later. A range that covers the cluster's own nodes, pods or services fails the check, since the
  chart cannot see those ranges.
- **A Job does the work.** The operator still connects to no database. It writes a Job of EHOS's
  image in the data's namespace, which makes the schema, its two roles and its two group roles as
  the managing role. The Job reads PostgreSQL for whose a schema is: a role of the binding's names
  must carry the comment the Job writes when it makes it, and be one the managing role made
  ([`Ehos.Operator.Provision`](../../../lib/ehos/operator/provision.ex)). For a binding whose
  data goes with its deployment, the Job also marks each role it makes as one to drop. A binding
  takes no role made for data kept when its own is dropped, nor the other way round, so a
  teardown never takes over data kept for another. A
  removal drops only roles so marked, and none while the binding's schema is there, with
  PostgreSQL's plain drop, which refuses a role that still owns anything. Once a deployment of the binding had its
  data ready, the governance plane says so in each later one, and the Job makes no schema that is
  not there: a name that now points at another database gets no empty schema. A person who
  manages resources can say that the data was dropped on purpose, recorded, and the next
  deployment makes the schema again, empty. Before the Job makes a schema again over group roles
  that were kept, it takes each group back from every role the managing role gave it to, with each grant made
  from that, and
  gives it to the role the chart names again. Another Job checks the
  resource on a schedule. The governance plane refuses a deployment bound to a resource whose
  check does not pass, recorded, before it writes the deployment to the cluster, and the operator waits for the check of one that
  reaches it all the same. What the check found is the operator's word, so
  it guards against a mistake and not against a compromised operator. Admission holds each Job to
  the pod EHOS's code makes. No pod of EHOS's but these Jobs mounts the managing role's password;
  the cluster's administrator and the controllers that read every Secret can read it
  ([the operator](operator-and-cluster-objects.md)).
- **The network.** A workload bound to it reaches the address ranges the chart lists, on the
  database's port, and no other address outside directly, once its rules are in place
  ([the network](../cross-cutting/network.md#inside-the-cluster)). It verifies the database
  against the authorities the chart names ([certificates](certificates.md#connections-to-a-database)).
- **People.** EHOS opens no data session there. A person reaches such a database by its provider's
  means, and the installation administrator grants one of the schema's two group roles to the
  person's own role ([reaching an application's data](data-sessions.md)).

An application does not change: `ehos.yaml` names a kind of need, never a provider
([what must stay replaceable](../cross-cutting/replaceable-seams.md)).

![What signs in to a database outside the installation: a bound workload and EHOS's Jobs sign in; the governance plane, the operator and the data gateway hold no role there; a person connects through the provider](../img/outside-database.svg)

1. The operator writes each Job in the data's namespace, and connects to no database itself
   ([`Ehos.Operator.DeploymentController.Data.External`](../../../lib/ehos/operator/deployment_controller/data/external.ex)).
2. A bound workload signs in as its schema's runtime role, and its migration as the owner role,
   verified against the authorities the chart names for that database.
3. The check Job and the provisioning Job sign in as the managing role; the reclaim Job signs in
   as the owner role to drop the schema. Only these pods mount the managing role's password.
4. A person connects with a role of their own, which the installation administrator makes a
   member of one group role, through the provider's own means. The governance plane and the data
   gateway hold no role there, so no data session reaches it.

Who does what, for a database EHOS runs and for one outside the installation:

| Task | An instance EHOS runs | A database outside the installation |
| --- | --- | --- |
| Takes backups and restores them | Nobody yet ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)) | Its provider, as the installation administrator sets it |
| Sets the server: version, size, failover, upgrades | The chart, through CloudNativePG | Its provider and the installation administrator |
| Makes the managing role and the database | Not needed | The installation administrator, with `ehosctl resources prepare-sql` |
| Makes each schema, its roles and its group roles | The operator, through CloudNativePG's objects | EHOS's provisioning Job, as the managing role |
| Decides and records a person's way to the data | EHOS, as a data session | The installation administrator, by SQL; EHOS records none of it |

## EHOS's own database

EHOS's own database is never a resource and never bound. It is apart from applications' data. When
the chart runs it, a network rule lets only the governance plane, the database's own instances and
CloudNativePG reach it; an external one is the installation administrator's to confine ([D-60](../../adr/0060-ehos-database-apart-and-confined.md)).

## What it does not protect against

The installation administrator's access to the cluster reaches every database, outside EHOS and
unrecorded ([installation and upgrade](../platform/installation-and-upgrade.md#what-holds)).
A person's governed way in to an application's data is a
[data session](data-sessions.md).

On a database outside the installation, as decided ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)):

- **Who reaches the data there is outside EHOS.** No role binding gives or takes it, the audit
  record holds none of it, and a deployment does not end a person's connection.
- **The managing role reaches every schema on that database.** So does a role the chart names to
  grant the group roles, since a role that may grant a group can give it to itself. EHOS shows the
  members of each group to whoever manages resources.
- **Two resources on different servers of one subnet** are kept apart by their passwords alone, and the operator can
  open a listed address range in any environment. On one server, the roles EHOS makes for each
  database connect to that database alone, and no role connects to one through `PUBLIC`; the
  managing role and the role named to grant the group roles can give a role more
  ([D-189](../../adr/0189-on-a-database-outside-the-installation-the-provisioning-job-grants-connect-to-the-roles-it-makes-and-the-check-asks-that-public-may-connect-to-no-database.md)). A bound workload reaches whatever
  else answers in a listed range on that port.
- **A compromised operator** can run a Job for a resource binding nobody decided, and replace a
  role's password there. What a Job drops is held by the Job's own code.
- **The applications lose the connections kept for them** on an instance EHOS runs.
- **A database marked gone that is not gone** keeps the schemas and roles its teardowns left,
  with their data, their sign-in and their passwords, which the operator and whoever read the
  deleted Secrets may know. The installation administrator drops them by the names the audit
  record holds, which a governance plane someone has taken over writes, so only what no
  environment is bound to. A new environment of the same application and name takes them over if
  the database is listed again first. While a database is marked gone, no check takes back a
  former grantor's group roles there ([D-192](../../adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md)).

## Where what runs falls short

- **An instance's connections are not counted.** Each role has a connection limit, and nothing adds
  them up against what the instance allows, so a full instance stalls a deployment without saying
  why ([#536](https://github.com/EmpoweredHouse/eh-os/issues/536)). Each instance keeps a number of
  connections that only its applications' roles may take, so people's sessions cannot fill them; the applications are not kept from each other's.
- **The check of a database outside the installation has not run on RDS.** It passed on Cloud
  SQL ([#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773)). The run on RDS waits for an
  account ([#1859](https://github.com/EmpoweredHouse/eh-os/issues/1859)). Until then, if a line
  of the check cannot pass on RDS, EHOS refuses every deployment there.
- **A teardown on a database marked gone can go unrecorded.** An upgrade writes the database's
  object again, empty, and a binding the governance plane deletes before the operator's next pass
  gets no audit event. The environment's removal names its schema, and the roles are named after
  it ([D-192](../../adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md)).
- **A database outside the installation: what EHOS does not see.** An upgrade run without Helm's
  hooks, or applied from a render without the cluster (`helm template`, Argo CD), has no check
  before it ([#1772](https://github.com/EmpoweredHouse/eh-os/issues/1772)). The operator holds a
  moved entry by the places of the deployments bound there ([D-196](../../adr/0196-the-operator-provisions-and-removes-a-deployment-s-data-only-where-the-governance-plane-resolved-it-so-a-moved-database-outside-the-installation-is-refused-however-the-chart-was-applied.md)). A resource
  binding with no deployment, such as a removed production environment's kept data, holds
  nothing: the check of a moved entry then runs at its new place as the managing role, and grants
  and takes back groups there. A deployment on a database outside the installation that was
  decided before EHOS recorded its place waits until it is deployed again, and holds neither
  the check nor a move of its entry to an instance. Data dropped by hand while its environment lives is seen only at the next
  deployment, whose provisioning Job then refuses it; a person who manages resources then starts
  the application again without data, and only a new version runs its migrations in the schema
  made again.

## Where the detail is

The resources the chart installs and their settings: the chart's
[README](../../../deploy/charts/ehos/README.md). Making an installation's resource bindings:
[INSTALLING.md](../../INSTALLING.md).

Part of [Operation](../operation.md).
